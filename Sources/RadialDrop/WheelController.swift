import AppKit

enum WheelKind {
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

    var accentColor: NSColor {
        switch self {
        case .convert: return .systemOrange
        case .edit: return .systemBlue
        case .general: return .systemGreen
        }
    }
}

/// Owns the floating, see-through window that holds the wheel.
final class WheelController {
    static let size: CGFloat = 340

    private lazy var panel: NSPanel = makePanel()
    private lazy var wheelView = WheelView(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
    private var pendingHide: DispatchWorkItem?

    func show(kind: WheelKind, files: [URL], at point: NSPoint) {
        pendingHide?.cancel()

        let actions = ActionRegistry.actions(for: kind, files: files)
        wheelView.configure(kind: kind, actions: actions, files: files)
        wheelView.onDrop = { [weak self] action, files in
            self?.hide()
            ActionRunner.run(action, on: files)
        }

        // Only reposition when first appearing, so switching wheels mid-drag keeps it in place.
        if !panel.isVisible {
            let half = Self.size / 2
            panel.setFrame(NSRect(x: point.x - half, y: point.y - half, width: Self.size, height: Self.size), display: true)
        }
        panel.orderFrontRegardless()
    }

    /// Called when the mouse is released. The delay gives the drop
    /// (`performDragOperation`) time to arrive before the window disappears.
    func hideSoon() {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func hide() {
        pendingHide?.cancel()
        panel.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        // .nonactivatingPanel: showing it doesn't steal focus from Finder, so the drag keeps going.
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = wheelView
        return panel
    }
}
