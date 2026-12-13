import Foundation
import CoreGraphics

private let moved = CGRect(x: 933, y: 560, width: 342, height: 220)
private let saved = CGRect(x: 545, y: 125, width: 324, height: 184)

private final class FrameTrial {
    var current = true
    var now: TimeInterval = 0
    var jobs: [(TimeInterval, () -> Void)] = []
    var reports: [[RestoreFrameResult]] = []
    lazy var plan = RestoreFramePlan(uptime: { [unowned self] in now }, enqueue: { [unowned self] delay, work in
        jobs.append((delay, work))
        return {} // Even cancelled work can arrive after a newer operation.
    })

    func start(_ windows: [TrialWindow]) {
        plan.start(windows.map { $0.handle(self) }, isCurrent: { [unowned self] in current },
                   completion: { [unowned self] in reports.append($0) })
    }

    func tick() {
        guard !jobs.isEmpty else { return }
        let (delay, work) = jobs.removeFirst()
        now += delay
        work()
    }
}

private final class TrialWindow {
    var frame: CGRect? = moved
    var writes: [String] = []
    var moveError: Int32 = 0
    private var lastResize: (time: TimeInterval, size: CGSize)?

    func handle(_ trial: FrameTrial) -> RestoreFramePlan.Window {
        RestoreFramePlan.Window(target: saved, read: { self.frame }, resize: { [unowned trial] size in
            self.writes.append("size")
            guard let old = self.frame else { return -25202 }
            self.lastResize = (trial.now, old.size)
            self.frame?.size = size
            return 0
        }, move: { [unowned trial] point in
            self.writes.append("position")
            if self.moveError != 0 { return self.moveError }
            self.frame?.origin = point
            // Reproduce the observed AppKit failure. An immediate move loses
            // the accepted size and keeps the target's bottom edge instead.
            if let last = self.lastResize, trial.now == last.time, let current = self.frame {
                self.frame = CGRect(origin: CGPoint(x: point.x, y: current.maxY - last.size.height),
                                    size: last.size)
            }
            return 0
        })
    }
}

