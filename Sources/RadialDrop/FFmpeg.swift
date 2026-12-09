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
                if finished.terminationStatus == 0 {
                    let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                    continuation.resume(returning: String(decoding: data, as: UTF8.self))
                } else {
                    let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    let lastLine = String(decoding: data, as: UTF8.self)
                        .split(separator: "\n").last.map(String.init) ?? "\(name) failed"
                    continuation.resume(throwing: ToolError(lastLine))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

enum FFmpeg {
    static var isAvailable: Bool { ExternalTool.ffmpeg.isAvailable }

    /// Equivalent to running `ffmpeg -i input <options> output` in Terminal.
    static func convert(_ input: URL, to output: URL, options: [String]) async throws -> URL {
        do {
            try await ExternalTool.ffmpeg.run(["-i", input.path] + options + [output.path])
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}
