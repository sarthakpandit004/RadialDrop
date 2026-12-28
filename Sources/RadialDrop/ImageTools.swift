import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ImageFormat: CaseIterable {
    case jpeg, png, heic, webp, avif, tiff, gif, bmp, pdf

    var title: String { ext.uppercased() }

    var symbol: String {
        switch self {
        case .jpeg: return "photo"
        case .png: return "photo.on.rectangle"
        case .heic: return "livephoto"
        case .webp: return "photo.stack"
        case .avif: return "photo.circle"
        case .tiff: return "rectangle.on.rectangle"
        case .gif: return "square.stack.3d.down.right"
        case .bmp: return "square.grid.3x3"
        case .pdf: return "doc.richtext"
        }
    }

    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .avif: return "avif"
        case .tiff: return "tiff"
        case .gif: return "gif"
        case .bmp: return "bmp"
        case .pdf: return "pdf"
        }
    }

    /// Extensions that already count as this format.
    var extensions: Set<String> {
        switch self {
        case .jpeg: return ["jpg", "jpeg"]
        case .tiff: return ["tif", "tiff"]
        case .heic: return ["heic", "heif"]
        default: return [ext]
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .webp: return .webP
        case .avif: return UTType("public.avif") ?? .image
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        case .pdf: return .pdf
        }
    }

    /// macOS can read WebP and AVIF but not write them, so those need an outside encoder.
    var externalTool: ExternalTool? {
        switch self {
        case .webp: return .cwebp
        case .avif: return .ffmpeg
        default: return nil
        }
    }

    var isAvailable: Bool { externalTool?.isAvailable ?? true }
    var supportsTransparency: Bool { self != .jpeg && self != .bmp }
    var isLossy: Bool { self == .jpeg || self == .heic }
}

/// Image work is done with ImageIO, Apple's built-in (hardware-accelerated) codec library.
/// Reading: CGImageSource. Writing: CGImageDestination.
enum ImageTools {
    static func convert(_ url: URL, to format: ImageFormat) async throws -> URL {
        let output = FileNamer.output(for: url, ext: format.ext)
        if format == .pdf { return try makePDF(from: url, to: output) }
        if format.externalTool != nil { return try await convertExternally(url, to: output, format: format) }

        let loaded = try load(url)
        var properties = loaded.properties  // keeps EXIF, orientation, etc.
        if format.isLossy { properties[kCGImageDestinationLossyCompressionQuality] = 0.9 }
        let image = format.supportsTransparency ? loaded.image : flattenOnWhite(loaded.image)
        try write(image, properties: properties, to: output, type: format.utType.identifier)
        return output
    }

    static func compress(_ url: URL) throws -> URL {
        let loaded = try load(url)
        // JPEG/HEIC stay in their format; anything else becomes a JPEG.
        let keepsFormat = loaded.type == UTType.jpeg.identifier || loaded.type == UTType.heic.identifier
        let type = keepsFormat ? loaded.type : UTType.jpeg.identifier
        let output = FileNamer.output(for: url, ext: keepsFormat ? url.pathExtension : "jpg", suffix: "-compressed")

        var properties = loaded.properties
        properties[kCGImageDestinationLossyCompressionQuality] = 0.6
        try write(keepsFormat ? loaded.image : flattenOnWhite(loaded.image), properties: properties, to: output, type: type)
        return output
    }

    static func stripMetadata(_ url: URL) throws -> URL {
        let loaded = try load(url)
        // Keep only orientation, otherwise rotated phone photos would display sideways.
        var properties: [CFString: Any] = [:]
        if let orientation = loaded.properties[kCGImagePropertyOrientation] {
            properties[kCGImagePropertyOrientation] = orientation
        }
        let output = FileNamer.output(for: url, ext: url.pathExtension, suffix: "-clean")
        try write(loaded.image, properties: properties, to: output, type: loaded.type)
        SafeWrite.preserveDates(from: url, to: output)
        return output
    }

    /// Rewrites a RadialDrop output in place. Never call this on a user's original.
    static func stripMetadataInPlace(_ url: URL) throws {
        let loaded = try load(url)
        let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        // ImageIO cannot rewrite WebP/AVIF; those encoders already omit camera metadata.
        guard writable.contains(loaded.type) else { return }
        var properties: [CFString: Any] = [:]
        if let orientation = loaded.properties[kCGImagePropertyOrientation] {
            properties[kCGImagePropertyOrientation] = orientation
        }
        let temporary = SafeWrite.temporaryURL(near: url).appendingPathExtension(url.pathExtension)
        try write(loaded.image, properties: properties, to: temporary, type: loaded.type, atomically: false)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    static func halfSize(_ url: URL) throws -> URL {
        let (image, type) = try uprightImage(url, scale: 0.5)
        let output = FileNamer.output(for: url, ext: url.pathExtension, suffix: "-half")
        try write(image, properties: [kCGImageDestinationLossyCompressionQuality: 0.9], to: output, type: type)
        return output
    }

    /// cwebp and ffmpeg can't read HEIC and ignore the EXIF rotation flag,
    /// so we hand them an upright temporary PNG instead of the original.
    private static func convertExternally(_ url: URL, to output: URL, format: ImageFormat) async throws -> URL {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: temp) }
        try write(try uprightImage(url, scale: 1).image, properties: [:], to: temp, type: UTType.png.identifier, atomically: false)

