import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Quick output-size predictions for the hover preview. Each must take well under a second,
/// so instead of doing the real work we encode a smaller sample or use arithmetic.
enum SizeEstimator {
    static func fileSize(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    // MARK: - Images

    /// Encodes five full-resolution tiles (center + four quadrants) and scales their
    /// bytes-per-pixel up to the whole picture. Tiles keep the real detail level;
    /// a shrunken copy would not, and compresses very differently.
    /// `pixelFactor` is the output's share of the original pixels (0.25 for "Half Size").
    static func image(_ url: URL, type: String, quality: Double?, flatten: Bool, pixelFactor: Double = 1) -> Int64? {
        guard var image = try? ImageTools.uprightImage(url, scale: pixelFactor.squareRoot()).image else { return nil }
        if flatten { image = ImageTools.flattenOnWhite(image) }

        let width = image.width, height = image.height
        let tile = min(512, width, height)
        let centers = [(0.5, 0.5), (0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]

        var sampledBytes = 0, sampledPixels = 0
        for (fx, fy) in centers {
            let x = min(max(Int(Double(width) * fx) - tile / 2, 0), width - tile)
            let y = min(max(Int(Double(height) * fy) - tile / 2, 0), height - tile)
            guard let piece = image.cropping(to: CGRect(x: x, y: y, width: tile, height: tile)),
                  let bytes = ImageTools.encode(piece, type: type, quality: quality)?.count else { continue }
            sampledBytes += bytes
            sampledPixels += tile * tile
        }
        guard sampledPixels > 0 else { return nil }
        return Int64(Double(sampledBytes) * Double(width * height) / Double(sampledPixels))
    }

    static func imageConversion(_ url: URL, to format: ImageFormat) -> Int64? {
        guard format.externalTool == nil, format != .pdf else { return nil }
        return image(url, type: format.utType.identifier, quality: format.isLossy ? 0.9 : nil,
                     flatten: !format.supportsTransparency)
    }

    // MARK: - Audio & video

    /// Typical bitrates (bits per second) of the encoder settings in MediaFormat.
    private static let audioBitrates: [MediaFormat: Double] = [
        .mp3: 190_000, .m4a: 192_000, .ogg: 160_000, .opus: 128_000,
        .wav: 1_411_200,   // 44.1 kHz × 16-bit × 2 channels
        .flac: 850_000,    // lossless, roughly 60% of WAV
    ]

    /// Audio output size = bitrate × duration ÷ 8 bits per byte.
    static func media(_ url: URL, to format: MediaFormat) async -> Int64? {
        if [.mp4, .mov, .mkv].contains(format), FileKind.of(url) == .video, MediaTools.isNative(url) || format == .mkv {
            return fileSize(url)  // repackaged without re-encoding: about the same size
        }
        guard let bitrate = audioBitrates[format],
              let seconds = try? await MediaTools.duration(of: url) else { return nil }
        return Int64(bitrate * seconds / 8)
    }

    /// "Fit size" never exceeds its target; if the file is already smaller it stays put.
    static func fit(_ url: URL, maxBytes: Int64) -> Int64? {
        guard let size = fileSize(url) else { return nil }
        return min(size, Int64(Double(maxBytes) * 0.97))
    }
}
