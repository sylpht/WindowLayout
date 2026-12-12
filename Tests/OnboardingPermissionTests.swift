import AppKit

@main
struct OnboardingPermissionTests {
    @MainActor
    static func main() {
        // Construct the real welcome controls without ordering a window on screen.
        // The injected probe never calls AX or asks macOS for permission.
        NSApplication.shared.setActivationPolicy(.prohibited)
        var trusted = false
        var queries = 0
        let controller = OnboardingWindowController(isAccessibilityTrusted: {
            queries += 1
            return trusted
        })
        guard let window = controller.window, let content = window.contentView,
              let grant = findGrantButton(in: content) else {
            print("FAIL could not find Welcome's Grant button")
            exit(1)
        }

        var failures = 0
        var checks = 0
        func check(_ condition: Bool, _ name: String) {
            checks += 1
            if !condition { failures += 1 }
            print("\(condition ? "PASS" : "FAIL") \(name)")
        }
        check(!window.isVisible && !grant.isHidden, "denied Welcome shows Grant without opening a window")
        trusted = true
        check(waitUntil { grant.isHidden }, "an external grant updates Welcome without pressing Grant")
        trusted = false
        check(waitUntil { !grant.isHidden }, "revocation makes Grant available again")
        trusted = true
        check(waitUntil { grant.isHidden }, "Welcome continues observing after a grant and revocation")
        window.close()
        let queriesAtClose = queries
        RunLoop.current.run(until: Date().addingTimeInterval(0.75))
        check(queries == queriesAtClose, "closing Welcome stops permission polling")
        var pollingFinished = false
        Task { @MainActor in
            var attempts = 0
            let delayed = await UpdateMenuController.waitForCompletionNotice(
                isPending: { true }, presentIfReady: { attempts += 1; return attempts == 12 }, pause: {}
            )
            check(delayed && attempts == 12, "an installer locked beyond four seconds can still show exactly one notice")
            attempts = 0
            let missing = await UpdateMenuController.waitForCompletionNotice(
                isPending: { false }, presentIfReady: { attempts += 1; return false }, pause: {}
            )
            check(!missing && attempts == 1, "a missing receipt immediately restores the normal startup flow")
            attempts = 0
            let unavailable = await UpdateMenuController.waitForCompletionNotice(
                isPending: { true }, presentIfReady: { attempts += 1; return false }, pause: {}
            )
            check(!unavailable && attempts == 40, "a persistently locked receipt falls back after the launch grace period")
            pollingFinished = true
        }
        check(waitUntil { pollingFinished }, "startup notice checks finish without a real installer or AX access")
        print("Onboarding permission: \(checks - failures) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor
    private static func findGrantButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.action == NSSelectorFromString("grantPermission") {
            return button
        }
        for child in view.subviews {
            if let button = findGrantButton(in: child) { return button }
        }
        return nil
    }

    private static func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !condition() && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }
}
