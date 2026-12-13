import AppKit
import IndouKit
import PrivateWindowServer

/// Orchestrates the whole switcher: global key tap → session lifecycle →
/// enumerate + filter → overlay → navigate → commit/focus. Holds the live AX
/// elements and the MRU order; the pure decisions live in `IndouKit`.
@MainActor
final class SwitcherController {
    private static let commitConfirmationWindow: Duration = .seconds(1)
    private static let hoverMoveThreshold: CGFloat = 3
    private static let forceQuitGrace: Duration = .seconds(2)
    private static let finderBundleID = "com.apple.finder"
    private static let loggedWindowCount = 8

    private let store: PreferenceStore
    private let enumerator = WindowEnumerator()
    private let thumbnails = ThumbnailStore()
    private let resolver = WindowFilterResolver()
    private let model: SwitcherViewModel
    private let panel: SwitcherPanel
    private let backdrop = BackdropWindow()
    private let eventTap = EventTapController()

    private var liveByID: [WindowID: LiveWindow] = [:]
    private var sessionActive = false
    private var persistent = false
    private var windowsLoaded = false
    private var pendingSteps = 0
    private var pendingCommit = false
    private var activeProfile: ShortcutProfile?

    private var sessionGeneration = 0
    private var sessionOpenedAt = ContinuousClock.now

    private let focusTracker = WindowFocusTracker()
    private var focusHistory = FocusHistory()
    private var unconfirmedCommit: (id: WindowID, deadline: ContinuousClock.Instant)?
    private var hoverAnchor = CGPoint.zero
    private var closedWindowIDs: Set<WindowID> = []
    private var quitRequests: [pid_t: ContinuousClock.Instant] = [:]

    init(store: PreferenceStore) {
        self.store = store
        model = SwitcherViewModel(thumbnails: thumbnails)
        panel = SwitcherPanel(model: model)
        backdrop.onClick = { [weak self] in self?.closeSession(commit: false) }
        wireModel()
        wireEventTap()
    }

