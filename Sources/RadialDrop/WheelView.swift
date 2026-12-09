import AppKit

/// Draws the radial menu and acts as a drop target.
///
/// Because this view registers for file drags, macOS sends it
/// draggingEntered / draggingUpdated / performDragOperation while the user
/// drags files over it — that's how "drop onto a slice" works.
final class WheelView: NSView {
    var onRun: ((WheelAction, [URL]) -> Void)?
    var onSwitchKind: ((WheelKind) -> Void)?
    var onCancel: (() -> Void)?

    private var kind: WheelKind = .convert
    private var actions: [WheelAction] = []
    private var files: [URL] = []
    private var highlighted: Int? {
        didSet {
            guard oldValue != highlighted else { return }
            needsDisplay = true
            requestEstimate()
        }
    }

    private var originalSize: Int64?
    private var estimates: [Int: Int64] = [:]    // slice index → predicted bytes
    private var estimating: Set<Int> = []
    private var generation = 0                  // bumps on reconfigure, so stale results are ignored

    private let innerRadius: CGFloat = 60
    private var outerRadius: CGFloat { bounds.width / 2 - 10 }
    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(kind: WheelKind, actions: [WheelAction], files: [URL]) {
        self.kind = kind
        self.actions = actions
        self.files = files
        generation += 1
        estimates = [:]
        estimating = []
        originalSize = files.count == 1 ? SizeEstimator.fileSize(files[0]) : nil
        highlighted = nil
        needsDisplay = true
    }

    // MARK: - Size preview

    private func requestEstimate() {
        guard let index = highlighted, files.count == 1,
              let estimate = actions[index].estimate,
              estimates[index] == nil, !estimating.contains(index) else { return }

        estimating.insert(index)
        let file = files[0]
        let requestGeneration = generation
        Task { [weak self] in
            // Heavy part off the main thread; the wheel stays smooth while it computes.
            let bytes = await Task.detached(priority: .userInitiated) { await estimate(file) }.value
            guard let self, self.generation == requestGeneration else { return }
            self.estimating.remove(index)
            if let bytes {
                self.estimates[index] = bytes
                self.needsDisplay = true
            }
        }
    }

    // MARK: - Geometry

    /// Angles are measured clockwise from 12 o'clock, so slice 0 starts at the top.
    private func sliceIndex(at point: CGPoint) -> Int? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard !actions.isEmpty, distance >= innerRadius, distance <= outerRadius + 30 else { return nil }