        switch format {
        case .webp:
            let temporary = SafeWrite.temporaryURL(near: output)
            do {
                try await ExternalTool.cwebp.run(["-q", "85", temp.path, "-o", temporary.path])
                try SafeWrite.commit(temporary: temporary, to: output)
            } catch {
                SafeWrite.removeIfPresent(temporary)
                throw error
            }
            return output
        default:
            // AV1 video codec, single frame = AVIF. It needs even width and height.
            return try await FFmpeg.convert(temp, to: output, options: [
                "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2", "-c:v", "libsvtav1", "-crf", "30",
                "-pix_fmt", "yuv420p", "-frames:v", "1",
            ])
        }
    }

    /// Decodes the image with its rotation applied, optionally scaled down.
    static func uprightImage(_ url: URL, scale: Double) throws -> (image: CGImage, type: String) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw ToolError("Couldn't read \(url.lastPathComponent)") }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,  // bakes in the rotation
            kCGImageSourceThumbnailMaxPixelSize: Int(Double(max(width, height)) * scale),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("Couldn't decode \(url.lastPathComponent)")
        }
        return (image, type)
    }

    // MARK: - Building blocks

    /// Saves an edited image next to the source, in the source's format when
    /// ImageIO can write it (e.g. not WebP), otherwise as PNG.
    static func saveEdited(_ image: CGImage, from source: URL, suffix: String, forcePNG: Bool = false) throws -> URL {
        let sourceType = CGImageSourceCreateWithURL(source as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
        let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let keepsFormat = !forcePNG && sourceType.map(writable.contains) == true
        let type = keepsFormat ? sourceType! : UTType.png.identifier
        let output = FileNamer.output(for: source, ext: keepsFormat ? source.pathExtension : "png", suffix: suffix)
        try write(image, properties: [kCGImageDestinationLossyCompressionQuality: 0.92], to: output, type: type)
        return output
    }

    struct LoadedImage {
        let image: CGImage
        let properties: [CFString: Any]
        let type: String  // e.g. "public.png"
    }

    static func load(_ url: URL) throws -> LoadedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let type = CGImageSourceGetType(source) as String?
        else { throw ToolError("Couldn't read \(url.lastPathComponent)") }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return LoadedImage(image: image, properties: properties, type: type)
    }

    static func write(_ image: CGImage, properties: [CFString: Any], to url: URL, type: String, atomically: Bool = true) throws {
        let destinationURL = atomically ? SafeWrite.temporaryURL(near: url) : url
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, type as CFString, 1, nil) else {
            throw ToolError("Can't write .\(url.pathExtension) files")
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            SafeWrite.removeIfPresent(destinationURL)
            throw ToolError("Couldn't save \(url.lastPathComponent)")
        }
        if atomically {
            do {
                try SafeWrite.commit(temporary: destinationURL, to: url)
            } catch {
                SafeWrite.removeIfPresent(destinationURL)
                throw error
            }
        }
    }

    /// Shrinks an image to JPEG under `maxBytes`, keeping as much quality and resolution as possible.
    static func fitToSize(_ url: URL, maxBytes: Int64, label: String) throws -> URL {
        let originalSize = SizeEstimator.fileSize(url) ?? .max
        guard originalSize > maxBytes else { throw ToolError("Already under \(label)") }

        let image = flattenOnWhite(try uprightImage(url, scale: 1).image)
        var scale = 1.0
        for _ in 0..<8 {
            let candidate = scale < 1 ? resized(image, scale: scale) : image
            // Binary search: each step halves the range of qualities still worth trying.
                var low = 0.45, high = 0.95
            var best: Data?
            for _ in 0..<6 {
                let quality = (low + high) / 2
                guard let data = encode(candidate, type: UTType.jpeg.identifier, quality: quality) else { break }
                if data.count <= maxBytes {
                    best = data
                    low = quality
                } else {
                    high = quality
                }
            }
            if let best {
                let output = FileNamer.output(for: url, ext: "jpg", suffix: "-\(label.replacingOccurrences(of: " ", with: ""))")
                let temporary = SafeWrite.temporaryURL(near: output)
                do {
                    try best.write(to: temporary)
                    try SafeWrite.commit(temporary: temporary, to: output)
                } catch {
                    SafeWrite.removeIfPresent(temporary)
                    throw error
                }
                return output
            }
            scale *= 0.75  // even low quality was too big: shrink the picture and retry
            if scale < 0.5 {
                throw ToolError("Can't fit under \(label) without making \(url.lastPathComponent) too small or low quality")
            }
        }
        throw ToolError("Couldn't get \(url.lastPathComponent) under \(label)")
    }

    /// Encodes to bytes in memory instead of a file.
    static func encode(_ image: CGImage, type: String, quality: Double?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        var properties: [CFString: Any] = [:]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func resized(_ image: CGImage, scale: Double) -> CGImage {
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// JPEG has no transparency; without this, transparent areas turn black.
    static func flattenOnWhite(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    private static func makePDF(from url: URL, to output: URL) throws -> URL {
        guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else {
            throw ToolError("Couldn't read \(url.lastPathComponent)")
        }
        let document = PDFDocument()
        document.insert(page, at: 0)
        let temporary = SafeWrite.temporaryURL(near: output)
        guard document.write(to: temporary) else {
            SafeWrite.removeIfPresent(temporary)
            throw ToolError("Couldn't save \(output.lastPathComponent)")
        }
        try SafeWrite.commit(temporary: temporary, to: output)
        return output
    }
}
