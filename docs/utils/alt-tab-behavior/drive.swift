import CoreGraphics
import Foundation

let source = CGEventSource(stateID: .hidSystemState)
let optionKey: CGKeyCode = 58
let tabKey: CGKeyCode = 48
let escapeKey: CGKeyCode = 53
let wKey: CGKeyCode = 13

func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
    event.flags = flags
    event.post(tap: .cghidEventTap)
}

func wait(_ milliseconds: UInt32) { usleep(milliseconds * 1000) }

func press(_ code: CGKeyCode, heldFor milliseconds: UInt32 = 20) {
    post(code, down: true, flags: .maskAlternate)
    wait(milliseconds)
    post(code, down: false, flags: .maskAlternate)
}

func moveMouse(to point: CGPoint) {
    guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { return }
    event.post(tap: .cghidEventTap)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let mode = arguments.first ?? "tap"
let count = arguments.count > 1 ? Int(arguments[1]) ?? 1 : 1

post(optionKey, down: true, flags: .maskAlternate)
wait(40)
switch mode {
case "tap":
    for _ in 0 ..< count { press(tabKey); wait(30) }
case "hold":
    press(tabKey)
    wait(UInt32(count))
case "close":
    press(tabKey)
    wait(450)
    press(wKey)
    wait(700)
    press(escapeKey)
case "forcequit":
    press(tabKey)
    wait(500)
    for _ in 0 ..< 2 {
        post(tabKey, down: true, flags: [.maskAlternate, .maskShift])
        wait(20)
        post(tabKey, down: false, flags: [.maskAlternate, .maskShift])
        wait(60)
    }
    wait(250)
    press(wKey)
    wait(2600)
    press(wKey)
    wait(900)
    press(escapeKey)
case "hover":
    let original = CGEvent(source: nil)?.location ?? .zero
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    CGWarpMouseCursorPosition(center)
    wait(150)
    press(tabKey)
    wait(900)
    print("phase: stationary done")
    for step in 1 ... 8 {
        moveMouse(to: CGPoint(x: center.x - CGFloat(step) * 30, y: center.y))
        wait(25)
    }
    wait(500)
    press(escapeKey)
    wait(60)
    CGWarpMouseCursorPosition(original)
default:
    break
}
wait(30)
post(optionKey, down: false, flags: [])
print("posted", mode, count)
