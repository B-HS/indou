import Foundation
import CoreGraphics
let src = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags, autorepeat: Bool = false) {
    let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)!
    e.flags = flags
    if autorepeat { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
    e.post(tap: .cghidEventTap)
}
func ms(_ v: UInt32) { usleep(v * 1000) }
let mode = CommandLine.arguments.dropFirst().first ?? "quick"
key(55, true, .maskCommand); ms(150)
key(48, true, .maskCommand); ms(120)
if mode == "repeat" {
    for _ in 0..<4 { key(48, true, .maskCommand, autorepeat: true); ms(40) }
}
key(48, false, .maskCommand); ms(200)
key(55, false, []); ms(50)
print("posted", mode)
