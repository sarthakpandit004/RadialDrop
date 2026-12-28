import SwiftUI

struct CropEditor: View {
    enum Ratio: String, CaseIterable, Identifiable {
        case original = "Original", square = "1:1", portrait = "4:5", wide = "16:9", tall = "9:16", classic = "4:3", photo = "3:2"

        var id: String { rawValue }

        func value(original: CGFloat) -> CGFloat {
            switch self {
            case .original: return original
            case .square: return 1
            case .portrait: return 4 / 5
            case .wide: return 16 / 9
            case .tall: return 9 / 16
            case .classic: return 4 / 3
            case .photo: return 3 / 2
            }
        }
    }

    let url: URL
    let image: CGImage
    let close: () -> Void

    @State private var ratio: Ratio = .square
    @State private var size: CGFloat = 1
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStartCenter: CGPoint?

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }

    private var cropRect: CGRect {
        let aspect = ratio.value(original: imageSize.width / imageSize.height)
        let width = min(imageSize.width, imageSize.height * aspect) * size
        let height = width / aspect
        let x = min(max(center.x * imageSize.width - width / 2, 0), imageSize.width - width)
        let y = min(max(center.y * imageSize.height - height / 2, 0), imageSize.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
            .integral
            .intersection(CGRect(origin: .zero, size: imageSize))
    }

    var body: some View {
        RDScreen(eyebrow: "Edit", title: "Crop", subtitle: url.lastPathComponent) {
            VStack(spacing: 14) {
                Picker("Aspect ratio", selection: $ratio) {
                    ForEach(Ratio.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                GeometryReader { geo in
                    let scale = min(geo.size.width / imageSize.width, geo.size.height / imageSize.height)
                    let displaySize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: displaySize.width, height: displaySize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay { cropOverlay(displaySize: displaySize, scale: scale) }
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.rdHairline, lineWidth: 1)
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: 280)

                HStack {
                    Text("Size").font(.system(size: 12, weight: .medium))
                    Slider(value: $size, in: 0.2...1)
                    Text("\(Int(cropRect.width)) × \(Int(cropRect.height))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                }
            }
        } footer: {
            HStack {
                Text("Drag the box to move it")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save Copy", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.rdEmber)
            }
        }
        .tint(.rdEmber)
        .frame(width: 640, height: 620)
    }

    private func cropOverlay(displaySize: CGSize, scale: CGFloat) -> some View {
        let rect = cropRect
        let shown = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                           width: rect.width * scale, height: rect.height * scale)
        return ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: displaySize))
                path.addRect(shown)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

            Path { $0.addRect(shown) }.stroke(Color.white, lineWidth: 1.5)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { value in
                    if dragStartCenter == nil { dragStartCenter = center }
                    let start = dragStartCenter ?? center
                    center = CGPoint(
                        x: min(max(start.x + value.translation.width / displaySize.width, 0), 1),
                        y: min(max(start.y + value.translation.height / displaySize.height, 0), 1)
                    )
                }
                .onEnded { _ in dragStartCenter = nil }
        )
    }

    private func save() {
        guard let cropped = image.cropping(to: cropRect) else { return }
        let url = url
        close()
        ActionRunner.runInBackground("Cropping") {
            [try ImageTools.saveEdited(cropped, from: url, suffix: "-cropped")]
        }
    }
}
