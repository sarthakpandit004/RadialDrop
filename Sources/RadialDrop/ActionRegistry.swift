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
        if kinds == [.image] {
            // Hide the format the files are already in (when they all share one).
            let extensions = Set(files.map { $0.pathExtension.lowercased() })
            return ImageFormat.allCases
                .filter { format in !(extensions.count == 1 && format.extensions.contains(extensions.first!)) }
                .map { format in
                    WheelAction(title: format.title, symbol: format == .pdf ? "doc.richtext" : "photo",
                                work: .eachFile { [try ImageTools.convert($0, to: format)] })
                }
        }
        if kinds == [.pdf] {
            return [
                WheelAction(title: "PNG", symbol: "photo", work: .eachFile(PDFTools.toPNG)),
                WheelAction(title: "TXT", symbol: "text.alignleft", work: .eachFile(PDFTools.toText)),
            ]
        }
        return []
    }

    private static func editActions(files: [URL], kinds: Set<FileKind>) -> [WheelAction] {
        if kinds == [.image] {
            return [
                WheelAction(title: "Compress", symbol: "arrow.down.circle", work: .eachFile { [try ImageTools.compress($0)] }),
                WheelAction(title: "Half Size", symbol: "arrow.down.right.and.arrow.up.left", work: .eachFile { [try ImageTools.halfSize($0)] }),
                WheelAction(title: "Strip EXIF", symbol: "eye.slash", work: .eachFile { [try ImageTools.stripMetadata($0)] }),
            ]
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
}
