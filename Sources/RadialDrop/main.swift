import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// .accessory = no Dock icon, no main menu; we live in the menu bar.
app.setActivationPolicy(.accessory)
app.run()
