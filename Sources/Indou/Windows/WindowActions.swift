import AppKit
import ApplicationServices
import IndouKit
import PrivateWindowServer

/// Performs window/app actions on the live AX elements. All AX mutations run on
/// the main actor; batch actions group by app so an app is asked to quit once.
@MainActor
enum WindowActions {
    private static let axMessagingTimeoutSeconds: Float = 0.5

    static func focus(_ window: LiveWindow, usePrivateFocus: Bool) {
        if window.state.isAppEntry {
            reopen(pid: window.state.pid)
            return
        }
        // Restore a minimized window before raising it.
        if window.state.isMinimized, let ax = window.axElement {
            AXUIElementSetMessagingTimeout(ax, axMessagingTimeoutSeconds)
            AXUIElementSetAttributeValue(ax, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        PreciseFocus.focus(
            windowID: window.state.id,
            pid: window.state.pid,
            axWindow: window.axElement,
            usePrivate: usePrivateFocus && !ChromiumCompatibility.requiresPublicWindowFocus(window.state.appBundleID)
        )
    }

    /// Brings a windowless app forward the way a Dock click does. A plain
    /// `NSRunningApplication.activate()` from a background app is ignored by the
    /// system, and the app has no window to raise.
    private static func reopen(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        guard let bundleURL = app.bundleURL else {
            app.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, error in
            guard let error else { return }
            Log.windows.error("reopen pid=\(pid) failed: \(String(describing: error))")
        }
    }

    static func close(_ window: LiveWindow) {
        guard let ax = window.axElement else { return }
        if window.state.isFullscreen {
            ax.setValue("AXFullScreen", false as CFBoolean)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                ax.axCloseButton?.perform(kAXPressAction as String)
            }
            return
        }
        ax.axCloseButton?.perform(kAXPressAction as String)
    }

    static func setMinimized(_ window: LiveWindow, _ minimized: Bool) {
        window.axElement?.setValue(kAXMinimizedAttribute as String, minimized as CFBoolean)
    }

    static func toggleMinimized(_ window: LiveWindow) {
        setMinimized(window, !window.state.isMinimized)
    }

    static func toggleFullscreen(_ window: LiveWindow) {
        window.axElement?.setValue("AXFullScreen", !window.state.isFullscreen as CFBoolean)
    }

    static func quitApp(pid: pid_t, force: Bool = false) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        if force { app.forceTerminate() } else { app.terminate() }
    }

    static func hideApp(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.hide()
    }

    // MARK: - Batch (drag-multiselect → right-click)

    static func closeAll(_ windows: [LiveWindow]) {
        runSerially(windows) { close($0) }
    }

    static func minimizeAll(_ windows: [LiveWindow]) {
        runSerially(windows) { setMinimized($0, true) }
    }

    /// Quits each distinct app once, even if several of its windows are selected.
    static func quitApps(_ windows: [LiveWindow]) {
        let pids = Set(windows.map { $0.state.pid })
        for pid in pids {
            quitApp(pid: pid)
        }
    }

    /// Spaces out AX commands so fullscreen-exit delays don't pile up and drop.
    private static func runSerially(_ windows: [LiveWindow], _ body: @escaping @MainActor (LiveWindow) -> Void) {
        for (offset, window) in windows.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(offset) * 0.08) {
                body(window)
            }
        }
    }
}
