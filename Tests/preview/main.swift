import Foundation
import CoreGraphics

var passed = 0, failed = 0
func check(_ name: String, _ body: () throws -> Bool) {
    do {
        if try body() { passed += 1; print("PASS \(name)") }
        else { failed += 1; print("FAIL \(name)") }
    } catch { failed += 1; print("FAIL \(name): \(error)") }
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent("WindowLayout-preview-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }

func saved(_ x: CGFloat = 50, title: String = "Untitled", bundle: String = "fixture.app", screen: Int = 0) -> WindowSnapshot {
    let frame = CGRect(x: x, y: 40, width: 400, height: 300)
    return WindowSnapshot(bundleID: bundle, windowTitle: title, frame: frame,
                          normalizedFrame: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4), screenIndex: screen)
}
func profile(_ windows: [WindowSnapshot], screens: [CGRect] = [CGRect(x: 0, y: 0, width: 1440, height: 900)],
             version: Int? = DisplayPlacement.currentVersion) -> LayoutProfile {
    LayoutProfile(id: UUID(), displaySignature: "preview-fixture", name: "Test",
                  capturedAt: Date(timeIntervalSince1970: 1700000000), windows: windows,
                  screenFrames: screens, placementVersion: version,
                  displayIdentities: version == nil ? nil : screens.map { _ in nil })
}
func selectedMatches(_ matches: [SnapshotMatchPool.IndexedMatch], _ selected: IndexSet) -> [Int] {
    matches.compactMap { result in
        guard case .matched = result.match, let index = result.snapshotIndex,
              selected.contains(index) else { return nil }
        return index
    }
}

check("selection keeps distinct original indices for byte-identical windows") {
    let window = saved()
    var selection = PreviewSelection(profile: profile([window, window]))
    selection.setSelected(false, at: 0)
    return selection.selectedIndices == IndexSet(integer: 1) && selection.profile.windows.count == 2
}
check("select none is empty, select all restores every original index") {
    var selection = PreviewSelection(profile: profile([saved(), saved(100), saved(200)]))
    selection.selectAll(false)
    guard selection.selectedIndices.isEmpty else { return false }
    selection.selectAll(true)
    return selection.selectedIndices == IndexSet(integersIn: 0..<3)
}
check("invalid selection indices are ignored") {
    var selection = PreviewSelection(profile: profile([saved()]))
    selection.setSelected(true, at: -1)
    selection.setSelected(true, at: 1)
    return selection.selectedIndices == IndexSet(integer: 0)
}
check("empty saved profile has no selected rows") {
    let selection = PreviewSelection(profile: profile([]))
    return selection.selectedIndices.isEmpty
}
check("choosing second duplicate title leaves first live window untouched") {
    var pool = SnapshotMatchPool(snapshots: [saved(10), saved(20)])
    let matches = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Untitled"), .eligible(title: "Untitled")])
    guard selectedMatches(matches, IndexSet(integer: 1)) == [1],
          case .matched(let second) = matches[1].match else { return false }
    return second.frame.minX == 20
}
check("a missing duplicate blocks only the selected duplicate at its original profile index") {
    let pool = SnapshotMatchPool(snapshots: [saved(), saved(title: "Report"), saved(), saved(bundle: "other.app")])
    let blocked = pool.ambiguousSelection(bundleID: "fixture.app", processes: [
        [.eligible(title: "Untitled"), .eligible(title: "Report")]
    ], selectedIndices: IndexSet(integersIn: 1..<4))
    return blocked == IndexSet(integer: 2)
}
check("an extra live window blocks a partial private selection") {
    let pool = SnapshotMatchPool(snapshots: [saved(title: ""), saved(title: "")])
    let selected = IndexSet(integer: 1)
    return pool.ambiguousSelection(bundleID: "fixture.app", processes: [
        [.eligible(title: "A"), .eligible(title: "B")], [.eligible(title: "C")]
    ], selectedIndices: selected) == selected
}
check("matching counts across PIDs ignore palettes, minimized and full-screen windows") {
    for title in ["Untitled", ""] {
        let pool = SnapshotMatchPool(snapshots: [saved(title: title), saved(title: title)])
        let blocked = pool.ambiguousSelection(bundleID: "fixture.app", processes: [
            [.tooSmall, .eligible(title: "Untitled")], [.minimized, .fullscreen, .eligible(title: "Untitled")]
        ], selectedIndices: IndexSet(integer: 1))
        if !blocked.isEmpty { return false }
    }
    return true
}
check("an unreadable PID makes otherwise equal duplicate counts uncertain") {
    let pool = SnapshotMatchPool(snapshots: [saved(), saved()])
    let selected = IndexSet(integer: 0)
    return pool.ambiguousSelection(bundleID: "fixture.app", processes: [
        nil, [.eligible(title: "Untitled"), .eligible(title: "Untitled")]
    ], selectedIndices: selected) == selected
}
check("a renamed or unreadable named window cannot take a missing title-free window's place") {
    let pool = SnapshotMatchPool(snapshots: [saved(title: ""), saved(title: "Report")])
    let choice = IndexSet(integer: 0)
    for title in ["", "Renamed"] {
        let result = pool.ambiguousSelection(bundleID: "fixture.app",
                                             processes: [[.eligible(title: title)]], selectedIndices: choice)
        if result != choice { return false }
    }
    return pool.ambiguousSelection(bundleID: "fixture.app", processes: [
        [.eligible(title: "Report")], [.eligible(title: "Other")]
    ], selectedIndices: choice).isEmpty
}
check("a completely absent title group stays unmatched") {
    let pool = SnapshotMatchPool(snapshots: [saved(), saved()])
    return pool.ambiguousSelection(bundleID: "fixture.app", processes: [[.eligible(title: "Other")]],
                                   selectedIndices: IndexSet(integer: 0)).isEmpty
}
check("full restore retains best-effort matching when a duplicate disappears") {
    let pool = SnapshotMatchPool(snapshots: [saved(), saved()])
    return pool.ambiguousSelection(bundleID: "fixture.app", processes: [[.eligible(title: "Untitled")]],
                                   selectedIndices: IndexSet(integersIn: 0..<2)).isEmpty
}
check("a palette before two identical or private titles does not redirect the second selection") {
    for title in ["Untitled", ""] {
        let windows = [saved(10, title: title), saved(20, title: title)]
        var selection = PreviewSelection(profile: profile(windows))
        selection.setSelected(false, at: 0)
        var pool = SnapshotMatchPool(snapshots: windows)
        let matches = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [
            .window(size: CGSize(width: 40, height: 40), title: "Untitled"),
            .window(size: CGSize(width: 800, height: 600), title: "Untitled"),
            .window(size: CGSize(width: 800, height: 600), title: "Untitled")
        ])
        // Index in this array also indexes AX's original, unfiltered window list.
        guard matches.map(\.snapshotIndex) == [nil, 0, 1],
              selectedMatches(Array(matches.prefix(2)), selection.selectedIndices).isEmpty,
              case .matched(let target) = matches[2].match, target.frame.minX == 20 else { return false }
    }
    return true
}
check("byte-identical snapshots still select only second live occurrence across PIDs") {
    let duplicate = saved()
    var pool = SnapshotMatchPool(snapshots: [duplicate, duplicate])
    let first = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Untitled")])
    let selected = IndexSet(integer: 1)
    guard selectedMatches(first, selected).isEmpty,
          pool.remainingCount(for: "fixture.app", selectedIndices: selected) == 1 else { return false }
    let second = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Untitled")])
    return selectedMatches(second, selected) == [1]
        && pool.remainingCount(for: "fixture.app", selectedIndices: selected) == 0
}
check("privacy selection retains full ordinal order across PIDs") {
    var pool = SnapshotMatchPool(snapshots: [saved(10, title: ""), saved(20, title: "")])
    let selected = IndexSet(integer: 1)
    let first = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Private A")])
    let second = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Private B")])
    return selectedMatches(first, selected).isEmpty && selectedMatches(second, selected) == [1]
}
check("global snapshot indices survive bundle grouping") {
    var pool = SnapshotMatchPool(snapshots: [saved(bundle: "a"), saved(bundle: "b"), saved(bundle: "a")])
    let b = pool.matchProcessIndexed(bundleID: "b", windows: [.eligible(title: "Untitled")])
    let a = pool.matchProcessIndexed(bundleID: "a", windows: [.eligible(title: "Untitled"), .eligible(title: "Untitled")])
    return b.map(\.snapshotIndex) == [1] && a.map(\.snapshotIndex) == [0, 2]
}
check("unselected exact title keeps priority over selected privacy fallback") {
    var pool = SnapshotMatchPool(snapshots: [saved(title: ""), saved(title: "Report")])
    let matches = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Report"), .eligible(title: "Other")])
    return matches.map(\.snapshotIndex) == [1, 0]
        && selectedMatches(Array(matches.prefix(1)), IndexSet(integer: 0)).isEmpty
}
check("skipped windows and unavailable PID do not shift selected indices") {
    var pool = SnapshotMatchPool(snapshots: [saved(), saved(100)])
    let failed = pool.matchProcessIndexed(bundleID: "fixture.app", windows: nil)
    let skipped = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.minimized, .fullscreen])
    let later = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "Untitled"), .eligible(title: "Untitled")])
    return failed.isEmpty && skipped.allSatisfy { $0.snapshotIndex == nil }
        && selectedMatches(later, IndexSet(integer: 1)) == [1]
}
check("selected remaining diagnostics ignore untouched unselected records") {
    var pool = SnapshotMatchPool(snapshots: [saved(title: "A"), saved(title: "B")])
    _ = pool.matchProcessIndexed(bundleID: "fixture.app", windows: [.eligible(title: "B")])
    return pool.remainingCount(for: "fixture.app") == 1
        && pool.remainingCount(for: "fixture.app", selectedIndices: IndexSet(integer: 1)) == 0
}
check("saved display diagram converts vertical AppKit layout to top-left AX") {
    let layout = PreviewLayout(profile: profile([], screens: [CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                            CGRect(x: 0, y: 900, width: 1920, height: 1080)]))
    return layout.screens[0].minY == 0 && layout.screens[1].minY == -1080
}
check("projection preserves left and upper monitor placement and uniform scale") {
    let layout = PreviewLayout(profile: profile([], screens: [CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                            CGRect(x: -1920, y: 900, width: 1920, height: 1080)]))
    let canvas = CGRect(x: 10, y: 10, width: 600, height: 300)
    guard let first = layout.projected(layout.screens[0], into: canvas),
          let second = layout.projected(layout.screens[1], into: canvas) else { return false }
    return second.maxX <= first.minX && second.maxY <= first.minY
        && abs(first.width / 1440 - second.height / 1080) < 0.0001
        && canvas.contains(first) && canvas.contains(second)
}
check("legacy preview recovers screen from raw AX frame rather than wrong saved index") {
    let snapshot = WindowSnapshot(bundleID: "fixture", windowTitle: "", frame: CGRect(x: -1800, y: 50, width: 400, height: 300),
                                  normalizedFrame: .zero, screenIndex: 0)
    let layout = PreviewLayout(profile: profile([snapshot], screens: [CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                                    CGRect(x: -1920, y: 0, width: 1920, height: 1080)], version: nil))
    return layout.screenIndex(for: snapshot) == 1
}
check("invalid or missing geometry produces no diagram rectangle") {
    let missing = PreviewLayout(profile: profile([saved()], screens: []))
    let normal = PreviewLayout(profile: profile([saved()]))
    let canvas = CGRect(x: 0, y: 0, width: 600, height: 300)
    return missing.projected(saved().frame, into: canvas) == nil
        && normal.projected(CGRect(x: CGFloat.infinity, y: 0, width: 30, height: 30), into: canvas) == nil
        && normal.projected(saved().frame, into: .zero) == nil
}
check("diagram hit testing selects the actually topmost overlapping window") {
    let window = saved()
    let layout = PreviewLayout(profile: profile([window, window]))
    let canvas = CGRect(x: 0, y: 0, width: 600, height: 300)
    guard let frame = layout.projected(window.frame, into: canvas) else { return false }
    let point = CGPoint(x: frame.midX, y: frame.midY)
    return layout.windowIndex(at: point, in: canvas, focusedIndex: nil) == 1
        && layout.windowIndex(at: point, in: canvas, focusedIndex: 0) == 0
        && layout.windowIndex(at: point, in: canvas, focusedIndex: 999) == 1
}
check("diagram clicks outside the drawing area or windows change no selection") {
    let layout = PreviewLayout(profile: profile([saved()]))
    let canvas = CGRect(x: 0, y: 0, width: 600, height: 300)
    return layout.windowIndex(at: CGPoint(x: -1, y: 20), in: canvas, focusedIndex: nil) == nil
        && layout.windowIndex(at: CGPoint(x: 599, y: 299), in: canvas, focusedIndex: nil) == nil
}

