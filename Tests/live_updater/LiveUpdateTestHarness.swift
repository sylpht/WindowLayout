#if WL_UPDATE_TEST
import AppKit
import ApplicationServices

/// This source is appended to the copied AppDelegate by prepare_overlay.py.
/// It is absent from normal builds and never requests or resets Accessibility.
enum LiveUpdateTestConfiguration {
    static let expectedBundleID = "com.windowlayout.updater-test"

    static let stateDirectory: URL = {
        guard Bundle.main.bundleIdentifier == expectedBundleID,
              Bundle.main.object(forInfoDictionaryKey: "WLUpdateTestMode") as? Bool == true,
              let path = Bundle.main.object(forInfoDictionaryKey: "WLUpdateTestStateDirectory") as? String,
              path.hasPrefix("/") else {
            fatalError("An isolated update-test configuration is required.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let forbidden = [
            home.appendingPathComponent("Library/Application Support/WindowLayout"),
            home.appendingPathComponent("Library/Logs/WindowLayout"),
            home.appendingPathComponent("Library/Mobile Documents"),
            Bundle.main.bundleURL
        ]
        guard !forbidden.contains(where: {
            let root = $0.standardizedFileURL.resolvingSymlinksInPath().path
            return directory.path == root || directory.path.hasPrefix(root + "/")
        }) else {
            fatalError("The update-test state must be outside the app and production storage.")
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        } catch {
            fatalError("Cannot create isolated update-test state: \(error)")
        }
        return directory
    }()

    static var profileURL: URL { stateDirectory.appendingPathComponent("profiles.json") }
    static var logURL: URL { stateDirectory.appendingPathComponent("WindowLayout-AX-Test.log") }
    static var syncDirectory: URL { stateDirectory.appendingPathComponent("unused-sync", isDirectory: true) }

    static func configurePreferences() {
        // The fixed trial bundle ID has its own defaults domain. Force these
        // values even if a previous trial left other values in that domain.
        let preferences = UserDefaults.standard
        preferences.set(true, forKey: "hasLaunched")
        preferences.set(false, forKey: "autoRestore")
        preferences.set(false, forKey: "iCloudSyncEnabled")
        preferences.set(true, forKey: "privacyHideTitles")
        preferences.set([String](), forKey: "excludedApps")
    }
}

final class LiveUpdateTestHarness: NSObject {
    private let refreshMenu: () -> Void
    private var window: NSWindow?
    private var statusLabel: NSTextField?

    init(refreshMenu: @escaping () -> Void) {
        self.refreshMenu = refreshMenu
        super.init()
    }

    func start() {
        if Bundle.main.object(forInfoDictionaryKey: "WLUpdateTestShowWindow") as? Bool == true {
            showTestWindow()
        }
        // Allow the real application's run loop and Launch Services launch to
        // settle before invoking its actual capture/save entry point once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.captureStartupResult()
        }
    }

    private func captureStartupResult() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let bundleID = Bundle.main.bundleIdentifier ?? "unknown"
        let manager = LayoutManager.shared
        let trusted = AXIsProcessTrusted()
        let profile = manager.saveCurrentLayout(name: "Updater test build \(build)")
        let captured = profile?.windows ?? []
        let externalCount = captured.filter { $0.bundleID != bundleID }.count

        var finderValue: CFTypeRef?
        var finderError: Int32?
        var finderCount: Int?
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let element = AXUIElementCreateApplication(finder.processIdentifier)
            let result = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &finderValue)
            finderError = result.rawValue
            finderCount = (finderValue as? [AXUIElement])?.count
        }

        let result: [String: Any] = [
            "schemaVersion": 1,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "bundleID": bundleID,
            "build": build,
            "path": Bundle.main.bundleURL.resolvingSymlinksInPath().path,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "axTrusted": trusted,
            "capturedWindows": captured.count,
            "externalCapturedWindows": externalCount,
            "finderAXError": finderError.map { $0 as Any } ?? NSNull(),
            "finderWindows": finderCount.map { $0 as Any } ?? NSNull(),
            "saveOutcome": String(describing: manager.lastOperationReport?.outcome),
            "titlesPersisted": captured.contains { !$0.windowTitle.isEmpty },
            "realUpdaterAction": "UpdateMenuController.shared.checkForUpdates()"
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            let state = LiveUpdateTestConfiguration.stateDirectory
            let launchName = "launch-\(build)-\(ProcessInfo.processInfo.processIdentifier).json"
            try data.write(to: state.appendingPathComponent(launchName), options: .atomic)
            try data.write(to: state.appendingPathComponent("result-\(build).json"), options: .atomic)
            statusLabel?.stringValue = "Build \(build) · AX \(trusted) · external windows \(externalCount)"
            Log.info("Live updater test captured build \(build): trusted=\(trusted) external=\(externalCount)")
        } catch {
            statusLabel?.stringValue = "Test result could not be saved."
            Log.error("Live updater test result write failed: \(error)")
        }
        refreshMenu()
    }

    private func showTestWindow() {
        let testWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 150),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        testWindow.title = "WindowLayout AX Test"
        testWindow.isReleasedWhenClosed = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let status = NSTextField(labelWithString: "Checking this test copy…")
        statusLabel = status
        stack.addArrangedSubview(status)
        let note = NSTextField(labelWithString: "Reads windows into isolated test storage. No window restore.")
        note.font = .systemFont(ofSize: 11)
        stack.addArrangedSubview(note)
        let button = NSButton(title: "Check for Updates…", target: self, action: #selector(checkForUpdates))
        button.bezelStyle = .rounded
        stack.addArrangedSubview(button)
        let content = testWindow.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -18),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        testWindow.center()
        testWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = testWindow
    }

    @objc private func checkForUpdates() {
        // This is exactly the production menu command, not a test installer.
        UpdateMenuController.shared.checkForUpdates()
    }
}
#endif
