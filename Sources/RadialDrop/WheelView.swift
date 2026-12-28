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
    private var hint: String?
    private var keyboardMode = false
    private var dropTargeting = false
    private var highlighted: Int? {
        didSet {
            guard oldValue != highlighted else { return }
            needsDisplay = true
            requestEstimate()
        }
    }

    private var originalSize: Int64?
    private var estimates: [Int: Int64] = [:]
    private var estimating: Set<Int> = []
    private var generation = 0

    private let hubRadius: CGFloat = 78
    private var housingRadius: CGFloat { bounds.width / 2 - 10 }
    private var outerRadius: CGFloat { housingRadius - 11 }
    private var innerRadius: CGFloat { hubRadius + 10 }
    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    /// Short format names still fit at nine or ten slices; longer edit titles do not.
    private var showsSliceLabels: Bool {
        if actions.count <= 8 { return true }
        if actions.count <= 10 { return actions.allSatisfy { $0.title.count <= 8 } }
        return false
    }
    private var compactLabels: Bool { actions.count > 6 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        syncLayerGeometry()
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        syncLayerGeometry()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncLayerGeometry()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // AppKit can rebuild the backing layer here and restore the default
        // anchor point, which would leave the wheel shifted by half its size.
        syncLayerGeometry()
        needsDisplay = true
    }

    /// Keep the appear-scale animation centred on the wheel.
    /// Anchor and position must be set together: changing only one shifts the view.
    private func syncLayerGeometry() {
        guard let layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func configure(kind: WheelKind, actions: [WheelAction], files: [URL], hint: String? = nil, keyboardMode: Bool = false) {
        let switched = self.kind != kind && !self.actions.isEmpty
        self.kind = kind
        self.actions = actions
        self.files = files
        self.hint = hint
        self.keyboardMode = keyboardMode
        dropTargeting = false
        generation += 1
        estimates = [:]
        estimating = []
        originalSize = files.count == 1 ? SizeEstimator.fileSize(files[0]) : nil
        highlighted = nil
        needsDisplay = true
        if switched { playKindChange() }
    }

    func playAppear() {
        syncLayerGeometry()
        guard !RD.reduceMotion else {
            alphaValue = 1
            layer?.transform = CATransform3DIdentity
            return
        }
        alphaValue = 0
        layer?.transform = CATransform3DMakeScale(0.96, 0.96, 1)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = RD.appearDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.96
        scale.toValue = 1
        scale.duration = RD.appearDuration
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(scale, forKey: "appear")
        layer?.transform = CATransform3DIdentity
    }

    private func playKindChange() {
        guard !RD.reduceMotion else { return }
        alphaValue = 0.78
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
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

    private func sliceIndex(at point: CGPoint) -> Int? {
        WheelGeometry.sliceIndex(at: point, center: center, count: actions.count,
                                 inner: innerRadius, outer: housingRadius)
    }

    private func segmentPath(_ index: Int, selected: Bool) -> NSBezierPath {
        let outset: CGFloat = selected ? 2.5 : 0
        return WheelGeometry.segmentPath(
            center: center,
            inner: innerRadius,
            outer: outerRadius + outset,
            index: index,
            count: actions.count,
            corner: actions.count > 10 ? 3.5 : 5
        )
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let accent = RD.accent(for: kind)
        drawHousing(accent: accent)

        if actions.isEmpty {
            drawEmptyTrack()
        } else {
            for index in actions.indices where index != highlighted {
                drawSegment(index, selected: false, accent: accent)
            }
            if let highlighted {
                drawSegment(highlighted, selected: true, accent: accent)
            }
        }

        drawHub(accent: accent)
    }

    private func drawHousing(accent: NSColor) {
        let housing = oval(radius: housingRadius)
        RD.canvas.withAlphaComponent(0.98).setFill()
        housing.fill()

        let track = oval(radius: outerRadius + 5)
        RD.surfaceQuiet.setFill()
        track.fill()

        RD.hairline.setStroke()
        housing.lineWidth = 1
        housing.stroke()

        let innerTrack = oval(radius: innerRadius - 4)
        innerTrack.lineWidth = 1
        innerTrack.stroke()

        // Fine calibration ticks sit on the housing, one at each slice boundary.
        if !actions.isEmpty {
            let tickColor = accent.withAlphaComponent(0.28)
            tickColor.setStroke()
            for index in 0..<actions.count {
                let angle = CGFloat(index) * WheelGeometry.sliceAngle(count: actions.count)
                let outer = WheelGeometry.point(center: center, radius: housingRadius - 2.5, angle: angle)
                let inner = WheelGeometry.point(center: center, radius: housingRadius - 7.5, angle: angle)
                let tick = NSBezierPath()
                tick.move(to: inner)
                tick.line(to: outer)
                tick.lineWidth = 1
                tick.stroke()
            }
        }
    }

    private func drawEmptyTrack() {
        let track = oval(radius: outerRadius)
        RD.surfaceQuiet.setFill()
        track.fill()
    }

    private func drawSegment(_ index: Int, selected: Bool, accent: NSColor) {
        let path = segmentPath(index, selected: selected)
        if selected {
            accent.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(RD.isDark ? 0.18 : 0.28).setStroke()
            path.lineWidth = dropTargeting ? 2 : 1.25
            path.stroke()
        } else {
            RD.surface.setFill()
            path.fill()
            RD.hairline.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        let angle = WheelGeometry.midAngle(index: index, count: actions.count)
        let radius = (innerRadius + outerRadius) / 2 + (showsSliceLabels ? 1 : 0)
        let labelCenter = WheelGeometry.point(center: center, radius: radius, angle: angle)
        drawLabel(actions[index], at: labelCenter, selected: selected)
    }

    private func drawLabel(_ action: WheelAction, at point: CGPoint, selected: Bool) {
        let color = selected ? RD.selectedLabel : RD.label
        let wellRadius: CGFloat = showsSliceLabels ? (compactLabels ? 13 : 15) : 14
        let well = NSBezierPath(ovalIn: NSRect(
            x: point.x - wellRadius,
            y: point.y - wellRadius + (showsSliceLabels ? 7 : 0),
            width: wellRadius * 2,
            height: wellRadius * 2
        ))
        if selected {
            NSColor.white.withAlphaComponent(0.22).setFill()
        } else {
            RD.canvas.withAlphaComponent(RD.isDark ? 0.55 : 0.72).setFill()
        }
        well.fill()
        (selected ? NSColor.white.withAlphaComponent(0.28) : RD.hairline).setStroke()
        well.lineWidth = 1
        well.stroke()

        let iconSize: CGFloat = showsSliceLabels ? (compactLabels ? 12 : 13.5) : 13
        let config = NSImage.SymbolConfiguration(pointSize: iconSize, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        if let image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: action.title)?
            .withSymbolConfiguration(config) {
            let size = image.size
            let wellCenterY = point.y + (showsSliceLabels ? 7 : 0)
            image.draw(in: NSRect(x: point.x - size.width / 2, y: wellCenterY - size.height / 2,
                                  width: size.width, height: size.height))
        }
        if showsSliceLabels {
            drawText(action.title, at: CGPoint(x: point.x, y: point.y - 14),
                     size: compactLabels ? 9.5 : 10.5, weight: .medium, color: color,
                     maxWidth: sliceLabelWidth)
        }
    }

    private var sliceLabelWidth: CGFloat {
        let mid = (innerRadius + outerRadius) / 2
        return max(44, mid * WheelGeometry.sliceAngle(count: max(actions.count, 1)) * 0.78)
    }

    private func drawHub(accent: NSColor) {
        let hub = oval(radius: hubRadius)
        RD.surface.setFill()
        hub.fill()

        let rim = oval(radius: hubRadius)
        (keyboardMode || dropTargeting ? accent.withAlphaComponent(0.7) : RD.hairline).setStroke()
        rim.lineWidth = keyboardMode || dropTargeting ? 1.6 : 1
        rim.stroke()

        let innerRim = oval(radius: hubRadius - 6)
        RD.hairline.setStroke()
        innerRim.lineWidth = 1
        innerRim.stroke()

        // Category mark at 12 o'clock, plus a pip that points at the active slice.
        let mark = NSImage(systemSymbolName: kind.mark, accessibilityDescription: kind.title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)
                .applying(.init(paletteColors: [accent])))
        if let mark {
            let size = mark.size
            mark.draw(in: NSRect(x: center.x - size.width / 2, y: center.y + hubRadius - 22,
                                 width: size.width, height: size.height))
        }

        if let index = highlighted {
            let angle = WheelGeometry.midAngle(index: index, count: actions.count)
            let pip = WheelGeometry.point(center: center, radius: hubRadius - 1, angle: angle)
            accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: pip.x - 3.5, y: pip.y - 3.5, width: 7, height: 7)).fill()
        }

        if actions.isEmpty {
            drawText("No actions", at: CGPoint(x: center.x, y: center.y + 8), size: 12, weight: .semibold, color: RD.label, maxWidth: hubRadius * 1.55)
            drawText(hint ?? "for this selection", at: CGPoint(x: center.x, y: center.y - 8), size: 10, weight: .regular, color: RD.secondaryLabel, maxWidth: hubRadius * 1.55)
        } else if let index = highlighted {
            drawText(actions[index].title, at: CGPoint(x: center.x, y: center.y + 12), size: 13, weight: .semibold, color: accent, maxWidth: hubRadius * 1.55)
            if let estimate = estimates[index] {
                let size = ByteCountFormatter.string(fromByteCount: estimate, countStyle: .file)
                drawText("≈ \(size)", at: CGPoint(x: center.x, y: center.y - 1), size: 11, weight: .medium, color: RD.label, maxWidth: hubRadius * 1.55)
                if let originalSize, originalSize > 0 {
                    let change = Double(estimate - originalSize) / Double(originalSize) * 100
                    let text = abs(change) < 1 ? "same size" : String(format: "%+.0f%%", change)
                    drawText(text, at: CGPoint(x: center.x, y: center.y - 16), size: 10, weight: .semibold,
                             color: change <= 0 ? RD.olive : RD.ember, maxWidth: hubRadius * 1.55)
                }
            } else if estimating.contains(index) {
                drawText("Estimating…", at: CGPoint(x: center.x, y: center.y - 2), size: 10, weight: .regular, color: RD.secondaryLabel, maxWidth: hubRadius * 1.55)
            } else {
                let detail = hint ?? instruction
                drawText(detail, at: CGPoint(x: center.x, y: center.y - 4), size: 10, weight: .regular, color: RD.secondaryLabel, maxWidth: hubRadius * 1.55)
            }
        } else {
            drawText(kind.title, at: CGPoint(x: center.x, y: center.y + 10), size: 13, weight: .semibold, color: accent, maxWidth: hubRadius * 1.55)
            drawText(fileCaption, at: CGPoint(x: center.x, y: center.y - 5), size: 10, weight: .medium, color: RD.label, maxWidth: hubRadius * 1.5)
            drawText(idleInstruction, at: CGPoint(x: center.x, y: center.y - 19), size: 9.5, weight: .regular, color: RD.secondaryLabel, maxWidth: hubRadius * 1.5)
        }
    }

    private var fileCaption: String {
        if files.count == 1 { return files[0].lastPathComponent }
        return "\(files.count) files"
    }

    private var instruction: String {
        if dropTargeting { return "Drop to run" }
        return keyboardMode ? "Return to run" : "Drop to run"
    }

    private var idleInstruction: String {
        if let hint { return hint }
        if keyboardMode { return "Arrows to choose" }
        return "Center cancels"
    }

    private func oval(radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func drawText(_ text: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor, maxWidth: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        let string = NSAttributedString(string: text, attributes: [
            .font: RD.font(size, weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        let textSize = string.size()
        let width = min(textSize.width, maxWidth)
        string.draw(in: NSRect(x: point.x - width / 2, y: point.y - textSize.height / 2, width: width, height: textSize.height))
    }

    // MARK: - Drop target

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dropTargeting = true
        return trackDrag(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { trackDrag(sender) }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTargeting = false
        highlighted = nil
        needsDisplay = true
    }

    private func trackDrag(_ sender: NSDraggingInfo) -> NSDragOperation {
        highlighted = sliceIndex(at: convert(sender.draggingLocation, from: nil))
        needsDisplay = true
        guard highlighted != nil else { return [] }
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .generic, .link].first { allowed.contains($0) } ?? .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropTargeting = false
        return runHighlighted()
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

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .menu }
    override func accessibilityLabel() -> String? {
        if let index = highlighted {
            return "\(kind.title) wheel, \(actions[index].title)"
        }
        return "\(kind.title) wheel, \(files.count) file\(files.count == 1 ? "" : "s")"
    }
    override func accessibilityHelp() -> String? {
        "Use arrow keys to choose an action, Return to run it, Escape to cancel."
    }

    func highlightFirst() {
        highlighted = actions.isEmpty ? nil : 0
    }

    func prepareForKeyboard() {
        keyboardMode = true
        highlightFirst()
        previousFlags = NSEvent.modifierFlags.intersection(Self.wheelFlags)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 124, 125: moveHighlight(by: 1)
        case 123, 126: moveHighlight(by: -1)
        case 36, 76: runHighlighted()
        case 53: onCancel?()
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

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let index = sliceIndex(at: convert(event.locationInWindow, from: nil))
        if keyboardMode {
            if let index { highlighted = index }
        } else {
            highlighted = index
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !keyboardMode { highlighted = nil }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - center.x, point.y - center.y) <= hubRadius {
            onCancel?()
            return
        }
        if let index = sliceIndex(at: point) {
            highlighted = index
            runHighlighted()
        } else {
            onCancel?()
        }
    }
}
