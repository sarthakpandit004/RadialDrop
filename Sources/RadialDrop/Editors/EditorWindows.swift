import AppKit
import SwiftUI

/// Opens the small editor windows (Trim, Crop, Beautify) used by the Edit wheel.
enum Editors {
    static func trim(_ files: [URL]) {
        guard let url = files.first else { return }
        present(title: "Trim — \(url.lastPathComponent)") { close in
            TrimEditor(url: url, close: close)
        }
    }

    static func crop(_ files: [URL]) {
        guard let url = files.first, let image = loadImage(url) else { return }
        present(title: "Crop — \(url.lastPathComponent)") { close in
            NSHostingController(rootView: CropEditor(url: url, image: image, close: close))
        }
    }

    static func beautify(_ files: [URL]) {
        guard let url = files.first, let image = loadImage(url) else { return }
        present(title: "Beautify — \(url.lastPathComponent)") { close in
            NSHostingController(rootView: BeautifyEditor(url: url, image: image, close: close))
        }
    }

    // MARK: - Window plumbing

    /// Open windows must be referenced somewhere or they'd be deallocated instantly.
    private static var openWindows: [NSWindow] = []

    @discardableResult
    static func present(title: String, onClose: (() -> Void)? = nil,
                        content: (_ close: @escaping () -> Void) -> NSViewController) -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = content({ [weak window] in window?.close() })
        RD.applyWindowChrome(window)
        window.center()
        openWindows.append(window)

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak window] _ in
            openWindows.removeAll { $0 === window }
            onClose?()
        }

        // Slight delay: in keyboard mode the wheel just handed focus back to Finder,
        // and we want the editor to win that race.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        return window
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        do {
            return try ImageTools.uprightImage(url, scale: 1).image
        } catch {
            HUD.shared.finish("✕ \(error.localizedDescription)")
            return nil
        }
    }
}
