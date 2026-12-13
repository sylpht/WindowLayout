import AppKit
import ApplicationServices

class LayoutManager {
    /// Singleton. `profiles` mutated only from main thread (per convention used by
    /// AppDelegate / StatusBarController / observer dispatchers). Background queue
    /// access (sync push closure) takes a snapshot first, so no shared mutation race.
    nonisolated(unsafe) static let shared: LayoutManager = {
        let mgr = LayoutManager(storageURL: defaultStorageURL(), sync: iCloudSync.shared)
        mgr.subscribeToRemoteChanges()
        return mgr
    }()

    static let didChangeNotification = Notification.Name("WindowLayoutLayoutsDidChange")
    static let didEncounterErrorNotification = Notification.Name("WindowLayoutStorageError")

    let storageURL: URL
    private let sync: iCloudSync?
    private var profiles: [LayoutProfile] = []
    private var initialReadError: Error?
    private(set) var lastStorageError: Error?
    private(set) var lastSyncError: Error?
    private(set) var lastOperationReport: LayoutOperationReport?
    private let framePlan = RestoreFramePlan()
    private var restoringAutomatically = false
    var onRestoreVerified: (() -> Void)?

    func cancelPendingRestore(automaticOnly: Bool = false) {
        if automaticOnly && !restoringAutomatically { return }
        framePlan.cancel()
        restoringAutomatically = false
    }

    init(storageURL: URL, sync: iCloudSync? = nil) {
        self.storageURL = storageURL
        self.sync = sync
        if loadFromDisk() { mergeRemoteIntoLocal() }
    }

    private static func defaultStorageURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("WindowLayout", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("profiles.json")
    }

    // MARK: - Queries

    /// All profiles including auto-snapshots and tombstones. For tests / internal logic.
    var allProfiles: [LayoutProfile] { profiles }

    /// User-visible profiles only (auto-snapshots and tombstones hidden), sorted newest-first.
    func profilesForCurrentSetup() -> [LayoutProfile] {
        let sigs = Set(DisplayConfiguration.current().matchingSignatures)
        return profiles
            .filter { sigs.contains($0.displaySignature) && $0.isAutoSnapshot != true && $0.deletedAt == nil }
            .sorted { $0.capturedAt > $1.capturedAt }
    }

    func profile(id: UUID) -> LayoutProfile? {
        profiles.first { $0.id == id && $0.deletedAt == nil }
    }

    // MARK: - Mutations

    @discardableResult
    func addProfile(_ profile: LayoutProfile) -> Bool {
        commit(profiles + [profile])
    }

    @discardableResult
    func saveCurrentLayout(name: String) -> LayoutProfile? {
        cancelPendingRestore()
        lastOperationReport = nil
        lastStorageError = initialReadError
        guard initialReadError == nil else {
            lastOperationReport = LayoutOperationReport(action: .save, outcome: .blocked(.storage))
            return nil
        }
        guard AXIsProcessTrusted() else {
            ErrorReporter.shared.record(.accessibilityDenied)
            lastOperationReport = LayoutOperationReport(action: .save, outcome: .blocked(.accessibilityDenied))
            return nil
        }
        let screenObjects = NSScreen.screens
        let config = DisplayConfiguration.current(screens: screenObjects)
        let displays = DisplayConfiguration.placementScreens(screens: screenObjects)
        let screens = displays.appKitFrames
        guard !screens.isEmpty else {
            lastOperationReport = LayoutOperationReport(action: .save, outcome: .blocked(.noDisplays))
            return nil
        }

        let capture = captureWindows(displays: displays)
        let windows = capture.windows
        if capture.hadAXFailure { ErrorReporter.shared.record(.saveAXFailed) }
        // Refuse to save empty layouts — the user would later "restore" it and nothing
        // happens, with no clue why. Returning nil lets the caller surface a useful error.
        guard !windows.isEmpty else {
            ErrorReporter.shared.record(.saveNoWindows)
            Log.warn("saveCurrentLayout: refusing to save empty layout '\(name)' — captureWindows returned 0 windows (AX denied or all apps excluded?)")
            lastOperationReport = LayoutOperationReport(action: .save, outcome: .blocked(.noWindows))
            return nil
        }
        let profile = LayoutProfile(
            id: UUID(),
            displaySignature: config.signature,
            name: name,
            capturedAt: Date(),
            windows: windows,
            screenFrames: screens,
            isAutoSnapshot: false,
            placementVersion: DisplayPlacement.currentVersion,
            displayIdentities: displays.identities
        )
        guard commit(profiles + [profile]) else {
            lastOperationReport = LayoutOperationReport(action: .save, outcome: .blocked(.storage))
            return nil
        }
        lastOperationReport = LayoutOperationReport(
            action: .save,
            outcome: .saved(windows: windows.count, applications: Set(windows.map(\.bundleID)).count,
                            skipped: capture.skipped)
        )
        Log.info("Saved layout '\(name)' — \(windows.count) windows, signature \(config.signature)")
        return profile
    }