check("two external displays and a laptop reserve labels outside full-screen window tiles") {
    let screens = [CGRect(x: 0, y: 0, width: 2560, height: 1440),
                   CGRect(x: 2560, y: 0, width: 2560, height: 1440),
                   CGRect(x: -350, y: -945, width: 1512, height: 945)]
    let windows = DisplayLayout(appKitFrames: screens, identities: []).axFrames.enumerated().map {
        WindowSnapshot(bundleID: "fixture", windowTitle: "", frame: $0.element,
                       normalizedFrame: .zero, screenIndex: $0.offset)
    }
    let layout = PreviewLayout(profile: profile(windows, screens: screens))
    let canvas = CGRect(x: 12, y: 12, width: 740, height: 210)
    let displays = layout.displays(in: canvas)
    return displays.count == 3 && displays.allSatisfy { display in
        guard let title = display.title, let tile = display.tile(for: windows[display.index].frame) else { return false }
        let labelPoint = CGPoint(x: title.midX, y: title.midY)
        let tilePoint = CGPoint(x: tile.midX, y: tile.midY)
        return display.frame.contains(title) && display.desktop.contains(tile) && !title.intersects(tile)
            && layout.windowIndex(at: labelPoint, in: canvas, focusedIndex: nil) == nil
            && layout.windowIndex(at: tilePoint, in: canvas, focusedIndex: nil) == display.index
    }
}
check("a spanning window is selectable on both displays but not between displays") {
    let layout = PreviewLayout(profile: profile([saved(900)], screens: [
        CGRect(x: 0, y: 0, width: 1000, height: 600), CGRect(x: 1050, y: 0, width: 1000, height: 600)
    ]))
    let canvas = CGRect(x: 0, y: 0, width: 600, height: 300)
    let displays = layout.displays(in: canvas)
    let tiles = displays.compactMap { $0.tile(for: saved(900).frame) }
    return tiles.count == 2 && tiles.allSatisfy { tile in
        layout.windowIndex(at: CGPoint(x: tile.midX, y: tile.midY), in: canvas, focusedIndex: nil) == 0
    } && layout.windowIndex(at: CGPoint(x: canvas.midX, y: tiles[0].midY), in: canvas, focusedIndex: nil) == nil
}
check("tiny displays omit the title but preserve a selectable window and reject invalid geometry") {
    let layout = PreviewLayout(profile: profile([saved()]))
    let canvas = CGRect(x: 0, y: 0, width: 15, height: 10)
    guard let display = layout.displays(in: canvas).first, let tile = display.tile(for: saved().frame) else { return false }
    return display.title == nil && display.desktop.contains(tile) && display.tile(for: .null) == nil
        && layout.windowIndex(at: CGPoint(x: tile.midX, y: tile.midY), in: canvas, focusedIndex: nil) == 0
}

