import AppKit
let pid = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)
var v: CFTypeRef?
AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v)
let wins = (v as? [AXUIElement]) ?? []
print("windows:", wins.count)
for w in wins {
    var b: CFTypeRef?
    if AXUIElementCopyAttributeValue(w, kAXCloseButtonAttribute as CFString, &b) == .success, let b {
        print("press close ->", AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString).rawValue)
    }
}
