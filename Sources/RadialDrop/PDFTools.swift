import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

enum PDFTools {
    /// Uses the PDF's embedded text; scanned pages (just pictures of text) go through OCR.
    static func toText(_ url: URL) throws -> [URL] {
        let document = try open(url)
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !embedded.isEmpty {
                pages.append(embedded)
            } else if let image = render(page, scale: 3) {
                pages.append(try VisionTools.text(in: image))
            }
        }
        let output = FileNamer.output(for: url, ext: "txt")
        try writeText(pages.joined(separator: "\n\n"), to: output)
        return [output]
    }

    /// Renders every page at 2x resolution into its own PNG.
    static func toPNG(_ url: URL) throws -> [URL] {
        let document = try open(url)
        var outputs: [URL] = []

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let image = render(page, scale: 2) else { continue }
            let suffix = document.pageCount > 1 ? "-page\(index + 1)" : ""
            let output = FileNamer.output(for: url, ext: "png", suffix: suffix)
            try ImageTools.write(image, properties: [:], to: output, type: UTType.png.identifier)
            outputs.append(output)
        }
        return outputs
    }

    static func splitPages(_ url: URL) throws -> [URL] {
        let document = try open(url)
        var outputs: [URL] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            let output = FileNamer.output(for: url, ext: "pdf", suffix: "-page\(index + 1)")
            try writePDF(single, to: output)
            outputs.append(output)
        }
        return outputs
    }

    static func merge(_ urls: [URL]) throws -> [URL] {
        let merged = PDFDocument()
        for url in urls {
            let document = try open(url)
            for index in 0..<document.pageCount {
                if let page = document.page(at: index) {
                    merged.insert(page, at: merged.pageCount)
                }
            }
        }
        let output = FileNamer.available(urls[0].deletingLastPathComponent().appendingPathComponent("Merged.pdf"))
        try writePDF(merged, to: output)
        return [output]
    }

    /// Rebuilds the PDF from page images so large scans and photo-heavy files get smaller.
    static func compress(_ url: URL, label: String = "compressed") throws -> URL {
        let document = try open(url)
        let compressed = PDFDocument()
        for index in 0..<document.pageCount {
            try JobControl.shared.throwIfCancelled()
            guard let page = document.page(at: index), let image = render(page, scale: 1.4) else { continue }
            guard let data = ImageTools.encode(ImageTools.flattenOnWhite(image), type: UTType.jpeg.identifier, quality: 0.55),
                  let jpeg = NSImage(data: data),
                  let rebuilt = PDFPage(image: jpeg) else { continue }
            compressed.insert(rebuilt, at: compressed.pageCount)
        }
        guard compressed.pageCount > 0 else { throw ToolError("Couldn't compress \(url.lastPathComponent)") }

        let output = FileNamer.output(for: url, ext: "pdf", suffix: "-\(label.replacingOccurrences(of: " ", with: ""))")
        try writePDF(compressed, to: output)
        if let original = SizeEstimator.fileSize(url), let result = SizeEstimator.fileSize(output), result >= original {
            try? FileManager.default.removeItem(at: output)
            throw ToolError("\(url.lastPathComponent) is already compact")
        }
        return output
    }

    private static func writePDF(_ document: PDFDocument, to output: URL) throws {
        let temporary = SafeWrite.temporaryURL(near: output)
        guard document.write(to: temporary) else {
            SafeWrite.removeIfPresent(temporary)
            throw ToolError("Couldn't save \(output.lastPathComponent)")
        }
        try SafeWrite.commit(temporary: temporary, to: output)
    }

    private static func writeText(_ text: String, to output: URL) throws {
        let temporary = SafeWrite.temporaryURL(near: output)
        try text.write(to: temporary, atomically: true, encoding: .utf8)
        try SafeWrite.commit(temporary: temporary, to: output)
    }

    static func render(_ page: PDFPage, scale: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard let context = CGContext(
            data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    private static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw ToolError("Couldn't open \(url.lastPathComponent)") }
        return document
    }
}
