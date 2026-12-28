import AppKit

enum WheelKind: Hashable {
    case convert   // Shift
    case edit      // Command
    case general   // Control

    var title: String {
        switch self {
        case .convert: return "Convert"
        case .edit: return "Edit"
        case .general: return "Actions"
        }
    }

    var accentColor: NSColor { RD.accent(for: self) }
}

/// Borderless panels refuse keyboard focus by default; keyboard mode needs it.
private final class WheelPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Owns the floating, see-through window that holds the wheel.
final class WheelController {
    static let size: CGFloat = 460

    private lazy var panel: NSPanel = makePanel()
    private lazy var wheelView = WheelView(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
    private var pendingHide: DispatchWorkItem?
    private var isKeyboardMode = false
    private var previousApp: NSRunningApplication?

    /// Drag mode: the wheel appears under the cursor but never takes focus,
    /// so Finder's drag continues uninterrupted.
    func show(kind: WheelKind, files: [URL], at point: NSPoint) {
        pendingHide?.cancel()
        configure(kind: kind, files: files)
        let appearing = !panel.isVisible
        if appearing { position(at: point) }
        panel.orderFrontRegardless()
        if appearing { wheelView.playAppear() }
    }

    /// Keyboard mode: the wheel takes focus so it can receive arrow keys.
    func showWithKeyboard(kind: WheelKind, files: [URL]) {
        pendingHide?.cancel()
        previousApp = NSWorkspace.shared.frontmostApplication
        isKeyboardMode = true
        configure(kind: kind, files: files)
        wheelView.prepareForKeyboard()
        position(at: NSEvent.mouseLocation)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(wheelView)
        wheelView.playAppear()
    }

    /// Called when the mouse is released. The delay gives the drop
    /// (`performDragOperation`) time to arrive before the window disappears.
    func hideSoon() {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func hide(restoreFocus: Bool = true) {
        pendingHide?.cancel()
        let wasKeyboardMode = isKeyboardMode
        isKeyboardMode = false
        panel.orderOut(nil)
        if wasKeyboardMode, restoreFocus { previousApp?.activate(options: []) }
    }

    private func configure(kind: WheelKind, files: [URL]) {
        let actions = ActionRegistry.actions(for: kind, files: files)
        wheelView.configure(kind: kind, actions: actions, files: files, hint: ActionRegistry.hint(for: kind, files: files), keyboardMode: isKeyboardMode)
        wheelView.onRun = { [weak self] action, files in
            self?.hide()
            ActionRunner.run(action, on: files, wheel: kind)
        }
        wheelView.onSwitchKind = { [weak self] newKind in
            guard let self else { return }
            self.configure(kind: newKind, files: files)
            if self.isKeyboardMode { self.wheelView.highlightFirst() }
        }
        wheelView.onCancel = { [weak self] in self?.hide() }
    }

    /// Centers the wheel on the point, nudged so it stays fully on screen.
    private func position(at point: NSPoint) {
        let half = Self.size / 2
        var frame = NSRect(x: point.x - half, y: point.y - half, width: Self.size, height: Self.size)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            let visible = screen.visibleFrame
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        panel.setFrame(frame, display: true)
    }

    private func makePanel() -> NSPanel {
        // .nonactivatingPanel: showing it doesn't steal focus from Finder, so the drag keeps going.
        let panel = WheelPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = wheelView

        // Clicking another app while in keyboard mode closes the wheel.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            if self?.isKeyboardMode == true { self?.hide(restoreFocus: false) }
        }
        return panel
    }
}
