import Foundation

/// Decides which slices appear, based on the wheel and the dragged file types.
enum ActionRegistry {
    static func actions(for wheel: WheelKind, files: [URL]) -> [WheelAction] {
        let kinds = Set(files.map(FileKind.of))
        switch wheel {
        case .convert: return convertActions(files: files, kinds: kinds)
        case .edit: return editActions(files: files, kinds: kinds)
        case .general: return FileActions.all
        }
    }

    private static func convertActions(files: [URL], kinds: Set<FileKind>) -> [WheelAction] {
        let extensions = Set(files.map { $0.pathExtension.lowercased() })
        // Hide the format the files are already in (when they all share one).
        func isCurrentFormat(_ candidates: Set<String>) -> Bool {
            extensions.count == 1 && candidates.contains(extensions.first!)
        }

        if kinds == [.image] {
            return ImageFormat.allCases
                .filter { $0.isAvailable && !isCurrentFormat($0.extensions) }
                .map { format in
                    WheelAction(title: format.title, symbol: format == .pdf ? "doc.richtext" : "photo",
                                work: .eachFile { [try await ImageTools.convert($0, to: format)] })
                }
        }
        if kinds == [.video] || kinds == [.audio] {
            let targets = kinds == [.video] ? MediaFormat.videoTargets : MediaFormat.audioTargets
            return targets
                .filter { format in
                    !isCurrentFormat([format.ext]) && files.allSatisfy { MediaTools.canConvert($0, to: format) }
                }
                .map { format in
                    WheelAction(title: format.title, symbol: mediaSymbol(format),
                                work: .eachFile { [try await MediaTools.convert($0, to: format)] })
                }
        }
        if kinds == [.document] {
            return DocumentFormat.allCases
                .filter { !isCurrentFormat($0.extensions) }
                .map { format in
                    WheelAction(title: format.title, symbol: documentSymbol(format),
                                work: .eachFile { [try await DocumentTools.convert($0, to: format)] })
                }
        }
        if kinds == [.pdf] {
            return [
                WheelAction(title: "DOCX", symbol: documentSymbol(.docx),
                            work: .eachFile { [try await DocumentTools.convert($0, to: .docx)] }),
                WheelAction(title: "RTF", symbol: documentSymbol(.rtf),
                            work: .eachFile { [try await DocumentTools.convert($0, to: .rtf)] }),
                WheelAction(title: "PNG", symbol: "photo", work: .eachFile(PDFTools.toPNG)),
                WheelAction(title: "TXT", symbol: "text.alignleft", work: .eachFile(PDFTools.toText)),
            ]
        }
        return []
    }

    private static func documentSymbol(_ format: DocumentFormat) -> String {
        switch format {
        case .pdf: return "doc.richtext"
        case .txt: return "text.alignleft"
        case .html: return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text"
        }
    }

    private static func editActions(files: [URL], kinds: Set<FileKind>) -> [WheelAction] {
        let single = files.count == 1
        let trim = WheelAction(title: "Trim", symbol: "timeline.selection", work: .immediate(Editors.trim))

        if kinds == [.image] {
            var actions: [WheelAction] = []
            if single {
                actions += [
                    WheelAction(title: "Crop", symbol: "crop", work: .immediate(Editors.crop)),
                    WheelAction(title: "Beautify", symbol: "sparkles", work: .immediate(Editors.beautify)),
                ]
            }
            return actions + [
                WheelAction(title: "Compress", symbol: "arrow.down.circle", work: .eachFile { [try ImageTools.compress($0)] }),
                WheelAction(title: "Half Size", symbol: "arrow.down.right.and.arrow.up.left", work: .eachFile { [try ImageTools.halfSize($0)] }),
                WheelAction(title: "Strip EXIF", symbol: "eye.slash", work: .eachFile { [try ImageTools.stripMetadata($0)] }),
                WheelAction(title: "Get Text", symbol: "text.viewfinder", work: .eachFile(VisionTools.extractText)),
                WheelAction(title: "Redact", symbol: "theatermasks", work: .eachFile(VisionTools.redact)),
            ]
        }
        if kinds == [.video] {
            let canEdit = files.allSatisfy { MediaTools.isNative($0) } || FFmpeg.isAvailable
            guard canEdit else { return [] }
            var actions = [
                WheelAction(title: "Compress", symbol: "arrow.down.circle", work: .eachFile { [try await MediaTools.compressVideo($0)] }),
                WheelAction(title: "Mute", symbol: "speaker.slash", work: .eachFile { [try await MediaTools.removeAudio($0)] }),
            ]
            if single, MediaTools.canTrim(files[0]) { actions.insert(trim, at: 0) }
            return actions
        }
        if kinds == [.audio] {
            var actions: [WheelAction] = []
            if single, MediaTools.canTrim(files[0]) { actions.append(trim) }
            if FFmpeg.isAvailable {
                actions.append(WheelAction(title: "Normalize", symbol: "waveform", work: .eachFile { [try await MediaTools.normalizeAudio($0)] }))
            }
            return actions
        }
        if kinds == [.pdf] {
            var actions = [WheelAction(title: "Split", symbol: "scissors", work: .eachFile(PDFTools.splitPages))]
            if files.count > 1 {
                actions.append(WheelAction(title: "Merge", symbol: "rectangle.stack", work: .allFiles(PDFTools.merge)))
            }
            return actions
        }
        return []
    }

    private static func mediaSymbol(_ format: MediaFormat) -> String {
        if format == .gif { return "photo.stack" }
        return format.isAudioOnly ? "music.note" : "film"
    }
}
