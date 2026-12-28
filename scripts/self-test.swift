import AppKit
import Foundation
import PDFKit

@main
enum SelfTest {
    static func main() async {
        var failures: [String] = []
        func check(_ name: String, _ condition: Bool, _ detail: String = "") {
            if condition {
                print("PASS  \(name)")
            } else {
                print("FAIL  \(name) \(detail)")
                failures.append(name)
            }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("radialdrop-self-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // File names never overwrite.
        let existing = root.appendingPathComponent("photo.jpg")
        FileManager.default.createFile(atPath: existing.path, contents: Data("keep".utf8))
        let next = FileNamer.available(existing)
        check("FileNamer avoids overwrite", next.lastPathComponent == "photo 2.jpg")

        // Safe writes leave no partial file and refuse to clobber.
        let destination = root.appendingPathComponent("safe.txt")
        let temporary = SafeWrite.temporaryURL(near: destination)
        try! "ok".write(to: temporary, atomically: true, encoding: .utf8)
        try! SafeWrite.commit(temporary: temporary, to: destination)
        check("SafeWrite commits", (try? String(contentsOf: destination)) == "ok")
        check("SafeWrite removes temp", !FileManager.default.fileExists(atPath: temporary.path))
        let second = SafeWrite.temporaryURL(near: destination)
        try! "nope".write(to: second, atomically: true, encoding: .utf8)
        var refused = false
        do { try SafeWrite.commit(temporary: second, to: destination) } catch { refused = true }
        SafeWrite.removeIfPresent(second)
        check("SafeWrite refuses overwrite", refused && (try? String(contentsOf: destination)) == "ok")

        // File kinds.
        check("RAW is an image", FileKind.of(URL(fileURLWithPath: "/tmp/shot.CR2")) == .image)
        check("Spreadsheet is a document", FileKind.of(URL(fileURLWithPath: "/tmp/sheet.xlsx")) == .document)
        check("Mixed dominant kind prefers images", ActionRegistry.dominantKind([
            URL(fileURLWithPath: "/tmp/a.jpg"),
            URL(fileURLWithPath: "/tmp/b.pdf"),
            URL(fileURLWithPath: "/tmp/c.png"),
        ]) == .image)

        let mixed = [
            root.appendingPathComponent("one.png"),
            root.appendingPathComponent("notes.pdf"),
        ]
        writePNG(mixed[0], color: .systemOrange)
        writePDF(mixed[1], text: "RadialDrop mixed selection")
        let convert = ActionRegistry.actions(for: .convert, files: mixed)
        check("Mixed convert is not empty", !convert.isEmpty)
        check("Mixed convert keeps image actions", convert.contains { $0.title == "JPG" || $0.title == "HEIC" || $0.title == "PNG" })
        check("Mixed hint reports skips", ActionRegistry.hint(for: .convert, files: mixed)?.contains("skipped") == true)

        // Image conversion leaves the original alone.
        let png = root.appendingPathComponent("sample.png")
        writePNG(png, color: .systemBlue)
        let originalPNG = try! Data(contentsOf: png)
        do {
            let jpg = try await ImageTools.convert(png, to: .jpeg)
            check("PNG to JPEG writes a new file", jpg.pathExtension == "jpg" && FileManager.default.fileExists(atPath: jpg.path))
            check("PNG original unchanged", (try? Data(contentsOf: png)) == originalPNG)
            check("JPEG is readable", NSImage(contentsOf: jpg) != nil)
        } catch {
            check("PNG to JPEG writes a new file", false, error.localizedDescription)
        }

        // Fit-to-size quality floor and no overwrite.
        do {
            let fitted = try ImageTools.fitToSize(png, maxBytes: 8_000, label: "Under 8 KB")
            let size = SizeEstimator.fileSize(fitted) ?? .max
            check("Fit-to-size stays under target or fails cleanly", size <= 8_000, "size \(size)")
        } catch {
            check("Fit-to-size stays under target or fails cleanly", error.localizedDescription.contains("too small") || error.localizedDescription.contains("Couldn't"), error.localizedDescription)
        }

        // Strip metadata preserves dates.
        let dated = root.appendingPathComponent("dated.png")
        writePNG(dated, color: .systemGreen)
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        try! FileManager.default.setAttributes([.modificationDate: past, .creationDate: past], ofItemAtPath: dated.path)
        do {
            let clean = try ImageTools.stripMetadata(dated)
            let values = try clean.resourceValues(forKeys: [.contentModificationDateKey])
            let delta = abs((values.contentModificationDate ?? .distantPast).timeIntervalSince(past))
            check("Strip EXIF preserves modification date", delta < 2, "delta \(delta)")
        } catch {
            check("Strip EXIF preserves modification date", false, error.localizedDescription)
        }

        // Send-ready email writes a JPEG and keeps the original.
        do {
            let prepared = try await SendReady.prepare(png, for: .email)
            check("Email recipe writes a file", FileManager.default.fileExists(atPath: prepared[0].path))
            check("Email recipe leaves original", FileManager.default.fileExists(atPath: png.path))
        } catch {
            check("Email recipe writes a file", false, error.localizedDescription)
        }

        // PDF text, compress, and original safety.
        let pdf = root.appendingPathComponent("letter.pdf")
        writePDF(pdf, text: "Hello RadialDrop")
        let originalPDF = try! Data(contentsOf: pdf)
        do {
            let textURL = try PDFTools.toText(pdf)[0]
            let text = try String(contentsOf: textURL)
            check("PDF to text keeps content", text.contains("Hello RadialDrop"), text)
            check("PDF original unchanged", (try? Data(contentsOf: pdf)) == originalPDF)
        } catch {
            check("PDF to text keeps content", false, error.localizedDescription)
        }
        do {
            let compressed = try PDFTools.compress(pdf)
            check("PDF compress writes a new file", FileManager.default.fileExists(atPath: compressed.path))
        } catch {
            check("PDF compress writes a new file or reports already compact", error.localizedDescription.contains("already compact"), error.localizedDescription)
        }

        // ZIP via ditto.
        do {
            let zipped = try await ArchiveTools.zip([png, pdf])
            check("ZIP writes an archive", zipped[0].pathExtension == "zip" && (SizeEstimator.fileSize(zipped[0]) ?? 0) > 0)
            check("ZIP leaves originals", FileManager.default.fileExists(atPath: png.path) && FileManager.default.fileExists(atPath: pdf.path))
            let single = try await ArchiveTools.zip([png])
            check("Single-file ZIP writes an archive", FileManager.default.fileExists(atPath: single[0].path))
        } catch {
            check("ZIP writes an archive", false, error.localizedDescription)
        }

        if FFmpeg.isAvailable {
            let video = root.appendingPathComponent("clip.mp4")
            do {
                try await ExternalTool.ffmpeg.run([
                    "-f", "lavfi", "-i", "color=c=blue:s=320x240:d=1",
                    "-f", "lavfi", "-i", "sine=f=440:d=1",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", video.path,
                ])
                let mov = try await MediaTools.convert(video, to: .mov)
                check("MP4 to MOV writes a new file", FileManager.default.fileExists(atPath: mov.path))
                check("Video original unchanged", FileManager.default.fileExists(atPath: video.path))
                let muted = try await MediaTools.removeAudio(video)
                check("Mute writes a new file", FileManager.default.fileExists(atPath: muted.path))
            } catch {
                check("MP4 to MOV writes a new file", false, error.localizedDescription)
            }
        } else {
            print("SKIP  Video conversion (ffmpeg missing)")
        }

        do {
            let server = PhoneShareServer(files: [png])
            let ready = expectationBox()
            server.onReady = { url in ready.url = url; ready.flag = true }
            server.onError = { message in ready.error = message; ready.flag = true }
            server.start()
            let deadline = Date().addingTimeInterval(3)
            while !ready.flag && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
            if let url = ready.url {
                let locked = try String(contentsOf: url, encoding: .utf8)
                check("Phone share asks for a PIN", locked.contains("Enter the PIN"))
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.httpBody = Data("pin=\(server.pin)".utf8)
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                let (_, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                check("Phone share accepts the PIN", status == 200 || status == 303, "status \(status)")
            } else {
                check("Phone share asks for a PIN", false, ready.error ?? "server did not start")
            }
            server.stop()
        } catch {
            check("Phone share asks for a PIN", false, error.localizedDescription)
        }

        // Failure path: unreadable image.
        let junk = root.appendingPathComponent("broken.jpg")
        try! "not an image".write(to: junk, atomically: true, encoding: .utf8)
        var failedCleanly = false
        do { _ = try await ImageTools.convert(junk, to: .png) } catch { failedCleanly = true }
        let leftovers = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        check("Bad image fails without a leftover output", failedCleanly && !leftovers.contains { $0.lastPathComponent.hasPrefix("broken") && $0.pathExtension == "png" })

        if failures.isEmpty {
            print("\nAll self-tests passed")
        } else {
            print("\n\(failures.count) failed: \(failures.joined(separator: ", "))")
            exit(1)
        }
    }

    final class ReadyBox: @unchecked Sendable {
        var flag = false
        var url: URL?
        var error: String?
    }

    static func expectationBox() -> ReadyBox { ReadyBox() }

    static func writePNG(_ url: URL, color: NSColor) {
        let image = NSImage(size: NSSize(width: 640, height: 400))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 640, height: 400).fill()
        image.unlockFocus()
        let tiff = image.tiffRepresentation!
        let rep = NSBitmapImageRep(data: tiff)!
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    static func writePDF(_ url: URL, text: String) {
        let document = PDFDocument()
        let image = NSImage(size: NSSize(width: 400, height: 200))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 400, height: 200).fill()
        (text as NSString).draw(at: NSPoint(x: 24, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
        image.unlockFocus()
        document.insert(PDFPage(image: image)!, at: 0)
        document.write(to: url)
    }
}
