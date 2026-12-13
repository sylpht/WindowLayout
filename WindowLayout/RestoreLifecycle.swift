import AppKit

/// Workspace sleep notifications use their own notification center. Injecting it
/// lets tests exercise the same observers without putting the machine to sleep.
final class RestoreLifecycle {
    private let scheduler: RestoreScheduler
    private let currentSignature: () -> String
    private let isAccessibilityTrusted: () -> Bool
    private let center: NotificationCenter
    private let cancelFrameWork: () -> Void
    private var observers: [NSObjectProtocol] = []
    private var manualObserver: NSObjectProtocol?
    private var observedTrust = false
    private var isSleeping = false
    private var restoreWhenTrusted = false

    init(scheduler: RestoreScheduler, currentSignature: @escaping () -> String,
         isAccessibilityTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
         center: NotificationCenter = NSWorkspace.shared.notificationCenter,
         cancelFrameWork: @escaping () -> Void = {}) {
        self.scheduler = scheduler
        self.currentSignature = currentSignature
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.center = center
        self.cancelFrameWork = cancelFrameWork
    }

    func start(isFirstLaunch: Bool) {
        guard observers.isEmpty else { return }
        isSleeping = false
        restoreWhenTrusted = !isFirstLaunch
        observedTrust = isAccessibilityTrusted()
        manualObserver = NotificationCenter.default.addObserver(
            forName: LayoutManager.willRestoreManuallyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // A menu or preview may see a grant before the next AX poll. The
            // poll must not undo the user's choice with a full restore.
            self.observedTrust = self.isAccessibilityTrusted()
            self.scheduler.cancelPending()
        }
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.isSleeping = true
            self?.cancelFrameWork()
            self?.scheduler.cancelPending()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isSleeping = false
            self.restoreWhenTrusted = true
            self.cancelFrameWork()
            self.scheduler.cancelPending()
            self.observedTrust = self.isAccessibilityTrusted()
            if self.observedTrust {
                self.scheduler.schedule(for: self.currentSignature(), trigger: .wake)
            }
        })
        if restoreWhenTrusted && observedTrust {
            scheduler.schedule(for: currentSignature(), trigger: .startup)
        }
    }

    func displayDidChange(signature: String) {
        guard !observers.isEmpty && !isSleeping else { return }
        cancelFrameWork()
        restoreWhenTrusted = true
        observedTrust = isAccessibilityTrusted()
        guard observedTrust else {
            scheduler.cancelPending()
            return
        }
        scheduler.schedule(for: signature)
    }

    func accessibilityDidChange(trusted: Bool) {
        guard observedTrust != trusted else { return }
        observedTrust = trusted
        if !trusted {
            cancelFrameWork()
            scheduler.cancelPending()
        } else if !observers.isEmpty && !isSleeping && restoreWhenTrusted {
            scheduler.schedule(for: currentSignature(), trigger: .accessibilityGranted)
        }
    }

    func shutdown() {
        cancelFrameWork()
        scheduler.cancelPending()
        removeObservers()
    }

    private func removeObservers() {
        if let manualObserver {
            NotificationCenter.default.removeObserver(manualObserver)
            self.manualObserver = nil
        }
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    deinit { removeObservers() }
}

/// Core Graphics sends notifications for each display. Schedule one capture per
/// transition and invalidate it as soon as any end notification arrives.
final class DisplaySnapshotGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt = 0
    private var active = false

    func begin() -> UInt? {
        lock.withLock {
            guard !active else { return nil }
            generation &+= 1
            active = true
            return generation
        }
    }

    func finish() {
        lock.withLock { active = false }
    }

    func isCurrent(_ token: UInt) -> Bool {
        lock.withLock { active && generation == token }
    }

    /// The main queue may deliver a begin callback after a newer restore has started.
    /// Keep both actions outside the lock so display notifications can still invalidate the token.
    func handleQueuedChange(_ token: UInt, cancelRestore: () -> Void, capture: () -> Void) {
        guard isCurrent(token) else { return }
        cancelRestore()
        guard isCurrent(token) else { return }
        capture()
    }
}