        var angle = atan2(dx, dy)
        if angle < 0 { angle += 2 * .pi }
        let sliceAngle = 2 * .pi / CGFloat(actions.count)
        return Int(angle / sliceAngle) % actions.count
    }

    private func slicePath(_ index: Int) -> NSBezierPath {
        // NSBezierPath uses degrees counter-clockwise from 3 o'clock, hence "90 -".
        let sliceDegrees = 360 / CGFloat(actions.count)
        let start = 90 - CGFloat(index) * sliceDegrees
        let end = start - sliceDegrees
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: outerRadius, startAngle: start, endAngle: end, clockwise: true)
        path.appendArc(withCenter: center, radius: innerRadius, startAngle: end, endAngle: start, clockwise: false)
        path.close()
        return path
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let disc = NSBezierPath(ovalIn: NSRect(
            x: center.x - outerRadius, y: center.y - outerRadius,
            width: outerRadius * 2, height: outerRadius * 2
        ))
        NSColor(white: 0.08, alpha: 0.88).setFill()
        disc.fill()

        for index in actions.indices {
            let path = slicePath(index)
            (index == highlighted ? kind.accentColor : NSColor(white: 0.18, alpha: 0.95)).setFill()
            path.fill()
            NSColor(white: 0, alpha: 0.6).setStroke()
            path.lineWidth = 2
            path.stroke()

            let midAngle = (CGFloat(index) + 0.5) * 2 * .pi / CGFloat(actions.count)
            let radius = (innerRadius + outerRadius) / 2
            let labelCenter = CGPoint(x: center.x + radius * sin(midAngle), y: center.y + radius * cos(midAngle))
            drawLabel(actions[index].title, symbol: actions[index].symbol, at: labelCenter)
        }

        drawCenter()
    }

    private func drawLabel(_ title: String, symbol: String, at point: CGPoint) {
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            let size = image.size
            image.draw(in: NSRect(x: point.x - size.width / 2, y: point.y + 2, width: size.width, height: size.height))
        }
        drawText(title, at: CGPoint(x: point.x, y: point.y - 9), size: 11, weight: .semibold)
    }

    private func drawCenter() {
        let hub = NSBezierPath(ovalIn: NSRect(
            x: center.x - innerRadius + 4, y: center.y - innerRadius + 4,
            width: (innerRadius - 4) * 2, height: (innerRadius - 4) * 2
        ))
        NSColor(white: 0.05, alpha: 0.95).setFill()
        hub.fill()

        if actions.isEmpty {
            drawText("No actions", at: CGPoint(x: center.x, y: center.y + 7), size: 12, weight: .bold)
            drawText("for this file", at: CGPoint(x: center.x, y: center.y - 9), size: 10, weight: .regular)
        } else if let index = highlighted {
            if let estimate = estimates[index] {
                drawText(actions[index].title, at: CGPoint(x: center.x, y: center.y + 16), size: 12, weight: .bold, color: kind.accentColor)
                let size = ByteCountFormatter.string(fromByteCount: estimate, countStyle: .file)
                drawText("≈ \(size)", at: CGPoint(x: center.x, y: center.y), size: 12, weight: .semibold)
                if let originalSize, originalSize > 0 {
                    let change = Double(estimate - originalSize) / Double(originalSize) * 100
                    let text = abs(change) < 1 ? "same size" : String(format: "%+.0f%%", change)
                    drawText(text, at: CGPoint(x: center.x, y: center.y - 16), size: 11, weight: .bold,
                             color: change <= 0 ? .systemGreen : .systemRed)
                }
            } else {
                drawText(actions[index].title, at: center, size: 12, weight: .bold, color: kind.accentColor)
            }
        } else {
            drawText(kind.title, at: CGPoint(x: center.x, y: center.y + 7), size: 13, weight: .bold, color: kind.accentColor)
            let count = files.count == 1 ? "1 file" : "\(files.count) files"
            drawText(count, at: CGPoint(x: center.x, y: center.y - 9), size: 10, weight: .regular)
        }
    }

    private func drawText(_ text: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor = .white) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
        ])
        let textSize = string.size()
        string.draw(at: CGPoint(x: point.x - textSize.width / 2, y: point.y - textSize.height / 2))
    }

    // MARK: - Drop target

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { trackDrag(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { trackDrag(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = nil }

    private func trackDrag(_ sender: NSDraggingInfo) -> NSDragOperation {
        highlighted = sliceIndex(at: convert(sender.draggingLocation, from: nil))
        guard highlighted != nil else { return [] }  // center = cancel
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .generic, .link].first { allowed.contains($0) } ?? .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        runHighlighted()
    }

    @discardableResult
    private func runHighlighted() -> Bool {
        guard let index = highlighted else { return false }
        highlighted = nil
        onRun?(actions[index], files)
        return true
    }

    // MARK: - Keyboard mode

    private var previousFlags: NSEvent.ModifierFlags = []
    private static let wheelFlags = Settings.allModifierFlags

    override var acceptsFirstResponder: Bool { true }

    func highlightFirst() {
        highlighted = actions.isEmpty ? nil : 0
    }

    /// Remember which modifiers are already held (from the hotkey itself),
    /// so releasing them isn't mistaken for a tap.
    func prepareForKeyboard() {
        highlightFirst()
        previousFlags = NSEvent.modifierFlags.intersection(Self.wheelFlags)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 124, 125: moveHighlight(by: 1)    // → ↓  clockwise
        case 123, 126: moveHighlight(by: -1)   // ← ↑  counter-clockwise
        case 36, 76: runHighlighted()          // Return, Enter
        case 53: onCancel?()                   // Escape
        default:
            if let number = Int(event.charactersIgnoringModifiers ?? ""), number >= 1, number <= actions.count {
                highlighted = number - 1
                runHighlighted()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private func moveHighlight(by step: Int) {
        guard !actions.isEmpty else { return }
        let count = actions.count
        let current = highlighted ?? (step > 0 ? -1 : 0)
        highlighted = (current + step + count) % count
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.wheelFlags)
        let newlyPressed = flags.subtracting(previousFlags)
        previousFlags = flags

        if let kind = Settings.shared.wheelKind(forNewlyPressed: newlyPressed) {
            onSwitchKind?(kind)
        }
    }

    // MARK: - Mouse (keyboard mode also supports hover + click)

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        highlighted = sliceIndex(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        if let index = sliceIndex(at: convert(event.locationInWindow, from: nil)) {
            highlighted = index
            runHighlighted()
        } else {
            onCancel?()
        }
    }
}