    func start() {
        eventTap.start()
        focusTracker.onWindowFocused = { [weak self] id in self?.recordObservedFocus(id) }
        focusTracker.start()
        // The CGEventTap is invalidated/disabled across sleep, display reconfig,
        // and fast user switching — recreate it on those events so the hotkey
        // keeps working after wake.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.closeSession(commit: false)
                    self?.restartEventTap()
                    self?.applyNativeCommandTab()
                    Log.hotkey.info("recovered event tap after system event")
                }
            }
        }
        applyNativeCommandTab()
    }

    var isEventTapRunning: Bool { eventTap.isRunning }
    func restartEventTap() { eventTap.stop(); eventTap.start() }

    /// While recording a shortcut in Settings, pass all keys through so the
    /// recorder field can capture them instead of triggering the switcher.
    /// Triggers and native ⌘Tab stay suspended until the recorded modifiers are
    /// released, so neither the Dock nor a key repeat can switch windows.
    var isRecordingShortcut = false {
        didSet {
            guard isRecordingShortcut != oldValue else { return }
            isAwaitingRecordedModifierRelease = !isRecordingShortcut && eventTap.isRunning &&
                !ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue)).triggerModifiers.isEmpty
            applyNativeCommandTab()
        }
    }

    private var isAwaitingRecordedModifierRelease = false
    private var isNativeCommandTabSuppressed = false

    private func finishRecordedModifierRelease() {
        isAwaitingRecordedModifierRelease = false
        applyNativeCommandTab()
    }

    // MARK: - Native ⌘Tab

    /// Apply the persisted "disable native ⌘Tab" setting, also suppressing it around shortcut recording.
    func applyNativeCommandTab() {
        let shouldSuppress = store.settings.advanced.disableNativeCmdTab || isRecordingShortcut || isAwaitingRecordedModifierRelease
        NativeHotkeyResolver.setNativeCommandTabEnabled(!shouldSuppress)
        isNativeCommandTabSuppressed = shouldSuppress
    }

    /// Live toggle from Settings: persist and apply immediately.
    func setDisableNativeCmdTab(_ disabled: Bool) {
        store.update { $0.advanced.disableNativeCmdTab = disabled }
        applyNativeCommandTab()
    }

    /// Re-enable the native switcher (call on quit so we never leave ⌘Tab off).
    func restoreNativeCommandTab() {
        guard isNativeCommandTabSuppressed else { return }
        NativeHotkeyResolver.setNativeCommandTabEnabled(true)
        isNativeCommandTabSuppressed = false
    }

    // MARK: - Event wiring

    private func wireEventTap() {
        eventTap.onKeyDown = { [weak self] modifiers, keyCode in
            self?.handleKeyDown(modifiers: modifiers, keyCode: keyCode) ?? false
        }
        eventTap.onFlagsChanged = { [weak self] modifiers in
            self?.handleFlagsChanged(modifiers)
        }
        eventTap.onReenabled = { [weak self] in
            self?.resyncModifiersAfterTapGap()
        }
    }

    private func wireModel() {
        model.onHover = { [weak self] index in
            guard let self, self.store.settings.input.mouseHoverEnabled else { return }
            let location = NSEvent.mouseLocation
            guard hypot(location.x - self.hoverAnchor.x, location.y - self.hoverAnchor.y) >= Self.hoverMoveThreshold else { return }
            self.hoverAnchor = location
            self.model.selectedIndex = index
        }
        model.onClick = { [weak self] index, additive in
            guard let self else { return }
            self.model.selectedIndex = index
            // Single mode (or a plain click): act immediately and dismiss. Multi
            // mode only: ⌘/⇧-click toggles the selection set.
            if additive, self.model.multiSelectEnabled {
                guard let id = self.model.selectedWindow?.id else { return }
                self.model.multiSelected.formSymmetricDifference([id])
            } else {
                self.commit()
            }
        }
        model.onCommit = { [weak self] in self?.commit() }
        model.onMarquee = { [weak self] ids in self?.model.multiSelected = ids }
        model.onContext = { [weak self] action, targets in self?.performContext(action, targets: targets) }
        model.onCloseWindow = { [weak self] id in self?.closeWindow(id) }
        model.onMinimizeWindow = { [weak self] id in self?.windowAction(id) { WindowActions.setMinimized($0, true) } }
        model.onFullscreenWindow = { [weak self] id in self?.windowAction(id) { WindowActions.toggleFullscreen($0) } }
    }

    // MARK: - Keyboard

    private func handleKeyDown(modifiers: ModifierFlags, keyCode: UInt16) -> Bool {
        if isRecordingShortcut { return false }
        if isAwaitingRecordedModifierRelease {
            if !modifiers.triggerModifiers.isEmpty { return true }
            finishRecordedModifierRelease()
        }
        if !sessionActive {
            guard let profile = ShortcutMatcher.firstMatch(in: store.settings.profiles, modifiers: modifiers, keyCode: keyCode) else {
                return false
            }
            if shouldYieldToNativeShortcut() { return false }
            openSession(profile: profile, reverse: ShortcutMatcher.isReverse(profile, modifiers: modifiers))
            return true
        }

        // Session is active — handle navigation / actions, swallow everything.
        guard let profile = activeProfile else { return true }

        if keyCode == profile.nextKey {
            advance(reverse: ShortcutMatcher.isReverse(profile, modifiers: modifiers))
            return true
        }

        switch keyCode {
        case KeyCode.escape:
            closeSession(commit: false)
        case KeyCode.return, KeyCode.enter:
            commit()
        case KeyCode.space:
            persistent.toggle()
        case KeyCode.arrowLeft where store.settings.input.arrowKeysEnabled:
            move(.left)
        case KeyCode.arrowRight where store.settings.input.arrowKeysEnabled:
            move(.right)
        case KeyCode.arrowUp where store.settings.input.arrowKeysEnabled:
            move(.up)
        case KeyCode.arrowDown where store.settings.input.arrowKeysEnabled:
            move(.down)
        case KeyCode.keyH where store.settings.input.vimKeysEnabled:
            move(.left)
        case KeyCode.keyL where store.settings.input.vimKeysEnabled:
            move(.right)
        case KeyCode.keyK where store.settings.input.vimKeysEnabled:
            move(.up)
        case KeyCode.keyJ where store.settings.input.vimKeysEnabled:
            move(.down)
        case KeyCode.w:
            if let selected = model.selectedWindow, let live = liveByID[selected.id] {
                close([live])
                refreshAfterAction()
            }
        case KeyCode.m:
            actionOnSelected { WindowActions.toggleMinimized($0) }
        case KeyCode.f:
            actionOnSelected { WindowActions.toggleFullscreen($0) }
        case KeyCode.q:
            if let pid = model.selectedWindow?.pid { requestQuit(pid: pid) }
            closeSession(commit: false)
        default:
            break
        }
        return true
    }

    private func handleFlagsChanged(_ modifiers: ModifierFlags) {
        if isAwaitingRecordedModifierRelease, modifiers.triggerModifiers.isEmpty {
            finishRecordedModifierRelease()
        }
        guard sessionActive, !persistent, let profile = activeProfile else { return }
        if ShortcutMatcher.holdReleased(profile, currentModifiers: modifiers) {
            Log.hotkey.info("hold released → commit")
            commit()
        }
    }

    /// While the tap was disabled its events went straight to the system, so a
    /// modifier release in that gap never reached `handleFlagsChanged`.
    private func resyncModifiersAfterTapGap() {
        handleFlagsChanged(ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue)))
    }

    // MARK: - Session lifecycle

    private func openSession(profile: ShortcutProfile, reverse: Bool) {
        sessionActive = true
        persistent = false
        windowsLoaded = false
        pendingCommit = false
        // New session id so a still-pending reload Task from a prior session bails
        // instead of clobbering this one's results.
        sessionGeneration += 1
        let generation = sessionGeneration
        sessionOpenedAt = .now
        // Opening already advances one step, like the classic alt-tab tap: forward
        // pre-selects the previous window (index 1 after MRU sort), reverse the last
        // (index count-1). Subsequent Tab presses advance from there.
        pendingSteps = reverse ? -1 : 1
        activeProfile = profile
        // Drop the previous session's snapshot so a pre-load commit can never act on
        // a stale window / dead AX element.
        model.windows = []
        model.selectedIndex = 0
        liveByID = [:]
        closedWindowIDs = []
        model.multiSelected = []
        model.searchQuery = ""
        thumbnails.cancelPendingCaptures()

        Task { await loadWindows(for: profile, preserveSelection: false, generation: generation) }
    }

    private func loadWindows(for profile: ShortcutProfile, preserveSelection: Bool, generation: Int) async {
        let snapshot = await enumerator.enumerate(includeBackgroundApps: store.settings.general.showBackgroundApps)

        guard sessionActive, generation == sessionGeneration else { return }
        let live = snapshot.windows
        let currentWindowID = resolveCurrentWindow(observed: snapshot.focusedWindowID)
        quitRequests = quitRequests.filter { request in live.contains { $0.state.pid == request.key } }
        if store.settings.appearance.showThumbnails {
            thumbnails.updateContent(enumerator.shareableWindows, keeping: Set(live.map { $0.state.id }))
        }

        liveByID = Dictionary(live.map { ($0.state.id, $0) }, uniquingKeysWith: { a, _ in a })
        IconProvider.shared.prune(keeping: Set(live.map { $0.state.pid }))

        let ranked = live.map { applyOrder(to: $0.state) }
        let context = FilterContext(
            activeAppPID: snapshot.frontmostPID,
            visibleSpaceIDs: store.settings.advanced.usePrivateSpaceAPIs ? SpaceQuery.visibleSpaceIDs() : [],
            switcherDisplayID: nil
        )
        let matcher = ExceptionMatcher(rules: store.settings.exceptions)
        let filtered = resolver.resolve(windows: ranked, criteria: profile.filter, context: context, matcher: matcher)

        model.appearance = store.settings.appearance
        model.animationEnabled = store.settings.animation.enabled && !reduceMotionActive()
        model.multiSelectEnabled = store.settings.input.multiSelectEnabled
        model.windows = filtered
        windowsLoaded = true

        let count = filtered.count
        guard count > 0 else { closeSession(commit: false); return }
        if preserveSelection {
            model.selectedIndex = min(max(0, model.selectedIndex), count - 1)
        } else {
            let windowCount = filtered.prefix { !$0.isAppEntry }.count
            model.selectedIndex = GridNavigator.initialIndex(
                count: windowCount > 0 ? windowCount : count,
                currentIndex: currentWindowID.flatMap { id in filtered.firstIndex { $0.id == id } },
                steps: pendingSteps
            )
        }

        let selectedIndex = model.selectedIndex
        Log.windows.info("session windows count=\(count) current=\(currentWindowID ?? 0) selected=\(selectedIndex) order=\(filtered.prefix(Self.loggedWindowCount).map(\.id).description, privacy: .public)")

        // The modifier was released before the list was ready — focus the resolved
        // selection now instead of dropping the switch.
        if pendingCommit {
            pendingCommit = false
            commit()
            return
        }

        if !preserveSelection {
            let remainingDelay = Duration.milliseconds(store.settings.animation.summonDelayMs) - (ContinuousClock.now - sessionOpenedAt)
            if remainingDelay > .zero {
                try? await Task.sleep(for: remainingDelay)
                guard sessionActive, generation == sessionGeneration else { return }
            }
        }

        layoutAndPresent(count: model.windows.count)
    }

    private func layoutAndPresent(count: Int) {
        let screen = resolveScreen()
        let (cell, columns, panelSize) = Layout.compute(
            count: count,
            size: store.settings.appearance.size,
            preferredColumns: store.settings.appearance.columns,
            manualHeight: store.settings.appearance.manualCellHeight,
            visible: screen.visibleFrame
        )
        model.cellSize = cell
        model.columns = columns
        hoverAnchor = NSEvent.mouseLocation
        backdrop.present()
        panel.present(on: screen, size: panelSize)
        guard store.settings.appearance.showThumbnails else { return }
        let captureMinimized = store.settings.advanced.captureMinimizedWindows
        let captureIDs = model.windows
            .filter { captureMinimized || !$0.isMinimized }
            .map(\.id)
        let selectedID = model.selectedWindow?.id
        let ids: [WindowID]
        if let selectedID, captureIDs.contains(selectedID) {
            ids = [selectedID] + captureIDs.filter { $0 != selectedID }
        } else {
            ids = captureIDs
        }
        let resolution = min(1.0, max(0.25, store.settings.advanced.thumbnailResolutionScale))
        thumbnails.requestThumbnails(
            for: ids,
            pointSize: CGSize(width: cell.width - DS.Spacing.md, height: cell.height - 44),
            scale: screen.backingScaleFactor * CGFloat(resolution)
        )
    }

    private func advance(reverse: Bool) {
        guard windowsLoaded else { pendingSteps += reverse ? -1 : 1; return }
        let count = model.windows.count
        guard count > 0 else { return }
        model.selectedIndex = reverse
            ? GridNavigator.previous(from: model.selectedIndex, count: count)
            : GridNavigator.next(from: model.selectedIndex, count: count)
    }

    private func move(_ direction: GridDirection) {
        guard windowsLoaded else { return }
        model.selectedIndex = GridNavigator.move(
            from: model.selectedIndex,
            direction,
            columns: model.columns,
            count: model.windows.count
        )
    }

    private func commit() {
        // Released before the window list finished loading: defer the focus until
        // loadWindows resolves the selection, mirroring advance()'s pendingSteps
        // buffering, instead of dropping the switch.
        guard windowsLoaded else { pendingCommit = true; return }
        guard let selected = model.selectedWindow, let live = liveByID[selected.id] else {
            let index = model.selectedIndex
            let count = model.windows.count
            Log.windows.error("commit: no selected window (index=\(index) count=\(count))")
            closeSession(commit: false)
            return
        }
        Log.windows.info("commit focus '\(selected.title)' (\(selected.appName)) wid=\(selected.id)")
        recordCommittedFocus(selected)
        focusAfterClosing(live)
    }

    @discardableResult
    private func closeSession(commit: Bool) -> [Task<Void, Never>] {
        guard sessionActive else { return [] }
        sessionActive = false
        persistent = false
        windowsLoaded = false
        pendingCommit = false
        // Invalidate any reload Task still in flight for this session.
        sessionGeneration += 1
        let captures = commit ? thumbnails.capturesToFinishBeforeFocus() : []
        if !commit { thumbnails.cancelPendingCaptures() }
        panel.dismiss()
        backdrop.dismiss()
        model.multiSelected = []
        return captures
    }

    private func focusAfterClosing(_ live: LiveWindow) {
        let captures = closeSession(commit: true)
        let focusGeneration = sessionGeneration
        let usePrivateFocus = store.settings.advanced.usePreciseFocus
        Task {
            for capture in captures { await capture.value }
            guard sessionGeneration == focusGeneration else { return }
            WindowActions.focus(live, usePrivateFocus: usePrivateFocus)
        }
    }

    // MARK: - Context (mouse) actions

    private func performContext(_ action: ContextAction, targets: [WindowID]) {
        let live = targets.compactMap { liveByID[$0] }
        switch action {
        case .focus:
            guard let target = live.first else { closeSession(commit: false); return }
            focusAfterClosing(target)
        case .close:
            close(live)
            refreshAfterAction()
        case .minimize:
            WindowActions.minimizeAll(live)
            refreshAfterAction()
        case .quitApp:
            for pid in Set(live.map(\.state.pid)) { requestQuit(pid: pid) }
            refreshAfterAction()
        }
    }

    private func actionOnSelected(_ body: (LiveWindow) -> Void) {
        guard let selected = model.selectedWindow, let live = liveByID[selected.id] else { return }
        body(live)
        refreshAfterAction()
    }

    private func closeWindow(_ id: WindowID) {
        guard let live = liveByID[id] else { return }
        close([live])
        refreshAfterAction()
    }

    /// Closes the given windows. An app stand-in has no window, so closing it
    /// quits the app; so does closing an app's last window when that setting is on.
    private func close(_ targets: [LiveWindow]) {
        closedWindowIDs.formUnion(targets.map(\.state.id))
        let quitting = targets.filter { $0.state.isAppEntry || isLastWindowClosed(of: $0.state) }
        let quittingPIDs = Set(quitting.map(\.state.pid))
        WindowActions.closeAll(targets.filter { !quittingPIDs.contains($0.state.pid) })
        for pid in quittingPIDs { requestQuit(pid: pid) }
    }

    private func isLastWindowClosed(of app: WindowState) -> Bool {
        guard store.settings.general.quitAppWhenLastWindowCloses, app.appBundleID != Self.finderBundleID else { return false }
        return !liveByID.values.contains {
            $0.state.pid == app.pid && !$0.state.isAppEntry && !closedWindowIDs.contains($0.state.id)
        }
    }

    /// Asks the app to quit. An app that ignored an earlier request and shows no
    /// window (so it cannot be waiting on a save prompt) is force-terminated.
    private func requestQuit(pid: pid_t) {
        let now = ContinuousClock.now
        let wasIgnored = quitRequests[pid].map { now - $0 >= Self.forceQuitGrace } ?? false
        let force = wasIgnored && !WindowStacking.hasOnScreenWindow(pid: pid)
        if !force { quitRequests[pid] = quitRequests[pid] ?? now }
        Log.windows.info("quit pid=\(pid) force=\(force)")
        WindowActions.quitApp(pid: pid, force: force)
    }

    private func windowAction(_ id: WindowID, _ body: (LiveWindow) -> Void) {
        guard let live = liveByID[id] else { return }
        body(live)
        refreshAfterAction()
    }

    private func refreshAfterAction() {
        guard sessionActive, let profile = activeProfile else { return }
        // Re-enumerate after a short delay so the closed/minimized window is gone,
        // keeping the current cursor position.
        let generation = sessionGeneration
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            await loadWindows(for: profile, preserveSelection: true, generation: generation)
        }
    }

    // MARK: - Ordering / helpers

    private func applyOrder(to state: WindowState) -> WindowState {
        var s = state
        s.lastFocusOrder = focusHistory.order(for: state.id)
        return s
    }

    /// A focus reported by the tracker. Until the window Indou just committed
    /// reports back, any other report is the previous activation arriving late.
    private func recordObservedFocus(_ id: WindowID) {
        if let commit = unconfirmedCommit, ContinuousClock.now < commit.deadline, id != commit.id { return }
        unconfirmedCommit = nil
        Log.windows.debug("focus observed wid=\(id)")
        focusHistory.record(id)
    }

    /// Ranks the committed window first right away so an immediate second
    /// trigger toggles back, before the system reports the focus change.
    private func recordCommittedFocus(_ window: WindowState) {
        guard !window.isAppEntry, focusHistory.mostRecent != window.id else {
            unconfirmedCommit = nil
            return
        }
        focusHistory.record(window.id)
        unconfirmedCommit = (window.id, ContinuousClock.now + Self.commitConfirmationWindow)
    }

    /// The window the user is on when the switcher opens. A commit that has not
    /// reported back yet wins over what the previous app still says; otherwise the
    /// observed window is ranked first in case its focus change was never seen.
    private func resolveCurrentWindow(observed: WindowID?) -> WindowID? {
        if let commit = unconfirmedCommit, ContinuousClock.now < commit.deadline { return commit.id }
        unconfirmedCommit = nil
        guard let observed else { return nil }
        focusHistory.record(observed)
        return observed
    }

    private func shouldYieldToNativeShortcut() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        let matcher = ExceptionMatcher(rules: store.settings.exceptions)
        return matcher.shouldIgnoreShortcut(bundleID: front.bundleIdentifier, isFullscreen: false)
    }

    private func resolveScreen() -> NSScreen {
        switch store.settings.general.showOnScreen {
        case .includingMouse:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        case .active:
            return NSScreen.main ?? NSScreen.screens[0]
        case .includingMenubar:
            return NSScreen.screens.first ?? NSScreen.screens[0]
        }
    }

    private func reduceMotionActive() -> Bool {
        store.settings.animation.respectReduceMotion &&
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}