    /// Captures current state to a hidden auto-snapshot for the active display signature.
    /// Used as a safety net when the user forgets to save before disconnecting.
    func captureAutoSnapshot(expectedSignature: String, isCurrent: () -> Bool) {
        guard isCurrent() else {
            Log.info("captureAutoSnapshot skipped: display transition already finished")
            return
        }
        // When Stage Manager is on it parks inactive-app windows in an off-screen sidebar
        // strip; capturing those positions would save garbage that, on restore, would
        // place windows at the SM-parked locations. Skip silently — user-saved layouts
        // (manual Save) still work because the user is making an explicit choice.
        if WindowEnvironment.isStageManagerActive {
            Log.info("captureAutoSnapshot skipped: Stage Manager is active")
            return
        }
        let screenObjects = NSScreen.screens
        let config = DisplayConfiguration.current(screens: screenObjects)
        let displays = DisplayConfiguration.placementScreens(screens: screenObjects)
        let screens = displays.appKitFrames
        guard !screens.isEmpty, config.signature == expectedSignature else { return }

        let windows = captureWindows(displays: displays).windows
        guard !windows.isEmpty else { return }
        let latestScreens = NSScreen.screens
        let latest = DisplayConfiguration.placementScreens(screens: latestScreens)
        guard isCurrent(), latest.appKitFrames == screens, latest.identities == displays.identities,
              DisplayConfiguration.current(screens: latestScreens).signature == expectedSignature else {
            Log.info("captureAutoSnapshot discarded: displays changed during capture")
            return
        }

        let sigs = Set(config.matchingSignatures)
        var candidate = profiles
        if let idx = candidate.firstIndex(where: {
            sigs.contains($0.displaySignature) && $0.isAutoSnapshot == true && $0.deletedAt == nil
        }) {
            let keepID = candidate[idx].id
            let keepName = candidate[idx].name
            candidate[idx] = LayoutProfile(
                id: keepID,
                displaySignature: config.signature,
                name: keepName,
                capturedAt: Date(),
                windows: windows,
                screenFrames: screens,
                isAutoSnapshot: true,
                placementVersion: DisplayPlacement.currentVersion,
                displayIdentities: displays.identities
            )
            // Dedupe: a legacy-and-canonical pair could coexist after a v1.0↔v1.1 round-trip.
            // After replacing one with canonical, drop any other auto-snapshot for this setup.
            candidate.removeAll {
                $0.id != keepID
                    && $0.isAutoSnapshot == true
                    && sigs.contains($0.displaySignature)
            }
        } else {
            candidate.append(LayoutProfile(
                id: UUID(),
                displaySignature: config.signature,
                name: "_auto",
                capturedAt: Date(),
                windows: windows,
                screenFrames: screens,
                isAutoSnapshot: true,
                placementVersion: DisplayPlacement.currentVersion,
                displayIdentities: displays.identities
            ))
        }
        commit(candidate)
    }

    func restoreLayout(id: UUID) {
        cancelPendingRestore()
        NotificationCenter.default.post(name: Self.willRestoreManuallyNotification, object: nil)
        lastOperationReport = nil
        lastApplyMovedWindows = false
        lastPlacementUnresolvedCount = 0
        guard let profile = profile(id: id) else {
            Log.info("restoreLayout skipped: profile not found")
            lastOperationReport = LayoutOperationReport(
                action: .restore, outcome: .blocked(initialReadError == nil ? .profileUnavailable : .storage)
            )
            return
        }
        apply(profile: profile, action: .restore)
    }

