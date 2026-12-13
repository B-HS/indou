import AppKit
func spin(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func front() -> String { let a = NSWorkspace.shared.frontmostApplication; return "\(a?.localizedName ?? "-")(\(a?.processIdentifier ?? 0))" }
let args = CommandLine.arguments
let pid = pid_t(args[1])!
let mode = args[2]
guard let app = NSRunningApplication(processIdentifier: pid) else { print("no app"); exit(1) }
spin(0.2)
print("before:", front())
switch mode {
case "activate":
    print("activate() ->", app.activate())
case "activateAll":
    print("activate(allWindows) ->", app.activate(options: [.activateAllWindows]))
case "open":
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.openApplication(at: app.bundleURL!, configuration: config) { _, error in print("open error:", String(describing: error)) }
case "hide":
    print("hide() ->", app.hide())
case "force":
    print("forceTerminate() ->", app.forceTerminate())
case "state":
    break
case "terminate":
    print("terminate() ->", app.terminate())
default: break
}
spin(1.0)
print("after:", front(), "| target hidden=\(app.isHidden) terminated=\(app.isTerminated)")
