import Foundation
import UniformTypeIdentifiers

/// Decides which slices appear, based on the wheel and the dragged file types.
enum ActionRegistry {
    static func actions(for wheel: WheelKind, files: [URL]) -> [WheelAction] {
        let built: [WheelAction]
        switch wheel {
        case .convert: built = convertActions(files: files)
        case .edit: built = editActions(files: files)
        case .general: built = FileActions.all
        }
        return repeatingLast(built, wheel: wheel)
    }

    /// The kind that most of the selection belongs to. Ties prefer images, then video, PDF, documents, audio.
    static func dominantKind(_ files: [URL]) -> FileKind? {
        let order: [FileKind] = [.image, .video, .pdf, .document, .audio]
        var best: FileKind?
        var bestCount = 0
        for kind in order {
            let count = files.filter { FileKind.of($0) == kind }.count
            if count > bestCount {
                best = kind
                bestCount = count
            }
        }
        return best
    }

    static func hint(for wheel: WheelKind, files: [URL]) -> String? {
        guard wheel != .general, let kind = dominantKind(files) else { return nil }
        let matching = files.filter { FileKind.of($0) == kind }.count
        let skipped = files.count - matching
        guard skipped > 0 else { return nil }
        let noun = matching == 1 ? kindNameSingular(kind) : kindName(kind)
        return "\(matching) \(noun) · \(skipped) skipped"
    }

    private static func convertActions(files: [URL]) -> [WheelAction] {
        guard let kind = dominantKind(files) else { return sendReadyActions(for: files) }
        let subset = files.filter { FileKind.of($0) == kind }
        let extensions = Set(subset.map { $0.pathExtension.lowercased() })
        func isCurrentFormat(_ candidates: Set<String>) -> Bool {
            extensions.count == 1 && candidates.contains(extensions.first!)
        }
        let acceptsKind: (URL) -> Bool = { FileKind.of($0) == kind }

        var actions: [WheelAction] = []
        if kind == .image {
            actions = ImageFormat.allCases
                .filter { $0.isAvailable && !isCurrentFormat($0.extensions) }
                .map { format in
                    WheelAction(title: format.title, symbol: format.symbol,
                                work: .eachFile { [try await ImageTools.convert($0, to: format)] },
                                estimate: { SizeEstimator.imageConversion($0, to: format) },
                                accepts: acceptsKind)
                }
        } else if kind == .video || kind == .audio {
            let targets = kind == .video ? MediaFormat.videoTargets : MediaFormat.audioTargets
            actions = targets
                .filter { format in
                    !isCurrentFormat([format.ext]) && subset.allSatisfy { MediaTools.canConvert($0, to: format) }
                }
                .map { format in
                    WheelAction(title: format.title, symbol: mediaSymbol(format),
                                work: .eachFile { [try await MediaTools.convert($0, to: format)] },
                                estimate: { await SizeEstimator.media($0, to: format) },
                                accepts: acceptsKind)
                }
        } else if kind == .document {
            if subset.allSatisfy(DocumentTools.isOfficeFile) {
                actions = ExternalTool.libreOffice.isAvailable
                    ? [WheelAction(title: "PDF", symbol: "doc.richtext",
                                   work: .eachFile { [try await DocumentTools.convert($0, to: .pdf)] },
                                   accepts: DocumentTools.isOfficeFile)]
                    : []
            } else {
                actions = DocumentFormat.allCases
                    .filter { !isCurrentFormat($0.extensions) }
                    .map { format in
                        WheelAction(title: format.title, symbol: documentSymbol(format),
                                    work: .eachFile { [try await DocumentTools.convert($0, to: format)] },
                                    accepts: { FileKind.of($0) == .document && !DocumentTools.isOfficeFile($0) })
                    }
            }
        } else if kind == .pdf {
            actions = [
                WheelAction(title: "DOCX", symbol: documentSymbol(.docx),
                            work: .eachFile { [try await DocumentTools.convert($0, to: .docx)] },
                            accepts: acceptsKind),
                WheelAction(title: "RTF", symbol: documentSymbol(.rtf),
                            work: .eachFile { [try await DocumentTools.convert($0, to: .rtf)] },
                            accepts: acceptsKind),
                WheelAction(title: "PNG", symbol: "photo", work: .eachFile(PDFTools.toPNG), accepts: acceptsKind),
                WheelAction(title: "TXT", symbol: "text.alignleft", work: .eachFile(PDFTools.toText), accepts: acceptsKind),
            ]
        }

        return actions
    }

