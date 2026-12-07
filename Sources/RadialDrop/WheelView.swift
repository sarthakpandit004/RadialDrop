import AppKit

/// Draws the radial menu and acts as a drop target.
///
/// Because this view registers for file drags, macOS sends it
/// draggingEntered / draggingUpdated / performDragOperation while the user
/// drags files over it — that's how "drop onto a slice" works.
final class WheelView: NSView {
    var onDrop: ((WheelAction, [URL]) -> Void)?

    private var kind: WheelKind = .convert
    private var actions: [WheelAction] = []
    private var files: [URL] = []
    private var highlighted: Int? {
        didSet { if oldValue != highlighted { needsDisplay = true } }
    }

    private let innerRadius: CGFloat = 55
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
        highlighted = nil
        needsDisplay = true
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
            drawText(actions[index].title, at: center, size: 12, weight: .bold, color: kind.accentColor)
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
        guard let index = highlighted else { return false }
        onDrop?(actions[index], files)
        highlighted = nil
        return true
    }
}
