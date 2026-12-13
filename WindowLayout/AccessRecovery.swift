import AppKit
import ApplicationServices

/// Reset is a troubleshooting action. It can forget the user's decision,
/// never confer trust. Only a subsequent AX check may report success.
struct AccessRecovery {
    let canReset: @MainActor () -> Bool
    let reset: @MainActor () async -> Bool
    let prompt: @MainActor () -> Void

    // Keep both the service and identifier fixed. Never retry a broader reset.
    static let resetArguments = ["reset", "Accessibility", UpdateInstaller.windowLayoutID]

    static func live(at url: URL) -> Self {
        #if WL_UPDATE_TEST || WL_ACCESS_TEST
        return Self(canReset: { false }, reset: { false }, prompt: {})
        #else
        return Self(canReset: { UpdateInstaller.canRecoverAccessibility(at: url) }, reset: {
            guard await Task.detached(priority: .userInitiated, operation: {
                UpdateInstaller.runningCopyMatchesDisk()
            }).value, UpdateInstaller.canRecoverAccessibility(at: url) else { return false }
            return await Task.detached(priority: .userInitiated) { resetDecision() }.value
        }, prompt: {
            // The native dialog already offers Open System Settings. Keep the
            // guide's Settings button as a fallback if macOS suppresses it.
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        })
        #endif
    }

    #if !WL_UPDATE_TEST && !WL_ACCESS_TEST
    private static func resetDecision() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = resetArguments
        guard !AXIsProcessTrusted() else { return false }
        return runAndWait(process, timeout: 8)
    }
    #endif

    /// Run off the main actor. Never release the update lock with a live child.
    static func runAndWait(_ process: Process, timeout: TimeInterval) -> Bool {
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return false }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            process.waitUntilExit()
            return false
        }
        return process.terminationReason == .exit && process.terminationStatus == 0
    }
}
