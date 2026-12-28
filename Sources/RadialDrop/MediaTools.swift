import AVFoundation

enum MediaFormat: CaseIterable {
    case mp4, mov, mkv, webm, avi, gif, m4a, mp3, wav, flac, ogg, opus

    var ext: String { "\(self)" }
    var title: String { ext.uppercased() }

    var isAudioOnly: Bool { [.m4a, .mp3, .wav, .flac, .ogg, .opus].contains(self) }

    static let videoTargets: [MediaFormat] = [.mp4, .mov, .mkv, .webm, .avi, .gif, .m4a, .mp3, .wav]
    static let audioTargets: [MediaFormat] = [.mp3, .wav, .flac, .m4a, .ogg, .opus]

    /// Formats Apple's AVFoundation can write without ffmpeg.
    var avFileType: AVFileType? {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4a: return .m4a
        default: return nil
        }
    }

    /// The encoder settings passed to ffmpeg for this output format.
    var ffmpegOptions: [String] {
        let h264 = ["-c:v", "libx264", "-crf", "21", "-preset", "veryfast", "-pix_fmt", "yuv420p"]
        switch self {
        case .mp4: return h264 + ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
        case .mov: return h264 + ["-c:a", "aac", "-b:a", "192k"]
        case .mkv: return ["-c", "copy"]  // MKV can hold almost any codec, so just repackage
        case .webm: return ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-c:a", "libopus"]
        case .avi: return ["-c:v", "mpeg4", "-q:v", "4", "-c:a", "libmp3lame", "-q:a", "3"]
        case .gif:
            // Two-pass palette trick: GIFs only have 256 colors, so build the best palette first.
            return ["-an", "-vf", "fps=12,scale='min(640,iw)':-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse", "-loop", "0"]
        case .m4a: return ["-vn", "-c:a", "aac", "-b:a", "192k"]
        case .mp3: return ["-vn", "-c:a", "libmp3lame", "-q:a", "2"]
        case .wav: return ["-vn", "-c:a", "pcm_s16le"]
        case .flac: return ["-vn", "-c:a", "flac"]
        case .ogg: return ["-vn", "-c:a", "libopus", "-b:a", "160k"]  // Homebrew's ffmpeg has no Vorbis encoder
        case .opus: return ["-vn", "-c:a", "libopus", "-b:a", "128k"]
        }
    }
}

/// Video and audio work. Two engines:
/// - AVFoundation (built into macOS, uses the Apple Silicon media engine) for Apple formats.
/// - ffmpeg for everything else.
enum MediaTools {
    /// Inputs AVFoundation can read.
    private static let nativeInputs: Set<String> = ["mp4", "mov", "m4v", "m4a", "mp3", "wav", "aiff", "aif", "aac", "caf"]

    static func isNative(_ url: URL) -> Bool { nativeInputs.contains(url.pathExtension.lowercased()) }

    static func canConvert(_ url: URL, to format: MediaFormat) -> Bool {
        FFmpeg.isAvailable || (isNative(url) && format.avFileType != nil)
    }

    static func convert(_ url: URL, to format: MediaFormat) async throws -> URL {
        let output = FileNamer.output(for: url, ext: format.ext)

        if isNative(url), let fileType = format.avFileType {
            // Passthrough = copy the compressed data into a new container, no re-encoding.
            let preset = format == .m4a ? AVAssetExportPresetAppleM4A : AVAssetExportPresetPassthrough
            do {
                return try await export(AVURLAsset(url: url), to: output, preset: preset, fileType: fileType)
            } catch where FFmpeg.isAvailable {
                // e.g. the codec isn't allowed in that container; fall through to ffmpeg.
            }
        }
        return try await FFmpeg.convert(url, to: output, options: format.ffmpegOptions)
    }

    /// Re-encodes to HEVC (H.265), which is roughly half the size of H.264 at the same quality.
    static func compressVideo(_ url: URL) async throws -> URL {
        let output = FileNamer.output(for: url, ext: "mp4", suffix: "-compressed")
        if isNative(url) {
            return try await export(AVURLAsset(url: url), to: output, preset: AVAssetExportPresetHEVC1920x1080, fileType: .mp4)
        }
        return try await FFmpeg.convert(url, to: output, options: [
            "-c:v", "hevc_videotoolbox", "-q:v", "55", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k",
        ])
    }

