import Foundation
import CoreGraphics

/// AX can accept a write and then revert it. Keep the first observation for
/// diagnostics even when a later read returns a different frame (or fails).
struct RestoreFrameResult {
    let before: CGRect?
    let target: CGRect
    let immediateAfter: CGRect?
    var after: CGRect?
    let sizeError: Int32?
    let positionError: Int32?
    let sizeAttempted: Bool
    let positionAttempted: Bool

    init(before: CGRect?, target: CGRect, after: CGRect?, sizeError: Int32?, positionError: Int32?,
         sizeAttempted: Bool = true, positionAttempted: Bool = true) {
        self.before = before
        self.target = target
        self.immediateAfter = after
        self.after = after
        self.sizeError = sizeError
        self.positionError = positionError
        self.sizeAttempted = sizeAttempted
        self.positionAttempted = positionAttempted
    }

    static func framesMatch(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.origin.x - b.origin.x) <= 1 && abs(a.origin.y - b.origin.y) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    var immediateChanged: Bool? {
        guard let before, let immediateAfter else { return nil }
        return !Self.framesMatch(before, immediateAfter)
    }

    var immediateTargetMatch: Bool? {
        immediateAfter.map { Self.framesMatch($0, target) }
    }

    var verifiedTargetMatch: Bool? {
        after.map { Self.framesMatch($0, target) }
    }

    var setterFailed: Bool {
        (sizeAttempted && sizeError != 0) || (positionAttempted && positionError != 0)
    }

    var logDescription: String {
        let size = sizeAttempted ? (sizeError.map(String.init) ?? "value-unavailable") : "skipped"
        let position = positionAttempted ? (positionError.map(String.init) ?? "value-unavailable") : "skipped"
        return "sizeAX=\(size) positionAX=\(position) "
            + "before=\(Self.describe(before)) target=\(Self.describe(target)) "
            + "immediateAfter=\(Self.describe(immediateAfter)) "
            + "immediateChanged=\(immediateChanged.map(String.init) ?? "unknown") "
            + "immediateTargetMatch=\(immediateTargetMatch.map(String.init) ?? "unknown") "
            + "verifiedAfter=\(Self.describe(after)) verifiedTargetMatch=\(verifiedTargetMatch.map(String.init) ?? "unknown")"
    }

    private static func describe(_ frame: CGRect?) -> String {
        guard let frame else { return "unavailable" }
        return String(format: "[%.1f,%.1f,%.1f,%.1f]",
                      Double(frame.origin.x), Double(frame.origin.y),
                      Double(frame.width), Double(frame.height))
    }
}

/// A privacy-safe summary of one save or restore operation.
/// The restore summary uses the final read, even if an earlier read succeeded.
struct LayoutOperationReport: Equatable {
    enum Action: Equatable {
        case save, restore, autoRestore
    }

    enum Blocker: Equatable {
        case accessibilityDenied, noDisplays, noWindows, storage, profileUnavailable, stageManager
    }

    enum Outcome: Equatable {
        case saved(windows: Int, applications: Int, skipped: Int)
        case restored(RestoreOperationCounts)
        case blocked(Blocker)
    }

    let action: Action
    let outcome: Outcome
}

/// Counts saved records once across the entire operation, including unavailable apps.
struct RestoreOperationCounts: Equatable {
    let saved: Int
    /// Includes alreadyAtTarget; the remaining buckets are mutually exclusive.
    private(set) var confirmedAtTarget = 0
    private(set) var alreadyAtTarget = 0
    private(set) var offTarget = 0
    private(set) var unverified = 0
    var placementUnresolved = 0
    var ambiguous = 0

    init(saved: Int) {
        self.saved = saved
    }

    var unmatched: Int {
        max(0, saved - confirmedAtTarget - offTarget - unverified - placementUnresolved - ambiguous)
    }

    var allAtTarget: Bool {
        saved > 0 && confirmedAtTarget == saved
            && offTarget == 0 && unverified == 0 && placementUnresolved == 0 && ambiguous == 0
    }

    mutating func record(_ result: RestoreFrameResult) {
        guard let atTarget = result.verifiedTargetMatch else {
            unverified += 1
            return
        }
        if atTarget {
            confirmedAtTarget += 1
            if let before = result.before, RestoreFrameResult.framesMatch(before, result.target) {
                alreadyAtTarget += 1
            }
        } else {
            offTarget += 1
        }
    }
}

struct RestoreAppCounts {
    let saved: Int
    var processes = 0
    var axWindowFailures = 0
    var ambiguous = 0
    var available = 0
    var minimized = 0
    var fullscreen = 0
    var tooSmall = 0
    var placementUnresolved = 0
    var titleMismatch = 0
    var noRemainingSaved = 0
    var attempted = 0
    var immediateChanged = 0
    var immediateTargetMismatch = 0
    var immediateReadbackMissing = 0
    var setterFailures = 0

    mutating func record(_ result: RestoreFrameResult) {
        attempted += 1
        if result.immediateChanged == true { immediateChanged += 1 }
        if result.immediateTargetMatch == false { immediateTargetMismatch += 1 }
        if result.before == nil || result.immediateAfter == nil { immediateReadbackMissing += 1 }
        if result.setterFailed { setterFailures += 1 }
    }

    /// Evaluate after all processes, independent of the order AX enumerated them in.
    func hasUnresolvedAXFailure(unconsumedSaved: Int) -> Bool {
        axWindowFailures > 0 && (ambiguous > 0 || unconsumedSaved > 0)
    }

    func logDescription(unconsumedSaved: Int) -> String {
        "saved=\(saved) processes=\(processes) axWindowFailures=\(axWindowFailures) available=\(available) minimized=\(minimized) fullscreen=\(fullscreen) "
            + "tooSmall=\(tooSmall) ambiguous=\(ambiguous) placementUnresolved=\(placementUnresolved) "
            + "titleMismatch=\(titleMismatch) noRemainingSaved=\(noRemainingSaved) attempted=\(attempted) unconsumedSaved=\(unconsumedSaved) "
            + "setterFailures=\(setterFailures) immediateChanged=\(immediateChanged) "
            + "immediateTargetMismatch=\(immediateTargetMismatch) immediateReadbackMissing=\(immediateReadbackMissing)"
    }
}
