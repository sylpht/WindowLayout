import CryptoKit
import Darwin
import Foundation

enum Fault: Error, Equatable {
    case verify, swap, launch, pending, rollback, reopen
}

func fault(_ error: Error?) -> Fault? {
    if case UpdateInstaller.InstallerError.launchPending? = error as? UpdateInstaller.InstallerError { return .pending }
    return error as? Fault
}

struct Failure: Equatable {
    let update: Fault?
    let recovery: Fault?
    let originalParked: Bool
}

struct ScenarioResult {
    var actions: [String] = []
    var failures: [Failure] = []
    var thrown: Fault?
}

func runScenario(_ faults: Set<Fault>) -> ScenarioResult {
    var result = ScenarioResult()
    do {
        try UpdateInstaller.finishReplacement(
            verifyAndSwap: {
                result.actions.append("verify")
                if faults.contains(.verify) { throw Fault.verify }
                result.actions.append("swap")
                if faults.contains(.swap) { throw Fault.swap }
            }, launchReplacement: {
                result.actions.append("launch")
                if faults.contains(.launch) { throw Fault.launch }
                if faults.contains(.pending) { throw UpdateInstaller.InstallerError.launchPending }
            }, restoreOriginal: {
                result.actions.append("restore")
                if faults.contains(.rollback) { throw Fault.rollback }
            }, reopenOriginal: {
                result.actions.append("reopen")
                if faults.contains(.reopen) { throw Fault.reopen }
            }, reportFailure: { error, recovery, originalParked in
                result.actions.append("report")
                result.failures.append(Failure(update: fault(error), recovery: fault(recovery),
                                               originalParked: originalParked))
            }
        )
    } catch {
        result.thrown = fault(error)
    }
    return result
}

func check(_ name: String, faults: Set<Fault>, actions: [String], failures: [Failure], thrown: Fault?) {
    let actual = runScenario(faults)
    guard actual.actions == actions, actual.failures == failures, actual.thrown == thrown else {
        fputs("FAIL \(name): \(actual)\n", stderr)
        exit(1)
    }
    print("PASS \(name)")
}

check("success keeps replacement and emits no error", faults: [], actions: ["verify", "swap", "launch"],
      failures: [], thrown: nil)
check("late verification error reopens unswapped original", faults: [.verify],
      actions: ["verify", "report", "reopen"],
      failures: [.init(update: .verify, recovery: nil, originalParked: false)], thrown: .verify)
check("atomic swap error reopens unswapped original", faults: [.swap],
      actions: ["verify", "swap", "report", "reopen"],
      failures: [.init(update: .swap, recovery: nil, originalParked: false)], thrown: .swap)
check("launch error restores original before requesting reopen", faults: [.launch],
      actions: ["verify", "swap", "launch", "restore", "report", "reopen"],
      failures: [.init(update: .launch, recovery: nil, originalParked: false)], thrown: .launch)
check("pending macOS launch keeps the backup and does not start another copy", faults: [.pending],
      actions: ["verify", "swap", "launch", "report"],
      failures: [.init(update: .pending, recovery: nil, originalParked: true)], thrown: .pending)
check("unsafe or failed rollback keeps the backup and skips reopen", faults: [.launch, .rollback],
      actions: ["verify", "swap", "launch", "restore", "report"],
      failures: [.init(update: .launch, recovery: .rollback, originalParked: true)], thrown: .launch)
check("failure to reopen preserves both causes", faults: [.swap, .reopen],
      actions: ["verify", "swap", "report", "reopen", "report"],
      failures: [.init(update: .swap, recovery: nil, originalParked: false),
                 .init(update: .swap, recovery: .reopen, originalParked: false)], thrown: .swap)

