import Foundation
import CoreGraphics

/// A selection belongs to this exact saved revision. Never persist UI selection
/// or invent a window ID: duplicate titles and privacy records retain their index.
struct PreviewSelection {
    let profile: LayoutProfile
    private(set) var selectedIndices: IndexSet

    init(profile: LayoutProfile) {
        self.profile = profile
        selectedIndices = IndexSet(integersIn: profile.windows.indices)
    }

    mutating func setSelected(_ selected: Bool, at index: Int) {
        guard profile.windows.indices.contains(index) else { return }
        if selected { selectedIndices.insert(index) }
        else { selectedIndices.remove(index) }
    }

    mutating func selectAll(_ selected: Bool) {
        selectedIndices = selected ? IndexSet(integersIn: profile.windows.indices) : []
    }
}

/// Saved capture geometry only. This does not enumerate live windows or claim
/// that these displays/positions are still available at restore time.
struct PreviewLayout {
    let profile: LayoutProfile

    func drawingOrder(focusedIndex: Int?) -> [Int] {
        let focused = focusedIndex.flatMap { profile.windows.indices.contains($0) ? $0 : nil }
        return profile.windows.indices.filter { $0 != focused } + (focused.map { [$0] } ?? [])
    }

    /// A display has a separate title strip. Clip spanning windows on each
    /// display *before* scaling so they never cover titles or fill desktop gaps.
    struct Display {
        let index: Int
        let source: CGRect
        let frame: CGRect
        let title: CGRect?
        let desktop: CGRect

        func tile(for window: CGRect) -> CGRect? {
            guard PreviewLayout.valid(window) else { return nil }
            let visible = source.intersection(window)
            guard PreviewLayout.valid(visible) else { return nil }
            let rect = Geometry.denormalize(Geometry.normalize(visible, in: source), in: desktop)
            let gap = min(1, rect.width / 8, rect.height / 8)
            return rect.insetBy(dx: gap, dy: gap)
        }
    }

    func displays(in canvas: CGRect) -> [Display] {
        screens.enumerated().compactMap { index, source in
            guard let projected = projected(source, into: canvas) else { return nil }
            let gap = min(3, projected.width / 12, projected.height / 12)
            let frame = projected.insetBy(dx: gap, dy: gap)
            let interior = frame.insetBy(dx: gap, dy: gap)
            let height: CGFloat = interior.height >= 42 && interior.width >= 36 ? 18 : 0
            let (title, desktop) = interior.divided(atDistance: height, from: .minYEdge)
            return Display(index: index, source: source, frame: frame,
                           title: height > 0 ? title : nil, desktop: desktop)
        }
    }

    /// Hit-test the same rectangles and z-order used by the renderer.
    func windowIndex(at point: CGPoint, in canvas: CGRect, focusedIndex: Int?) -> Int? {
        guard canvas.contains(point),
              let display = displays(in: canvas).last(where: { $0.frame.contains(point) }),
              display.desktop.contains(point) else { return nil }
        return drawingOrder(focusedIndex: focusedIndex).reversed().first { index in
            display.tile(for: profile.windows[index].frame)?.contains(point) == true
        }
    }

    var screens: [CGRect] {
        DisplayLayout(appKitFrames: profile.screenFrames, identities: []).axFrames
    }

    func screenIndex(for snapshot: WindowSnapshot) -> Int? {
        // Legacy capture used mixed coordinate systems for screenIndex; raw AX
        // geometry is the same source of truth used by legacy restoration.
        if profile.placementVersion == nil {
            return Geometry.screenIndex(for: snapshot.frame, in: screens)
        }
        return screens.indices.contains(snapshot.screenIndex) ? snapshot.screenIndex : nil
    }

    static func valid(_ frame: CGRect) -> Bool {
        frame.width > 0 && frame.height > 0
            && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }

    /// Both saved AX coordinates and the preview canvas have a top-left origin.
    /// Keep scale uniform so vertical/negative-origin layouts remain recognisable.
    func projected(_ frame: CGRect, into canvas: CGRect) -> CGRect? {
        let validScreens = screens.filter(Self.valid)
        guard Self.valid(frame), Self.valid(canvas), let first = validScreens.first else { return nil }
        let bounds = validScreens.dropFirst().reduce(first) { $0.union($1) }
        let scale = min(canvas.width / bounds.width, canvas.height / bounds.height)
        guard scale.isFinite, scale > 0 else { return nil }
        return CGRect(x: canvas.midX - bounds.width * scale / 2 + (frame.minX - bounds.minX) * scale,
                      y: canvas.midY - bounds.height * scale / 2 + (frame.minY - bounds.minY) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }
}