    private static func editActions(files: [URL]) -> [WheelAction] {
        guard let kind = dominantKind(files) else { return sendReadyActions(for: files) }
        let subset = files.filter { FileKind.of($0) == kind }
        let single = subset.count == 1 && files.count == 1
        let trim = WheelAction(title: "Trim", symbol: "timeline.selection", work: .immediate(Editors.trim),
                               accepts: { FileKind.of($0) == .video || FileKind.of($0) == .audio })
        let acceptsKind: (URL) -> Bool = { FileKind.of($0) == kind }

        if kind == .image {
            var actions = sendReadyActions(for: files)
            if single {
                actions += [
                    WheelAction(title: "Crop", symbol: "crop", work: .immediate(Editors.crop), accepts: acceptsKind),
                    WheelAction(title: "Beautify", symbol: "sparkles", work: .immediate(Editors.beautify), accepts: acceptsKind),
                ]
            }
            if VisionTools.canRemoveBackground {
                actions.append(WheelAction(title: "Remove BG", symbol: "person.crop.rectangle",
                                           work: .eachFile(VisionTools.removeBackground), accepts: acceptsKind))
            }
            let maxBytes = Settings.shared.imageTargetBytes
            let label = "Under \(Settings.sizeLabel(kilobytes: Settings.shared.imageTargetKB))"
            return actions + [
                WheelAction(title: label, symbol: "scalemass",
                            work: .eachFile { [try ImageTools.fitToSize($0, maxBytes: maxBytes, label: label)] },
                            estimate: { SizeEstimator.fit($0, maxBytes: maxBytes) },
                            accepts: acceptsKind),
                WheelAction(title: "Compress", symbol: "arrow.down.circle",
                            work: .eachFile { [try ImageTools.compress($0)] },
                            estimate: { url in
                                let ext = url.pathExtension.lowercased()
                                let keepsHEIC = ext == "heic" || ext == "heif"
                                let keepsJPEG = ext == "jpg" || ext == "jpeg"
                                let type = keepsHEIC ? UTType.heic : UTType.jpeg
                                return SizeEstimator.image(url, type: type.identifier, quality: 0.6, flatten: !keepsHEIC && !keepsJPEG)
                            },
                            accepts: acceptsKind),
                WheelAction(title: "Half Size", symbol: "arrow.down.right.and.arrow.up.left",
                            work: .eachFile { [try ImageTools.halfSize($0)] },
                            estimate: { url in
                                guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
                                return SizeEstimator.image(url, type: type.identifier, quality: 0.9, flatten: false, pixelFactor: 0.25)
                            },
                            accepts: acceptsKind),
                WheelAction(title: "Strip EXIF", symbol: "eye.slash",
                            work: .eachFile { [try ImageTools.stripMetadata($0)] },
                            accepts: acceptsKind),
                WheelAction(title: "Get Text", symbol: "text.viewfinder", work: .eachFile(VisionTools.extractText), accepts: acceptsKind),
                WheelAction(title: "Redact", symbol: "theatermasks", work: .eachFile(VisionTools.redact), accepts: acceptsKind),
            ]
        }
        if kind == .video {
            let canEdit = subset.allSatisfy { MediaTools.isNative($0) } || FFmpeg.isAvailable
            guard canEdit else { return sendReadyActions(for: files) }
            var actions = sendReadyActions(for: files) + [
                WheelAction(title: "Compress", symbol: "arrow.down.circle",
                            work: .eachFile { [try await MediaTools.compressVideo($0)] },
                            accepts: acceptsKind),
                WheelAction(title: "Mute", symbol: "speaker.slash",
                            work: .eachFile { [try await MediaTools.removeAudio($0)] },
                            accepts: acceptsKind),
            ]
            if FFmpeg.isAvailable {
                let maxBytes = Settings.shared.videoTargetBytes
                let label = "Under \(Settings.shared.videoTargetMB) MB"
                actions.insert(WheelAction(title: label, symbol: "scalemass",
                                           work: .eachFile { [try await MediaTools.fitVideo($0, maxBytes: maxBytes, label: label)] },
                                           estimate: { SizeEstimator.fit($0, maxBytes: maxBytes) },
                                           accepts: acceptsKind), at: min(3, actions.count))
            }
            if single, MediaTools.canTrim(subset[0]) { actions.insert(trim, at: 0) }
            return actions
        }
        if kind == .audio {
            var actions: [WheelAction] = []
            if single, MediaTools.canTrim(subset[0]) { actions.append(trim) }
            if FFmpeg.isAvailable {
                actions.append(WheelAction(title: "Normalize", symbol: "waveform",
                                           work: .eachFile { [try await MediaTools.normalizeAudio($0)] },
                                           accepts: acceptsKind))
            }
            return actions
        }
        if kind == .pdf {
            var actions = sendReadyActions(for: files) + [
                WheelAction(title: "Compress", symbol: "arrow.down.circle",
                            work: .eachFile { [try PDFTools.compress($0)] },
                            accepts: acceptsKind),
                WheelAction(title: "Split", symbol: "scissors", work: .eachFile(PDFTools.splitPages), accepts: acceptsKind),
            ]
            if subset.count > 1 {
                actions.append(WheelAction(title: "Merge", symbol: "rectangle.stack",
                                           work: .allFiles(PDFTools.merge),
                                           accepts: acceptsKind))
            }
            return actions
        }
        return sendReadyActions(for: files)
    }

