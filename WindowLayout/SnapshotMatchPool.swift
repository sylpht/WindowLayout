import Foundation

/// One pool for an entire restore, shared by every process with the same bundle ID.
/// Process IDs and AX enumeration order are not persistent window identities.
struct SnapshotMatchPool {
    static let maxTitleChars = 64

    static func isLargeEnough(_ size: CGSize) -> Bool {
        size.width > 50 && size.height > 50
    }

    enum Candidate {
        case eligible(title: String)
        case minimized
        case fullscreen
        case tooSmall

        /// Only skip a known small window. A missing AX size or an off-screen
        /// position does not establish that an otherwise restorable window is a panel.
        static func window(size: CGSize?, title: @autoclosure () -> String) -> Self {
            if let size, !SnapshotMatchPool.isLargeEnough(size) { return .tooSmall }
            return .eligible(title: title())
        }
    }

    enum Match {
        case matched(WindowSnapshot)
        case minimized
        case fullscreen
        case tooSmall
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
    private let snapshotCount: Int

    init(snapshots: [WindowSnapshot]) {
        snapshotCount = snapshots.count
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

    /// Run once per bundle before consuming any matches. With a partial selection
    /// a missing or extra peer can redirect a write to an unselected window.
    /// Equal counts cannot prove identity if AX changed the order of peers.
    func ambiguousSelection(bundleID: String, processes: [[Candidate]?], selectedIndices: IndexSet) -> IndexSet {
        guard selectedIndices.count < snapshotCount, let records = remainingByBundle[bundleID] else { return [] }
        let groups = Dictionary(grouping: records, by: { $0.snapshot.windowTitle })
        var live: [String: Int] = [:]
        var incomplete = false
        for process in processes {
            guard let process else { incomplete = true; continue }
            for case .eligible(let title) in process {
                live[String(title.prefix(Self.maxTitleChars)), default: 0] += 1
            }
        }

        var blocked = IndexSet()
        var exactGroupChanged = false
        for (title, group) in groups where !title.isEmpty {
            let available = live[title, default: 0]
            // A missing named window could now have an unreadable or changed
            // title. Do not let it stand in for a selected title-free window.
            if available != group.count { exactGroupChanged = true }
            guard available > 0 else { continue }
            if available != group.count || (incomplete && group.count > 1) {
                for record in group where selectedIndices.contains(record.index) { blocked.insert(record.index) }
            }
            // Exact titles have priority over title-free records in the matcher.
            live[title] = max(0, available - group.count)
        }
        if let hidden = groups[""] {
            let available = live.values.reduce(0, +)
            if available > 0 && (incomplete || exactGroupChanged || available != hidden.count) {
                for record in hidden where selectedIndices.contains(record.index) { blocked.insert(record.index) }
            }
        }
        return blocked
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
            case .tooSmall: return IndexedMatch(match: .tooSmall, snapshotIndex: nil)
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
