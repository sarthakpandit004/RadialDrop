import Foundation
import UniformTypeIdentifiers

enum FileKind {
    case image, pdf, other

    static func of(_ url: URL) -> FileKind {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return .other }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        return .other
    }
}

/// Picks output file names next to the original, never overwriting anything:
/// photo.png -> photo.jpg, or "photo 2.jpg" if that already exists.
enum FileNamer {
    static func output(for source: URL, ext: String, suffix: String = "") -> URL {
        let base = source.deletingPathExtension().lastPathComponent + suffix
        let folder = source.deletingLastPathComponent()
        return available(folder.appendingPathComponent(base).appendingPathExtension(ext))
    }

    static func available(_ url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var candidate = url
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number)")
            if !ext.isEmpty { candidate.appendPathExtension(ext) }
            number += 1
        }
        return candidate
    }
}
