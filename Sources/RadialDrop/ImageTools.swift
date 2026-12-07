import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ImageFormat: CaseIterable {
    case jpeg, png, heic, tiff, gif, bmp, pdf

    var title: String { ext.uppercased() }

    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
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
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        case .pdf: return .pdf
        }
    }

    var supportsTransparency: Bool { self != .jpeg && self != .bmp }
    var isLossy: Bool { self == .jpeg || self == .heic }
}

/// Image work is done with ImageIO, Apple's built-in (hardware-accelerated) codec library.
/// Reading: CGImageSource. Writing: CGImageDestination.
enum ImageTools {
    static func convert(_ url: URL, to format: ImageFormat) throws -> URL {
        let output = FileNamer.output(for: url, ext: format.ext)
        if format == .pdf { return try makePDF(from: url, to: output) }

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
        return output
    }

    static func halfSize(_ url: URL) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw ToolError("Couldn't read \(url.lastPathComponent)") }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,  // bakes in the rotation
            kCGImageSourceThumbnailMaxPixelSize: max(width, height) / 2,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolError("Couldn't resize \(url.lastPathComponent)")
        }
        let output = FileNamer.output(for: url, ext: url.pathExtension, suffix: "-half")
        try write(image, properties: [kCGImageDestinationLossyCompressionQuality: 0.9], to: output, type: type)
        return output
    }

    // MARK: - Building blocks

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

    static func write(_ image: CGImage, properties: [CFString: Any], to url: URL, type: String) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
            throw ToolError("Can't write .\(url.pathExtension) files")
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ToolError("Couldn't save \(url.lastPathComponent)")
        }
    }

    /// JPEG has no transparency; without this, transparent areas turn black.
    private static func flattenOnWhite(_ image: CGImage) -> CGImage {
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
        guard document.write(to: output) else { throw ToolError("Couldn't save \(output.lastPathComponent)") }
        return output
    }
}