    static func removeAudio(_ url: URL) async throws -> URL {
        let output = FileNamer.output(for: url, ext: url.pathExtension, suffix: "-muted")
        guard isNative(url) else {
            return try await FFmpeg.convert(url, to: output, options: ["-an", "-c:v", "copy"])
        }

        // Build a new "composition" that contains only the video tracks, then export it.
        let asset = AVURLAsset(url: url)
        let composition = AVMutableComposition()
        let duration = try await asset.load(.duration)
        for track in try await asset.loadTracks(withMediaType: .video) {
            let newTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            try newTrack?.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: .zero)
            newTrack?.preferredTransform = try await track.load(.preferredTransform)
        }
        let fileType: AVFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        return try await export(composition, to: output, preset: AVAssetExportPresetPassthrough, fileType: fileType)
    }

    /// Re-encodes a video so the file lands just under `maxBytes`.
    /// File size = bitrate × duration, so we work backwards from the size budget to a bitrate.
    static func fitVideo(_ url: URL, maxBytes: Int64, label: String) async throws -> URL {
        let originalSize = SizeEstimator.fileSize(url) ?? .max
        guard originalSize > maxBytes else { throw ToolError("Already under \(label)") }

        let seconds = try await duration(of: url)
        let audioBitrate = 96_000.0
        var totalBitrate = Double(maxBytes) * 8 * 0.94 / seconds  // 6% headroom for the container

        for _ in 0..<3 {
            let videoBitrate = totalBitrate - audioBitrate
            guard videoBitrate >= 150_000 else { throw ToolError("Too long to fit under \(label)") }

            // Fewer bits look better at a lower resolution.
            let maxHeight = videoBitrate < 700_000 ? 480 : videoBitrate < 2_000_000 ? 720 : 1080
            let kbps = Int(videoBitrate / 1000)
            let output = FileNamer.output(for: url, ext: "mp4", suffix: "-\(label.replacingOccurrences(of: " ", with: ""))")
            _ = try await FFmpeg.convert(url, to: output, options: [
                "-vf", "scale=-2:'min(\(maxHeight),ih)'",
                "-c:v", "libx264", "-preset", "medium",
                "-b:v", "\(kbps)k", "-maxrate", "\(kbps)k", "-bufsize", "\(kbps * 2)k",
                "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart",
            ])

            if let size = SizeEstimator.fileSize(output), size <= maxBytes { return output }
            try? FileManager.default.removeItem(at: output)
            totalBitrate *= 0.85  // encoder overshot: aim lower and retry
        }
        throw ToolError("Couldn't fit under \(label)")
    }

    static func duration(of url: URL) async throws -> Double {
        if isNative(url) {
            let seconds = try await AVURLAsset(url: url).load(.duration).seconds
            if seconds.isFinite, seconds > 0 { return seconds }
        }
        let staged = try FileAccess.stagedCopy(of: url)
        defer { FileAccess.removeStaged(staged) }
        let output = try await ExternalTool.ffprobe.run([
            "-show_entries", "format=duration", "-of", "csv=p=0", staged.path,
        ])
        guard let seconds = Double(output.trimmingCharacters(in: .whitespacesAndNewlines)), seconds > 0 else {
            throw ToolError("Couldn't read the length of \(url.lastPathComponent)")
        }
        return seconds
    }

    /// Evens out loudness to the streaming standard (-16 LUFS).
    static func normalizeAudio(_ url: URL) async throws -> URL {
        let output = FileNamer.output(for: url, ext: url.pathExtension, suffix: "-normalized")
        return try await FFmpeg.convert(url, to: output, options: ["-af", "loudnorm=I=-16:TP=-1.5:LRA=11"])
    }

    private static let trimmableByAVFoundation: [String: AVFileType] = ["mp4": .mp4, "m4v": .m4v, "mov": .mov, "m4a": .m4a]

    /// The trim editor uses Apple's player, so the file must be playable natively.
    static func canTrim(_ url: URL) -> Bool {
        isNative(url) && (trimmableByAVFoundation[url.pathExtension.lowercased()] != nil || FFmpeg.isAvailable)
    }

    static func trim(_ url: URL, to range: CMTimeRange) async throws -> URL {
        let ext = url.pathExtension.lowercased()
        let output = FileNamer.output(for: url, ext: ext, suffix: "-trimmed")
        if let fileType = trimmableByAVFoundation[ext] {
            return try await export(AVURLAsset(url: url), to: output, preset: AVAssetExportPresetPassthrough,
                                    fileType: fileType, timeRange: range)
        }
        // AVFoundation can't write MP3/WAV/AIFF, so cut those with ffmpeg (stream copy, no quality loss).
        return try await FFmpeg.convert(url, to: output, options: [
            "-ss", String(format: "%.3f", range.start.seconds),
            "-to", String(format: "%.3f", range.end.seconds),
            "-c", "copy",
        ])
    }

    private static func export(_ asset: AVAsset, to output: URL, preset: String, fileType: AVFileType,
                               timeRange: CMTimeRange? = nil) async throws -> URL {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ToolError("Can't export this file")
        }
        let temporary = SafeWrite.temporaryURL(near: output).appendingPathExtension(output.pathExtension)
        session.outputURL = temporary
        session.outputFileType = fileType
        if let timeRange { session.timeRange = timeRange }
        await session.export()

        guard session.status == .completed else {
            SafeWrite.removeIfPresent(temporary)
            if JobControl.shared.isCancelled { throw ToolError("Cancelled") }
            throw session.error ?? ToolError("Export failed")
        }
        do {
            try SafeWrite.commit(temporary: temporary, to: output)
        } catch {
            SafeWrite.removeIfPresent(temporary)
            throw error
        }
        return output
    }
}
