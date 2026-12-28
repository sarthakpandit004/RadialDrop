import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

/// On-device machine learning via Apple's Vision framework (runs on the Neural Engine).
enum VisionTools {
    // MARK: - OCR

    static func recognizeText(in image: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    /// Lines of text in reading order (Vision returns them top to bottom).
    static func text(in image: CGImage) throws -> String {
        try recognizeText(in: image)
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    static func extractText(_ url: URL) throws -> [URL] {
        let text = try text(in: ImageTools.uprightImage(url, scale: 1).image)
        guard !text.isEmpty else { throw ToolError("No text found in \(url.lastPathComponent)") }
        let output = FileNamer.output(for: url, ext: "txt")
        let temporary = SafeWrite.temporaryURL(near: output)
        try text.write(to: temporary, atomically: true, encoding: .utf8)
        try SafeWrite.commit(temporary: temporary, to: output)
        return [output]
    }

    // MARK: - Remove background

    static var canRemoveBackground: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }

    /// Cuts out the main subject (people, pets, objects) onto a transparent background.
    static func removeBackground(_ url: URL) throws -> [URL] {
        guard #available(macOS 14, *) else { throw ToolError("Needs macOS 14 or later") }

        let image = try ImageTools.uprightImage(url, scale: 1).image
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])

        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ToolError("No clear subject found in \(url.lastPathComponent)")
        }
        // The full-size photo with everything except the subjects made transparent.
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let cutout = CIContext().createCGImage(masked, from: masked.extent) else {
            throw ToolError("Couldn't create the cutout")
        }
        return [try ImageTools.saveEdited(cutout, from: url, suffix: "-nobg", forcePNG: true)]
    }

    // MARK: - Redaction

    /// Emails, and phone/card/account-like runs of 8+ digits and separators.
    private static let sensitivePatterns = [
        try! NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive),
        try! NSRegularExpression(pattern: #"\+?\d[\d \-().]{6,}\d"#),
    ]

    /// Pixelates faces and blacks out sensitive text, saving "name-redacted".
    static func redact(_ url: URL) throws -> [URL] {
        let image = try ImageTools.uprightImage(url, scale: 1).image
        let size = CGSize(width: image.width, height: image.height)

        let faceRequest = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([faceRequest])
        // Vision uses 0...1 coordinates with the origin at the bottom-left, same as Core Graphics.
        let faces = (faceRequest.results ?? []).map { face in
            VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
                .insetBy(dx: -0.15 * face.boundingBox.width * size.width, dy: -0.15 * face.boundingBox.height * size.height)
        }
        let textBoxes = try sensitiveTextBoxes(in: image)

        guard !faces.isEmpty || !textBoxes.isEmpty else {
            throw ToolError("No faces or sensitive text found")
        }

        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ToolError("Couldn't redact \(url.lastPathComponent)") }

        let fullRect = CGRect(origin: .zero, size: size)
        context.draw(image, in: fullRect)

        if !faces.isEmpty, let pixelated = pixelate(image) {
            for face in faces {
                context.saveGState()
                context.addEllipse(in: face)
                context.clip()
                context.draw(pixelated, in: fullRect)
                context.restoreGState()
            }
        }

        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for box in textBoxes {
            context.fill(box.insetBy(dx: -3, dy: -3))
        }

        guard let result = context.makeImage() else { throw ToolError("Couldn't redact \(url.lastPathComponent)") }
        return [try ImageTools.saveEdited(result, from: url, suffix: "-redacted")]
    }

    private static func sensitiveTextBoxes(in image: CGImage) throws -> [CGRect] {
        var boxes: [CGRect] = []
        for observation in try recognizeText(in: image) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let line = candidate.string
            for pattern in sensitivePatterns {
                for match in pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let range = Range(match.range, in: line),
                          let box = try candidate.boundingBox(for: range)?.boundingBox else { continue }
                    boxes.append(VNImageRectForNormalizedRect(box, image.width, image.height))
                }
            }
        }
        return boxes
    }

    private static func pixelate(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.pixellate()
        filter.inputImage = input
        filter.scale = Float(max(image.width, image.height)) / 60
        filter.center = .zero
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }
}
