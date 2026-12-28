import AppKit
import Foundation
import UniformTypeIdentifiers

/// Destination recipes. People usually need a file that will send, not a specific codec.
enum SendReady {
    enum Destination: String {
        case email, message, web

        var title: String {
            switch self {
            case .email: return "Email"
            case .message: return "Message"
            case .web: return "Web"
            }
        }

        var imageLimit: Int64 {
            switch self {
            case .email: return 10_000_000
            case .message: return 16_000_000
            case .web: return 1_000_000
            }
        }

        var videoLimit: Int64 {
            switch self {
            case .email: return 25_000_000
            case .message: return 16_000_000
            case .web: return 10_000_000
            }
        }
    }

    static func prepare(_ url: URL, for destination: Destination) async throws -> [URL] {
        switch FileKind.of(url) {
        case .image:
            return [try await prepareImage(url, for: destination)]
        case .video:
            let size = SizeEstimator.fileSize(url) ?? 0
            if size > 0, size <= destination.videoLimit {
                // An MP4 that already fits can be copied by the app itself.
                // ffmpeg is only needed when the file still has to be converted or shrunk.
                if url.pathExtension.lowercased() == "mp4" {
                    try FileAccess.ensureReadable(url)
                    let output = FileNamer.output(for: url, ext: "mp4", suffix: "-\(destination.title)")
                    do {
                        try FileManager.default.copyItem(at: url, to: output)
                    } catch {
                        throw FileAccess.mapped(error, url: url)
                    }
                    SafeWrite.preserveDates(from: url, to: output)
                    return [output]
                }
                return [try await MediaTools.convert(url, to: .mp4)]
            }
            guard FFmpeg.isAvailable else { throw ToolError("ffmpeg is required to prepare videos") }
            return [try await MediaTools.fitVideo(url, maxBytes: destination.videoLimit, label: destination.title)]
        case .pdf:
            do {
                return [try PDFTools.compress(url, label: destination.title)]
            } catch {
                guard error.localizedDescription.contains("already compact") else { throw error }
                let output = FileNamer.output(for: url, ext: "pdf", suffix: "-\(destination.title)")
                try FileManager.default.copyItem(at: url, to: output)
                return [output]
            }
        default:
            throw ToolError("\(destination.title) works with images, videos and PDFs")
        }
    }

    static func accepts(_ url: URL) -> Bool {
        [.image, .video, .pdf].contains(FileKind.of(url))
    }

    private static func prepareImage(_ url: URL, for destination: Destination) async throws -> URL {
        let size = SizeEstimator.fileSize(url) ?? 0
        let output: URL

        if destination == .web, ExternalTool.cwebp.isAvailable, size <= destination.imageLimit || size == 0 {
            output = try await ImageTools.convert(url, to: .webp)
        } else if size > destination.imageLimit {
            output = try ImageTools.fitToSize(url, maxBytes: destination.imageLimit, label: destination.title)
        } else {
            output = try await ImageTools.convert(url, to: .jpeg)
        }

        try ImageTools.stripMetadataInPlace(output)
        SafeWrite.preserveDates(from: url, to: output)
        return output
    }

    /// Opens a visible Mail compose window with the prepared files attached.
    /// Does not send the message.
    static func composeEmail(with files: [URL]) {
        let existing = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else {
            HUD.shared.finish("Couldn't open Mail")
            return
        }

        if composeInMail(existing) {
            HUD.shared.finish(existing.count == 1
                              ? "Mail ready · \(existing[0].lastPathComponent)"
                              : "Mail ready · \(existing.count) files")
            return
        }

        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: existing) else {
            HUD.shared.finish("Couldn't open Mail")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: existing)
        HUD.shared.finish(existing.count == 1
                          ? "Mail ready · \(existing[0].lastPathComponent)"
                          : "Mail ready · \(existing.count) files")
    }

    /// Mail's sharing service can drop the compose window for a menu-bar app.
    /// AppleScript creates a visible outgoing message and leaves it open.
    private static func composeInMail(_ files: [URL]) -> Bool {
        let attachments = files.map { file in
            "make new attachment with properties {file name:POSIX file \"\(appleScriptString(file.path))\"} at after the last paragraph"
        }.joined(separator: "\n            ")

        let source = """
        tell application "Mail"
            activate
            set newMessage to make new outgoing message with properties {visible:true}
            tell newMessage
                \(attachments)
            end tell
            activate
        end tell
        """

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -1743 {
                HUD.shared.finish("Allow Mail control in System Settings › Privacy › Automation")
            }
            return false
        }
        bringMailForward()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: bringMailForward)
        return true
    }

    private static func bringMailForward() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Mail.app"),
            configuration: NSWorkspace.OpenConfiguration()
        )
    }

    private static func appleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
