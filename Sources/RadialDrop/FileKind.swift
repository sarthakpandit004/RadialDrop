import Foundation
import UniformTypeIdentifiers

enum FileKind {
    case image, pdf, video, audio, document, other

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]
    private static let audioExtensions: Set<String> = ["mp3", "wav", "flac", "m4a", "ogg", "opus", "aac", "aiff", "aif"]
    static let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "srw"]
    static let officeExtensions: Set<String> = ["xls", "xlsx", "ppt", "pptx", "ods", "odp"]

    static func of(_ url: URL) -> FileKind {
        // Extensions first: macOS doesn't always know types like .mkv or .opus.
        let ext = url.pathExtension.lowercased()
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        if rawExtensions.contains(ext) { return .image }
        if DocumentFormat(fileExtension: ext) != nil, ext != "pdf" { return .document }
        if officeExtensions.contains(ext) { return .document }

        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: ext)
        guard let type else { return .other }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) { return .video }
        if type.conforms(to: .audio) { return .audio }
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
