import Foundation

/// One pool for an entire restore, shared by every process with the same bundle ID.
/// Process IDs and AX enumeration order are not persistent window identities.
struct SnapshotMatchPool {
    static let maxTitleChars = 64

    enum Candidate {
        case eligible(title: String)
        case minimized
        case fullscreen
    }

    enum Match {
        case matched(WindowSnapshot)
        case minimized
        case fullscreen
        case titleMismatch
        case noRemainingSaved
    }

    struct IndexedMatch {
        let match: Match
        /// Index in the original profile, not in a filtered selection or process.
        let snapshotIndex: Int?
    }

    private struct Record {
        let index: Int
        let snapshot: WindowSnapshot
    }
    private var remainingByBundle: [String: [Record]]

    init(snapshots: [WindowSnapshot]) {
        remainingByBundle = Dictionary(grouping: snapshots.enumerated().map {
            Record(index: $0.offset, snapshot: $0.element)
        }, by: { $0.snapshot.bundleID })
    }

    func remainingCount(for bundleID: String) -> Int {
        remainingByBundle[bundleID]?.count ?? 0
    }

    func remainingCount(for bundleID: String, selectedIndices: IndexSet) -> Int {
        remainingByBundle[bundleID]?.filter { selectedIndices.contains($0.index) }.count ?? 0
    }

    /// nil means AX could not enumerate this process. Skipped windows and failed
    /// enumeration leave the shared pool intact for another process to use.
    mutating func matchProcess(bundleID: String, windows: [Candidate]?) -> [Match] {
        matchProcessIndexed(bundleID: bundleID, windows: windows).map(\.match)
    }

    /// Match against the full saved order even for a partial restore. Filtering
    /// before matching would let a selected second identical window take the first.
    mutating func matchProcessIndexed(bundleID: String, windows: [Candidate]?) -> [IndexedMatch] {
        guard let windows else { return [] }
        return windows.map { candidate in
            switch candidate {
            case .minimized: return IndexedMatch(match: .minimized, snapshotIndex: nil)
            case .fullscreen: return IndexedMatch(match: .fullscreen, snapshotIndex: nil)
            case .eligible(let liveTitle):
                let title = String(liveTitle.prefix(Self.maxTitleChars))
                guard var pool = remainingByBundle[bundleID], !pool.isEmpty else {
                    return IndexedMatch(match: .noRemainingSaved, snapshotIndex: nil)
                }
                // Preserve exact-title priority and the saved-empty-title privacy fallback.
                let index = pool.firstIndex { !$0.snapshot.windowTitle.isEmpty && $0.snapshot.windowTitle == title }
                    ?? pool.firstIndex { $0.snapshot.windowTitle.isEmpty }
                guard let index else { return IndexedMatch(match: .titleMismatch, snapshotIndex: nil) }
                let record = pool.remove(at: index)
                remainingByBundle[bundleID] = pool
                return IndexedMatch(match: .matched(record.snapshot), snapshotIndex: record.index)
            }
        }
    }
}