    /// Returns false for an empty selection: no restore, diagnostics change, or
    /// cancellation of scheduled auto work. Closing the preview never calls this.
    @discardableResult
    func restoreSelection(_ selection: PreviewSelection) -> Bool {
        guard !selection.selectedIndices.isEmpty else { return false }
        cancelPendingRestore()
        lastOperationReport = nil
        lastApplyMovedWindows = false
        lastPlacementUnresolvedCount = 0
        guard let current = profile(id: selection.profile.id),
              Self.sameContent([current], [selection.profile]) else {
            Log.info("restoreSelection skipped: saved layout changed or was removed; reopen preview")
            lastOperationReport = LayoutOperationReport(action: .restore, outcome: .blocked(.profileUnavailable))
            return true
        }
        NotificationCenter.default.post(name: Self.willRestoreManuallyNotification, object: nil)
        Log.info("manualRestore selection: selected=\(selection.selectedIndices.count) saved=\(current.windows.count)")
        apply(profile: current, action: .restore, selectedIndices: selection.selectedIndices)
        return true
    }

    static let willRestoreManuallyNotification = Notification.Name("WindowLayoutWillRestoreManually")

    /// The hotkey is an explicit request, just like selecting a saved layout in the menu.
    func restoreMostRecentLayout() {
        cancelPendingRestore()
        NotificationCenter.default.post(name: Self.willRestoreManuallyNotification, object: nil)
        lastOperationReport = nil
        lastApplyMovedWindows = false
        lastPlacementUnresolvedCount = 0
        restoreForCurrentSetup(action: .restore)
    }

    /// Restore the best match for the current display configuration:
    /// most-recent user-saved profile first, auto-snapshot as fallback.
    func autoRestore() {
        cancelPendingRestore()
        lastOperationReport = nil
        lastApplyMovedWindows = false
        lastPlacementUnresolvedCount = 0
        // Stage Manager auto-arranges windows; restoring positions on top of it just
        // gets clobbered. Skip — user can still manually trigger restore from the menu.
        if WindowEnvironment.isStageManagerActive {
            Log.info("autoRestore skipped: Stage Manager is active")
            lastOperationReport = LayoutOperationReport(action: .autoRestore, outcome: .blocked(.stageManager))
            return
        }
        restoreForCurrentSetup(action: .autoRestore)
    }

    static func preferredProfile(in profiles: [LayoutProfile], matching signatures: Set<String>) -> LayoutProfile? {
        let matching = profiles.filter { signatures.contains($0.displaySignature) && $0.deletedAt == nil }
        if let saved = matching.filter({ $0.isAutoSnapshot != true }).max(by: { $0.capturedAt < $1.capturedAt }) {
            return saved
        }
        // Separate Macs can save different snapshot IDs for the same setup.
        // iCloud merges by ID, so array order says nothing about capture time.
        return matching.max {
            if $0.capturedAt != $1.capturedAt { return $0.capturedAt < $1.capturedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func restoreForCurrentSetup(action: LayoutOperationReport.Action) {
        let screenObjects = NSScreen.screens
        let sigs = Set(DisplayConfiguration.current(screens: screenObjects).matchingSignatures)
        let logAction = action == .autoRestore ? "autoRestore" : "manualRestore"
        if let p = Self.preferredProfile(in: profiles, matching: sigs) {
            let kind = p.isAutoSnapshot == true ? "auto-snapshot" : "user profile"
            Log.info("\(logAction) using \(kind) '\(p.name)' (\(p.windows.count) windows)")
            apply(profile: p, action: action)
        } else {
            Log.info("\(logAction): no profile for current display setup (\(sigs.first ?? "?"))")
            let blocker: LayoutOperationReport.Blocker = initialReadError != nil ? .storage
                : (screenObjects.isEmpty ? .noDisplays : .profileUnavailable)
            lastOperationReport = LayoutOperationReport(action: action, outcome: .blocked(blocker))
        }
    }

    @discardableResult
    func deleteProfile(id: UUID) -> Bool {
        var candidate = profiles
        // Tombstone instead of hard-delete so the deletion propagates via iCloud.
        // Keep deletion history while sync is paused so enabling it cannot resurrect a profile.
        if sync != nil {
            if let idx = candidate.firstIndex(where: { $0.id == id }) {
                candidate[idx].deletedAt = Date()
                candidate[idx].windows = []  // free up bytes; tombstone doesn't need data
            }
        } else {
            candidate.removeAll { $0.id == id }
        }
        return commit(candidate)
    }

    @discardableResult
    func renameProfile(id: UUID, to newName: String) -> Bool {
        var candidate = profiles
        guard let idx = candidate.firstIndex(where: { $0.id == id }) else { return false }
        candidate[idx].name = newName
        // Bump modifiedAt so the rename wins the merge race against the same id on another Mac
        // without disturbing capturedAt (which drives the age shown in the menu).
        candidate[idx].modifiedAt = Date()
        return commit(candidate)
    }

    func suggestedNameForNewLayout() -> String {
        // Find the next free number by scanning existing names, not by counting profiles.
        // Counting breaks when a middle layout is deleted: count=2 with profiles
        // ["Layout 1", "Layout 3"] would suggest "Layout 3" — colliding with the existing one.
        let existing = profilesForCurrentSetup().map(\.name)
        var n = 1
        let template: (Int) -> String = {
            L.s("Расположение \($0)", "Layout \($0)", "布局 \($0)")
        }
        while existing.contains(template(n)) { n += 1 }
        return template(n)
    }

    // MARK: - Capture

    private var excludedBundleIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "excludedApps") ?? [])
    }

