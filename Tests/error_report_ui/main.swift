import Foundation
import CoreGraphics

// Pure URL/text fixtures: no AppKit, networking, browser launch, or settings writes.
var passed = 0, failed = 0
func test(_ name: String, _ body: () throws -> Bool) {
    do {
        if try body() { passed += 1; print("PASS \(name)") }
        else { failed += 1; print("FAIL \(name)") }
    } catch { failed += 1; print("FAIL \(name): \(error)") }
}

func reportURL(version: String = "1.1.3", build: String = "9", trusted: Bool = false,
               report: LayoutOperationReport? = nil) -> URL {
    L.issueReportURL(version: version, build: build,
                     macOS: OperatingSystemVersion(majorVersion: 15, minorVersion: 7, patchVersion: 1),
                     displayCount: 3, trusted: trusted, report: report)!
}

func fields(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map {
        ($0.name, $0.value ?? "")
    })
}

test("manual report opens only the fixed GitHub new-issue form and named template") {
    let url = reportURL(), components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    let values = fields(url)
    return components.scheme == "https" && components.host == "github.com"
        && components.path == "/sylpht/WindowLayout/issues/new"
        && components.user == nil && components.password == nil && components.fragment == nil
        && Set(values.keys) == ["template", "title", "body"]
        && values["template"] == "bug_report.md" && values["title"]?.hasPrefix("WindowLayout: ") == true
}
test("a report is available before the first operation and when AX is denied") {
    let body = fields(reportURL())["body"]!
    return body.contains("WindowLayout: 1.1.3 (build 9)") && body.contains("macOS: 15.7.1")
        && body.contains("Displays: 3") && body.contains("Accessibility: not_confirmed")
        && body.contains("Last operation: none")
}
test("granted AX is a fixed status, not an application or window listing") {
    fields(reportURL(trusted: true))["body"]!.contains("Accessibility: allowed")
}
test("a successful save contains only counts and a fixed action") {
    let report = LayoutOperationReport(action: .save, outcome: .saved(windows: 5, applications: 3, skipped: 2))
    return fields(reportURL(report: report))["body"]!.contains("Last operation: save; saved_windows=5; applications=3; skipped=2")
}
test("a partial restore exports totals without exporting window coordinates") {
    let target = CGRect(x: 12345.6789, y: 98765.4321, width: 600, height: 400)
    var counts = RestoreOperationCounts(saved: 5)
    counts.record(RestoreFrameResult(before: target, target: target, after: target, sizeError: 0, positionError: 0))
    counts.record(RestoreFrameResult(before: .zero, target: target, after: .zero, sizeError: 0, positionError: 0))
    counts.record(RestoreFrameResult(before: .zero, target: target, after: nil, sizeError: nil, positionError: nil))
    counts.placementUnresolved = 1
    let body = fields(reportURL(report: LayoutOperationReport(action: .restore, outcome: .restored(counts))))["body"]!
    return body.contains("restore; saved=5; confirmed=1; already=1; off_target=1; unverified=1; placement_unresolved=1; unmatched=1")
        && !body.contains("12345") && !body.contains("98765")
}
let blockers: [(LayoutOperationReport.Blocker, String)] = [
    (.accessibilityDenied, "accessibility_denied"), (.noDisplays, "no_displays"), (.noWindows, "no_windows"),
    (.storage, "storage"), (.profileUnavailable, "profile_unavailable"), (.stageManager, "stage_manager")
]
for (blocker, expected) in blockers {
    test("blocked reports use fixed category \(expected)") {
        let report = LayoutOperationReport(action: .autoRestore, outcome: .blocked(blocker))
        return fields(reportURL(report: report))["body"]!.contains("auto_restore; blocked=\(expected)")
    }
}
test("unexpected bundle strings cannot inject file paths or arbitrary text") {
    let body = fields(reportURL(version: "/Users/private/SecretProject", build: "9\nsecret_window_title"))["body"]!
    return body.contains("WindowLayout: unknown (build unknown)")
        && !body.contains("SecretProject") && !body.contains("secret_window_title") && !body.contains("/Users/")
}
test("metadata requires a complete match and bounded length") {
    let first = fields(reportURL(version: "1.1.3\n", build: "9\n"))["body"]!
    let second = fields(reportURL(version: "1.1.3-" + String(repeating: "x", count: 1000), build: String(repeating: "9", count: 1000)))["body"]!
    return first.contains("WindowLayout: unknown (build unknown)")
        && second.contains("WindowLayout: unknown (build unknown)") && second.utf8.count < 2500
}
test("GitHub form decoding preserves plus signs in version metadata") {
    let url = reportURL(version: "1.1.3-rc.4+local")
    let formDecoded = URLComponents(url: url, resolvingAgainstBaseURL: false)!.percentEncodedQuery!
        .replacingOccurrences(of: "+", with: " ").removingPercentEncoding!
    return formDecoded.contains("1.1.3-rc.4+local") && !url.absoluteString.contains("+")
}
test("prefilled text contains no log attachments, local paths, or raw AX diagnostics") {
    let body = fields(reportURL())["body"]!
    return !body.contains("Library/Logs") && !body.contains("/Users/") && !body.contains("windowTitle")
        && !body.contains("bundleID") && !body.contains("immediateAfter") && !body.contains("sizeAX")
}
test("automatic report consent names its exact destination") {
    let text = L.automaticReportsConsent(destinationHost: "reports.example.test")
    return text.components(separatedBy: "reports.example.test").count == 2
}
test("local preview shows the exact title and body sent by the generated URL") {
    let url = reportURL(version: "1.1.3-rc.4+local"), values = fields(url)
    return L.issueReportPreview(url: url) == values["title"]! + "\n\n" + values["body"]!
}
test("local preview rejects other destinations and missing report content") {
    L.issueReportPreview(url: URL(string: "https://other.example/sylpht/WindowLayout/issues/new?title=test&body=test")!) == nil
        && L.issueReportPreview(url: URL(string: "https://github.com/sylpht/WindowLayout/issues/new")!) == nil
}

print("Error report UI: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
