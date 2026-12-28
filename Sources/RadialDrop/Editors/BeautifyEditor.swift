import SwiftUI

struct BeautifyStyle {
    static let backgrounds: [[Color]] = [
        [Color(red: 0.42, green: 0.36, blue: 0.96), Color(red: 0.93, green: 0.36, blue: 0.66)],
        [.orange, .pink],
        [.mint, .blue],
        [.yellow, .orange],
        [Color(white: 0.28), Color(white: 0.05)],
        [Color(white: 0.98), Color(white: 0.82)],
    ]

    var background = 0
    var padding = 0.10
    var cornerRadius = 0.02
    var shadow = true
}

struct BeautifyCanvas: View {
    let image: CGImage
    let style: BeautifyStyle
    let width: CGFloat

    var body: some View {
        let imageWidth = width / (1 + 2 * style.padding)
        let imageHeight = imageWidth * CGFloat(image.height) / CGFloat(image.width)
        let padding = imageWidth * style.padding

        Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: imageWidth, height: imageHeight)
            .clipShape(RoundedRectangle(cornerRadius: imageWidth * style.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(style.shadow ? 0.4 : 0), radius: imageWidth * 0.025, y: imageWidth * 0.012)
            .frame(width: width, height: imageHeight + 2 * padding)
            .background(LinearGradient(colors: BeautifyStyle.backgrounds[style.background],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct BeautifyEditor: View {
    let url: URL
    let image: CGImage
    let close: () -> Void

    @State private var style = BeautifyStyle()

    private var previewWidth: CGFloat {
        let heightPerWidth = CGFloat(image.height) / CGFloat(image.width)
        let totalAspect = (1 + 2 * style.padding) / (heightPerWidth + 2 * style.padding)
        return min(520, 340 * totalAspect)
    }

    var body: some View {
        RDScreen(eyebrow: "Edit", title: "Beautify", subtitle: url.lastPathComponent) {
            VStack(spacing: 16) {
                BeautifyCanvas(image: image, style: style, width: previewWidth)
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 10) {
                    ForEach(BeautifyStyle.backgrounds.indices, id: \.self) { index in
                        Circle()
                            .fill(LinearGradient(colors: BeautifyStyle.backgrounds[index],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().stroke(Color.rdEmber, lineWidth: style.background == index ? 2 : 0))
                            .onTapGesture { style.background = index }
                    }
                    Spacer()
                    Toggle("Shadow", isOn: $style.shadow)
                        .toggleStyle(.switch)
                        .tint(.rdEmber)
                }

                HStack {
                    Text("Padding").font(.system(size: 12, weight: .medium)).frame(width: 60, alignment: .leading)
                    Slider(value: $style.padding, in: 0...0.3)
                    Text("Corners").font(.system(size: 12, weight: .medium)).frame(width: 60, alignment: .leading)
                    Slider(value: $style.cornerRadius, in: 0...0.08)
                }
            }
        } footer: {
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save Copy", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.rdEmber)
            }
        }
        .tint(.rdEmber)
        .frame(width: 600, height: 580)
    }

    @MainActor
    private func save() {
        HUD.shared.showProgress("Beautifying…")
        let fullWidth = CGFloat(image.width) * (1 + 2 * style.padding)
        let renderer = ImageRenderer(content: BeautifyCanvas(image: image, style: style, width: fullWidth))
        renderer.scale = 1
        guard let rendered = renderer.cgImage else {
            HUD.shared.finish("✕ Couldn't render the image")
            return
        }
        let url = url
        close()
        ActionRunner.runInBackground("Saving") {
            [try ImageTools.saveEdited(rendered, from: url, suffix: "-beautified", forcePNG: true)]
        }
    }
}
