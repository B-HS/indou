import CoreGraphics
import Foundation
let ids = Set(CommandLine.arguments.dropFirst().compactMap { UInt32($0) })
let all = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
let onscreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
let rank = Dictionary(onscreen.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.enumerated().map { (($1[kCGWindowNumber as String] as? UInt32) ?? 0, $0) }, uniquingKeysWith: { a, _ in a })
for info in all {
    guard let id = info[kCGWindowNumber as String] as? UInt32, ids.isEmpty ? rank[id] != nil : ids.contains(id) else { continue }
    print(id, info[kCGWindowOwnerName as String] ?? "-", "pid=\(info[kCGWindowOwnerPID as String] ?? 0)", "zrank=\(rank[id].map(String.init) ?? "-")")
}