func runRestoreFramePlanTests(_ test: (String, () -> Bool) -> Void) {
    test("Frame plan — separate writes prevent the 36-point offset despite successful AX replies") {
        let trial = FrameTrial(), legacy = TrialWindow(), b = TrialWindow()
        let old = legacy.handle(trial)
        guard old.resize(saved.size) == 0, old.move(saved.origin) == 0,
              legacy.frame == CGRect(x: 545, y: 89, width: 342, height: 220) else { return false }
        trial.start([b])
        guard b.writes == ["size"], trial.reports.isEmpty else { return false }
        trial.tick()
        guard trial.now > 0, b.writes == ["size", "position"], trial.reports.isEmpty else { return false }
        let moveTime = trial.now
        trial.tick()
        guard let result = trial.reports.first?.first else { return false }
        return trial.now > moveTime && trial.jobs.isEmpty && trial.reports.count == 1
            && result.before == moved && result.after == saved && !result.setterFailed
    }

    test("Frame plan — a transient post-resize read failure allows only a verified, safe move") {
        enum Scenario: CaseIterable {
            case settled, readFailedAgain, dragged, movedAway, closed, wrongSize, failedResize, cancelled
        }
        for scenario in Scenario.allCases {
            let trial = FrameTrial()
            var frame: CGRect? = moved
            var reads = 0, moves = 0
            let window = RestoreFramePlan.Window(target: saved, read: {
                reads += 1
                if reads == 2 || (scenario == .readFailedAgain && reads == 3) { return nil }
                return frame
            }, resize: { size in
                frame?.size = size
                return scenario == .failedResize ? -1 : 0
            }, move: { point in
                moves += 1
                frame?.origin = point
                return 0
            })
            trial.plan.start([window], isCurrent: { true }, allowDelayedMove: { scenario != .dragged },
                             completion: { trial.reports.append($0) })
            guard moves == 0 else { return false }
            switch scenario {
            case .movedAway: frame?.origin.x += 20
            case .closed: frame = nil
            case .wrongSize: frame?.size.width -= 20
            case .cancelled: trial.plan.cancel()
            default: break
            }
            trial.tick()
            trial.tick()
            if scenario == .settled {
                guard moves == 1, frame == saved, trial.reports.first?.first?.verifiedTargetMatch == true else { return false }
            } else if moves != 0 { return false }
            if scenario == .readFailedAgain {
                guard reads == 4, let result = trial.reports.first?.first,
                      !result.positionAttempted, result.after == frame, result.verifiedTargetMatch == false else { return false }
            }
            guard trial.reports.count == (scenario == .cancelled ? 0 : 1), trial.jobs.isEmpty else { return false }
        }
        return true
    }

    test("Frame plan — all windows share one delay per phase and one completion") {
        let trial = FrameTrial(), windows = (0..<12).map { _ in TrialWindow() }
        trial.start(windows)
        guard trial.jobs.count == 1, windows.allSatisfy({ $0.writes == ["size"] }) else { return false }
        trial.tick()
        guard trial.jobs.count == 1, windows.allSatisfy({ $0.writes == ["size", "position"] }) else { return false }
        trial.tick()
        return trial.jobs.isEmpty && trial.reports.count == 1 && trial.reports[0].count == windows.count
            && trial.reports[0].allSatisfy { $0.after == saved }
    }

    test("Frame plan — skip matching attributes and verify the actual delayed frame") {
        let trial = FrameTrial(), a = TrialWindow(), b = TrialWindow(), c = TrialWindow()
        a.frame = saved
        b.frame = CGRect(origin: moved.origin, size: saved.size)
        c.frame = CGRect(origin: saved.origin, size: moved.size)
        trial.start([a, b, c])
        guard a.writes.isEmpty, b.writes == ["position"], c.writes == ["size"],
              b.frame == saved, trial.reports.isEmpty else { return false }
        b.frame = saved.offsetBy(dx: 24, dy: 0)
        c.frame = nil
        trial.tick()
        guard trial.jobs.isEmpty, trial.reports.count == 1 else { return false }
        let results = trial.reports[0]
        var counts = RestoreOperationCounts(saved: 3)
        for result in results { counts.record(result) }
        return results.map(\.after) == [a.frame, b.frame, nil]
            && results.allSatisfy { $0.immediateTargetMatch == true && !$0.setterFailed }
            && counts.confirmedAtTarget == 1 && counts.offTarget == 1 && counts.unverified == 1
            && b.writes == ["position"]
    }

    test("Frame plan — do not move a changed or closed window, still restore its peers") {
        let trial = FrameTrial(), a = TrialWindow(), b = TrialWindow(), c = TrialWindow(), d = TrialWindow()
        trial.start([a, b, c, d])
        a.frame?.origin.x += 60
        b.frame?.size.width += 75
        c.frame = nil
        trial.tick()
        trial.tick()
        return [a, b, c].allSatisfy { $0.writes == ["size"] }
            && d.writes == ["size", "position"] && d.frame == saved
            && trial.reports.count == 1 && trial.reports[0].map(\.after) == [a.frame, b.frame, nil, saved]
    }

    test("Frame plan — failed move is reported once without repeated writes") {
        let trial = FrameTrial(), b = TrialWindow()
        b.moveError = -25204
        trial.start([b])
        trial.tick()
        trial.tick()
        return trial.reports.first?.first?.setterFailed == true && b.frame != saved
            && b.writes == ["size", "position"] && trial.jobs.isEmpty
    }

    test("Frame plan — a drag during resize vetoes a move even if the window snapped back") {
        let trial = FrameTrial(), b = TrialWindow()
        var mayMove = true
        trial.plan.start([b.handle(trial)], isCurrent: { true }, allowDelayedMove: { mayMove },
                         completion: { trial.reports.append($0) })
        mayMove = false
        trial.tick()
        trial.tick()
        return b.writes == ["size"] && trial.reports.first?.first?.verifiedTargetMatch == false
            && trial.reports.first?.first?.setterFailed == false
    }

    test("Frame plan — stable size constraints or a shifted resize anchor allow a move") {
        for start in [moved.origin, saved.origin] {
            let trial = FrameTrial()
            var frame = CGRect(origin: start, size: moved.size)
            let clamped = CGSize(width: 330, height: 190)
            var writes = 0
            let window = RestoreFramePlan.Window(target: saved, read: { frame }, resize: { _ in
                frame.size = clamped
                frame.origin.x -= 30
                return 0
            }, move: { point in
                writes += 1
                frame.origin = point
                return 0
            })
            trial.plan.start([window], isCurrent: { true }, completion: { trial.reports.append($0) })
            trial.tick()
            trial.tick()
            guard writes == 1, frame.origin == saved.origin, frame.size == clamped,
                  trial.reports.first?.first?.verifiedTargetMatch == false else { return false }
        }
        return true
    }

    test("Frame plan — cancellation or lost context stops queued moves and stale verification") {
        for cancel in [true, false] {
            for afterMove in [true, false] {
                let trial = FrameTrial(), b = TrialWindow()
                trial.start([b])
                if afterMove { trial.tick() }
                let writes = b.writes
                if cancel { trial.plan.cancel() } else { trial.current = false }
                trial.tick()
                trial.tick()
                guard trial.reports.isEmpty, b.writes == writes, trial.jobs.isEmpty else { return false }
            }
        }
        return true
    }

    test("Frame plan — a repeated hotkey on the same window respects the first resize") {
        let trial = FrameTrial(), b = TrialWindow()
        trial.start([b])
        trial.start([b])
        guard b.writes == ["size"] else { return false }
        trial.tick() // Superseded move.
        guard b.writes == ["size"] else { return false }
        trial.tick()
        trial.tick()
        guard b.frame == saved, b.writes == ["size", "position"], trial.reports.count == 1 else { return false }
        b.frame?.origin = moved.origin
        trial.start([b])
        return b.writes == ["size", "position", "position"] && b.frame == saved
    }

    test("Frame plan — a newer request invalidates old work even with identical targets") {
        let trial = FrameTrial(), old = TrialWindow(), next = TrialWindow()
        trial.start([old])
        trial.start([next])
        trial.tick() // Simulate delivery of the cancelled operation.
        trial.tick()
        trial.tick()
        return old.writes == ["size"] && next.writes == ["size", "position"]
            && trial.jobs.isEmpty && trial.reports.count == 1 && trial.reports[0].count == 1
            && trial.reports[0].first?.after == saved
    }
}
