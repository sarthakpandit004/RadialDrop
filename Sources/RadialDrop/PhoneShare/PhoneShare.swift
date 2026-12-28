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
                NSHostingController(rootView: PhoneShareView(url: url, pin: server.pin, files: regularFiles, server: server, stop: close))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + autoStopAfter) { [weak window] in window?.close() }
        }
        server.start()
    }
}

private struct PhoneShareView: View {
    let url: URL
    let pin: String
    let files: [URL]
    let server: PhoneShareServer
    let stop: () -> Void
    @State private var copied = false
    @State private var status = "Waiting for a download"

    var body: some View {
        RDScreen(
            eyebrow: "To Phone",
            title: "Scan, then enter the PIN",
            subtitle: files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
        ) {
            VStack(spacing: 14) {
                if let qr = Self.qrCode(for: url.absoluteString) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 196, height: 196)
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.rdHairline, lineWidth: 1)
                        )
                }

                Text(pin)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .tracking(6)
                    .monospacedDigit()

                Text(status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rdEmber)

                Text(url.absoluteString)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                Text("Same Wi-Fi. Sharing stops when this window closes or after 15 minutes.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .onAppear {
                server.onDownload = { done, total in
                    status = done >= total ? "Download finished" : "Downloaded \(done) of \(total)"
                }
            }
        } footer: {
            HStack {
                Button(copied ? "Copied" : "Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    copied = true
                }
                Spacer()
                Button("Stop Sharing", action: stop)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.rdEmber)
            }
        }
        .frame(width: 380, height: 560)
    }

    private static func qrCode(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
