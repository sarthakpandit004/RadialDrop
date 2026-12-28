import AppKit
import PDFKit

enum DocumentFormat: String, CaseIterable {
    case pdf, docx, doc, odt, rtf, txt, html

    init?(fileExtension: String) {
        let ext = fileExtension.lowercased()
        guard let format = Self.allCases.first(where: { $0.extensions.contains(ext) }) else { return nil }
        self = format
    }

    var title: String { rawValue.uppercased() }
    var extensions: Set<String> { self == .html ? ["html", "htm"] : [rawValue] }

    /// How macOS's text system (NSAttributedString) names this format. PDF isn't a text format.
    var appleType: NSAttributedString.DocumentType? {
        switch self {
        case .pdf: return nil
        case .docx: return .officeOpenXML
        case .doc: return .docFormat
        case .odt: return .openDocument
        case .rtf: return .rtf
        case .txt: return .plain
        case .html: return .html
        }
    }

    /// Formats LibreOffice converts with much better layout fidelity than Apple's engine.
    var prefersLibreOffice: Bool { [.pdf, .docx, .doc, .odt, .rtf].contains(self) }
}

/// Word/RTF/ODT/TXT/HTML ↔ PDF and each other.
///
/// Two engines:
/// - LibreOffice (if installed): a full office suite run without a window; keeps tables, images and layout.
/// - Apple's text system: built in, great for text and basic formatting, simplifies complex layouts.
enum DocumentTools {
    static func isOfficeFile(_ url: URL) -> Bool {
        FileKind.officeExtensions.contains(url.pathExtension.lowercased())
    }

    static func convert(_ url: URL, to format: DocumentFormat) async throws -> URL {
        let output = FileNamer.output(for: url, ext: format.rawValue)
        if isOfficeFile(url) {
            guard format == .pdf else { throw ToolError("Spreadsheets and slides convert to PDF") }
            guard ExternalTool.libreOffice.isAvailable else { throw ToolError("LibreOffice is required to convert this file") }
            return try await convertWithLibreOffice(url, to: format, output: output)
        }
        let source = DocumentFormat(fileExtension: url.pathExtension)

        // LibreOffice is great at Word → PDF but poor at PDF → Word, so PDFs always use Apple's engine.
        if format.prefersLibreOffice, source != .pdf, ExternalTool.libreOffice.isAvailable {
            return try await convertWithLibreOffice(url, to: format, output: output)
        }

        let text = try await loadText(url)
        if format == .pdf {
            try renderPDF(text, to: output)
        } else if let type = format.appleType {
            var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
            if format == .txt || format == .html { attributes[.characterEncoding] = String.Encoding.utf8.rawValue }
            let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: attributes)
            let temporary = SafeWrite.temporaryURL(near: output)
            try data.write(to: temporary)
            try SafeWrite.commit(temporary: temporary, to: output)
        }
        return output
    }

    // MARK: - Reading

    /// Loads any supported document as styled text (NSAttributedString).
    private static func loadText(_ url: URL) async throws -> NSAttributedString {
        let format = DocumentFormat(fileExtension: url.pathExtension)
        if format == .pdf { return try textFromPDF(url) }

        guard let type = format?.appleType else { throw ToolError("Unsupported document") }

        if type == .html {
            // The HTML reader uses WebKit, which must run on the main thread. Only plain
            // Data may cross between threads safely, so we hand back RTF bytes.
            let rtf = try await MainActor.run {
                let html = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
                return try html.data(from: NSRange(location: 0, length: html.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            }
            return try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        }

        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: type]
        if type == .plain { options[.characterEncoding] = String.Encoding.utf8.rawValue }
        return try NSAttributedString(url: url, options: options, documentAttributes: nil)
    }

    /// Each page's text with its fonts; scanned pages go through OCR as plain text.
    private static func textFromPDF(_ url: URL) throws -> NSAttributedString {
        guard let document = PDFDocument(url: url) else { throw ToolError("Couldn't open \(url.lastPathComponent)") }
        let result = NSMutableAttributedString()
        let bodyFont = NSFont.systemFont(ofSize: 12)

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            if index > 0 { result.append(NSAttributedString(string: "\n\n")) }

            if let text = page.attributedString, !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(text)
            } else if let image = PDFTools.render(page, scale: 3) {
                result.append(NSAttributedString(string: try VisionTools.text(in: image), attributes: [.font: bodyFont]))
            }
        }
        return result
    }

    // MARK: - Writing PDF

    /// Lays the text out on A4 pages with TextKit and draws each page into a PDF.
    /// (TextKit objects that aren't attached to a view are fine to use off the main thread.)
    private static func renderPDF(_ text: NSAttributedString, to output: URL) throws {
        let pageSize = CGSize(width: 595, height: 842)  // A4 in points (1/72 inch)
        let margin: CGFloat = 72                         // 1 inch
        let textSize = CGSize(width: pageSize.width - 2 * margin, height: pageSize.height - 2 * margin)

        // TextKit: storage (the text) → layout manager (positions glyphs) → containers (one per page).
        let storage = NSTextStorage(attributedString: text)
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)

        var pages: [NSTextContainer] = []
        while true {
            let container = NSTextContainer(size: textSize)
            layoutManager.addTextContainer(container)
            pages.append(container)
            let range = layoutManager.glyphRange(for: container)
            let reachedEnd = NSMaxRange(range) >= layoutManager.numberOfGlyphs
            let stuck = range.length == 0 && pages.count > 1  // e.g. an image taller than a page
            if reachedEnd || stuck { break }
        }

        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let temporary = SafeWrite.temporaryURL(near: output)
        guard let pdf = CGContext(temporary as CFURL, mediaBox: &mediaBox, nil) else {
            throw ToolError("Couldn't create \(output.lastPathComponent)")
        }

        for container in pages {
            pdf.beginPDFPage(nil)
            pdf.saveGState()
            // PDF coordinates start bottom-left; text is laid out top-down, so flip the page.
            pdf.translateBy(x: 0, y: pageSize.height)
            pdf.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)

            let glyphs = layoutManager.glyphRange(for: container)
            let origin = CGPoint(x: margin, y: margin)
            layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
            layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)

            NSGraphicsContext.restoreGraphicsState()
            pdf.restoreGState()
            pdf.endPDFPage()
        }
        pdf.closePDF()
        do {
            try SafeWrite.commit(temporary: temporary, to: output)
        } catch {
            SafeWrite.removeIfPresent(temporary)
            throw error
        }
    }

    // MARK: - LibreOffice

    private static func convertWithLibreOffice(_ url: URL, to format: DocumentFormat, output: URL) async throws -> URL {
        let fileManager = FileManager.default
        let workDir = fileManager.temporaryDirectory.appendingPathComponent("radialdrop-\(UUID().uuidString)")
        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDir) }

        // A private profile lets this work even while you have LibreOffice open.
        let profile = workDir.appendingPathComponent("profile")
        try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
        try await ExternalTool.libreOffice.run([
            "-env:UserInstallation=\(profile.absoluteURL.absoluteString)",
            "--convert-to", format.rawValue,
            "--outdir", workDir.path,
            url.path,
        ])

        let produced = workDir
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(format.rawValue)
        guard fileManager.fileExists(atPath: produced.path) else {
            throw ToolError("LibreOffice couldn't convert \(url.lastPathComponent)")
        }
        try fileManager.moveItem(at: produced, to: output)
        return output
    }
}
