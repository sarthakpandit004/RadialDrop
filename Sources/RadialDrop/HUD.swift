import AppKit

/// The small "Converting… / ✓ Saved" bubble that appears near the cursor.
final class HUD {
    static let shared = HUD()

    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var pendingHide: DispatchWorkItem?

    private init() {
        let frame = NSRect(x: 0, y: 0, width: 280, height: 44)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView(frame: frame)
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.frame = NSRect(x: 14, y: 14, width: 16, height: 16)

        label.frame = NSRect(x: 38, y: 13, width: 230, height: 18)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle

        background.addSubview(spinner)
        background.addSubview(label)
        panel.contentView = background
    }

    func showProgress(_ text: String) {
        pendingHide?.cancel()
        label.stringValue = text
        spinner.isHidden = false
        spinner.startAnimation(nil)
        moveToMouse()
        panel.orderFrontRegardless()
    }

    func finish(_ text: String) {
        pendingHide?.cancel()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        label.stringValue = text
        if !panel.isVisible { moveToMouse() }
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func moveToMouse() {
        let mouse = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: mouse.x - 140, y: mouse.y - 90))
    }
}