check("empty selection makes no manual request or report and does not change saved profile") {
    let url = root.appendingPathComponent("empty.json")
    let manager = LayoutManager(storageURL: url)
    let p = profile([saved()])
    guard manager.addProfile(p) else { return false }
    let original = try Data(contentsOf: url)
    var selection = PreviewSelection(profile: p)
    selection.selectAll(false)
    var notifications = 0
    let observer = NotificationCenter.default.addObserver(forName: LayoutManager.willRestoreManuallyNotification,
                                                        object: nil, queue: nil) { _ in notifications += 1 }
    defer { NotificationCenter.default.removeObserver(observer) }
    let executed = manager.restoreSelection(selection)
    let after = try Data(contentsOf: url)
    return !executed && notifications == 0 && manager.lastOperationReport == nil && after == original
}
check("changed preview revision is blocked before AX or manual cancellation") {
    let manager = LayoutManager(storageURL: root.appendingPathComponent("stale.json"))
    let p = profile([saved()])
    guard manager.addProfile(p), manager.renameProfile(id: p.id, to: "Changed") else { return false }
    var notifications = 0
    let observer = NotificationCenter.default.addObserver(forName: LayoutManager.willRestoreManuallyNotification,
                                                        object: nil, queue: nil) { _ in notifications += 1 }
    defer { NotificationCenter.default.removeObserver(observer) }
    return manager.restoreSelection(PreviewSelection(profile: p)) && notifications == 0
        && manager.lastOperationReport == LayoutOperationReport(action: .restore, outcome: .blocked(.profileUnavailable))
}
check("deleted preview revision is blocked without recreating profile") {
    let manager = LayoutManager(storageURL: root.appendingPathComponent("deleted.json"))
    let p = profile([saved()])
    guard manager.addProfile(p), manager.deleteProfile(id: p.id) else { return false }
    return manager.restoreSelection(PreviewSelection(profile: p)) && manager.allProfiles.isEmpty
        && manager.lastOperationReport == LayoutOperationReport(action: .restore, outcome: .blocked(.profileUnavailable))
}

print("Preview: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
