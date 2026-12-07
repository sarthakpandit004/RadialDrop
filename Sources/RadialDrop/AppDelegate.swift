import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let dragMonitor = DragMonitor()
    private let wheel = WheelController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarIcon()

        dragMonitor.onModifierTap = { [weak self] kind, files in
            self?.wheel.show(kind: kind, files: files, at: NSEvent.mouseLocation)
        }
        dragMonitor.onDragEnded = { [weak self] in
            self?.wheel.hideSoon()
        }
        dragMonitor.start()
    }

    private func setUpMenuBarIcon() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: "RadialDrop")

        let menu = NSMenu()
        menu.addItem(withTitle: "RadialDrop is running", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Drag a file, then tap ⇧ Shift, ⌘ Command or ⌃ Control", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit RadialDrop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }
}