    /// Max chars of window title we persist. Window titles often contain confidential
    /// data (email subjects, document paths, browser tabs). We only need enough to
    /// distinguish multiple windows of the same app — 64 chars is plenty.
    private static let maxTitleChars = SnapshotMatchPool.maxTitleChars

    /// Privacy mode. When true, captured layouts store empty window titles instead of
    /// the (truncated) live title. Restore matches by ordinal position within an app
    /// instead of by title — slightly less precise for multi-window apps, but the
    /// stored profile reveals nothing about your documents / tabs / emails.
    static let privacyHideTitlesPrefKey = "privacyHideTitles"
    private var privacyHideTitles: Bool {
        UserDefaults.standard.bool(forKey: Self.privacyHideTitlesPrefKey)
    }

    private struct CaptureResult {
        let windows: [WindowSnapshot]
        let available: Int
        let hadAXFailure: Bool

        /// Only windows AX actually enumerated can be counted as skipped.
        var skipped: Int { available - windows.count }
    }

    private func captureWindows(displays: DisplayLayout) -> CaptureResult {
        let screens = displays.axFrames
        Log.info("capture screens: \(DisplayConfiguration.diagnosticScreens(displays: displays))")
        let excluded = excludedBundleIDs
        var result: [WindowSnapshot] = []
        var regularApps = 0, excludedApps = 0, missingBundleID = 0, axFailures = 0
        var available = 0, minimized = 0, fullscreen = 0, unreadableFrames = 0, tooSmall = 0, outsideScreens = 0
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            regularApps += 1
            guard let bid = app.bundleIdentifier else { missingBundleID += 1; continue }
            guard !excluded.contains(bid) else { excludedApps += 1; continue }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            let enumeration = axWindows(of: axApp)
            guard let windows = enumeration.windows else {
                axFailures += 1
                Log.warn("capture app=\(bid) pid=\(app.processIdentifier): AX windows unavailable code=\(enumeration.error.rawValue) invalidValue=\(enumeration.error == .success)")
                continue
            }
            available += windows.count
            for window in windows {
                guard !isMinimized(window) else { minimized += 1; continue }
                guard !isFullscreen(window) else { fullscreen += 1; continue }
                guard let frame = axFrame(of: window) else { unreadableFrames += 1; continue }
                guard SnapshotMatchPool.isLargeEnough(frame.size) else { tooSmall += 1; continue }
                // Privacy mode: store empty title. Restore will match by ordinal
                // position within the app instead.
                let title = privacyHideTitles
                    ? ""
                    : String(axTitle(of: window).prefix(Self.maxTitleChars))
                // Pick the screen containing the window's CENTER, not the first intersecting one.
                // Stops a window straddling two monitors from being assigned to whichever screen
                // happens to be first in NSScreen.screens (order varies between launches).
                guard let idx = Geometry.screenIndex(for: frame, in: screens) else { outsideScreens += 1; continue }
                let screenFrame = screens[idx]
                result.append(WindowSnapshot(
                    bundleID: bid,
                    windowTitle: title,
                    frame: frame,
                    normalizedFrame: Geometry.normalize(frame, in: screenFrame),
                    screenIndex: idx
                ))
            }
        }
        let capturedByApp = Dictionary(grouping: result, by: \.bundleID)
            .map { "\($0.key):\($0.value.count)" }.sorted().joined(separator: ",")
        Log.info("captureWindows: axTrusted=\(AXIsProcessTrusted()) regularApps=\(regularApps) excludedApps=\(excludedApps) missingBundleID=\(missingBundleID) axFailures=\(axFailures) available=\(available) minimized=\(minimized) fullscreen=\(fullscreen) unreadableFrames=\(unreadableFrames) tooSmall=\(tooSmall) outsideScreens=\(outsideScreens) captured=\(result.count) byApp=[\(capturedByApp)]")
        return CaptureResult(windows: result, available: available,
                             hadAXFailure: axFailures > 0 || unreadableFrames > 0)
    }

    // MARK: - Apply

    /// A frame changed by more than one point between baseline and verification.
    /// This does not prove the window will remain there.
    private(set) var lastApplyMovedWindows = false

    /// Saved windows consumed by matching but skipped because their display could not be resolved.
    private(set) var lastPlacementUnresolvedCount = 0

    private func apply(profile: LayoutProfile, action: LayoutOperationReport.Action,
                       selectedIndices: IndexSet? = nil) {
        lastApplyMovedWindows = false
        lastPlacementUnresolvedCount = 0
        // Restoring requires AX. Without it AXUIElement* calls silently fail, the windows
        // don't move, but the caller flashes success — misleading. Bail explicitly.
        guard AXIsProcessTrusted() else {
            ErrorReporter.shared.record(.accessibilityDenied)
            Log.warn("apply: skipped — Accessibility permission not granted")
            lastOperationReport = LayoutOperationReport(action: action, outcome: .blocked(.accessibilityDenied))
            return
        }
        let displays = DisplayConfiguration.placementScreens()
        let currentScreens = displays.axFrames
        Log.info("apply screens: \(DisplayConfiguration.diagnosticScreens(displays: displays))")
        guard !currentScreens.isEmpty else {
            Log.warn("apply: skipped — no screens available")
            lastOperationReport = LayoutOperationReport(action: action, outcome: .blocked(.noDisplays))
            return
        }
        let selected = selectedIndices ?? IndexSet(integersIn: profile.windows.indices)
        let selectedWindows = selected.map { profile.windows[$0] }
        var operationCounts = RestoreOperationCounts(saved: selected.count)
        var targets: [(bundleID: String, logPrefix: String, window: RestoreFramePlan.Window)] = []
        let excluded = excludedBundleIDs
        let runningApps = NSWorkspace.shared.runningApplications
        let regularApps = runningApps.filter { $0.activationPolicy == .regular }
        let regularBundleIDs = Set(regularApps.compactMap(\.bundleIdentifier))
        let savedByApp = Dictionary(grouping: selectedWindows, by: \.bundleID)
        if profile.placementVersion == nil {
            Log.info("apply: legacy profile has no physical display identities; restoring only matching screen geometry; resave recommended")
        }
        var pool = SnapshotMatchPool(snapshots: profile.windows)
        var countsByApp = savedByApp.mapValues { RestoreAppCounts(saved: $0.count) }
        Log.info("apply: saved=\(selected.count) profileWindows=\(profile.windows.count) apps=\(savedByApp.count) screens=\(currentScreens.count)")
        for bid in savedByApp.keys.sorted() {
            let status: String?
            if excluded.contains(bid) {
                status = "excluded"
            } else if !regularBundleIDs.contains(bid) {
                status = runningApps.contains { $0.bundleIdentifier == bid } ? "notRegular" : "notRunning"
            } else {
                status = nil
            }
            if let status {
                Log.info("apply app=\(bid): status=\(status)")
            }
        }

        typealias Inspection = (enumeration: (windows: [AXUIElement]?, error: AXError),
                                candidates: [SnapshotMatchPool.Candidate]?)
        func inspect(_ app: NSRunningApplication) -> Inspection {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            let enumeration = axWindows(of: axApp)
            let candidates = enumeration.windows?.map { window -> SnapshotMatchPool.Candidate in
                if isMinimized(window) { return .minimized }
                if isFullscreen(window) { return .fullscreen }
                return .window(size: axSize(of: window), title: axTitle(of: window))
            }
            return (enumeration, candidates)
        }

        // Compare all processes of each selected app before moving a window.
        // Reuse the very same AX objects, so a second enumeration cannot change
        // the order between the check and the write. Full restores stay lazy.
        var inspected: [pid_t: Inspection] = [:]
        var ambiguous = IndexSet()
        if selected.count < profile.windows.count {
            let processes = Dictionary(grouping: regularApps, by: \.bundleIdentifier)
            for bid in savedByApp.keys where !excluded.contains(bid) {
                guard let apps = processes[bid] else { continue }
                let candidates = apps.map { app in
                    let result = inspect(app)
                    inspected[app.processIdentifier] = result
                    return result.candidates
                }
                let skipped = pool.ambiguousSelection(bundleID: bid, processes: candidates, selectedIndices: selected)
                if !skipped.isEmpty {
                    ambiguous.formUnion(skipped)
                    countsByApp[bid]?.ambiguous = skipped.count
                    Log.info("apply app=\(bid): ambiguousSelection=\(skipped.count)")
                }
            }
            operationCounts.ambiguous = ambiguous.count
        }
        for app in regularApps {
            guard let bid = app.bundleIdentifier, !excluded.contains(bid) else { continue }
            guard var counts = countsByApp[bid] else { continue }
            counts.processes += 1
            defer { countsByApp[bid] = counts }
            let (enumeration, candidates) = inspected[app.processIdentifier] ?? inspect(app)
            let matches = pool.matchProcessIndexed(bundleID: bid, windows: candidates)
            guard let windows = enumeration.windows else {
                counts.axWindowFailures += 1
                Log.warn("apply app=\(bid) pid=\(app.processIdentifier): status=axWindowsUnavailable code=\(enumeration.error.rawValue) invalidValue=\(enumeration.error == .success) sharedRemainingSaved=\(pool.remainingCount(for: bid, selectedIndices: selected))")
                continue
            }
            counts.available += windows.count
            for (windowIndex, pair) in zip(windows, matches).enumerated() {
                let (window, match) = pair
                let s: WindowSnapshot
                switch match.match {
                case .matched(let snapshot):
                    guard let index = match.snapshotIndex, selected.contains(index), !ambiguous.contains(index) else { continue }
                    s = snapshot
                case .minimized: counts.minimized += 1; continue
                case .fullscreen: counts.fullscreen += 1; continue
                case .tooSmall: counts.tooSmall += 1; continue
                case .titleMismatch: counts.titleMismatch += 1; continue
                case .noRemainingSaved: counts.noRemainingSaved += 1; continue
                }
                let placement: DisplayPlacement.Target
                switch DisplayPlacement.target(snapshot: s, profile: profile, current: displays) {
                case .success(let target): placement = target
                case .failure(let reason):
                    counts.placementUnresolved += 1
                    lastPlacementUnresolvedCount += 1
                    operationCounts.placementUnresolved += 1
                    Log.warn("apply app=\(bid) pid=\(app.processIdentifier) windowIndex=\(windowIndex): placementUnresolved=\(reason.rawValue) savedScreenIndex=\(s.screenIndex)")
                    continue
                }
                let prefix = "apply app=\(bid) pid=\(app.processIdentifier) windowIndex=\(windowIndex) savedScreenIndex=\(s.screenIndex) targetScreenIndex=\(placement.screenIndex) placement=\(placement.method)"
                targets.append((bid, prefix, frameWindow(window, app: app, target: placement.frame)))
            }
        }
        let finish: ([RestoreFrameResult]) -> Void = { [weak self] results in
            guard let self else { return }
            self.restoringAutomatically = false
            var hadAXFailure = false
            for (target, outcome) in zip(targets, results) {
                if outcome.setterFailed && outcome.verifiedTargetMatch != true { hadAXFailure = true }
                countsByApp[target.bundleID]?.record(outcome)
                operationCounts.record(outcome)
                if let before = outcome.before, let after = outcome.after,
                   !RestoreFrameResult.framesMatch(before, after) { self.lastApplyMovedWindows = true }
                Log.info("\(target.logPrefix): \(outcome.logDescription)")
            }
            // Saved/remaining totals belong to the bundle, not to each running process.
            for (bid, counts) in countsByApp.sorted(by: { $0.key < $1.key }) {
                let remaining = pool.remainingCount(for: bid, selectedIndices: selected)
                if counts.hasUnresolvedAXFailure(unconsumedSaved: remaining) { hadAXFailure = true }
                Log.info("apply app=\(bid) scope=bundle: \(counts.logDescription(unconsumedSaved: remaining))")
            }
            Log.info("apply complete: verifiedFrameChangeObserved=\(self.lastApplyMovedWindows) verified=\(operationCounts.confirmedAtTarget)/\(operationCounts.saved) placementUnresolved=\(operationCounts.placementUnresolved)")
            if !operationCounts.allAtTarget {
                if hadAXFailure { ErrorReporter.shared.record(.restoreAXFailed) }
                if hadAXFailure || (action != .autoRestore && operationCounts.placementUnresolved > 0) {
                    ErrorReporter.shared.record(.restoreIncomplete)
                }
            }
            self.lastOperationReport = LayoutOperationReport(
                action: action, outcome: selected.isEmpty ? .blocked(.noWindows) : .restored(operationCounts)
            )
        }
        guard !targets.isEmpty else { finish([]); return }
        restoringAutomatically = action == .autoRestore
        // A resize animation can mask a drag before our second read. Check
        // only the session counter, without installing an input event monitor.
        let dragCount = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDragged)
        framePlan.start(targets.map(\.window), isCurrent: { [weak self] in
            guard let self, AXIsProcessTrusted(), self.excludedBundleIDs == excluded,
                  action != .autoRestore || !WindowEnvironment.isStageManagerActive,
                  let current = self.profile(id: profile.id), Self.sameContent([current], [profile]) else {
                return false
            }
            let screens = DisplayConfiguration.placementScreens()
            return screens.appKitFrames == displays.appKitFrames && screens.identities == displays.identities
        }, allowDelayedMove: {
            !CGEventSource.buttonState(.combinedSessionState, button: .left)
                && CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDragged) == dragCount
        }) { [weak self] results in
            finish(results)
            self?.onRestoreVerified?()
        }
    }

    // MARK: - AX helpers

    private func axWindows(of app: AXUIElement) -> (windows: [AXUIElement]?, error: AXError) {
        var ref: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref)
        return (error == .success ? ref as? [AXUIElement] : nil, error)
    }

    private func axSize(of window: AXUIElement) -> CGSize? {
        var ref: CFTypeRef?
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &ref) == .success,
              let value = ref, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgSize, &size),
              size.width.isFinite, size.height.isFinite else { return nil }
        return size
    }

    private func axFrame(of window: AXUIElement) -> CGRect? {
        var ref: CFTypeRef?
        var pos = CGPoint.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &ref) == .success,
              let value = ref, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgPoint, &pos),
              let size = axSize(of: window) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    private func axTitle(of window: AXUIElement) -> String {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &ref)
        return (ref as? String) ?? ""
    }

    private func isMinimized(_ window: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &ref)
        return (ref as? Bool) == true
    }

    private func isFullscreen(_ window: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &ref)
        return (ref as? Bool) == true
    }

    private func frameWindow(_ window: AXUIElement, app: NSRunningApplication,
                             target: CGRect) -> RestoreFramePlan.Window {
        RestoreFramePlan.Window(target: target, read: { [weak self] in
            guard let self, !app.isTerminated, !self.isMinimized(window), !self.isFullscreen(window) else { return nil }
            return self.axFrame(of: window)
        }, resize: { size in
            var value = size
            guard let ax = AXValueCreate(.cgSize, &value) else { return nil }
            return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, ax).rawValue
        }, move: { point in
            var value = point
            guard let ax = AXValueCreate(.cgPoint, &value) else { return nil }
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, ax).rawValue
        })
    }

    // MARK: - Persistence

    @discardableResult
    private func commit(_ candidate: [LayoutProfile], syncAfterCommit: Bool = true) -> Bool {
        var refreshedProfiles: [LayoutProfile]?
        var readingProfiles = false
        do {
            if let initialReadError { throw initialReadError }
            try ProfileFileStore.withExclusiveAccess(to: storageURL) {
                readingProfiles = true
                let persisted = try ProfileFileStore.read(from: storageURL) ?? []
                readingProfiles = false
                guard Self.sameContent(profiles, persisted) else {
                    refreshedProfiles = persisted
                    throw ProfileFileStore.StoreError.changedOnDisk
                }
                try ProfileFileStore.write(candidate, to: storageURL, pretty: true)
            }
            profiles = candidate
            lastStorageError = nil
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
            if syncAfterCommit { enqueueSync(candidate) }
            return true
        } catch {
            // A stale instance is refreshed for a retry; it is not a failed disk
            // write. An initial read error was already recorded when loading.
            if initialReadError == nil,
               case .changedOnDisk? = error as? ProfileFileStore.StoreError {
                // Expected optimistic-concurrency conflict.
            } else if initialReadError == nil {
                if readingProfiles { ErrorReporter.shared.record(.profileReadFailed) }
                else { ErrorReporter.shared.record(.profileWriteFailed) }
            }
            lastStorageError = error
            if let refreshedProfiles {
                profiles = refreshedProfiles
                NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
            }
            Log.error("Local profile persistence failed: \(error)")
            NotificationCenter.default.post(name: Self.didEncounterErrorNotification, object: nil)
            return false
        }
    }

    private func enqueueSync(_ snapshot: [LayoutProfile]) {
        guard let sync, sync.enabled else { return }
        let generation = sync.syncGeneration
        sync.syncDispatchQueue.async { [weak self] in
            guard sync.enabled, sync.syncGeneration == generation else { return }
            let result = sync.mergeAndPush(localSnapshot: snapshot, expectedGeneration: generation)
            DispatchQueue.main.async { [weak self] in
                guard let self, sync.enabled, sync.syncGeneration == generation else { return }
                switch result {
                case .success(let merged):
                    self.lastSyncError = nil
                    self.adoptMergedProfiles(merged)
                case .failure(let error):
                    self.recordSyncError(error)
                }
                NotificationCenter.default.post(name: Self.didEncounterErrorNotification, object: nil)
            }
        }
    }

    private func recordSyncError(_ error: Error) {
        if case .superseded? = error as? iCloudSync.SyncError {
            // Changing sync settings deliberately cancels in-flight operations.
        } else {
            ErrorReporter.shared.record(.syncFailed)
        }
        lastSyncError = error
        Log.error("Profile sync failed: \(error)")
        NotificationCenter.default.post(name: Self.didEncounterErrorNotification, object: nil)
    }

    /// Re-merge with edits made locally while the cloud operation was queued.
    private func adoptMergedProfiles(_ incoming: [LayoutProfile]) {
        guard initialReadError == nil else { return }
        let merged = iCloudSync.merge(local: profiles, remote: incoming)
        if !Self.sameContent(merged, profiles) {
            commit(merged, syncAfterCommit: false)
        }
    }

    private func loadFromDisk() -> Bool {
        do {
            profiles = try ProfileFileStore.read(from: storageURL) ?? []
            return true
        } catch {
            ErrorReporter.shared.record(.profileReadFailed)
            initialReadError = error
            lastStorageError = error
            Log.error("Local profile load failed; preserving original file: \(error)")
            return false
        }
    }

    // MARK: - iCloud integration

    func mergeRemoteIntoLocal() {
        guard initialReadError == nil, let sync, sync.enabled else { return }
        switch sync.pullResult() {
        case .failure(let error):
            recordSyncError(error)
        case .success(let remote):
            lastSyncError = nil
            guard let remote else {
                // Sync may have missed a deletion while this Mac was offline.
                // Only a successful "missing" read may seed a new file. The
                // queued write will merge again if another Mac gets there first.
                if !profiles.isEmpty { enqueueSync(profiles) }
                return
            }
            let merged = iCloudSync.merge(local: profiles, remote: remote)
            let localContributed = !Self.sameContent(merged, remote)
            if !Self.sameContent(merged, profiles) {
                guard commit(merged, syncAfterCommit: false) else { return }
            }
            if localContributed { enqueueSync(profiles) }
        }
    }

    /// Compare persisted content, including geometry and metadata, without trapping on duplicate IDs.
    static func sameContent(_ a: [LayoutProfile], _ b: [LayoutProfile]) -> Bool {
        guard a.count == b.count,
              Set(a.map(\.id)).count == a.count,
              Set(b.map(\.id)).count == b.count else { return false }
        let lhs = a.sorted { $0.id.uuidString < $1.id.uuidString }
        let rhs = b.sorted { $0.id.uuidString < $1.id.uuidString }
        return zip(lhs, rhs).allSatisfy { left, right in
            guard let leftData = iCloudSync.canonicalProfileData(left),
                  let rightData = iCloudSync.canonicalProfileData(right) else { return false }
            return leftData == rightData
        }
    }

    /// Re-read and merge on the write queue; a startup snapshot must not overwrite a newer remote file.
    func kickPush() {
        guard initialReadError == nil else { return }
        enqueueSync(profiles)
    }

    fileprivate func subscribeToRemoteChanges() {
        NotificationCenter.default.addObserver(
            forName: iCloudSync.didChangeRemotelyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.mergeRemoteIntoLocal()
        }
        NotificationCenter.default.addObserver(
            forName: iCloudSync.didDisableNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.lastSyncError = nil
            NotificationCenter.default.post(name: Self.didEncounterErrorNotification, object: nil)
        }
        NotificationCenter.default.addObserver(
            forName: iCloudSync.didDeleteRemotelyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            // Re-push local state so the deletion doesn't strand other Macs without data.
            // Same path as kickPush — atomic mergeAndPush will recreate the iCloud file.
            self?.kickPush()
        }
    }

}