func testLocalInstallationAndRecovery() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }

    func app(_ name: String, version: String, build: String, id: String = "com.windowlayout.app",
             parent: URL? = nil) throws -> URL {
        let url = (parent ?? root).appendingPathComponent("\(name).app", isDirectory: true)
        let macOS = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try files.createDirectory(at: macOS, withIntermediateDirectories: true)
        let plist = [
            "CFBundleIdentifier": id,
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "WindowLayout",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        let executable = macOS.appendingPathComponent("WindowLayout")
        try Data([0x41]).write(to: executable)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return url
    }

    func expect(_ condition: Bool, _ name: String) {
        guard condition else {
            fputs("FAIL \(name)\n", stderr)
            exit(1)
        }
        print("PASS \(name)")
    }

    let installed = try app("Installed", version: "1.1.2", build: "4")
    let current = try app("Current", version: "1.1.3", build: "12")
    let previousRC = try app("PreviousRC", version: "1.1.3", build: "11")
    let equal = try app("Equal", version: "1.1.3", build: "12")
    let other = try app("OtherApp", version: "1.1.2", build: "4", id: "com.example.other")
    let downgrade = try app("OlderVersion", version: "1.1.1", build: "13")
    let malformed = try app("Malformed", version: "1.1.3", build: "012")
    let alias = root.appendingPathComponent("Alias.app", isDirectory: true)
    try files.createSymbolicLink(at: alias, withDestinationURL: installed)

    let offer = UpdateInstaller.localReplacement(source: current, target: installed)
    expect(offer?.canReplace == true && offer?.installedVersion == "1.1.2 (4)" && offer?.newVersion == "1.1.3 (12)", "legacy build upgrade is offered")
    expect(UpdateInstaller.localReplacement(source: current, target: previousRC)?.canReplace == true, "newer build of the same version is offered")
    expect(UpdateInstaller.localReplacement(source: current, target: current) == nil, "installed copy starts directly")
    expect(UpdateInstaller.localReplacement(source: current, target: equal)?.canReplace == false, "same build opens the installed copy")
    expect(UpdateInstaller.localReplacement(source: previousRC, target: current)?.canReplace == false, "newer installed build is left alone")
    expect(UpdateInstaller.localReplacement(source: downgrade, target: installed)?.canReplace == false, "higher build cannot downgrade the version")
    expect(UpdateInstaller.localReplacement(source: malformed, target: installed) == nil, "invalid build metadata is rejected")
    expect(UpdateInstaller.localReplacement(source: current, target: other) == nil, "another app is left alone")
    expect(UpdateInstaller.localReplacement(source: current, target: alias) == nil, "symlink at installation path is rejected")
    expect(UpdateInstaller.localReplacement(source: current, target: root.appendingPathComponent("Missing.app")) == nil, "first installation is left alone")

    let userApps = root.appendingPathComponent("Home/Applications", isDirectory: true)
    let userCopy = try app("WindowLayout", version: "1.1.3", build: "12", parent: userApps)
    expect(UpdateInstaller.localReplacement(source: userCopy, target: installed, installedFolders: [userApps]) == nil,
           "a user installation starts directly even with a system installation present")
    expect(UpdateInstaller.localReplacement(source: current, target: installed, installedFolders: [userApps])?.canReplace == true,
           "a downloaded copy can still offer to replace the system installation")

    let work = root.appendingPathComponent(".WindowLayout-update.A1b2C3", isDirectory: true)
    try files.createDirectory(at: work, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    let staged = try app("Installed", version: "1.1.3", build: "12", parent: work)
    let journal = work.appendingPathComponent("Recovery.json")
    let marker = work.appendingPathComponent("CompletionAnnounced")
    let identifier = "com.windowlayout.app"

    func versionRecord(for app: URL, version: String, build: Int) throws -> [String: Any] {
        var directory = stat()
        guard lstat(app.path, &directory) == 0 else { throw POSIXError(.ENOENT) }
        func hash(_ path: String) throws -> String {
            try Data(SHA256.hash(data: Data(contentsOf: app.appendingPathComponent(path)))).base64EncodedString()
        }
        return [
            "version": version, "build": build,
            "stamp": ["device": directory.st_dev, "inode": directory.st_ino,
                      "executableHash": try hash("Contents/MacOS/WindowLayout"), "infoHash": try hash("Contents/Info.plist")]
        ]
    }

    var record: [String: Any] = [
        "schema": 1, "id": UUID().uuidString, "target": installed.path,
        "installed": try versionRecord(for: staged, version: "1.1.3", build: 12),
        "previous": try versionRecord(for: installed, version: "1.1.2", build: 4)
    ]
    func writeJournal() throws {
        try JSONSerialization.data(withJSONObject: record).write(to: journal)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.path)
    }

    func findBackup() -> UpdateInstaller.Recovery? {
        UpdateInstaller.recovery(at: installed, identifier: identifier)
    }

    func archives() -> [UpdateInstaller.ArchivedBackup] {
        UpdateInstaller.archivedBackups(at: installed)
    }

    try writeJournal()
    expect(findBackup() == nil, "written journal without a swap does not expose a backup")
    expect(archives().isEmpty, "an uninstalled candidate is never an archive")
    let replacement = try UpdateInstaller.PendingReplacement(target: installed, staged: staged, identifier: identifier)
    func swapFixtures(reverting: Bool = false) throws {
        // Never consult running apps. Only the two temporary fixture directories participate.
        try replacement.swap(reverting: reverting) { path, id in
            guard path == installed, id == identifier else { throw Fault.verify }
        }
    }
    let executable = staged.appendingPathComponent("Contents/MacOS/WindowLayout")
    try Data([0x42]).write(to: executable)
    expect((try? swapFixtures()) == nil, "a changed candidate cannot be installed after verification")
    try Data([0x41]).write(to: executable)
    try swapFixtures()
    expect(findBackup()?.installedVersion == "1.1.3 (12)" && findBackup()?.previousVersion == "1.1.2 (4)",
           "swapped build and exact previous app expose recovery")
    expect(findBackup()?.needsCompletionNotice == true, "new recovery needs a completion notice")
    expect(archives().isEmpty, "active rollback is not listed as an older copy")

    try Data().write(to: marker)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
    expect(findBackup()?.needsCompletionNotice == false, "marking the notice leaves recovery available")
    try files.removeItem(at: marker)

    let parked = root.appendingPathComponent("Parked.app", isDirectory: true)
    try files.moveItem(at: staged, to: parked)
    try files.copyItem(at: parked, to: staged)
    expect(findBackup() == nil, "identical contents in a different inode cannot stand in for the backup")
    expect((try? swapFixtures(reverting: true)) == nil, "automatic rollback rejects a substituted backup")
    try files.removeItem(at: staged)
    try files.createSymbolicLink(at: staged, withDestinationURL: parked)
    expect(findBackup() == nil, "a symlink cannot stand in for the backup bundle")
    try files.removeItem(at: staged)
    try files.moveItem(at: parked, to: staged)

    let elsewhere = root.appendingPathComponent("MovedWork", isDirectory: true)
    try files.moveItem(at: work, to: elsewhere)
    try files.createSymbolicLink(at: work, withDestinationURL: elsewhere)
    expect(findBackup() == nil, "a symlink cannot stand in for the staging directory")
    try files.removeItem(at: work)
    try files.moveItem(at: elsewhere, to: work)

    let parkedJournal = work.appendingPathComponent("MovedJournal")
    try files.moveItem(at: journal, to: parkedJournal)
    try files.createSymbolicLink(at: journal, withDestinationURL: parkedJournal)
    expect(findBackup() == nil, "journal symlink is rejected")
    try files.removeItem(at: journal)
    try files.moveItem(at: parkedJournal, to: journal)

    try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
    expect(findBackup() == nil, "journal must be private to its owner")

    record["target"] = current.path
    try writeJournal()
    expect(findBackup() == nil, "journal from another installation is rejected")
    record["target"] = installed.path
    try writeJournal()

    try files.moveItem(at: installed, to: parked)
    try files.copyItem(at: parked, to: installed)
    expect(findBackup() == nil, "reinstallation with the same build and bytes cannot use old recovery")
    expect((try? swapFixtures(reverting: true)) == nil, "automatic rollback leaves an intervening installation alone")
    try files.removeItem(at: installed)
    try files.moveItem(at: parked, to: installed)
    expect(findBackup() != nil, "exact backed-up app and installed build remain recoverable")

    // A -> B -> C. Only A should appear in the read-only archive list.
    let nextWork = root.appendingPathComponent(".WindowLayout-update.B2c3D4", isDirectory: true)
    try files.createDirectory(at: nextWork, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    let nextApp = try app("Installed", version: "1.1.3", build: "18", parent: nextWork)
    let nextJournal = nextWork.appendingPathComponent("Recovery.json")
    let nextRecord: [String: Any] = [
        "schema": 1, "id": UUID().uuidString, "target": installed.path,
        "installed": try versionRecord(for: nextApp, version: "1.1.3", build: 18),
        "previous": try versionRecord(for: installed, version: "1.1.3", build: 12)
    ]
    try JSONSerialization.data(withJSONObject: nextRecord).write(to: nextJournal)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: nextJournal.path)
    let next = try UpdateInstaller.PendingReplacement(target: installed, staged: nextApp, identifier: identifier)
    try next.swap { _, _ in }
    let found = archives()
    expect(found.map(\.version) == ["1.1.2 (4)"] && findBackup()?.previousVersion == "1.1.3 (12)",
           "A is archived and B remains the only rollback for C")
    let selected = found[0]
    func revealURL() -> URL? { UpdateInstaller.verifiedArchiveURL(selected, at: installed) }
    expect(revealURL() == staged && !files.fileExists(atPath: marker.path),
           "archive selection resolves the exact old app without marking any completion")
    expect(UpdateInstaller.verifiedArchiveURL(selected, at: current) == nil,
           "selection cannot be reused for another installation")

    try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
    expect(archives().isEmpty && revealURL() == nil, "archive journal must stay private")
    try writeJournal()
    let originalID = record["id"]
    record["id"] = UUID().uuidString
    try writeJournal()
    expect(revealURL() == nil, "a different journal invalidates an existing archive selection")
    record["id"] = originalID
    try writeJournal()
    try files.moveItem(at: staged, to: parked)
    try files.copyItem(at: parked, to: staged)
    expect(archives().isEmpty && revealURL() == nil, "an archive cannot be replaced by a copy with identical bytes")
    try files.removeItem(at: staged)
    try files.createSymbolicLink(at: staged, withDestinationURL: parked)
    expect(archives().isEmpty && revealURL() == nil, "an archive symlink cannot be revealed")
    try files.removeItem(at: staged)
    try files.moveItem(at: parked, to: staged)
    try Data([0x42]).write(to: executable)
    expect(archives().isEmpty && revealURL() == nil, "an altered archived executable is rejected")
    try Data([0x41]).write(to: executable)
    try files.moveItem(at: installed, to: parked)
    try files.copyItem(at: parked, to: installed)
    expect(revealURL() == nil, "replacing the current app also invalidates archive selection")
    try files.removeItem(at: installed)
    try files.moveItem(at: parked, to: installed)
    expect(revealURL() == staged && findBackup()?.needsCompletionNotice == true,
           "archive checks left both the old copy and current recovery intact")
    try next.swap(reverting: true) { _, _ in }
    expect(archives().isEmpty && revealURL() == nil && findBackup()?.previousVersion == "1.1.2 (4)",
           "rolling C back to B removes A from archives and keeps it available only for rollback")
    try swapFixtures(reverting: true)
    expect(UpdateInstaller.localReplacement(source: staged, target: installed)?.installedVersion == "1.1.2 (4)",
           "automatic rollback restores the original when both copies still match")
}

try testLocalInstallationAndRecovery()
