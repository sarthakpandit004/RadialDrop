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
        try pages.joined(separator: "\n\n").write(to: output, atomically: true, encoding: .utf8)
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
            guard single.write(to: output) else { throw ToolError("Couldn't save \(output.lastPathComponent)") }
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
        guard merged.write(to: output) else { throw ToolError("Couldn't save Merged.pdf") }
        return [output]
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
