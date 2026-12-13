import AppKit

private func lifecycle(_ f: RestoreSchedulerFixture, center: NotificationCenter) -> RestoreLifecycle {
    RestoreLifecycle(scheduler: f.scheduler,
                     currentSignature: { [unowned f] in f.signature },
                     isAccessibilityTrusted: { [unowned f] in f.trusted }, center: center)
}

func runRestoreLifecycleTests(_ test: (String, () -> Bool) -> Void) {
    test("Lifecycle — cancel in-flight frame writes on sleep, wake, revocation, display change and exit") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        var cancelled = 0
        let lifecycle = RestoreLifecycle(scheduler: f.scheduler, currentSignature: { f.signature },
                                         isAccessibilityTrusted: { true }, center: center,
                                         cancelFrameWork: { cancelled += 1 })
        lifecycle.start(isFirstLaunch: true)
        lifecycle.accessibilityDidChange(trusted: true)
        guard cancelled == 0 else { return false }
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        guard cancelled == 1 else { return false }
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard cancelled == 2 else { return false }
        lifecycle.accessibilityDidChange(trusted: false)
        guard cancelled == 3 else { return false }
        lifecycle.displayDidChange(signature: f.signature)
        guard cancelled == 4 else { return false }
        lifecycle.shutdown()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        return cancelled == 5
    }
    func manualRestore() {
        NotificationCenter.default.post(name: LayoutManager.willRestoreManuallyNotification, object: nil)
    }
    test("Manual selection before the grant poll suppresses full retries until the next grant") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.trusted = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        f.trusted = true
        manualRestore()
        lifecycle.accessibilityDidChange(trusted: true)
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.isEmpty else { return false }
        f.trusted = false
        lifecycle.accessibilityDidChange(trusted: false)
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        return f.jobs.map(\.delay) == [2.5, 6, 14]
    }
    test("Manual selection after the grant poll cancels all retries but preserves wake and display triggers") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.trusted = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        manualRestore()
        lifecycle.accessibilityDidChange(trusted: true)
        for job in f.jobs { f.uptime = 100 + job.delay; job.action() }
        guard f.jobs.count == 3, f.jobs.allSatisfy(\.cancelled), f.restores == 0 else { return false }
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard f.jobs.count == 6 else { return false }
        manualRestore()
        f.signature = "display-B"
        lifecycle.displayDidChange(signature: f.signature)
        return f.jobs.count == 9 && f.jobs.prefix(6).allSatisfy(\.cancelled)
    }
    test("Manual restore denied before the poll cannot consume a future grant") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.trusted = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        manualRestore()
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.count == 3 else { return false }
        lifecycle.shutdown()
        f.scheduler.schedule(for: f.signature)
        manualRestore()
        return f.jobs.suffix(3).allSatisfy { !$0.cancelled }
    }
    test("Display snapshot — per-display begin callbacks share one capture") {
        let gate = DisplaySnapshotGate()
        guard let first = gate.begin() else { return false }
        return gate.begin() == nil && gate.isCurrent(first)
    }
    test("Display snapshot — an ended transition invalidates queued and ongoing captures") {
        let gate = DisplaySnapshotGate()
        guard let queued = gate.begin(), gate.isCurrent(queued) else { return false }
        gate.finish()
        guard !gate.isCurrent(queued), let next = gate.begin() else { return false }
        return !gate.isCurrent(queued) && gate.isCurrent(next)
    }
    test("Display snapshot — finished and superseded callbacks leave a new restore alone") {
        let gate = DisplaySnapshotGate()
        var events: [String] = []
        func deliver(_ token: UInt) {
            gate.handleQueuedChange(token, cancelRestore: { events.append("cancel") },
                                    capture: { events.append("capture") })
        }
        guard let stale = gate.begin() else { return false }
        gate.finish()
        deliver(stale)
        guard events.isEmpty, let active = gate.begin() else { return false }
        deliver(stale)
        guard events.isEmpty else { return false }
        deliver(active)
        return events == ["cancel", "capture"]
    }
    test("Display snapshot — a transition ending during cancellation skips capture") {
        let gate = DisplaySnapshotGate()
        guard let token = gate.begin() else { return false }
        var captured = false
        gate.handleQueuedChange(token, cancelRestore: { gate.finish() }, capture: { captured = true })
        return !gate.isCurrent(token) && !captured
    }
    test("Restore lifecycle — restart schedules restoration without a display change") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        guard f.jobs.count == 3 else { return false }
        f.jobs[0].action()
        return f.restores == 1 && f.attempts.first?.trigger == .startup
    }
    test("Restore lifecycle — first launch leaves onboarding windows alone") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: true)
        lifecycle.accessibilityDidChange(trusted: true)
        return f.jobs.isEmpty
    }
    test("Restore lifecycle — sleep cancels old jobs and wake restores unchanged signature") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        let old = f.jobs
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard f.jobs.count == 6 else { return false }
        old.forEach { $0.action() }
        f.jobs[3].action()
        return old.allSatisfy(\.cancelled) && f.restores == 1
            && f.attempts.first?.trigger == .wake
    }
    test("Restore lifecycle — disabled preference prevents startup and wake jobs") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.enabled = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        return f.jobs.isEmpty
    }
    test("Restore lifecycle — display changes during sleep wait for wake and its current signature") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        let old = f.jobs
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        f.signature = "display-B"
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.count == 3 else { return false }
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard f.jobs.count == 6 else { return false }
        old.forEach { $0.action() }
        f.jobs[3].action()
        return f.restores == 1 && f.attempts.first?.scheduledSignature == "display-B"
            && f.attempts.first?.trigger == .wake
    }
    test("Restore lifecycle — first-launch display change waits for Accessibility grant") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.trusted = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: true)
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.isEmpty else { return false }
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        return f.jobs.count == 3
    }
    test("Restore lifecycle — permission granted during sleep waits for wake") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        f.trusted = false
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.isEmpty else { return false }
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        return f.jobs.count == 3
    }
    test("Restore lifecycle — permission revocation cancels and grant uses current displays") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        lifecycle.start(isFirstLaunch: false)
        let old = f.jobs
        f.trusted = false
        lifecycle.accessibilityDidChange(trusted: false)
        old.forEach { $0.action() }
        f.signature = "display-B"
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.count == 6 else { return false }
        f.jobs[3].action()
        return f.restores == 1 && f.attempts.first?.trigger == .accessibilityGranted
            && f.attempts.first?.scheduledSignature == "display-B"
    }
    test("Restore lifecycle — repeated start and shutdown do not leave observers") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        lifecycle.start(isFirstLaunch: false)
        lifecycle.start(isFirstLaunch: false)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard f.jobs.count == 6 else { return false }
        lifecycle.shutdown()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        f.jobs.forEach { $0.action() }
        return f.jobs.count == 6 && f.restores == 0 && f.jobs.allSatisfy(\.cancelled)
    }

    test("Issue #2 — wake and reconnect 3 → 1 → 2 → 3 discard even matching stale startup retries") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        let docked = "built-in|external-A|external-B"
        f.signature = docked
        lifecycle.start(isFirstLaunch: false)
        guard f.jobs.count == 3 else { return false }
        f.uptime = 102.5
        f.jobs[0].action()
        guard f.restores == 1, f.attempts.first?.trigger == .startup else { return false }

        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        f.signature = "built-in"
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.count == 3, f.jobs.allSatisfy(\.cancelled) else { return false }

        f.uptime = 106
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        guard f.jobs.count == 6 else { return false }
        f.uptime = 106.5
        f.signature = "built-in|external-A"
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.count == 9 else { return false }
        f.uptime = 107
        f.signature = docked
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.count == 12, f.jobs.prefix(9).allSatisfy(\.cancelled) else { return false }

        // Simulate a stalled main queue, including cancelled callbacks that were
        // already handed off. The startup signature now matches the live one.
        f.uptime = 124
        f.jobs.dropFirst().forEach { $0.action() }
        return f.restores == 2 && f.attempts.map(\.number) == [1, 3]
            && f.attempts.last?.trigger == .displayChange
            && f.attempts.last?.elapsed == 17
            && f.attempts.allSatisfy { $0.scheduledSignature == docked && $0.currentSignature == docked }
    }

    test("Issue #2 — wake without Accessibility defers retries until the latest grant after reconnect") {
        let f = RestoreSchedulerFixture(), center = NotificationCenter()
        let lifecycle = lifecycle(f, center: center)
        defer { lifecycle.shutdown() }
        f.trusted = false
        f.signature = "built-in"
        lifecycle.start(isFirstLaunch: false)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        f.signature = "built-in|external-A"
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.isEmpty else { return false }
        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.count == 3 else { return false }
        f.uptime = 101
        f.trusted = false
        lifecycle.accessibilityDidChange(trusted: false)
        f.signature = "built-in|external-A|external-B"
        lifecycle.displayDidChange(signature: f.signature)
        guard f.jobs.count == 3, f.jobs.allSatisfy(\.cancelled) else { return false }
        f.uptime = 117
        f.jobs.forEach { $0.action() }
        guard f.restores == 0, f.attempts.isEmpty else { return false }

        f.trusted = true
        lifecycle.accessibilityDidChange(trusted: true)
        guard f.jobs.count == 6 else { return false }
        for job in f.jobs.suffix(3) {
            f.uptime = 117 + job.delay
            job.action()
        }
        return f.restores == 3 && f.attempts.map(\.elapsed) == [2.5, 6, 14]
            && f.attempts.allSatisfy {
                $0.trigger == .accessibilityGranted && $0.scheduledSignature == f.signature
                    && $0.currentSignature == f.signature
            }
    }
}
