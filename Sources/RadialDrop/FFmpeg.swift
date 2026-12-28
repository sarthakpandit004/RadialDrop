import Foundation

/// A command-line program (ffmpeg, cwebp, …) that we run as a child process.
/// Apps launched from Finder don't see your shell's PATH, so we look in fixed locations.
struct ExternalTool {
    static let ffmpeg = ExternalTool(name: "ffmpeg", baseArguments: ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"])
    static let ffprobe = ExternalTool(name: "ffprobe", baseArguments: ["-v", "error"])
    static let cwebp = ExternalTool(name: "cwebp", baseArguments: ["-quiet"])
    static let libreOffice = ExternalTool(
        name: "LibreOffice",
        baseArguments: ["--headless"],
        extraPaths: ["/Applications/LibreOffice.app/Contents/MacOS/soffice"]
    )
    static let ditto = ExternalTool(
        name: "ditto",
        baseArguments: [],
        extraPaths: ["/usr/bin/ditto"]
    )

    let name: String
    let baseArguments: [String]
    let executable: URL?

    init(name: String, baseArguments: [String], extraPaths: [String] = []) {
        self.name = name
        self.baseArguments = baseArguments
        let candidates = [
            Bundle.main.url(forResource: name, withExtension: nil)?.path,
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
        ].compactMap { $0 } + extraPaths
        executable = candidates
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    var isAvailable: Bool { executable != nil }

    /// Runs the tool and returns what it printed (its standard output).
    @discardableResult
    func run(_ arguments: [String]) async throws -> String {
        guard let executable else { throw ToolError("\(name) isn't installed (brew install \(name))") }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let process = Process()
            process.executableURL = executable
            process.arguments = baseArguments + arguments
            let errorPipe = Pipe()
            let outputPipe = Pipe()
            process.standardError = errorPipe
            process.standardOutput = outputPipe

            process.terminationHandler = { finished in
                JobControl.shared.track(nil)
                if JobControl.shared.isCancelled {
                    continuation.resume(throwing: ToolError("Cancelled"))
                } else if finished.terminationStatus == 0 {
                    let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                } else {
                    let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    let lastLine = String(decoding: data, as: UTF8.self)
                        .split(separator: "\n").last.map(String.init) ?? "\(name) failed"
                    continuation.resume(throwing: FileAccess.mapped(ToolError(lastLine), url: URL(fileURLWithPath: arguments.last ?? "/")))
                }
            }

            do {
                try JobControl.shared.throwIfCancelled()
                try process.run()
                JobControl.shared.track(process)
                DispatchQueue.global().asyncAfter(deadline: .now() + 45 * 60) {
                    if process.isRunning { process.terminate() }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

enum FFmpeg {
    static var isAvailable: Bool { ExternalTool.ffmpeg.isAvailable }

    /// Equivalent to running `ffmpeg -i input <options> output` in Terminal.
    /// ffmpeg reads and writes inside a temporary folder, then the finished file is
    /// copied next to the original. That keeps Desktop privacy prompts from blocking the tool.
    static func convert(_ input: URL, to output: URL, options: [String]) async throws -> URL {
        let stagedInput = try FileAccess.stagedCopy(of: input)
        defer { FileAccess.removeStaged(stagedInput) }

        let workFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("radialdrop-ffmpeg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workFolder) }

        let temporary = workFolder.appendingPathComponent("output").appendingPathExtension(output.pathExtension)
        do {
            try await ExternalTool.ffmpeg.run(["-i", stagedInput.path] + options + [temporary.path])
            try SafeWrite.ensureFreeSpace(near: output, needing: SizeEstimator.fileSize(temporary) ?? 20_000_000)
            let sibling = SafeWrite.temporaryURL(near: output).appendingPathExtension(output.pathExtension)
            do {
                try FileManager.default.copyItem(at: temporary, to: sibling)
                try SafeWrite.commit(temporary: sibling, to: output)
            } catch {
                SafeWrite.removeIfPresent(sibling)
                throw FileAccess.mapped(error, url: output)
            }
            return output
        } catch {
            throw FileAccess.mapped(error, url: input)
        }
    }
}
