import AppKit

/// "Float": a small always-on-top window holding files you can drag out later.
final class FloatingFileWindow: NSPanel {
    /// Windows must be kept alive somewhere, or they disappear immediately.
    private static var openWindows: [FloatingFileWindow] = []

    static func show(_ files: [URL]) {
        let window = FloatingFileWindow(files: files)
        openWindows.append(window)
        window.orderFrontRegardless()
    }

    private init(files: [URL]) {
        let size = NSSize(width: 120, height: 130)
        let mouse = NSEvent.mouseLocation
        super.init(
            contentRect: NSRect(origin: NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = FloatingFileView(files: files, frame: NSRect(origin: .zero, size: size)) { [weak self] in
            self?.closeFloat()
        }
    }

    private func closeFloat() {
        orderOut(nil)
        Self.openWindows.removeAll { $0 === self }
    }
}

/// Drag the icon to drag the files out; drag anywhere else to move the window.
/// Double-click opens the files, the × closes it.
private final class FloatingFileView: NSView, NSDraggingSource {
    private let files: [URL]
    private let onClose: () -> Void
    private let iconRect = NSRect(x: 28, y: 40, width: 64, height: 64)
    private let closeRect = NSRect(x: 98, y: 108, width: 18, height: 18)
    private var pendingFileDrag: NSEvent?

    init(files: [URL], frame: NSRect, onClose: @escaping () -> Void) {
        self.files = files
        self.onClose = onClose
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
        NSColor.windowBackgroundColor.withAlphaComponent(0.95).setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.stroke()

        NSWorkspace.shared.icon(forFile: files[0].path).draw(in: iconRect)

        if files.count > 1 {
            let badge = NSRect(x: iconRect.maxX - 14, y: iconRect.maxY - 14, width: 22, height: 22)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: badge).fill()
            drawText("\(files.count)", in: badge.offsetBy(dx: 0, dy: -4), size: 11, weight: .bold, color: .white)
        }

        let name = files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
        drawText(name, in: NSRect(x: 6, y: 12, width: bounds.width - 12, height: 18), size: 11, weight: .medium, color: .labelColor)

        let closeConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")?
            .withSymbolConfiguration(closeConfig)?
            .draw(in: closeRect)
    }

    private func drawText(_ text: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]).draw(in: rect)
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pendingFileDrag = nil

        if closeRect.insetBy(dx: -4, dy: -4).contains(point) {
            onClose()
        } else if event.clickCount == 2 {
            files.forEach { NSWorkspace.shared.open($0) }
        } else if iconRect.insetBy(dx: -8, dy: -8).contains(point) {
            pendingFileDrag = event  // becomes a file drag once the mouse moves
        } else {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let mouseDown = pendingFileDrag else { return }
        pendingFileDrag = nil

        let items = files.enumerated().map { index, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(index) * 4
            item.setDraggingFrame(iconRect.offsetBy(dx: offset, dy: -offset), contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        beginDraggingSession(with: items, event: mouseDown, source: self)
    }

    // MARK: - Drag source

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }

    /// If Finder moved the files elsewhere, this float now points at nothing.
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation == .move { onClose() }
    }
}
