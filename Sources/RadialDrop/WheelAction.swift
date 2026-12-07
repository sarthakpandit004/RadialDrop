import Foundation

/// One slice on the wheel.
struct WheelAction {
    enum Work {
        /// Runs in the background once per file; returns the files it created.
        case eachFile((URL) async throws -> [URL])
        /// Runs in the background once for the whole selection (e.g. merge PDFs).
        case allFiles(([URL]) async throws -> [URL])
        /// Runs instantly on the main thread (e.g. copy path, AirDrop).
        case immediate(([URL]) -> Void)
    }

    let title: String
    let symbol: String  // SF Symbol name
    let work: Work
}

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
