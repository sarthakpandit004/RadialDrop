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
    var padding = 0.10       // fraction of the image width
    var cornerRadius = 0.02  // fraction of the image width
    var shadow = true
}

/// The finished picture. All sizes derive from `width`, so the same view renders
/// both the small preview and the full-resolution export.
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

    /// Largest preview width that fits in 560 × 400.
    private var previewWidth: CGFloat {
        let heightPerWidth = CGFloat(image.height) / CGFloat(image.width)
        let totalAspect = (1 + 2 * style.padding) / (heightPerWidth + 2 * style.padding)
        return min(560, 400 * totalAspect)
    }

    var body: some View {
        VStack(spacing: 16) {
            BeautifyCanvas(image: image, style: style, width: previewWidth)
                .frame(height: 400)

            HStack(spacing: 10) {
                ForEach(BeautifyStyle.backgrounds.indices, id: \.self) { index in
                    Circle()
                        .fill(LinearGradient(colors: BeautifyStyle.backgrounds[index],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Color.accentColor, lineWidth: style.background == index ? 3 : 0))
                        .onTapGesture { style.background = index }
                }
                Spacer()
                Toggle("Shadow", isOn: $style.shadow)
            }

            HStack {
                Text("Padding").frame(width: 60, alignment: .leading)
                Slider(value: $style.padding, in: 0...0.3)
                Text("Corners").frame(width: 60, alignment: .leading)
                Slider(value: $style.cornerRadius, in: 0...0.08)
            }

            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save Copy", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
    }

    /// ImageRenderer turns a SwiftUI view into a bitmap: here, at the image's real resolution.
    @MainActor
    private func save() {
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
