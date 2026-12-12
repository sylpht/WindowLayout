import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4, let url = URL(string: arguments[2]),
      let preferences = UserDefaults(suiteName: arguments[3]) else { exit(2) }

let mode = arguments[1]
let reporter = ErrorReporter(
    endpoint: url, preferences: preferences, appVersion: mode == "invalid" ? "001.2.3" : "1.1.3", build: "10",
    osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1),
    batchDelay: 0.10, retryDelay: 0.07
)
precondition(ErrorReporter.endpoint(from: "https://example.test/v1/errors") != nil)
precondition(ErrorReporter.endpoint(from: "http://example.test/v1/errors") == nil)
precondition(ErrorReporter.endpoint(from: "https://token@example.test/v1/errors") == nil)
precondition(ErrorReporter.endpoint(from: "https://example.test/v1/errors?secret=test") == nil)

reporter.startSession()
var endsNormally = true
switch mode {
case "off":
    precondition(!reporter.isEnabled)
    reporter.record(.accessibilityDenied)
case "invalid":
    reporter.setEnabled(true)
    precondition(!reporter.isEnabled && reporter.destinationHost == nil)
    reporter.record(.accessibilityDenied)
case "send":
    reporter.setEnabled(true)
    precondition(reporter.isEnabled, "valid test metadata should allow opt-in")
    reporter.record(.accessibilityDenied)
    reporter.record(.accessibilityDenied)
    reporter.record(.updateFailed)
case "cancel":
    reporter.setEnabled(true)
    reporter.record(.hotkeyFailed)
    reporter.setEnabled(false)
    precondition(!reporter.isEnabled)
    reporter.record(.profileReadFailed)
case "unclean":
    reporter.setEnabled(true)
    endsNormally = false
case "restart":
    precondition(reporter.isEnabled)
default:
    exit(2)
}
if mode == "send" || mode == "restart" {
    _ = reporter.isEnabled  // Drain enqueued record calls before checking delivery.
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while preferences.data(forKey: "ErrorReporter.pendingBatches") != nil
        && ProcessInfo.processInfo.systemUptime < deadline {
        Thread.sleep(forTimeInterval: 0.02)
    }
    precondition(preferences.data(forKey: "ErrorReporter.pendingBatches") == nil, "report delivery timed out")
} else {
    Thread.sleep(forTimeInterval: 0.35)
}
if endsNormally { reporter.endSession() }
