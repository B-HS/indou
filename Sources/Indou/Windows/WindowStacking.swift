import CoreGraphics
import IndouKit

/// The window server's on-screen stacking order for normal-level windows. Used
/// to order windows whose focus was never observed and to find an app's front
/// window when Accessibility cannot report it.
enum WindowStacking {
    struct Entry: Sendable {
        let id: WindowID
        let pid: pid_t
    }

    private static let normalWindowLayer = 0
    private static let modalPanelWindowLayer = 8
    private static let minimumVisibleSide: CGFloat = 50

    /// Normal-level on-screen windows, frontmost first.
    nonisolated static func onScreenFrontToBack() -> [Entry] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windows.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == normalWindowLayer,
                  let id = info[kCGWindowNumber as String] as? WindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t else { return nil }
            return Entry(id: id, pid: pid)
        }
    }

    /// Whether `pid` shows a window a person could be looking at or answering:
    /// anything from normal up to modal-panel level, so alerts count and menu bar
    /// items do not.
    nonisolated static func hasOnScreenWindow(pid: pid_t) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, (normalWindowLayer ... modalPanelWindowLayer).contains(layer),
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return (bounds["Width"] ?? 0) >= minimumVisibleSide && (bounds["Height"] ?? 0) >= minimumVisibleSide
        }
    }
}
