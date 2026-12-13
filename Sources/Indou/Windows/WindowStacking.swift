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
}
