// Preview regression tests must not write the user's logs or report counters.
enum Log {
    static func info(_ message: String) {}
    static func warn(_ message: String) {}
    static func error(_ message: String) {}
}
final class ErrorReporter {
    static let shared = ErrorReporter()
    enum Event {
        case accessibilityDenied, saveAXFailed, saveNoWindows, restoreAXFailed
        case restoreIncomplete, profileReadFailed, profileWriteFailed, syncFailed
    }
    func record(_ event: Event) {}
}
