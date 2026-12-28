import AppKit

/// The small progress / result capsule that appears near the cursor.
final class HUD {
    static let shared = HUD()

    var onCancel: (() -> Void)?

    private let panel: NSPanel
    private let background = NSView()
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let spinner = NSProgressIndicator()
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private var pendingHide: DispatchWorkItem?

    private init() {
        let frame = NSRect(x: 0, y: 0, width: 332, height: 46)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        background.frame = frame
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 1

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.frame = NSRect(x: 14, y: 15, width: 16, height: 16)

        icon.frame = NSRect(x: 14, y: 14, width: 18, height: 18)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.isHidden = true

        label.frame = NSRect(x: 40, y: 14, width: 200, height: 18)
        label.font = RD.font(13, .medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.textColor = RD.label

        cancelButton.bezelStyle = .inline
        cancelButton.isBordered = false
        cancelButton.font = RD.font(12, .semibold)
        cancelButton.contentTintColor = RD.ember
        cancelButton.frame = NSRect(x: 250, y: 11, width: 68, height: 24)
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        cancelButton.isHidden = true

        background.addSubview(spinner)
        background.addSubview(icon)
        background.addSubview(label)
        background.addSubview(cancelButton)
        panel.contentView = background
        refreshChrome()
        DistributedNotificationCenter.default.addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshChrome()
        }
    }

    func showProgress(_ text: String, cancellable: Bool = false) {
        pendingHide?.cancel()
        refreshChrome()
        label.stringValue = text
        spinner.isHidden = false
        spinner.startAnimation(nil)
        icon.isHidden = true
        cancelButton.isHidden = !cancellable
        label.frame.size.width = cancellable ? 200 : 276
        moveToMouse()
        panel.orderFrontRegardless()
    }

    func finish(_ text: String) {
        pendingHide?.cancel()
        refreshChrome()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        cancelButton.isHidden = true
        label.frame.size.width = 276

        let failed = text.hasPrefix("✕")
        let cleaned = text
            .replacingOccurrences(of: "✓ ", with: "")
            .replacingOccurrences(of: "✕ ", with: "")
        label.stringValue = cleaned
        icon.isHidden = false
        icon.image = NSImage(systemSymbolName: failed ? "xmark.circle.fill" : "checkmark.circle.fill",
                             accessibilityDescription: failed ? "Failed" : "Done")
        icon.contentTintColor = failed ? RD.ember : RD.olive

        if !panel.isVisible { moveToMouse() }
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    @objc private func cancelPressed() {
        onCancel?()
        label.stringValue = "Cancelling…"
        cancelButton.isHidden = true
    }

    private func refreshChrome() {
        background.effectiveAppearance.performAsCurrentDrawingAppearance {
            background.layer?.backgroundColor = RD.surface.cgColor
            background.layer?.borderColor = RD.hairline.cgColor
        }
        label.textColor = RD.label
    }

    private func moveToMouse() {
        let mouse = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: mouse.x - 166, y: mouse.y - 92))
    }
}
