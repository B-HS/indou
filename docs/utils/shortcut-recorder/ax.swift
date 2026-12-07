import AppKit
import ApplicationServices

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}
func label(_ e: AXUIElement) -> String {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { attr(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " | ")
}
func walk(_ e: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Void) {
    visit(e, depth)
    for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1, visit) }
}
func click(_ p: CGPoint) {
    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(80_000)
    }
}
let args = Array(CommandLine.arguments.dropFirst())
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.hyunseokbyun.indou").first else { print("no indou"); exit(1) }
let ax = AXUIElementCreateApplication(app.processIdentifier)
let windows = (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? []
guard let win = windows.first(where: { (attr($0, kAXTitleAttribute) as? String) == "Indou" }) ?? windows.first else { print("no window"); exit(1) }
switch args.first {
case "dump":
    walk(win, 0) { e, d in
        let role = attr(e, kAXRoleAttribute) as? String ?? "?"
        let l = label(e)
        if !l.isEmpty || role == "AXButton" { print(String(repeating: " ", count: d) + role + " [" + l + "] " + (frame(e).map { "\($0)" } ?? "")) }
    }
case "click":
    let target = args[1]
    let index = args.count > 2 ? Int(args[2])! : 0
    var hits: [AXUIElement] = []
    walk(win, 0) { e, _ in if label(e) == target { hits.append(e) } }
    guard index < hits.count, let f = frame(hits[index]) else { print("not found", target, hits.count); exit(1) }
    let point = CGPoint(x: f.midX, y: f.midY)
    var hit: AXUIElement?
    var hitPID: pid_t = 0
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
          let hit, AXUIElementGetPid(hit, &hitPID) == .success, hitPID == app.processIdentifier else {
        print("abort: point not on frontmost Indou window"); exit(2)
    }
    click(point); print("clicked", target, index, f)
default: print("usage")
}
