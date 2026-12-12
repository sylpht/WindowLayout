import Foundation
import CoreGraphics

// Pure fixtures only: no AppKit screen queries, AX calls, or user settings.
enum Log {
    static func info(_ message: String) {}
    static func warn(_ message: String) {}
    static func error(_ message: String) {}
}
enum L { static func s(_ ru: String, _ en: String, _ zh: String? = nil) -> String { en } }

@main
struct DisplayPlacementTests {
    static let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)

    static func identity(_ n: Int, serial: UInt32? = nil) -> DisplayIdentity {
        DisplayIdentity(uuid: String(format: "00000000-0000-0000-0000-%012d", n),
                        vendor: 1, model: 2, serial: serial ?? UInt32(n), isBuiltin: false)
    }

    static func snapshot(_ frame: CGRect, index: Int, layout: DisplayLayout) -> WindowSnapshot {
        WindowSnapshot(bundleID: "test", windowTitle: "", frame: frame,
                       normalizedFrame: Geometry.normalize(frame, in: layout.axFrames[index]), screenIndex: index)
    }

    static func profile(_ snapshot: WindowSnapshot, layout: DisplayLayout) -> LayoutProfile {
        LayoutProfile(id: UUID(), displaySignature: "test", name: "test", capturedAt: Date(timeIntervalSince1970: 1000),
                      windows: [snapshot], screenFrames: layout.appKitFrames,
                      placementVersion: LayoutProfile.currentPlacementVersion, displayIdentities: layout.identities)
    }

    static func fails(_ result: Result<DisplayPlacement.Target, DisplayPlacement.Failure>,
                      with reason: DisplayPlacement.Failure) -> Bool {
        if case .failure(let error) = result { return error.rawValue == reason.rawValue }
        return false
    }

    static func main() {
        var passed = 0, failed = 0
        func test(_ name: String, _ body: () throws -> Bool) {
            do {
                if try body() { passed += 1; print("PASS \(name)") }
                else { failed += 1; print("FAIL \(name)") }
            } catch { failed += 1; print("FAIL \(name): \(error)") }
        }
        let directions: [(String, CGRect, CGRect, CGRect)] = [
            ("above", CGRect(x: 0, y: 900, width: 1920, height: 1080),
             CGRect(x: 0, y: -1080, width: 1920, height: 1080), CGRect(x: 100, y: -980, width: 800, height: 600)),
            ("below", CGRect(x: 0, y: -1080, width: 1920, height: 1080),
             CGRect(x: 0, y: 900, width: 1920, height: 1080), CGRect(x: 100, y: 1000, width: 800, height: 600)),
            ("left taller", CGRect(x: -1920, y: 0, width: 1920, height: 1080),
             CGRect(x: -1920, y: -180, width: 1920, height: 1080), CGRect(x: -1820, y: -160, width: 800, height: 100)),
            ("right shorter", CGRect(x: 1440, y: 0, width: 1920, height: 600),
             CGRect(x: 1440, y: 300, width: 1920, height: 600), CGRect(x: 1540, y: 750, width: 800, height: 100))
        ]
        for (name, appKit, expectedAX, window) in directions {
            test("\(name): capture selection and restore clamp use the same AX coordinates") {
                let layout = DisplayLayout(appKitFrames: [primary, appKit], identities: [identity(1), identity(2)])
                guard layout.axFrames == [primary, expectedAX], Geometry.screenIndex(for: window, in: layout.axFrames) == 1 else { return false }
                let saved = snapshot(window, index: 1, layout: layout)
                let restored = try DisplayPlacement.target(snapshot: saved, profile: profile(saved, layout: layout), current: layout).get()
                return restored.screenIndex == 1 && restored.frame == window
            }
        }
        test("conversion uses the primary maxY even when another screen is taller") {
            let upper = CGRect(x: 0, y: 900, width: 1920, height: 2160)
            let layout = DisplayLayout(appKitFrames: [primary, upper], identities: [identity(1), identity(2)])
            return layout.axFrames[1].minY == -2160 && layout.axFrames[0].minY == 0
        }
        test("offscreen capture has no guessed source display") {
            Geometry.screenIndex(for: CGRect(x: 9000, y: 9000, width: 100, height: 100), in: [primary]) == nil
        }
        // Issue #2, November 4: the display frames are from the capture log.
        // Identities and windows are synthetic: that capture returned zero windows.
        do {
            let external = CGRect(x: 0, y: 0, width: 2560, height: 1440)
            let laptop = CGRect(x: -1117, y: -945, width: 1512, height: 945)
            let right = external.offsetBy(dx: 2560, dy: 0)
            let builtin = DisplayIdentity(uuid: identity(3).uuid, vendor: 4, model: 5, serial: 3, isBuiltin: true)
            let layout = DisplayLayout(appKitFrames: [external, laptop, right],
                                       identities: [identity(1), builtin, identity(2)])
            let frames = [
                CGRect(x: 320, y: 180, width: 1280, height: 720),
                CGRect(x: -928, y: 1629, width: 756, height: 378),
                CGRect(x: 3200, y: 360, width: 960, height: 540)
            ]
            let windows = frames.indices.map { snapshot(frames[$0], index: $0, layout: layout) }
            var savedLayout = profile(windows[0], layout: layout)
            savedLayout.windows = windows
            func restore(_ index: Int, on current: DisplayLayout) -> Result<DisplayPlacement.Target, DisplayPlacement.Failure> {
                DisplayPlacement.target(snapshot: windows[index], profile: savedLayout, current: current)
            }

            test("issue 2: capture and restore one window per screen with the laptop below and to the left") {
                let laptopAX = CGRect(x: -1117, y: 1440, width: 1512, height: 945)
                guard layout.axFrames == [external, laptopAX, right] else { return false }
                for index in frames.indices {
                    let target = try restore(index, on: layout).get()
                    guard Geometry.screenIndex(for: frames[index], in: layout.axFrames) == index,
                          target.screenIndex == index, target.frame == frames[index] else { return false }
                }
                return true
            }
            test("issue 2: swapped same-model monitors follow their serials when the laptop becomes primary") {
                let current = DisplayLayout(
                    appKitFrames: [CGRect(origin: .zero, size: laptop.size),
                                   external.offsetBy(dx: 1117, dy: 945), right.offsetBy(dx: 1117, dy: 945)],
                    identities: [builtin, identity(10, serial: 2), identity(11, serial: 1)]
                )
                let expected = [
                    CGRect(x: 3997, y: -1260, width: 1280, height: 720),
                    CGRect(x: 189, y: 189, width: 756, height: 378),
                    CGRect(x: 1757, y: -1080, width: 960, height: 540)
                ]
                for index in windows.indices {
                    let target = try restore(index, on: current).get()
                    guard target.screenIndex == [2, 0, 1][index], target.frame == expected[index] else { return false }
                }
                return true
            }
            test("issue 2: a missing external cannot claim its peer's position during reconnection") {
                let partial = DisplayLayout(appKitFrames: [external, laptop], identities: [identity(2), builtin])
                guard fails(restore(0, on: partial), with: .displayMissing) else { return false }
                let peer = try restore(2, on: partial).get()
                return peer.screenIndex == 0 && peer.frame == frames[2].offsetBy(dx: -2560, dy: 0)
            }
            test("issue 2: duplicate external serials block an ambiguous target without blocking the laptop") {
                let ambiguous = DisplayLayout(appKitFrames: layout.appKitFrames,
                                              identities: [identity(1), builtin, identity(2, serial: 1)])
                guard fails(restore(0, on: ambiguous), with: .ambiguousIdentity) else { return false }
                return try restore(1, on: ambiguous).get().frame == frames[1]
            }
        }
        let adjacent = CGRect(x: 1440, y: 0, width: 1440, height: 900)
        let pair = DisplayLayout(appKitFrames: [primary, adjacent], identities: [identity(1), identity(2)])
        let spanning = snapshot(CGRect(x: 100, y: 100, width: 2300, height: 600), index: 0, layout: pair)
        let spanningProfile = profile(spanning, layout: pair)
        test("an unchanged pair preserves a saved 2300-point window across both displays") {
            try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: pair).get().frame == spanning.frame
        }
        test("an unchanged vertical pair preserves a window taller than either display") {
            let vertical = DisplayLayout(appKitFrames: [primary, CGRect(x: 0, y: -900, width: 1440, height: 900)],
                                         identities: pair.identities)
            let window = snapshot(CGRect(x: 100, y: 100, width: 600, height: 1500), index: 0, layout: vertical)
            return try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: vertical), current: vertical).get().frame == window.frame
        }
        test("changing primary preserves the spanning window when the same displays only translate") {
            let current = DisplayLayout(appKitFrames: [primary, CGRect(x: -1440, y: 0, width: 1440, height: 900)],
                                        identities: [identity(2), identity(1)])
            let restored = try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: current).get()
            return restored.screenIndex == 1 && restored.frame == CGRect(x: -1340, y: 100, width: 2300, height: 600)
        }
        test("disconnecting the other spanning display keeps the single-display size safeguard") {
            let current = DisplayLayout(appKitFrames: [primary], identities: [identity(1)])
            return try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: current).get().frame
                == CGRect(x: 100, y: 100, width: 1440, height: 600)
        }
        test("a replacement display at the same position does not justify the original span") {
            let current = DisplayLayout(appKitFrames: pair.appKitFrames, identities: [identity(1), identity(3)])
            return try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: current).get().frame.width == 1440
        }
        test("a gap between displays cannot be filled by their bounding rectangle") {
            let gap = DisplayLayout(appKitFrames: [primary, CGRect(x: 1600, y: 0, width: 1440, height: 900)],
                                    identities: pair.identities)
            let window = snapshot(spanning.frame, index: 0, layout: gap)
            return try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: gap), current: gap).get().frame.width == 1440
        }
        test("an L-shaped arrangement does not preserve a window through its empty corner") {
            let corner = DisplayLayout(appKitFrames: [primary, CGRect(x: 1440, y: -300, width: 1440, height: 900)],
                                       identities: pair.identities)
            let window = snapshot(spanning.frame, index: 0, layout: corner)
            return try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: corner), current: corner).get().frame.width == 1440
        }
        test("moving the neighboring display keeps the single-display fallback") {
            let moved = DisplayLayout(appKitFrames: [primary, CGRect(x: 0, y: -900, width: 1440, height: 900)],
                                      identities: pair.identities)
            return try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: moved).get().frame.width == 1440
        }
        test("resizing the source display does not assume the old span still fits") {
            let resized = DisplayLayout(appKitFrames: [CGRect(x: 0, y: 0, width: 1280, height: 900),
                                                       CGRect(x: 1280, y: 0, width: 1440, height: 900)],
                                        identities: pair.identities)
            return try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: resized).get().frame.width == 1280
        }
        test("an ambiguous neighboring identity cannot justify preserving the span") {
            let ambiguous = DisplayLayout(appKitFrames: [primary, adjacent, CGRect(x: 2880, y: 0, width: 1440, height: 900)],
                                          identities: [identity(1), identity(2), identity(3, serial: 2)])
            return try DisplayPlacement.target(snapshot: spanning, profile: spanningProfile, current: ambiguous).get().frame.width == 1440
        }
        test("a window beyond all displays still uses the existing offscreen safeguard") {
            let window = snapshot(CGRect(x: 5000, y: 5000, width: 2300, height: 1500), index: 0, layout: pair)
            let frame = try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: pair), current: pair).get().frame
            return frame == CGRect(x: 1360, y: 820, width: 1440, height: 900)
        }
        test("single-display oversized windows still shrink") {
            let single = DisplayLayout(appKitFrames: [primary], identities: [identity(1)])
            let window = snapshot(spanning.frame, index: 0, layout: single)
            return try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: single), current: single).get().frame.width == 1440
        }
        test("legacy spanning windows preserve size only with their original screen geometry") {
            var legacy = spanningProfile
            legacy.placementVersion = nil; legacy.displayIdentities = nil
            let restored = try DisplayPlacement.target(snapshot: spanning, profile: legacy, current: pair).get()
            let single = DisplayLayout(appKitFrames: [primary], identities: [identity(1)])
            let disconnected = try DisplayPlacement.target(snapshot: spanning, profile: legacy, current: single).get()
            return restored.frame == spanning.frame && disconnected.frame.width == 1440
        }
        let above = CGRect(x: 0, y: 900, width: 1920, height: 1080)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let three = DisplayLayout(appKitFrames: [primary, above, right], identities: [identity(1), identity(2), identity(3)])
        let saved = snapshot(CGRect(x: 100, y: -980, width: 800, height: 600), index: 1, layout: three)
        let savedProfile = profile(saved, layout: three)
        test("screen array reorder preserves the physical target") {
            let current = DisplayLayout(appKitFrames: [primary, right, above], identities: [identity(1), identity(3), identity(2)])
            let restored = try DisplayPlacement.target(snapshot: saved, profile: savedProfile, current: current).get()
            return restored.screenIndex == 2 && restored.frame == saved.frame
        }
        test("a monitor moved from above to the left keeps its relative window position") {
            let current = DisplayLayout(appKitFrames: [primary, CGRect(x: -1920, y: 0, width: 1920, height: 1080), right],
                                        identities: three.identities)
            let restored = try DisplayPlacement.target(snapshot: saved, profile: savedProfile, current: current).get()
            return restored.frame == CGRect(x: -1820, y: -80, width: 800, height: 600)
        }
        test("changing primary display shifts both source and target origins correctly") {
            let old = DisplayLayout(appKitFrames: [primary, right], identities: [identity(1), identity(2)])
            let current = DisplayLayout(appKitFrames: [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                                      CGRect(x: -1440, y: 0, width: 1440, height: 900)],
                                        identities: [identity(2), identity(1)])
            let windows = [CGRect(x: 100, y: 100, width: 800, height: 600), CGRect(x: 1540, y: -80, width: 800, height: 600)]
            let expected = [CGRect(x: -1340, y: 280, width: 800, height: 600), CGRect(x: 100, y: 100, width: 800, height: 600)]
            for index in windows.indices {
                let window = snapshot(windows[index], index: index, layout: old)
                let restored = try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: old), current: current).get()
                guard restored.frame == expected[index] else { return false }
            }
            return true
        }
        test("no current displays produces no placement") {
            fails(DisplayPlacement.target(snapshot: saved, profile: savedProfile,
                current: DisplayLayout(appKitFrames: [], identities: [])), with: .noScreens)
        }
        test("a missing physical display does not fall back to its old array index") {
            let current = DisplayLayout(appKitFrames: [primary, right], identities: [identity(1), identity(3)])
            return fails(DisplayPlacement.target(snapshot: saved, profile: savedProfile, current: current), with: .displayMissing)
        }
        test("unique hardware serial survives a changed UUID") {
            let current = DisplayLayout(appKitFrames: three.appKitFrames, identities: [identity(1), identity(8, serial: 2), identity(3)])
            let restored = try DisplayPlacement.target(snapshot: saved, profile: savedProfile, current: current).get()
            return restored.screenIndex == 1 && restored.method == "hardwareSerial"
        }
        test("a lone serial-zero display can use its nonzero UUID") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [identity(1, serial: 0)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout).get().method == "displayUUID"
        }
        for index in 0...1 {
            test("mixed serial-zero and serialized same-model displays resolve member \(index)") {
                let layout = DisplayLayout(appKitFrames: [primary, right],
                                           identities: [identity(1, serial: 0), identity(2, serial: 2)])
                let frame = index == 0 ? CGRect(x: 100, y: 100, width: 800, height: 600)
                                       : CGRect(x: 1540, y: 100, width: 800, height: 600)
                let window = snapshot(frame, index: index, layout: layout)
                let restored = try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout),
                                                           current: layout).get()
                return restored.screenIndex == index && restored.frame == frame
                    && restored.method == (index == 0 ? "displayUUID" : "hardwareSerial")
            }
        }
        test("mixed serial-zero and serialized displays still reject a duplicate UUID for the zero-serial member") {
            let layout = DisplayLayout(appKitFrames: [primary, right],
                                       identities: [identity(1, serial: 0), identity(1, serial: 2)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout),
                         with: .ambiguousIdentity)
        }
        test("a unique serial-zero model can be inferred after its UUID changes") {
            let layout = DisplayLayout(appKitFrames: [primary, right],
                                       identities: [identity(1, serial: 0), identity(2, serial: 2)])
            let current = DisplayLayout(appKitFrames: layout.appKitFrames,
                                        identities: [identity(9, serial: 0), identity(2, serial: 2)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            let restored = try DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout),
                                                       current: current).get()
            return restored.screenIndex == 0 && restored.frame == window.frame && restored.method == "uniqueModelFallback"
        }
        for ambiguousSaved in [true, false] {
            test("UUID-change inference rejects ambiguous \(ambiguousSaved ? "saved" : "current") serial-zero peers") {
                let savedIDs = [identity(1, serial: 0), identity(2, serial: ambiguousSaved ? 0 : 2)]
                let currentIDs = [identity(9, serial: 0), identity(8, serial: ambiguousSaved ? 2 : 0)]
                let layout = DisplayLayout(appKitFrames: [primary, right], identities: savedIDs)
                let current = DisplayLayout(appKitFrames: layout.appKitFrames, identities: currentIDs)
                let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
                return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: current),
                             with: .ambiguousIdentity)
            }
        }
        test("UUID-change inference never matches an external display to a built-in display") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [identity(1, serial: 0)])
            let builtin = DisplayIdentity(uuid: identity(9).uuid, vendor: 1, model: 2, serial: 0, isBuiltin: true)
            let current = DisplayLayout(appKitFrames: [primary], identities: [builtin])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: current),
                         with: .displayMissing)
        }
        test("UUID-change inference never substitutes a different model") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [identity(1, serial: 0)])
            let otherModel = DisplayIdentity(uuid: identity(9).uuid, vendor: 1, model: 3, serial: 0, isBuiltin: false)
            let current = DisplayLayout(appKitFrames: [primary], identities: [otherModel])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: current),
                         with: .displayMissing)
        }
        test("UUID-change inference rejects a duplicate replacement UUID") {
            let layout = DisplayLayout(appKitFrames: [primary, right],
                                       identities: [identity(1, serial: 0), identity(2, serial: 2)])
            let current = DisplayLayout(appKitFrames: layout.appKitFrames,
                                        identities: [identity(9, serial: 0), identity(9, serial: 2)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: current),
                         with: .ambiguousIdentity)
        }
        test("UUID-change inference rejects an unavailable current UUID") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [identity(1, serial: 0)])
            let current = DisplayLayout(appKitFrames: [primary], identities: [identity(0, serial: 0)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: current),
                         with: .unavailableIdentity)
        }
        test("zero UUID with no serial remains unresolved") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [identity(0, serial: 0)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout), with: .unavailableIdentity)
        }
        test("nil identity remains unresolved") {
            let layout = DisplayLayout(appKitFrames: [primary], identities: [nil])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout), with: .unavailableIdentity)
        }
        for sameUUID in [false, true] {
            test("identical serial-zero displays are ambiguous even with \(sameUUID ? "duplicate" : "distinct") UUIDs") {
                let layout = DisplayLayout(appKitFrames: [primary, right],
                    identities: [identity(1, serial: 0), identity(sameUUID ? 1 : 2, serial: 0)])
                let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
                return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout), with: .ambiguousIdentity)
            }
        }
        test("duplicate nonzero hardware serials are not treated as unique physical displays") {
            let layout = DisplayLayout(appKitFrames: [primary, right], identities: [identity(1, serial: 9), identity(2, serial: 9)])
            let window = snapshot(CGRect(x: 100, y: 100, width: 800, height: 600), index: 0, layout: layout)
            return fails(DisplayPlacement.target(snapshot: window, profile: profile(window, layout: layout), current: layout), with: .ambiguousIdentity)
        }
        test("legacy raw AX frame repairs old screenIndex and normalized y") {
            let wrong = WindowSnapshot(bundleID: "test", windowTitle: "", frame: saved.frame,
                                       normalizedFrame: CGRect(x: 99, y: 99, width: 99, height: 99), screenIndex: 0)
            var old = profile(wrong, layout: three)
            old.placementVersion = nil; old.displayIdentities = nil
            let reordered = DisplayLayout(appKitFrames: [primary, right, above], identities: [identity(1), identity(3), identity(2)])
            let restored = try DisplayPlacement.target(snapshot: wrong, profile: old, current: reordered).get()
            return restored.frame == saved.frame && restored.screenIndex == 2 && restored.method.contains("resaveRecommended")
        }
        test("legacy changed topology is unresolved rather than guessed by index") {
            var old = savedProfile
            old.placementVersion = nil; old.displayIdentities = nil
            let current = DisplayLayout(appKitFrames: [primary, right], identities: [identity(1), identity(2)])
            return fails(DisplayPlacement.target(snapshot: saved, profile: old, current: current), with: .legacyTopologyChanged)
        }
        test("legacy JSON without new fields still decodes") {
            let json = """
            [{"id":"\(UUID().uuidString)","displaySignature":"old","name":"Old","capturedAt":"2026-01-01T00:00:00Z","windows":[],"screenFrames":[]}]
            """
            let decoded = try iCloudSync.makeDecoder().decode([LayoutProfile].self, from: Data(json.utf8))
            try ProfileFileStore.validate(decoded)
            return decoded[0].placementVersion == nil && decoded[0].displayIdentities == nil
        }
        test("new placement metadata survives a JSON roundtrip") {
            let decoded = try iCloudSync.makeDecoder().decode(LayoutProfile.self, from: iCloudSync.makeEncoder().encode(savedProfile))
            try ProfileFileStore.validate([decoded])
            return decoded.placementVersion == 1 && decoded.displayIdentities == three.identities
                && decoded.screenFrames == three.appKitFrames && decoded.windows[0].normalizedFrame == saved.normalizedFrame
        }
        test("unsupported or misaligned placement metadata is rejected") {
            var future = savedProfile; future.placementVersion = 99
            var misaligned = savedProfile; misaligned.displayIdentities = [identity(1)]
            var orphaned = savedProfile; orphaned.placementVersion = nil
            for invalid in [future, misaligned, orphaned] {
                do { try ProfileFileStore.validate([invalid]); return false } catch {}
            }
            return fails(DisplayPlacement.target(snapshot: saved, profile: future, current: three), with: .unsupportedVersion)
        }
        test("new source index must be within the saved frame array") {
            let invalid = WindowSnapshot(bundleID: "test", windowTitle: "", frame: saved.frame, normalizedFrame: .zero, screenIndex: 9)
            let invalidProfile = profile(invalid, layout: three)
            do { try ProfileFileStore.validate([invalidProfile]); return false } catch {}
            return fails(DisplayPlacement.target(snapshot: invalid, profile: invalidProfile, current: three), with: .invalidSavedScreen)
        }
        test("new metadata rejects zero-sized screens and overflowing bounds") {
            let invalidFrames = [CGRect.zero, CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0,
                                                     width: CGFloat.greatestFiniteMagnitude, height: 100)]
            for frame in invalidFrames {
                let layout = DisplayLayout(appKitFrames: [frame], identities: [identity(1)])
                let window = WindowSnapshot(bundleID: "test", windowTitle: "", frame: primary,
                                            normalizedFrame: .zero, screenIndex: 0)
                do { try ProfileFileStore.validate([profile(window, layout: layout)]); return false } catch {}
            }
            return true
        }
        print("Display placement: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
