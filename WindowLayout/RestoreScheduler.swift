import Foundation

/// Accessed on the main thread. Only automatic requests are governed by the
/// reconnect preference; an explicit manual request remains available.
final class RestoreScheduler {
    enum Trigger: String {
        case displayChange = "display-change"
        case startup, wake
        case accessibilityGranted = "accessibility-granted"
    }
    static let preferenceDidChangeNotification = Notification.Name("WindowLayoutAutoRestorePreferenceDidChange")
    typealias Cancellation = () -> Void
    typealias Enqueue = (TimeInterval, @escaping () -> Void) -> Cancellation

    struct Attempt {
        let trigger: Trigger
        let number: Int
        let delay: TimeInterval
        let elapsed: TimeInterval
        let scheduledSignature: String
        let currentSignature: String
    }

    private let isEnabled: () -> Bool
    private let currentSignature: () -> String
    private let restore: () -> Void
    private let manualRestore: () -> Void
    private let enqueue: Enqueue
    private let uptime: () -> TimeInterval
    private let onScheduled: (String, Trigger) -> Void
    private let onAttempt: (Attempt) -> Void
    private var cancellations: [Cancellation] = []
    private var generation: UInt = 0

    init(isEnabled: @escaping () -> Bool, currentSignature: @escaping () -> String,
         restore: @escaping () -> Void,
         manualRestore: (() -> Void)? = nil,
         enqueue: @escaping Enqueue = { delay, action in
             let work = DispatchWorkItem(block: action)
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
             return { work.cancel() }
         }, uptime: @escaping () -> TimeInterval = {
             TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
         },
         onScheduled: @escaping (String, Trigger) -> Void = { _, _ in },
         onAttempt: @escaping (Attempt) -> Void = { _ in }) {
        self.isEnabled = isEnabled
        self.currentSignature = currentSignature
        self.restore = restore
        self.manualRestore = manualRestore ?? restore
        self.enqueue = enqueue
        self.uptime = uptime
        self.onScheduled = onScheduled
        self.onAttempt = onAttempt
    }

    func schedule(for signature: String, trigger: Trigger = .displayChange) {
        cancelPending()
        guard isEnabled() else { return }
        let generation = self.generation
        let scheduledAt = uptime()
        let delays: [TimeInterval] = [2.5, 6, 14]
        var nextAttemptIndex = 0
        onScheduled(signature, trigger)
        for (index, delay) in delays.enumerated() {
            let cancellation = enqueue(delay) { [weak self] in
                guard let self, self.generation == generation else { return }
                let currentSignature = self.currentSignature()
                guard self.isEnabled(), currentSignature == signature else {
                    self.cancelPending()
                    return
                }
                // A busy main queue can deliver several expired timers together.
                // Use the latest due retry and leave later deadlines intact.
                let elapsed = self.uptime() - scheduledAt
                let attemptIndex = max(index, delays.lastIndex(where: { $0 <= elapsed }) ?? index)
                guard attemptIndex >= nextAttemptIndex else { return }
                nextAttemptIndex = attemptIndex + 1
                self.onAttempt(Attempt(trigger: trigger, number: attemptIndex + 1,
                                       delay: delays[attemptIndex], elapsed: elapsed,
                                       scheduledSignature: signature,
                                       currentSignature: currentSignature))
                self.restore()
            }
            cancellations.append(cancellation)
        }
    }

    func preferenceDidChange() {
        if !isEnabled() { cancelPending() }
    }

    func cancelPending() {
        // Dispatch cancellation alone cannot invalidate a callback already handed
        // off for execution. Generations also prevent off/on from reviving it.
        generation &+= 1
        cancellations.forEach { $0() }
        cancellations.removeAll()
    }

    func restoreManually() {
        cancelPending()
        manualRestore()
    }
}
