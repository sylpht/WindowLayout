import AppKit

if let status = UpdateInstaller.runIfRequested() { exit(status) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
