import AppKit

let app = NSApplication.shared
let delegate = AppDelegate(
    options: .parse(CommandLine.arguments, env: ProcessInfo.processInfo.environment)
)
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
