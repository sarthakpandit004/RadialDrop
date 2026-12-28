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
    /// Predicts the output size in bytes for one file, shown while hovering the slice.
    var estimate: (@Sendable (URL) async -> Int64?)? = nil
    /// Mixed selections keep the slice and skip files this returns false for.
    var accepts: (URL) -> Bool = { _ in true }
    /// Runs on the main thread after a successful job, with the files that were written.
    var afterSuccess: (([URL]) -> Void)? = nil
}

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
