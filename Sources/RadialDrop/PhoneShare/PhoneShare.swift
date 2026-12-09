import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// "Phone" slice: serves the files on the local network and shows a QR code to scan.
enum PhoneShare {
    private static var activeServers: [PhoneShareServer] = []
    private static let autoStopAfter: TimeInterval = 15 * 60

    static func share(_ files: [URL]) {
        let regularFiles = files.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
        guard !regularFiles.isEmpty else {
            HUD.shared.finish("✕ Folders can't be shared to a phone yet")
            return
        }

        let server = PhoneShareServer(files: regularFiles)
        activeServers.append(server)
        let stop = {
            server.stop()
            activeServers.removeAll { $0 === server }
        }

        server.onError = { message in
            stop()
            HUD.shared.finish("✕ \(message)")
        }
        server.onReady = { url in
            let window = Editors.present(title: "Share to Phone", onClose: stop) { close in
                NSHostingController(rootView: PhoneShareView(url: url, files: regularFiles, stop: close))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + autoStopAfter) { [weak window] in window?.close() }
        }
        server.start()
    }
}

private struct PhoneShareView: View {
    let url: URL
    let files: [URL]
    let stop: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            Text("Scan with your phone's camera").font(.headline)

            if let qr = Self.qrCode(for: url.absoluteString) {
                Image(nsImage: qr)
                    .interpolation(.none)  // keep the QR squares sharp
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(10)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Text(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(url.absoluteString)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle(.secondary)

            Text("Works on iPhone and Android. The phone must be on the same Wi-Fi. Sharing stops when you close this window or after 15 minutes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(copied ? "Copied" : "Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    copied = true
                }
                Button("Stop Sharing", action: stop).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    /// Core Image draws QR codes; each module comes out as 1 pixel, so scale it up.
    private static func qrCode(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
