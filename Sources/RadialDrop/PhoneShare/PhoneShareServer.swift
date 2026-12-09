import Foundation
import Network
import UniformTypeIdentifiers

/// A tiny web server that lets any phone on the same Wi-Fi download the shared files.
///
/// HTTP is just text over a TCP connection: the phone sends "GET /path HTTP/1.1" plus
/// some header lines, and we reply with a status line, headers, a blank line, then the bytes.
/// Apple's Network framework (NWListener / NWConnection) handles the TCP part.
final class PhoneShareServer {
    let files: [URL]
    /// A random secret in every URL, so other people on the network can't guess the address.
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    private let queue = DispatchQueue(label: "RadialDrop.PhoneShare")
    private var listener: NWListener?
    private var didReportReady = false

    /// Called on the main thread.
    var onReady: ((URL) -> Void)?
    var onError: ((String) -> Void)?

    init(files: [URL]) {
        self.files = files
    }

    func start() {
        do {
            let listener = try NWListener(using: .tcp, on: .any)  // .any = let macOS pick a free port
            listener.stateUpdateHandler = { [weak self] state in self?.listenerChanged(state) }
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onError?(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard !didReportReady else { return }
            didReportReady = true
            guard let port = listener?.port?.rawValue, let ip = Self.localIPAddress(),
                  let url = URL(string: "http://\(ip):\(port)/\(token)/") else {
                DispatchQueue.main.async { self.onError?("Connect to Wi-Fi to share to a phone") }
                return
            }
            DispatchQueue.main.async { self.onReady?(url) }
        case .failed(let error):
            DispatchQueue.main.async { self.onError?(error.localizedDescription) }
        default:
            break
        }
    }

    // MARK: - Requests

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    /// Reads until the blank line that ends the request headers.
    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }

            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(to: String(decoding: buffer[..<end.lowerBound], as: UTF8.self), on: connection)
            } else if isComplete || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.receiveRequest(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: String, on connection: NWConnection) {
        // First line looks like: GET /abc123/f/0 HTTP/1.1
        let parts = request.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard parts.count >= 2, parts[0] == "GET" else {
            return send(connection, status: "405 Method Not Allowed", contentType: "text/plain", body: Data("Not allowed".utf8))
        }

        let path = String(parts[1])
        let home = "/\(token)/"
        let filePrefix = home + "f/"

        if path == home || path == "/\(token)" {
            send(connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(downloadPage().utf8))
        } else if path.hasPrefix(filePrefix), let index = Int(path.dropFirst(filePrefix.count)), files.indices.contains(index) {
            sendFile(files[index], on: connection)
        } else {
            send(connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }
    }

    // MARK: - Responses

    private func send(_ connection: NWConnection, status: String, contentType: String, body: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Streams the file in 1 MB pieces, so even huge videos don't need to fit in memory.
    private func sendFile(_ url: URL, on connection: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = SizeEstimator.fileSize(url) else {
            return send(connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }
        let mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let encodedName = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file"
        let head = """
        HTTP/1.1 200 OK\r
        Content-Type: \(mimeType)\r
        Content-Length: \(size)\r
        Content-Disposition: attachment; filename*=UTF-8''\(encodedName)\r
        Connection: close\r
        \r

        """
        connection.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                try? handle.close()
                return connection.cancel()
            }
            self?.sendNextChunk(from: handle, on: connection)
        })
    }

    private func sendNextChunk(from handle: FileHandle, on connection: NWConnection) {
        let chunk = handle.readData(ofLength: 1 << 20)
        if chunk.isEmpty {
            try? handle.close()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                try? handle.close()
                return connection.cancel()
            }
            self?.sendNextChunk(from: handle, on: connection)
        })
    }

    private func downloadPage() -> String {
        let rows = files.enumerated().map { index, url -> String in
            let size = ByteCountFormatter.string(fromByteCount: SizeEstimator.fileSize(url) ?? 0, countStyle: .file)
            return """
            <a class="file" href="f/\(index)" download>
              <span class="name">\(Self.escapeHTML(url.lastPathComponent))</span>
              <span class="size">\(size) · Download</span>
            </a>
            """
        }.joined(separator: "\n")

        return """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>RadialDrop</title>
        <style>
          body { font-family: -apple-system, system-ui, sans-serif; background: #111; color: #eee; margin: 0; padding: 24px; }
          h1 { font-size: 20px; margin: 0 0 4px; } p { color: #999; margin: 0 0 20px; font-size: 14px; }
          .file { display: block; background: #222; border-radius: 14px; padding: 16px; margin-bottom: 12px;
                  text-decoration: none; color: inherit; border: 1px solid #333; }
          .name { display: block; font-weight: 600; word-break: break-all; }
          .size { display: block; color: #ff9f0a; margin-top: 6px; font-size: 14px; }
        </style></head><body>
        <h1>◎ RadialDrop</h1>
        <p>\(files.count == 1 ? "1 file" : "\(files.count) files") shared from a Mac. Tap to download.</p>
        \(rows)
        </body></html>
        """
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Network address

    /// This Mac's address on the local network (e.g. 192.168.1.23), preferring Wi-Fi/Ethernet.
    static func localIPAddress() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }

        var candidates: [(interface: String, ip: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            candidates.append((String(cString: entry.ifa_name), String(cString: host)))
        }
        // en0 is usually Wi-Fi; other "en" interfaces are Ethernet/USB. Skip VPN tunnels (utun).
        return (candidates.first { $0.interface == "en0" } ?? candidates.first { $0.interface.hasPrefix("en") })?.ip
    }
}
