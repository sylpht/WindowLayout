#!/usr/bin/env python3
"""Prepare an isolated copied project. This never builds or launches an app."""

import argparse
import base64
import plistlib
from pathlib import Path
from urllib.parse import urlparse


TEST_BUNDLE_ID = "com.windowlayout.updater-test"
TEST_NAME = "WindowLayout AX Test"
SOURCE_PROJECT = Path(__file__).resolve().parents[2]
MARKER = "// WL_UPDATE_TEST overlay applied by prepare_overlay.py"


def replace_once(text, old, new, name):
    if text.count(old) != 1:
        raise ValueError(f"Expected one {name} source anchor, found {text.count(old)}")
    return text.replace(old, new, 1)


def prepare(project, build, feed_url, public_key, state_directory, show_window):
    project = project.resolve(strict=True)
    if project == SOURCE_PROJECT or (project / ".git").exists():
        raise ValueError("Use an isolated source snapshot outside the working checkout")
    if not build.isdecimal() or int(build) < 1:
        raise ValueError("Build must be a positive numeric CFBundleVersion")
    key = base64.b64decode(public_key, validate=True)
    if len(key) != 32:
        raise ValueError("The Ed25519 public key must contain 32 bytes")
    parsed = urlparse(feed_url)
    if not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("Feed URL needs a host and cannot contain credentials")
    if parsed.scheme != "http" or parsed.hostname != "127.0.0.1" or parsed.port is None or parsed.query or parsed.fragment:
        raise ValueError("The test feed requires HTTP on 127.0.0.1 with an explicit port")
    if not state_directory.is_absolute():
        raise ValueError("State directory must be absolute")
    state_directory = state_directory.resolve()
    forbidden = [
        Path.home() / "Library/Application Support/WindowLayout",
        Path.home() / "Library/Logs/WindowLayout",
        Path.home() / "Library/Mobile Documents",
        project / "WindowLayout.app",
    ]
    if any(state_directory == root or root in state_directory.parents for root in forbidden):
        raise ValueError("The test state cannot use production storage or the app bundle")

    sources = project / "WindowLayout"
    files = {name: (sources / name).read_text() for name in (
        "AppDelegate.swift", "LayoutManager.swift", "Log.swift", "iCloudSync.swift", "StatusBarController.swift", "main.swift"
    )}
    if any(MARKER in source for source in files.values()):
        raise ValueError("This project already has the overlay. Start from a fresh copy")

    files["main.swift"] = replace_once(
        files["main.swift"], "import AppKit\n",
        "import AppKit\n\n"
        "#if !WL_UPDATE_TEST\n"
        'if Bundle.main.object(forInfoDictionaryKey: "WLUpdateTestMode") as? Bool == true {\n'
        '    fatalError("Compile the isolated test copy with -D WL_UPDATE_TEST before launching.")\n'
        "}\n"
        "#endif\n", "test build guard"
    )

    delegate = replace_once(
        files["AppDelegate.swift"],
        "class AppDelegate: NSObject, NSApplicationDelegate {\n",
        "class AppDelegate: NSObject, NSApplicationDelegate {\n"
        "    #if WL_UPDATE_TEST\n"
        "    private var liveUpdateTestHarness: LiveUpdateTestHarness?\n"
        "    #endif\n", "AppDelegate class"
    )
    delegate = replace_once(
        delegate, "    func applicationDidFinishLaunching(_ notification: Notification) {\n",
        "    func applicationDidFinishLaunching(_ notification: Notification) {\n"
        "        #if WL_UPDATE_TEST\n"
        "        LiveUpdateTestConfiguration.configurePreferences()\n"
        "        _ = LiveUpdateTestConfiguration.stateDirectory\n"
        "        statusBarController = StatusBarController()\n"
        "        let harness = LiveUpdateTestHarness { [weak self] in self?.statusBarController?.refreshMenu() }\n"
        "        liveUpdateTestHarness = harness\n"
        "        harness.start()\n"
        "        return\n"
        "        #endif\n", "launch"
    )
    delegate = replace_once(
        delegate, "    func applicationWillTerminate(_ notification: Notification) {\n",
        "    func applicationWillTerminate(_ notification: Notification) {\n"
        "        #if WL_UPDATE_TEST\n"
        "        return\n"
        "        #endif\n", "termination"
    )
    harness = (Path(__file__).parent / "LiveUpdateTestHarness.swift").read_text()
    files["AppDelegate.swift"] = delegate + "\n" + harness

    files["LayoutManager.swift"] = replace_once(
        files["LayoutManager.swift"],
        "        let mgr = LayoutManager(storageURL: defaultStorageURL(), sync: iCloudSync.shared)\n"
        "        mgr.subscribeToRemoteChanges()\n"
        "        return mgr\n",
        "        #if WL_UPDATE_TEST\n"
        "        return LayoutManager(storageURL: LiveUpdateTestConfiguration.profileURL, sync: nil)\n"
        "        #else\n"
        "        let mgr = LayoutManager(storageURL: defaultStorageURL(), sync: iCloudSync.shared)\n"
        "        mgr.subscribeToRemoteChanges()\n"
        "        return mgr\n"
        "        #endif\n", "LayoutManager singleton"
    )
    files["Log.swift"] = replace_once(
        files["Log.swift"], "    static let fileURL: URL = {\n",
        "    static let fileURL: URL = {\n"
        "        #if WL_UPDATE_TEST\n"
        "        return LiveUpdateTestConfiguration.logURL\n"
        "        #else\n", "log URL"
    )
    files["Log.swift"] = replace_once(
        files["Log.swift"], '        return dir.appendingPathComponent("WindowLayout.log")\n',
        '        return dir.appendingPathComponent("WindowLayout.log")\n        #endif\n', "log URL end"
    )
    files["iCloudSync.swift"] = replace_once(
        files["iCloudSync.swift"], "    nonisolated(unsafe) static let shared = iCloudSync()\n",
        "    nonisolated(unsafe) static let shared: iCloudSync = {\n"
        "        #if WL_UPDATE_TEST\n"
        "        return iCloudSync(syncFolderURL: LiveUpdateTestConfiguration.syncDirectory, alwaysEnabled: false)\n"
        "        #else\n"
        "        return iCloudSync()\n"
        "        #endif\n"
        "    }()\n", "iCloud singleton"
    )
    files["StatusBarController.swift"] = replace_once(
        files["StatusBarController.swift"], "    func refreshMenu() {\n",
        "    func refreshMenu() {\n"
        "        #if WL_UPDATE_TEST\n"
        "        menu.removeAllItems()\n"
        '        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"\n'
        '        let state = NSMenuItem(title: "WindowLayout AX Test · build \\(build) · AX \\(AXIsProcessTrusted())", action: nil, keyEquivalent: "")\n'
        "        state.isEnabled = false\n"
        "        menu.addItem(state)\n"
        "        menu.addItem(.separator())\n"
        "        if let update = UpdateMenuController.shared.menuItem() { menu.addItem(update) }\n"
        "        menu.addItem(.separator())\n"
        '        let testQuit = NSMenuItem(title: "Quit WindowLayout AX Test", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")\n'
        "        testQuit.target = NSApp\n"
        "        menu.addItem(testQuit)\n"
        "        return\n"
        "        #endif\n", "test menu"
    )

    info_path = sources / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info.update({
        "CFBundleIdentifier": TEST_BUNDLE_ID,
        "CFBundleName": TEST_NAME,
        "CFBundleDisplayName": TEST_NAME,
        "CFBundleVersion": build,
        "WLUpdateFeedURL": feed_url,
        "WLUpdatePublicKey": public_key,
        "WLUpdateChannel": "test",
        "WLUpdateTestMode": True,
        "WLUpdateTestStateDirectory": str(state_directory),
        "WLUpdateTestShowWindow": show_window,
        "NSAccessibilityUsageDescription": "This isolated test only reads window geometry before and after an update.",
    })
    edits = {sources / name: (MARKER + "\n" + source).encode() for name, source in files.items()}
    edits[info_path] = plistlib.dumps(info, sort_keys=False)
    return edits


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--feed-url", required=True)
    parser.add_argument("--public-key", required=True)
    parser.add_argument("--state-dir", type=Path, required=True)
    parser.add_argument("--show-window", action="store_true")
    parser.add_argument("--check-only", action="store_true", help="Validate and list planned edits without writing")
    args = parser.parse_args()
    try:
        edits = prepare(args.project, args.build, args.feed_url, args.public_key, args.state_dir, args.show_window)
        for path, data in edits.items():
            if not args.check_only:
                path.write_bytes(data)
            print(path)
        print("Compile this copy with WL_UPDATE_TEST=1. No build, signing, installation, or launch was performed.")
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
