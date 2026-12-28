import AppKit

/// The Control wheel: actions that work on any file or folder.
enum FileActions {
    static let all: [WheelAction] = [
        WheelAction(title: "AirDrop", symbol: "dot.radiowaves.left.and.right", work: .immediate(airDrop)),
        WheelAction(title: "Float", symbol: "pin", work: .immediate(FloatingFileWindow.show)),
        WheelAction(title: "To Phone", symbol: "qrcode", work: .immediate(PhoneShare.share)),
        WheelAction(title: "ZIP", symbol: "archivebox", work: .allFiles { try await ArchiveTools.zip($0) }),
        WheelAction(title: "Copy to…", symbol: "doc.on.doc", work: .immediate { copyOrMove($0, move: false) }),
        WheelAction(title: "Move to…", symbol: "folder", work: .immediate { copyOrMove($0, move: true) }),
        WheelAction(title: "Copy Path", symbol: "link", work: .immediate(copyPath)),
        WheelAction(title: "Terminal", symbol: "terminal", work: .immediate(openInTerminal)),
    ]

    private static func airDrop(_ files: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files)
    }

    private static func copyPath(_ files: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(files.map(\.path).joined(separator: "\n"), forType: .string)
        HUD.shared.finish(files.count == 1 ? "✓ Path copied" : "✓ \(files.count) paths copied")
    }

    private static func openInTerminal(_ files: [URL]) {
        guard let first = files.first else { return }
        let isFolder = (try? first.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let folder = isFolder ? first : first.deletingLastPathComponent()
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func copyOrMove(_ files: [URL], move: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = move ? "Move Here" : "Copy Here"
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        do {
            for file in files {
                let target = FileNamer.available(destination.appendingPathComponent(file.lastPathComponent))
                if move {
                    try FileManager.default.moveItem(at: file, to: target)
                } else {
                    try FileManager.default.copyItem(at: file, to: target)
                }
            }
            HUD.shared.finish("✓ \(move ? "Moved" : "Copied") \(files.count) item\(files.count == 1 ? "" : "s")")
        } catch {
            HUD.shared.finish("✕ \(error.localizedDescription)")
        }
    }
}
