import AppKit
import ApplicationServices
import IndouKit
import PrivateWindowServer

/// Reports every window the user focuses, however the focus changed: a click, a
/// Dock or native ⌘Tab switch, ⌘`, or Indou itself. Each regular app gets an
/// `AXObserver` for focused/main-window changes; app activations are resolved to
/// the app's focused window. Feeds the switcher's most-recently-used order.
@MainActor
final class WindowFocusTracker {
    var onWindowFocused: ((WindowID) -> Void)?

    private struct ObserverBox: @unchecked Sendable {
        let observer: AXObserver
    }

    private struct TrackerPointer: @unchecked Sendable {
        let raw: UnsafeMutableRawPointer
    }

    private nonisolated static let axMessagingTimeoutSeconds: Float = 0.5
    private nonisolated static let registrationAttempts = 10
    private nonisolated static let registrationRetryDelay: Duration = .seconds(1)
    private nonisolated static let notifications = [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var observers: [pid_t: AXObserver] = [:]
    private var registering: Set<pid_t> = []
    private var workspaceObservers: [NSObjectProtocol] = []

    func start() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let pid = Self.pid(from: note) else { return }
                MainActor.assumeIsolated { self?.observe(pid) }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let pid = Self.pid(from: note) else { return }
                MainActor.assumeIsolated { self?.stopObserving(pid) }
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let pid = Self.pid(from: note) else { return }
                MainActor.assumeIsolated {
                    self?.observe(pid)
                    self?.reportFocusedWindow(of: pid)
                }
            },
        ]
        for app in NSWorkspace.shared.runningApplications {
            observe(app.processIdentifier)
        }
        if let frontmost = Self.frontmostPID() {
            reportFocusedWindow(of: frontmost)
        }
    }

    /// The frontmost app's pid, preferring the window server's immediate answer
    /// over `NSWorkspace`, which lags behind a focus switch.
    nonisolated static func frontmostPID() -> pid_t? {
        WindowServerInfo.frontmostPID() ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    /// The window ids `pid` reports as focused and main, in that order.
    nonisolated static func focusedWindowIDs(of pid: pid_t) -> [WindowID] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axMessagingTimeoutSeconds)
        return [kAXFocusedWindowAttribute, kAXMainWindowAttribute].compactMap { attribute in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return WindowServerInfo.windowID(for: value as! AXUIElement)
        }
    }

    private nonisolated static func pid(from note: Notification) -> pid_t? {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
    }

    /// Registration finishes some time after launch, so a window the app focused
    /// in the meantime is reported once the observer is in place.
    private func observe(_ pid: pid_t) {
        guard pid != ownPID, observers[pid] == nil, !registering.contains(pid) else { return }
        guard NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular else { return }
        registering.insert(pid)
        let tracker = TrackerPointer(raw: Unmanaged.passUnretained(self).toOpaque())
        Task {
            let box = await Self.makeObserver(pid: pid, tracker: tracker)
            registering.remove(pid)
            guard let box else { return }
            guard NSRunningApplication(processIdentifier: pid)?.isTerminated == false else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(box.observer), .commonModes)
            observers[pid] = box.observer
            reportFocusedWindow(of: pid)
        }
    }

    private func stopObserving(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// A just-launched app answers `.cannotComplete` until its Accessibility
    /// server is up, so registration retries off the main actor.
    private nonisolated static func makeObserver(pid: pid_t, tracker: TrackerPointer) async -> ObserverBox? {
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axMessagingTimeoutSeconds)

        for _ in 0 ..< registrationAttempts {
            let results = notifications.map { AXObserverAddNotification(observer, app, $0 as CFString, tracker.raw) }
            if results.contains(where: { $0 == .success || $0 == .notificationAlreadyRegistered }) {
                return ObserverBox(observer: observer)
            }
            guard results.contains(.cannotComplete), kill(pid, 0) == 0 else { return nil }
            try? await Task.sleep(for: registrationRetryDelay)
        }
        return nil
    }

    /// The observer's run loop source is attached to the main run loop, so this
    /// fires on the main thread.
    private nonisolated static let callback: AXObserverCallback = { _, element, _, refcon in
        guard let refcon else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return }
        AXUIElementSetMessagingTimeout(element, axMessagingTimeoutSeconds)
        guard let windowID = WindowServerInfo.windowID(for: element) else { return }
        let tracker = Unmanaged<WindowFocusTracker>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated { tracker.report(windowID, from: pid) }
    }

    /// A background app can change its main window without the user focusing it,
    /// so only the frontmost app's changes count.
    private func report(_ windowID: WindowID, from pid: pid_t) {
        guard pid == Self.frontmostPID() else { return }
        onWindowFocused?(windowID)
    }

    private func reportFocusedWindow(of pid: pid_t) {
        guard pid != ownPID else { return }
        Task {
            let windowID = await Self.resolveFocusedWindow(of: pid)
            guard let windowID else { return }
            report(windowID, from: pid)
        }
    }

    private nonisolated static func resolveFocusedWindow(of pid: pid_t) async -> WindowID? {
        focusedWindowIDs(of: pid).first ?? WindowStacking.onScreenFrontToBack().first { $0.pid == pid }?.id
    }
}
