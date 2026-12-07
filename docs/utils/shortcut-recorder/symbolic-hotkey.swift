import Foundation
import CoreGraphics
typealias SetFn = @convention(c) (Int32, Bool) -> CGError
typealias IsFn = @convention(c) (Int32) -> Bool
let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let setEnabled = unsafeBitCast(dlsym(h, "CGSSetSymbolicHotKeyEnabled")!, to: SetFn.self)
let isEnabled = unsafeBitCast(dlsym(h, "CGSIsSymbolicHotKeyEnabled")!, to: IsFn.self)
let mode = CommandLine.arguments.dropFirst().first ?? "query"
if mode == "enable" || mode == "disable" {
    _ = setEnabled(1, mode == "enable"); _ = setEnabled(2, mode == "enable")
}
print("hotkey1 enabled:", isEnabled(1))
if CommandLine.arguments.contains("post") {
    let src = CGEventSource(stateID: .hidSystemState)
    let cmdDown = CGEvent(keyboardEventSource: src, virtualKey: 55, keyDown: true)!
    cmdDown.flags = .maskCommand
    let tabDown = CGEvent(keyboardEventSource: src, virtualKey: 48, keyDown: true)!
    tabDown.flags = .maskCommand
    let tabUp = CGEvent(keyboardEventSource: src, virtualKey: 48, keyDown: false)!
    tabUp.flags = .maskCommand
    let cmdUp = CGEvent(keyboardEventSource: src, virtualKey: 55, keyDown: false)!
    cmdUp.flags = []
    for e in [cmdDown, tabDown, tabUp, cmdUp] { e.post(tap: .cghidEventTap); usleep(60_000) }
    print("posted cmd+tab")
}
