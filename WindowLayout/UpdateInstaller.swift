import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

enum UpdateInstaller {
    private static let helperArgument = "--windowlayout-update-helper"
    private static let rollbackArgument = "--windowlayout-rollback-helper"
    private static let workPrefix = ".WindowLayout-update."
    private static let recoveryName = "Recovery.json"
    private static let announcementName = "CompletionAnnounced"
    private static let preparationTimeout: TimeInterval = 90
    private static let parentExitTimeout: TimeInterval = 30
    private static let standardInstallation = URL(fileURLWithPath: "/Applications/WindowLayout.app", isDirectory: true)
    private static let applicationFolders = [
        standardInstallation.deletingLastPathComponent(),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ]
    static let windowLayoutID = "com.windowlayout.app"

    private struct Request: Codable {
        let envelope: Data
        let archive: Data
    }

    fileprivate struct InstallationStamp: Codable, Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let executableHash: Data
        let infoHash: Data
    }

    enum ReplacementStage: Sendable {
        case verifying, replacing, launching
    }

    fileprivate struct RecoveryVersion: Codable, Equatable, Sendable {
        let version: String
        let build: Int
        let stamp: InstallationStamp

        var display: String { "\(version) (\(build))" }
    }

    /// Keep the verified identities in memory across process exit and relaunch.
    /// A manual installation can change either path despite our updater lock.
    struct PendingReplacement {
        fileprivate let target: URL
        fileprivate let staged: URL
        private let identifier: String
        fileprivate let previous: RecoveryVersion
        fileprivate let next: RecoveryVersion

        init(target: URL, staged: URL, identifier: String) throws {
            guard let previous = try verifiedVersion(at: target, identifier: identifier),
                  let next = try verifiedVersion(at: staged, identifier: identifier) else {
                throw InstallerError.rejected("The applications selected for replacement could not be identified.")
            }
            self.target = target
            self.staged = staged
            self.identifier = identifier
            self.previous = previous
            self.next = next
        }

        func swap(reverting: Bool = false,
                  checkIdle: (URL, String?) throws -> Void = UpdateInstaller.requireNoRunningInstance) throws {
            guard try verifiedVersion(at: target, identifier: identifier) == (reverting ? next : previous),
                  try verifiedVersion(at: staged, identifier: identifier) == (reverting ? previous : next) else {
                throw InstallerError.rejected("The applications changed during replacement.")
            }
            try checkIdle(target, identifier)
            try UpdateInstaller.swap(staged, target)
        }
    }

    fileprivate struct RecoveryRecord: Codable, Equatable, Sendable {
        let schema: Int
        let id: UUID
        let target: String
        let installed: RecoveryVersion
        let previous: RecoveryVersion
    }

    struct Recovery: Sendable {
        var installedVersion: String { record.installed.display }
        var previousVersion: String { record.previous.display }
        let needsCompletionNotice: Bool
        fileprivate let directory: URL
        fileprivate let record: RecoveryRecord

        fileprivate var backup: URL {
            directory.appendingPathComponent(URL(fileURLWithPath: record.target).lastPathComponent, isDirectory: true)
        }
    }

    /// Historical copies are for Finder selection only. Keep the underlying
    /// journal private so the UI cannot submit it for rollback or removal.
    struct ArchivedBackup: Sendable {
        var version: String { journal.previousVersion }
        fileprivate let journal: Recovery
        fileprivate let current: RecoveryVersion
    }

    struct LocalReplacement {
        let installedVersion: String
        let newVersion: String
        let canReplace: Bool
        fileprivate let source: URL
        fileprivate let target: URL
        fileprivate let installedStamp: InstallationStamp
        fileprivate let sourceStamp: InstallationStamp
    }

    enum InstallerError: LocalizedError {
        case rejected(String)
        case launchPending

        var errorDescription: String? {
            switch self {
            case .rejected(let message): message
            case .launchPending: "macOS has not confirmed the application launch."
            }
        }
    }

    private struct FailureRecord: Codable {
        let appPath: String
        let details: String
        let backupPath: String?
        let eventID: UUID?
        var reportObserved: Bool?
    }

    private final class LaunchResult: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<NSRunningApplication, Error>?

        func publish(_ result: Result<NSRunningApplication, Error>) {
            lock.withLock { self.result = result }
        }

        func read() -> Result<NSRunningApplication, Error>? {
            lock.withLock { result }
        }
    }

    /// Opening a newer app from a disk image or another folder is a manual install.
    /// The signed-feed updater below still requires mutual signing continuity.
    static func localReplacement(source: URL = Bundle.main.bundleURL,
                                 target: URL = standardInstallation,
                                 installedFolders: [URL] = applicationFolders) -> LocalReplacement? {
        let source = source.standardizedFileURL
        let target = target.standardizedFileURL
        guard source.path != target.path,
              !installedFolders.contains(where: { $0.standardizedFileURL.path == source.deletingLastPathComponent().path }),
              let candidate = localBuild(at: source),
              let installed = localBuild(at: target),
              let sourceStamp = try? installationStamp(for: candidate.bundle),
              let installedStamp = try? installationStamp(for: installed.bundle) else { return nil }
        let canReplace = candidate.build > installed.build && !candidate.parts.lexicographicallyPrecedes(installed.parts)
        return LocalReplacement(installedVersion: "\(installed.version) (\(installed.build))",
                                newVersion: "\(candidate.version) (\(candidate.build))",
                                canReplace: canReplace,
                                source: source, target: target,
                                installedStamp: installedStamp, sourceStamp: sourceStamp)
    }

    private typealias LocalBuild = (bundle: Bundle, executable: URL, version: String, parts: [Int], build: Int)

    private static func localBuild(at url: URL, identifier: String = windowLayoutID) -> LocalBuild? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        var directory = stat()
        var metadata = stat()
        // Bundle caches Info.plist per path. Read the actual files so an app
        // swapped into either location cannot inherit the previous metadata.
        guard url.pathExtension == "app", url.resolvingSymlinksInPath().path == url.path,
              lstat(url.path, &directory) == 0, (directory.st_mode & S_IFMT) == S_IFDIR,
              plist.resolvingSymlinksInPath().path == plist.path,
              lstat(plist.path, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
              (1...65_536).contains(metadata.st_size),
              let data = try? Data(contentsOf: plist), data.count <= 65_536,
              let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier,
              info["CFBundlePackageType"] as? String == "APPL",
              let version = info["CFBundleShortVersionString"] as? String,
              let parts = UpdateFeed.versionParts(version, allowTwoComponents: false),
              let buildText = info["CFBundleVersion"] as? String,
              let build = Int(buildText), (1...999_999_999).contains(build), String(build) == buildText,
              let name = info["CFBundleExecutable"] as? String, !name.isEmpty,
              let bundle = Bundle(url: url) else { return nil }
        let directoryURL = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let executable = directoryURL.appendingPathComponent(name).standardizedFileURL
        guard executable.deletingLastPathComponent().path == directoryURL.path,
              executable.resolvingSymlinksInPath().path == executable.path,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return (bundle, executable, version, parts, build)
    }

    // Authorization is keyed by bundle ID, not path. Do not start a repair
    // from a download, a test build or a second instance with the same ID.
    static func isStandardWindowLayoutLocation(_ url: URL) -> Bool {
        url.isFileURL && url.lastPathComponent == standardInstallation.lastPathComponent &&
            applicationFolders.contains { $0.path == url.deletingLastPathComponent().standardizedFileURL.path }
    }

    static func canRecoverAccessibility(at url: URL) -> Bool {
        let app = Bundle.main
        guard getuid() != 0, getuid() == geteuid(),
              app.bundleIdentifier == windowLayoutID, isStandardWindowLayoutLocation(url),
              let target = try? destination(for: app), target.path == url.path,
              let build = localBuild(at: target),
              build.executable.path == app.executableURL?.path,
              build.version == app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              String(build.build) == app.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !hasRunningInstance(at: target, bundleID: windowLayoutID) else { return false }
        return true
    }

    static func runningCopyMatchesDisk() -> Bool {
        do {
            try validateRunningIdentity(bundle: .main)
            return true
        } catch {
            return false
        }
    }

    static func openInstalledCopy(_ choice: LocalReplacement) throws {
        let target = choice.target
        guard target.path == standardInstallation.path, let installed = localBuild(at: target),
              try installationStamp(for: installed.bundle) == choice.installedStamp else {
            throw InstallerError.rejected("The installed application changed after confirmation.")
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            processExists($0.processIdentifier) && $0.bundleURL?.resolvingSymlinksInPath().path == target.path
        }) {
            running.activate(options: [])
            return
        }
        try relaunch(target, createNewInstance: true)
    }

    /// The user has confirmed the versions shown in the local replacement dialog.
    /// The running copy stays open until Launch Services confirms the new instance.
    static func replaceLocalInstallation(
        _ choice: LocalReplacement, progress: @escaping @Sendable (ReplacementStage) -> Void = { _ in }
    ) throws {
        let target = choice.target
        let source = choice.source
        guard choice.canReplace, target.path == standardInstallation.path,
              source.path == Bundle.main.bundleURL.standardizedFileURL.path,
              let installed = localBuild(at: target), let candidate = localBuild(at: source) else {
            throw InstallerError.rejected("The application selected for replacement could not be identified.")
        }
        let lock = try acquireInstallationLock(at: target)
        defer { close(lock) }
        let work = try temporaryDirectory(in: target.deletingLastPathComponent())
        let staged = work.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        var preserveBackup = false
        defer { if !preserveBackup { try? FileManager.default.removeItem(at: work) } }

        func verifyInstalled() throws {
            guard try installationStamp(for: installed.bundle) == choice.installedStamp else {
                throw InstallerError.rejected("The installed application changed after confirmation.")
            }
        }

        progress(.verifying)
        try verifyInstalled()
        try validateRunningIdentity(bundle: candidate.bundle)
        try verifyLocalSignature(at: target, work: work)
        try verifyLocalSignature(at: source, work: work)
        _ = try command("/usr/bin/ditto", [source.path, staged.path], work: work)
        try verifyLocalSignature(at: staged, work: work)
        let replacement = try PendingReplacement(target: target, staged: staged, identifier: windowLayoutID)
        let copied = replacement.next.stamp
        guard replacement.previous.stamp == choice.installedStamp,
              copied.executableHash == choice.sourceStamp.executableHash,
              copied.infoHash == choice.sourceStamp.infoHash,
              try installationStamp(for: candidate.bundle) == choice.sourceStamp else {
            throw InstallerError.rejected("The applications changed after confirmation.")
        }
        try writeRecovery(for: replacement)
        progress(.replacing)
        try finishReplacement(verifyAndSwap: {
            try verifyInstalled()
            try quitLocalInstallation(at: target)
            try replacement.swap()
            preserveBackup = true
        }, launchReplacement: {
            try requireNoRunningInstance(at: target, bundleID: windowLayoutID)
            progress(.launching)
            try relaunch(target, createNewInstance: true)
        }, restoreOriginal: {
            try replacement.swap(reverting: true)
            preserveBackup = false
        }, reopenOriginal: {
            guard !hasRunningInstance(at: target, bundleID: windowLayoutID) else { return }
            try verifyInstalled()
            try relaunch(target, createNewInstance: true)
        }, reportFailure: { error, recoveryError, originalParked in
            recordFailure(at: target, error: error, recoveryError: recoveryError,
                          backup: originalParked ? staged : nil)
        })
    }

    private static func verifyLocalSignature(at url: URL, work: URL) throws {
        _ = try command("/usr/bin/codesign", ["--verify", "--all-architectures", "--deep", "--strict",
                                             "-R", "=identifier \"\(windowLayoutID)\"", url.path], work: work)
    }

    private static func quitLocalInstallation(at target: URL) throws {
        let running = NSWorkspace.shared.runningApplications.filter { application in
            guard application.processIdentifier != getpid(), processExists(application.processIdentifier) else { return false }
            return application.bundleIdentifier == windowLayoutID ||
                application.bundleURL?.resolvingSymlinksInPath().path == target.path
        }
        guard running.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath().path == target.path }) else {
            throw InstallerError.rejected("Quit the other copy of WindowLayout and try again.")
        }
        for instance in running {
            if !instance.terminate(), processExists(instance.processIdentifier) {
                throw InstallerError.rejected("Quit the installed WindowLayout and try again.")
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + parentExitTimeout
        while running.contains(where: { processExists($0.processIdentifier) }) {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw InstallerError.rejected("The installed WindowLayout did not finish quitting.")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    /// Call off the main thread. Return only after the helper has prepared a
    /// verified replacement, so the caller can then terminate normally.
    static func handOff(envelope: Data, archive: Data, configuration: UpdateConfiguration,
                        currentBundle: Bundle = .main) throws {
        let trusted = try UpdateConfiguration(bundle: currentBundle)
        guard trusted.publicKey == configuration.publicKey,
              trusted.feedURL == configuration.feedURL,
              trusted.channel == configuration.channel else {
            throw InstallerError.rejected("The updater configuration changed.")
        }
        guard let manifest = try UpdateFeed.verify(envelope: envelope, configuration: trusted, bundle: currentBundle) else {
            throw InstallerError.rejected("This build is already installed.")
        }
        try UpdateFeed.verifyArchive(archive, manifest: manifest)
        _ = try destination(for: currentBundle)
        try validateRunningIdentity(bundle: currentBundle)
        try launchHelper(helperArgument, request: JSONEncoder().encode(Request(envelope: envelope, archive: archive)),
                         bundle: currentBundle)
    }

    private static func launchHelper(_ argument: String, request: Data, bundle: Bundle) throws {
        guard let executable = bundle.executableURL else {
            throw InstallerError.rejected("The application's executable is missing.")
        }
        let input = Pipe()
        let output = Pipe()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let helper = Process()
        helper.executableURL = executable
        helper.arguments = [argument]
        helper.standardInput = input
        helper.standardOutput = output
        helper.standardError = FileHandle.standardError
        try helper.run()
        do {
            try input.fileHandleForWriting.write(contentsOf: request)
            try input.fileHandleForWriting.close()
            let response = try readResponse(from: output.fileHandleForReading, process: helper)
            guard response == "READY" else { throw InstallerError.rejected(response) }
        } catch {
            try? input.fileHandleForWriting.close()
            if helper.isRunning { helper.terminate() }
            throw error
        }
    }

    static func runIfRequested() -> Int32? {
        let arguments = CommandLine.arguments.dropFirst()
        let helperArguments = [helperArgument, rollbackArgument]
        guard arguments.contains(where: helperArguments.contains) else { return nil }
        guard arguments.count == 1, let argument = arguments.first, helperArguments.contains(argument) else { return 1 }
        _ = fcntl(FileHandle.standardOutput.fileDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(FileHandle.standardError.fileDescriptor, F_SETNOSIGPIPE, 1)
        var sentReady = false
        do {
            if argument == rollbackArgument {
                try runRollbackHelper { sentReady = true }
            } else {
                try runHelper { sentReady = true }
            }
            return 0
        } catch {
            let message = error.localizedDescription.replacingOccurrences(of: "\n", with: " ")
            if !sentReady {
                try? FileHandle.standardOutput.write(contentsOf: Data("Update failed: \(message)\n".utf8))
            }
            try? FileHandle.standardError.write(contentsOf: Data("WindowLayout update failed: \(message)\n".utf8))
            return 1
        }
    }

    private static func destination(for bundle: Bundle) throws -> URL {
        let url = bundle.bundleURL.standardizedFileURL
        let resolved = url.resolvingSymlinksInPath()
        let symbolicLink = try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        guard url.pathExtension == "app", url.path == resolved.path,
              applicationFolders.contains(where: { $0.standardizedFileURL.path == url.deletingLastPathComponent().path }),
              symbolicLink == false else {
            throw InstallerError.rejected("Move this application directly into Applications before updating.")
        }
        return url
    }

    private static func runHelper(markReady: () -> Void) throws {
        let bundle = Bundle.main
        let target = try destination(for: bundle)
        let originalInstallation = try installationStamp(for: bundle)
        let parentPID = getppid()
        guard parentPID > 1,
              let parent = NSRunningApplication(processIdentifier: parentPID),
              parent.bundleURL?.resolvingSymlinksInPath().path == target.path else {
            throw InstallerError.rejected("The update helper must be started by this running application.")
        }
        try validateRunningIdentity(bundle: bundle)
        let configuration = try UpdateConfiguration(bundle: bundle)
        let requestLimit = ((UpdateFeed.maximumArchiveBytes + UpdateFeed.maximumEnvelopeBytes) * 4 / 3) + 4096
        let request = try JSONDecoder().decode(Request.self, from: readRequest(limit: requestLimit))
        guard let manifest = try UpdateFeed.verify(envelope: request.envelope, configuration: configuration, bundle: bundle) else {
            throw InstallerError.rejected("This build is already installed.")
        }
        try UpdateFeed.verifyArchive(request.archive, manifest: manifest)

        let parentDirectory = target.deletingLastPathComponent()
        let lock = try acquireInstallationLock(at: target)
        defer { close(lock) }

        let work = try temporaryDirectory(in: parentDirectory)
        var preserveBackup = false
        defer {
            // The directory contains the previous app after a successful swap.
            // Keep it available for recovery instead of deleting known-good code.
            if !preserveBackup { try? FileManager.default.removeItem(at: work) }
        }
        let image = work.appendingPathComponent("update.dmg")
        try request.archive.write(to: image, options: [.atomic])
        let mount = work.appendingPathComponent("image", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false)
        var mounted = false
        defer {
            if mounted {
                if (try? command("/usr/bin/hdiutil", ["detach", mount.path], work: work)) == nil {
                    preserveBackup = true
                }
            }
        }
        _ = try command("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                            "-mountpoint", mount.path, image.path], work: work)
        mounted = true
        let contents = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        let apps = contents.filter { $0.pathExtension == "app" }
        guard apps.count == 1, let source = apps.first,
              source.lastPathComponent == "WindowLayout.app",
              try source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]).isSymbolicLink == false,
              try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
              source.resolvingSymlinksInPath().deletingLastPathComponent() == mount.resolvingSymlinksInPath() else {
            throw InstallerError.rejected("The disk image does not contain the expected application.")
        }
        try validateCandidate(at: source, manifest: manifest)
        try checkContinuity(previous: target, candidate: source, work: work)

        let staged = work.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        _ = try command("/usr/bin/ditto", [source.path, staged.path], work: work)
        try validateCandidate(at: staged, manifest: manifest)
        let replacement = try PendingReplacement(target: target, staged: staged, identifier: manifest.bundleID)
        guard replacement.previous.stamp == originalInstallation,
              let sourceBuild = try verifiedVersion(at: source, identifier: manifest.bundleID),
              replacement.next.stamp.executableHash == sourceBuild.stamp.executableHash,
              replacement.next.stamp.infoHash == sourceBuild.stamp.infoHash else {
            throw InstallerError.rejected("The applications changed while preparing the update.")
        }
        try checkContinuity(previous: target, candidate: staged, work: work)
        _ = try command("/usr/bin/hdiutil", ["detach", mount.path], work: work)
        mounted = false
        try FileManager.default.removeItem(at: image)

        try FileHandle.standardOutput.write(contentsOf: Data("READY\n".utf8))
        markReady()
        do {
            try waitForParent(pid: parentPID)
        } catch {
            recordFailure(at: target, error: error, recoveryError: nil, backup: nil)
            throw error
        }

        let bundleID = bundle.bundleIdentifier
        try finishReplacement(
            verifyAndSwap: {
                // Run external verification before the final local checks. A user
                // may restart or replace the app while codesign is still running.
                try validateRunningIdentity(bundle: bundle)
                try checkContinuity(previous: target, candidate: staged, work: work)
                guard try UpdateFeed.verify(envelope: request.envelope, configuration: configuration, bundle: bundle) != nil else {
                    throw InstallerError.rejected("The update is no longer newer than the installed application.")
                }
                try writeRecovery(for: replacement)
                try replacement.swap()
                preserveBackup = true
            }, launchReplacement: {
                try requireNoRunningInstance(at: target, bundleID: bundleID)
                try relaunch(target)
            }, restoreOriginal: {
                try replacement.swap(reverting: true)
                preserveBackup = false
            }, reopenOriginal: {
                guard !hasRunningInstance(at: target, bundleID: bundleID) else { return }
                guard try installationStamp(for: bundle) == originalInstallation else {
                    throw InstallerError.rejected("The original installation changed. It was not restarted automatically.")
                }
                try validateRunningIdentity(bundle: bundle)
                guard !hasRunningInstance(at: target, bundleID: bundleID) else { return }
                try relaunch(target)
            }, reportFailure: { error, recoveryError, originalParked in
                recordFailure(at: target, error: error, recoveryError: recoveryError,
                              backup: originalParked ? staged : nil)
            }
        )
        try? FileHandle.standardError.write(contentsOf: Data("WindowLayout update installed. Previous app retained at \(staged.path)\n".utf8))
    }

    static func availableRecovery() -> Recovery? {
        guard let target = try? destination(for: .main), let identifier = Bundle.main.bundleIdentifier,
              let current = recovery(at: target, identifier: identifier),
              matchesRunningVersion(current.record.installed) else { return nil }
        return current
    }

    /// Both discovery and reveal hash the bundles. Run off the main thread.
    static func archivedBackups() -> [ArchivedBackup] {
        guard Bundle.main.bundleIdentifier == windowLayoutID, let target = try? destination(for: .main),
              runningCopyMatchesDisk() else { return [] }
        return archivedBackups(at: target).filter { matchesRunningVersion($0.current) }
    }

    static func verifiedArchiveURL(_ backup: ArchivedBackup) -> URL? {
        guard Bundle.main.bundleIdentifier == windowLayoutID, let target = try? destination(for: .main),
              matchesRunningVersion(backup.current), runningCopyMatchesDisk() else { return nil }
        return verifiedArchiveURL(backup, at: target)
    }

    static func archivedBackups(at target: URL) -> [ArchivedBackup] {
        let parent = target.deletingLastPathComponent()
        guard let current = try? verifiedVersion(at: target, identifier: windowLayoutID),
              let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else { return [] }
        return names.compactMap { name -> ArchivedBackup? in
            guard name.hasPrefix(workPrefix) else { return nil }
            let directory = parent.appendingPathComponent(name, isDirectory: true)
            guard let journal = verifiedBackup(in: directory, at: target, identifier: windowLayoutID,
                                               matching: { $0.installed.build < current.build }) else { return nil }
            return ArchivedBackup(journal: journal, current: current)
        }.sorted {
            let left = $0.journal.record.previous.build, right = $1.journal.record.previous.build
            return left == right ? $0.journal.directory.path < $1.journal.directory.path : left > right
        }
    }

    static func verifiedArchiveURL(_ backup: ArchivedBackup, at target: URL) -> URL? {
        guard let current = try? verifiedVersion(at: target, identifier: windowLayoutID),
              current == backup.current, backup.journal.record.installed.build < current.build,
              let exact = verifiedBackup(in: backup.journal.directory, at: target, identifier: windowLayoutID,
                                         matching: { $0 == backup.journal.record }) else { return nil }
        return exact.backup
    }

    static func completionNoticePending() -> Bool {
        availableRecovery()?.needsCompletionNotice == true
    }

    static func takeCompletionNotice() -> Recovery? {
        guard let recovery = availableRecovery(), recovery.needsCompletionNotice,
              let target = try? destination(for: .main),
              let lock = try? acquireInstallationLock(at: target) else { return nil }
        defer { close(lock) }
        guard let current = try? currentRecovery(recovery, at: target), current.needsCompletionNotice,
              let fd = openRecoveryDirectory(current.directory, for: target) else { return nil }
        defer { close(fd) }
        let marker = openat(fd, announcementName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard marker >= 0 else { return nil }
        close(marker)
        _ = fsync(fd)
        return Recovery(needsCompletionNotice: false, directory: current.directory, record: current.record)
    }

    /// Returns after the rollback helper verifies the backup and holds the lock.
    /// The caller must then terminate normally so its writes can finish.
    static func handOffRollback(_ recovery: Recovery) throws {
        let target = try destination(for: .main)
        let current = try currentRecovery(recovery, at: target)
        try validateRunningIdentity(bundle: .main)
        try launchHelper(rollbackArgument, request: JSONEncoder().encode(current.record.id), bundle: .main)
    }

    static func trashBackup(_ recovery: Recovery) throws {
        let target = try destination(for: .main)
        let lock = try acquireInstallationLock(at: target)
        defer { close(lock) }
        let current = try currentRecovery(recovery, at: target)
        try validateRunningIdentity(bundle: .main)
        try verifyLocalSignature(at: target, work: current.directory)
        try verifyLocalSignature(at: current.backup, work: current.directory)
        _ = try currentRecovery(current, at: target)
        try requireNoRunningInstance(at: current.backup, bundleID: Bundle.main.bundleIdentifier)
        try FileManager.default.trashItem(at: current.backup, resultingItemURL: nil)
    }

    private static func runRollbackHelper(markReady: () -> Void) throws {
        let bundle = Bundle.main
        let target = try destination(for: bundle)
        let parentPID = getppid()
        guard parentPID > 1, let identifier = bundle.bundleIdentifier, let executable = bundle.executableURL,
              let parent = NSRunningApplication(processIdentifier: parentPID),
              parent.bundleURL?.resolvingSymlinksInPath().path == target.path,
              parent.executableURL?.resolvingSymlinksInPath().path == executable.path else {
            throw InstallerError.rejected("The rollback helper must be started by the installed application.")
        }
        try validateRunningIdentity(bundle: bundle)
        let id = try JSONDecoder().decode(UUID.self, from: readRequest(limit: 128))
        let lock = try acquireInstallationLock(at: target)
        defer { close(lock) }
        guard let current = recovery(at: target, identifier: identifier), current.record.id == id else {
            throw InstallerError.rejected("The backup no longer belongs to this installation.")
        }
        try verifyLocalSignature(at: target, work: current.directory)
        try verifyLocalSignature(at: current.backup, work: current.directory)
        _ = try currentRecovery(current, at: target)
        try FileHandle.standardOutput.write(contentsOf: Data("READY\n".utf8))
        markReady()
        do {
            try waitForParent(pid: parentPID)
        } catch {
            recordFailure(at: target, error: error, recoveryError: nil, backup: current.backup)
            throw error
        }

        try finishReplacement(verifyAndSwap: {
            try validateRunningIdentity(bundle: bundle)
            try verifyLocalSignature(at: target, work: current.directory)
            try verifyLocalSignature(at: current.backup, work: current.directory)
            _ = try currentRecovery(current, at: target)
            try requireNoRunningInstance(at: target, bundleID: identifier)
            try swap(current.backup, target)
        }, launchReplacement: {
            try requireNoRunningInstance(at: target, bundleID: identifier)
            try relaunch(target)
        }, restoreOriginal: {
            try requireNoRunningInstance(at: target, bundleID: identifier)
            guard try verifiedVersion(at: target, identifier: identifier) == current.record.previous,
                  try verifiedVersion(at: current.backup, identifier: identifier) == current.record.installed else {
                throw InstallerError.rejected("The applications changed during rollback.")
            }
            try swap(current.backup, target)
        }, reopenOriginal: {
            guard !hasRunningInstance(at: target, bundleID: identifier) else { return }
            _ = try currentRecovery(current, at: target)
            try relaunch(target)
        }, reportFailure: { error, recoveryError, originalParked in
            recordFailure(at: target, error: error, recoveryError: recoveryError,
                          backup: originalParked ? current.backup : nil)
        })
    }

    private static func currentRecovery(_ expected: Recovery, at target: URL) throws -> Recovery {
        guard let identifier = Bundle.main.bundleIdentifier, expected.record.target == target.path,
              matchesRunningVersion(expected.record.installed),
              let installed = try verifiedVersion(at: target, identifier: identifier),
              let current = recovery(in: expected.directory, at: target, installed: installed, identifier: identifier),
              current.record == expected.record else {
            throw InstallerError.rejected("The backup no longer belongs to this installation.")
        }
        return current
    }

    private static func matchesRunningVersion(_ installed: RecoveryVersion) -> Bool {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == installed.version
            && Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(installed.build)
    }

    private static func verifiedVersion(at url: URL, identifier: String) throws -> RecoveryVersion? {
        guard let build = localBuild(at: url, identifier: identifier) else { return nil }
        return try recoveryVersion(build)
    }

    private static func recoveryVersion(_ build: LocalBuild) throws -> RecoveryVersion {
        try RecoveryVersion(version: build.version, build: build.build,
                            stamp: installationStamp(for: build.bundle, executable: build.executable))
    }

    /// The journal is written before the atomic swap. A record becomes usable
    /// only once the two stamped directories are found in their swapped places.
    private static func writeRecovery(for replacement: PendingReplacement) throws {
        let directory = replacement.staged.deletingLastPathComponent()
        let target = replacement.target
        guard let fd = openRecoveryDirectory(directory, for: target) else {
            throw InstallerError.rejected("A private backup record could not be created.")
        }
        defer { close(fd) }
        let record = RecoveryRecord(schema: 1, id: UUID(), target: target.path,
                                    installed: replacement.next, previous: replacement.previous)
        let file = openat(fd, recoveryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw InstallerError.rejected("The backup record could not be saved.") }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: JSONEncoder().encode(record))
        try handle.synchronize()
        try handle.close()
        guard fsync(fd) == 0 else { throw InstallerError.rejected("The backup record could not be saved.") }
    }

    static func recovery(at target: URL, identifier: String) -> Recovery? {
        let parent = target.deletingLastPathComponent()
        guard let installed = try? verifiedVersion(at: target, identifier: identifier),
              let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else { return nil }
        let matches = names.compactMap {
            let directory = parent.appendingPathComponent($0, isDirectory: true)
            return recovery(in: directory, at: target, installed: installed, identifier: identifier)
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func recovery(in directory: URL, at target: URL, installed: RecoveryVersion,
                                 identifier: String) -> Recovery? {
        verifiedBackup(in: directory, at: target, identifier: identifier, matching: { $0.installed == installed })
    }

    private static func verifiedBackup(in directory: URL, at target: URL, identifier: String,
                                       matching: (RecoveryRecord) -> Bool) -> Recovery? {
        guard let fd = openRecoveryDirectory(directory, for: target) else { return nil }
        defer { close(fd) }
        let file = openat(fd, recoveryName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var fileInfo = stat()
        guard fstat(file, &fileInfo) == 0, privateRegularFile(fileInfo),
              (1...16_384).contains(fileInfo.st_size),
              let data = try? handle.read(upToCount: 16_385), data.count <= 16_384,
              let record = try? JSONDecoder().decode(RecoveryRecord.self, from: data),
              record.schema == 1, record.target == target.path, matching(record),
              record.previous.build < record.installed.build,
              let announced = readAnnouncement(at: fd) else { return nil }
        let recovery = Recovery(needsCompletionNotice: !announced, directory: directory, record: record)
        // Before a swap and after a rollback this location contains the newer
        // candidate instead of the original. Neither belongs in the archive list.
        guard let previous = try? verifiedVersion(at: recovery.backup, identifier: identifier),
              previous == record.previous else { return nil }
        return recovery
    }

    private static func openRecoveryDirectory(_ directory: URL, for target: URL) -> Int32? {
        let name = directory.lastPathComponent
        let suffix = name.dropFirst(workPrefix.count)
        guard name.hasPrefix(workPrefix), suffix.utf8.count == 6,
              suffix.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
              directory.deletingLastPathComponent().path == target.deletingLastPathComponent().path,
              directory.resolvingSymlinksInPath().path == directory.path else { return nil }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private static func readAnnouncement(at directory: Int32) -> Bool? {
        var info = stat()
        if fstatat(directory, announcementName, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            return privateRegularFile(info) && info.st_size == 0 ? true : nil
        }
        return errno == ENOENT ? false : nil
    }

    private static func privateRegularFile(_ info: stat) -> Bool {
        info.st_uid == getuid() && (info.st_mode & S_IFMT) == S_IFREG
            && (info.st_mode & 0o077) == 0 && info.st_nlink == 1
    }

    /// Run only after the old process exits. A pre-swap error must still reopen
    /// the old application. A post-swap error must first restore the old bundle.
    static func finishReplacement(verifyAndSwap: () throws -> Void, launchReplacement: () throws -> Void,
                                  restoreOriginal: () throws -> Void, reopenOriginal: () throws -> Void,
                                  reportFailure: (Error, Error?, Bool) -> Void) throws {
        var originalParked = false
        do {
            try verifyAndSwap()
            originalParked = true
            try launchReplacement()
        } catch {
            let updateError = error
            // Launch Services can still start B after our timeout. A backup is
            // safer than replacing the bundle underneath a pending launch.
            if originalParked, case InstallerError.launchPending? = updateError as? InstallerError {
                reportFailure(updateError, nil, true)
                throw updateError
            }
            do {
                if originalParked {
                    try restoreOriginal()
                    originalParked = false
                }
                // Publish before reopening so the recovery is visible immediately.
                reportFailure(updateError, nil, originalParked)
                try reopenOriginal()
            } catch {
                reportFailure(updateError, error, originalParked)
            }
            throw updateError
        }
    }

    private static func hasRunningInstance(at target: URL, bundleID: String?) -> Bool {
        NSWorkspace.shared.runningApplications.contains { application in
            guard application.processIdentifier != getpid(), processExists(application.processIdentifier) else { return false }
            if let bundleID, application.bundleIdentifier == bundleID { return true }
            return application.bundleURL?.resolvingSymlinksInPath().path == target.path
        }
    }

    /// AppKit may keep an exited process in a workspace snapshot after quit.
    private static func processExists(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        return kill(pid, 0) == 0 || errno != ESRCH
    }

    private static func requireNoRunningInstance(at target: URL, bundleID: String?) throws {
        guard !hasRunningInstance(at: target, bundleID: bundleID) else {
            throw InstallerError.rejected("Another instance of WindowLayout is already running.")
        }
    }

    private static var failureURL: URL {
        Log.fileURL.deletingLastPathComponent().appendingPathComponent("LastUpdateFailure.json")
    }

    private static func recordFailure(at target: URL, error: Error, recoveryError: Error?, backup: URL?) {
        let detail = String(error.localizedDescription.prefix(2_048))
        let recovery = recoveryError.map { "\n\n" + String($0.localizedDescription.prefix(1_024)) } ?? ""
        // An unconfirmed launch can still complete later. Keep that recovery
        // notice local without treating the timeout as a confirmed failure.
        let eventID: UUID?
        if case InstallerError.launchPending? = error as? InstallerError { eventID = nil }
        else { eventID = UUID() }
        let record = FailureRecord(appPath: target.path, details: detail + recovery,
                                   backupPath: backup?.path, eventID: eventID, reportObserved: false)
        do {
            try JSONEncoder().encode(record).write(to: failureURL, options: .atomic)
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("Could not record update failure: \(error.localizedDescription)\n".utf8))
        }
    }

    static func lastFailure(consume: Bool = false) -> (details: String, backupPath: String?)? {
        guard let record = readFailureRecord() else { return nil }
        if consume { try? FileManager.default.removeItem(at: failureURL) }
        return (record.details, record.backupPath)
    }

    /// Observe helper failures only from the long-running app. Mark observation
    /// even when reporting is disabled so enabling it cannot replay old failures.
    static func reportLastFailureIfNeeded() {
        guard var record = readFailureRecord(), record.eventID != nil,
              record.reportObserved != true else { return }
        record.reportObserved = true
        do {
            try JSONEncoder().encode(record).write(to: failureURL, options: .atomic)
        } catch {
            // Without a durable acknowledgement, a later launch could count it again.
            return
        }
        ErrorReporter.shared.record(.updateFailed)
    }

    private static func readFailureRecord() -> FailureRecord? {
        let url = failureURL
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, (1...32_768).contains(size),
              let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(FailureRecord.self, from: data),
              record.appPath == Bundle.main.bundleURL.standardizedFileURL.path else { return nil }
        return record
    }

    /// Bundle caches metadata. Read the actual files at both boundaries so an
    /// intervening install by the same signer cannot turn this into a downgrade.
    private static func installationStamp(for bundle: Bundle, executable verifiedExecutable: URL? = nil) throws -> InstallationStamp {
        var directory = stat()
        guard lstat(bundle.bundleURL.path, &directory) == 0,
              (directory.st_mode & S_IFMT) == S_IFDIR,
              let executable = verifiedExecutable ?? bundle.executableURL else {
            throw InstallerError.rejected("The installed application could not be identified.")
        }
        func fingerprint(_ url: URL) throws -> Data {
            var file = stat()
            guard lstat(url.path, &file) == 0, (file.st_mode & S_IFMT) == S_IFREG,
                  file.st_size > 0, file.st_size <= 64 * 1024 * 1024 else {
                throw InstallerError.rejected("The installed application files changed.")
            }
            return Data(SHA256.hash(data: try Data(contentsOf: url, options: [.mappedIfSafe])))
        }
        return InstallationStamp(device: directory.st_dev, inode: directory.st_ino,
                                 executableHash: try fingerprint(executable),
                                 infoHash: try fingerprint(bundle.bundleURL.appendingPathComponent("Contents/Info.plist")))
    }

    private static func acquireInstallationLock(at target: URL) throws -> Int32 {
        let lockURL = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).update-lock")
        let lock = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw InstallerError.rejected("The application folder is not writable.") }
        var lockInfo = stat()
        guard fstat(lock, &lockInfo) == 0, lockInfo.st_uid == getuid(),
              (lockInfo.st_mode & S_IFMT) == S_IFREG,
              flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            throw InstallerError.rejected("Another update is running or its lock is not owned by this user.")
        }
        return lock
    }

    private static func temporaryDirectory(in parent: URL) throws -> URL {
        var template = Array(parent.appendingPathComponent(workPrefix + "XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else {
            throw InstallerError.rejected("A private update staging folder could not be created.")
        }
        return URL(fileURLWithPath: String(cString: template), isDirectory: true)
    }

    private static func readRequest(limit: Int) throws -> Data {
        var request = Data()
        while let chunk = try FileHandle.standardInput.read(upToCount: min(65_536, limit - request.count + 1)), !chunk.isEmpty {
            request.append(chunk)
            guard request.count <= limit else { throw InstallerError.rejected("The update request is too large.") }
        }
        return request
    }

    private static func readResponse(from handle: FileHandle, process: Process) throws -> String {
        let descriptor = handle.fileDescriptor
        guard fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) == 0 else {
            throw InstallerError.rejected("The update helper could not be monitored.")
        }
        defer { try? handle.close() }
        let deadline = Date().addingTimeInterval(preparationTimeout)
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 {
                response.append(contentsOf: buffer.prefix(count))
                guard response.count <= 4096 else { break }
                if let line = String(data: response, encoding: .utf8)?.split(separator: "\n").first,
                   response.contains(10) { return String(line) }
            } else if count == 0 {
                break
            } else if errno != EAGAIN && errno != EINTR {
                break
            }
            if !process.isRunning && response.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.025)
        }
        throw InstallerError.rejected("The update helper did not prepare a replacement in time.")
    }

    private static func waitForParent(pid: pid_t) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + parentExitTimeout
        // The helper is a direct child. Wait for OS reparenting instead of
        // mistaking removal from the Launch Services list for process exit.
        while getppid() == pid && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard getppid() != pid else {
            throw InstallerError.rejected("WindowLayout did not finish quitting. The update was cancelled.")
        }
    }

    private static func validateCandidate(at url: URL, manifest: UpdateManifest) throws {
        guard let bundle = Bundle(url: url),
              bundle.bundleIdentifier == manifest.bundleID,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(manifest.build),
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == manifest.version,
              bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String == manifest.minimumSystemVersion,
              let executable = bundle.executableURL?.standardizedFileURL,
              executable.deletingLastPathComponent().path == url.appendingPathComponent("Contents/MacOS", isDirectory: true).standardizedFileURL.path,
              executable.resolvingSymlinksInPath().path == executable.path,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw InstallerError.rejected("The application does not match the signed update information.")
        }
        let configuration = try UpdateConfiguration(bundle: bundle)
        let trusted = try UpdateConfiguration(bundle: .main)
        guard configuration.publicKey == trusted.publicKey, configuration.channel == trusted.channel,
              configuration.feedURL == trusted.feedURL else {
            throw InstallerError.rejected("Automatic updates cannot change the trusted update key or feed.")
        }
    }

    private static func validateRunningIdentity(bundle: Bundle) throws {
        var running: SecCode?
        var runningStatic: SecStaticCode?
        var requirement: SecRequirement?
        var disk: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &runningStatic) == errSecSuccess, let runningStatic,
              SecCodeCopyDesignatedRequirement(runningStatic, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(bundle.bundleURL as CFURL, [], &disk) == errSecSuccess, let disk,
              SecStaticCodeCheckValidity(disk, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess else {
            throw InstallerError.rejected("The installed application changed while preparing the update.")
        }
    }

    private static func checkContinuity(previous: URL, candidate: URL, work: URL) throws {
        for url in [previous, candidate] {
            _ = try command("/usr/bin/codesign", ["--verify", "--all-architectures", "--deep", "--strict", url.path], work: work)
        }
        for architecture in ["arm64", "x86_64"] {
            let oldRequirement = try requirement(for: previous, architecture: architecture, work: work)
            let newRequirement = try requirement(for: candidate, architecture: architecture, work: work)
            _ = try command("/usr/bin/codesign", ["--verify", "--strict", "--architecture", architecture,
                                                "-R", "=" + oldRequirement, candidate.path], work: work)
            _ = try command("/usr/bin/codesign", ["--verify", "--strict", "--architecture", architecture,
                                                "-R", "=" + newRequirement, previous.path], work: work)
        }
    }

    private static func requirement(for app: URL, architecture: String, work: URL) throws -> String {
        let output = try command("/usr/bin/codesign", ["--display", "--architecture", architecture, "--requirements", "-", app.path], work: work)
        let requirements = output.split(separator: "\n").compactMap { line -> String? in
            for prefix in ["designated => ", "# designated => "] where line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count))
            }
            return nil
        }
        guard requirements.count == 1, let requirement = requirements.first, !requirement.isEmpty else {
            throw InstallerError.rejected("The app's signing identity could not be read.")
        }
        return requirement
    }

    private static func command(_ executable: String, _ arguments: [String], work: URL) throws -> String {
        let output = work.appendingPathComponent("command-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: output) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        let deadline = Date().addingTimeInterval(30)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.025) }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.1)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            throw InstallerError.rejected("An update verification step timed out.")
        }
        process.waitUntilExit()
        let data = try Data(contentsOf: output, options: [.mappedIfSafe])
        let text = String(decoding: data.prefix(16_384), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw InstallerError.rejected("Update verification failed. \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return text
    }

    private static func swap(_ first: URL, _ second: URL) throws {
        guard renameatx_np(AT_FDCWD, first.path, AT_FDCWD, second.path, UInt32(RENAME_SWAP)) == 0 else {
            throw InstallerError.rejected("The application could not be replaced atomically (\(errno)).")
        }
    }

    private static func relaunch(_ target: URL, createNewInstance: Bool = false) throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = createNewInstance
        let completion = LaunchResult()
        NSWorkspace.shared.openApplication(at: target, configuration: configuration) { application, error in
            if let error {
                completion.publish(.failure(error))
            } else if let application {
                completion.publish(.success(application))
            } else {
                completion.publish(.failure(InstallerError.rejected("The application could not be launched.")))
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while completion.read() == nil && ProcessInfo.processInfo.systemUptime < deadline {
            waitForLaunchEvents()
        }
        guard let launchResult = completion.read() else { throw InstallerError.launchPending }
        let launched = try launchResult.get()
        guard launched.processIdentifier != getpid(),
              launched.bundleURL?.resolvingSymlinksInPath().path == target.path else {
            throw InstallerError.rejected("macOS opened a different copy of WindowLayout.")
        }
        let startup = ProcessInfo.processInfo.systemUptime + 2
        while ProcessInfo.processInfo.systemUptime < startup {
            if !processExists(launched.processIdentifier) {
                throw InstallerError.rejected("The updated application quit during startup.")
            }
            waitForLaunchEvents()
        }
    }

    private static func waitForLaunchEvents() {
        if !RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
}
