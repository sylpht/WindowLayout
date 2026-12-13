import Foundation

/// Main-queue work. Some apps animate a resize even after AX reports the target
/// size. A position write in the same turn can undo it. Share each settling
/// interval across the entire selection, keeping the original window handles.
final class RestoreFramePlan {
    struct Window {
        let target: CGRect
        let read: () -> CGRect?
        let resize: (CGSize) -> Int32?
        let move: (CGPoint) -> Int32?
    }

    typealias Enqueue = (TimeInterval, @escaping () -> Void) -> () -> Void
    private let uptime: () -> TimeInterval
    private let enqueue: Enqueue
    private var cancelStep: (() -> Void)?
    private var generation: UInt = 0
    private var resizeSettlesAt: TimeInterval = 0
    // AppKit can report the destination before the visible animation ends.
    // The resize and the subsequent motion have different settling times.
    private static let resizeDelay: TimeInterval = 0.22
    private static let verificationDelay: TimeInterval = 0.35

    init(uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         enqueue: @escaping Enqueue = { delay, action in
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }) {
        self.uptime = uptime
        self.enqueue = enqueue
    }

    func cancel() {
        generation &+= 1
        cancelStep?()
        cancelStep = nil
    }

    func start(_ windows: [Window], isCurrent: @escaping () -> Bool,
               allowDelayedMove: @escaping () -> Bool = { true },
               completion: @escaping ([RestoreFrameResult]) -> Void) {
        cancel()
        let token = generation
        guard isCurrent() else { return }
        let steps = windows.map { Step(window: $0) }
        // Cancelling a previous request does not stop the other app's resize
        // animation. A second hotkey can already read the destination size.
        let previousResizeInFlight = uptime() < resizeSettlesAt
        for step in steps {
            guard generation == token else { return }
            step.begin(deferMove: previousResizeInFlight)
            if step.resized { resizeSettlesAt = uptime() + Self.resizeDelay }
        }

        let verify = { [weak self] in
            guard let self, self.generation == token, isCurrent() else { return }
            let results = steps.map { $0.verify() }
            guard self.generation == token else { return }
            self.cancelStep = nil
            completion(results)
        }
        guard generation == token else { return }
        if steps.contains(where: { $0.pendingMove }) {
            cancelStep = enqueue(Self.resizeDelay) { [weak self] in
                guard let self, self.generation == token, isCurrent() else { return }
                for step in steps where step.pendingMove {
                    guard self.generation == token else { return }
                    step.moveIfUnchanged(allowDelayedMove)
                }
                guard self.generation == token else { return }
                self.cancelStep = self.enqueue(Self.verificationDelay, verify)
            }
        } else {
            cancelStep = enqueue(Self.verificationDelay, verify)
        }
    }

    private final class Step {
        let window: Window
        var before: CGRect?
        var immediate: CGRect?
        var pendingMove = false
        var resized = false
        var moved = false
        var sizeError: Int32?
        var positionError: Int32?

        init(window: Window) { self.window = window }

        func begin(deferMove: Bool) {
            before = window.read()
            guard let before else { return }
            let needsMove = !Self.close(before.origin, window.target.origin)
            if !Self.close(before.size, window.target.size) {
                resized = true
                sizeError = window.resize(window.target.size)
                immediate = window.read()
                if let immediate {
                    pendingMove = needsMove || !Self.close(immediate.origin, window.target.origin)
                } else {
                    // Keep the delayed read after a successful resize even if AX was briefly unavailable.
                    pendingMove = needsMove && sizeError == 0
                }
            } else if needsMove && !deferMove {
                move()
            } else {
                immediate = before
                pendingMove = needsMove
            }
        }

        func moveIfUnchanged(_ allowMove: () -> Bool) {
            // A closed window, a user move or an unrelated resize invalidates
            // this step. Never re-enumerate and pick another window in its place.
            guard let before, let current = window.read(),
                  !Self.close(current.origin, window.target.origin) else { return }
            // Some apps enforce a minimum size or shift the anchor to stay
            // on-screen. Allow that exact post-resize frame if it stayed put.
            let settled = Self.close(current.origin, before.origin) && Self.close(current.size, window.target.size)
            let stable = immediate.map { RestoreFrameResult.framesMatch(current, $0) } ?? false
            guard (settled || stable), allowMove() else { return }
            move()
        }

        private func move() {
            moved = true
            positionError = window.move(window.target.origin)
            immediate = window.read()
        }

        func verify() -> RestoreFrameResult {
            var result = RestoreFrameResult(before: before, target: window.target, after: immediate,
                                            sizeError: sizeError, positionError: positionError,
                                            sizeAttempted: resized, positionAttempted: moved)
            result.after = window.read()
            return result
        }

        private static func close(_ a: CGPoint, _ b: CGPoint) -> Bool {
            abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1
        }

        private static func close(_ a: CGSize, _ b: CGSize) -> Bool {
            abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
        }
    }
}