    private static func sendReadyActions(for files: [URL]) -> [WheelAction] {
        guard files.contains(where: SendReady.accepts) else { return [] }
        return [SendReady.Destination.email, .message, .web].map { destination in
            sendReadyAction(destination)
        }
    }

    private static func sendReadyAction(_ destination: SendReady.Destination) -> WheelAction {
        let symbol = destination == .web ? "globe" : destination == .email ? "envelope" : "message"
        let afterSuccess: (([URL]) -> Void)? = destination == .email ? { urls in
            SendReady.composeEmail(with: urls)
        } : nil
        return WheelAction(
            title: destination.title,
            symbol: symbol,
            work: .eachFile { try await SendReady.prepare($0, for: destination) },
            estimate: { url in estimateSendReady(url, for: destination) },
            accepts: SendReady.accepts,
            afterSuccess: afterSuccess
        )
    }

    private static func estimateSendReady(_ url: URL, for destination: SendReady.Destination) -> Int64? {
        let size = SizeEstimator.fileSize(url) ?? 0
        switch FileKind.of(url) {
        case .image:
            if size > destination.imageLimit {
                return SizeEstimator.fit(url, maxBytes: destination.imageLimit)
            }
            return SizeEstimator.imageConversion(url, to: .jpeg) ?? size
        case .video:
            return size > destination.videoLimit
                ? SizeEstimator.fit(url, maxBytes: destination.videoLimit)
                : size
        default:
            return size
        }
    }

    private static func repeatingLast(_ actions: [WheelAction], wheel: WheelKind) -> [WheelAction] {
        guard let title = LastAction.title(for: wheel),
              let match = actions.first(where: { $0.title == title }) else { return actions }
        let again = WheelAction(title: "Again", symbol: "arrow.clockwise", work: match.work,
                                estimate: match.estimate, accepts: match.accepts, afterSuccess: match.afterSuccess)
        return [again] + actions
    }

    private static func documentSymbol(_ format: DocumentFormat) -> String {
        switch format {
        case .pdf: return "doc.richtext"
        case .txt: return "text.alignleft"
        case .html: return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text"
        }
    }

    private static func mediaSymbol(_ format: MediaFormat) -> String {
        if format == .gif { return "photo.stack" }
        return format.isAudioOnly ? "music.note" : "film"
    }

    private static func kindName(_ kind: FileKind) -> String {
        switch kind {
        case .image: return "images"
        case .pdf: return "PDFs"
        case .video: return "videos"
        case .audio: return "audio files"
        case .document: return "documents"
        case .other: return "files"
        }
    }

    private static func kindNameSingular(_ kind: FileKind) -> String {
        switch kind {
        case .image: return "image"
        case .pdf: return "PDF"
        case .video: return "video"
        case .audio: return "audio file"
        case .document: return "document"
        case .other: return "file"
        }
    }
}
