import Foundation

/// Per-window most-recently-used order. Every observed focus stamps the window
/// with a monotonically increasing counter; windows never seen focused report 0
/// and are ordered by the caller's fallback (stacking order).
public struct FocusHistory: Sendable, Equatable {
    private var counter = 0
    private var orders: [WindowID: Int] = [:]

    public init() {}

    /// The window that was focused last, if any focus was recorded.
    public private(set) var mostRecent: WindowID?

    /// Marks `id` as the most recently focused window. Recording the window that
    /// is already most recent changes nothing.
    public mutating func record(_ id: WindowID) {
        guard mostRecent != id else { return }
        counter += 1
        orders[id] = counter
        mostRecent = id
    }

    /// The MRU stamp for `id`; higher is more recent, 0 when never focused.
    public func order(for id: WindowID) -> Int {
        orders[id] ?? 0
    }
}
