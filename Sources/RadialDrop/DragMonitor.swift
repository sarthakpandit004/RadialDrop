import AppKit

/// Notices when the user is dragging files anywhere on the system (e.g. in Finder)
/// and taps a modifier key during that drag.
///
/// How it works:
/// 1. A global monitor tells us every time the mouse button goes down in *any* app.
/// 2. While the button is held, a 60 fps timer checks the special "drag pasteboard".
///    When Finder starts a drag it writes the dragged files there, which bumps its changeCount.
/// 3. Once we know files are being dragged, we watch the modifier keys and report
///    each key that goes from "up" to "down" (a tap).
final class DragMonitor {
    var onModifierTap: ((WheelKind, [URL]) -> Void)?
    var onDragEnded: (() -> Void)?

    private let dragPasteboard = NSPasteboard(name: .drag)
    private var mouseDownMonitor: Any?
    private var timer: Timer?
    private var changeCountAtMouseDown = 0
    private var draggedFiles: [URL] = []
    private var previousFlags: NSEvent.ModifierFlags = []
    private var ticksWithoutDrag = 0

    private static let watchedFlags = Settings.allModifierFlags
    static var isHealthy = false

    @discardableResult
    func start() -> Bool {
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.mouseWentDown()
        }
        Self.isHealthy = mouseDownMonitor != nil
        return Self.isHealthy
    }

    private func mouseWentDown() {
        changeCountAtMouseDown = dragPasteboard.changeCount
        draggedFiles = []
        ticksWithoutDrag = 0
        previousFlags = NSEvent.modifierFlags.intersection(Self.watchedFlags)

        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let leftButtonHeld = NSEvent.pressedMouseButtons & 1 != 0
        if !leftButtonHeld {
            timer?.invalidate()
            timer = nil
            if !draggedFiles.isEmpty { onDragEnded?() }
            draggedFiles = []
            return
        }

        if draggedFiles.isEmpty, dragPasteboard.changeCount != changeCountAtMouseDown {
            draggedFiles = readDraggedFiles()
        }
        if draggedFiles.isEmpty {
            ticksWithoutDrag += 1
            // A click that never becomes a file drag should not keep a 60 Hz timer alive.
            if ticksWithoutDrag > 300 {
                timer?.invalidate()
                timer = nil
            }
            return
        }

        let flags = NSEvent.modifierFlags.intersection(Self.watchedFlags)
        let newlyPressed = flags.subtracting(previousFlags)
        previousFlags = flags

        if let kind = Settings.shared.wheelKind(forNewlyPressed: newlyPressed) {
            onModifierTap?(kind, draggedFiles)
        }
    }

    private func readDraggedFiles() -> [URL] {
        let objects = dragPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL]) ?? []
    }
}
