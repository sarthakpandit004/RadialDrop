import Foundation

/// Runs a chosen action. Heavy work happens off the main thread so the
/// UI never freezes; the HUD shows progress and the result.
enum ActionRunner {
    static func run(_ action: WheelAction, on files: [URL]) {
        switch action.work {
        case .immediate(let body):
            body(files)
        case .eachFile(let body):
            runInBackground(action.title) {
                var outputs: [URL] = []
                for file in files { outputs += try await body(file) }
                return outputs
            }
        case .allFiles(let body):
            runInBackground(action.title) { try await body(files) }
        }
    }

    private static func runInBackground(_ title: String, work: @escaping () async throws -> [URL]) {
        HUD.shared.showProgress("\(title)…")
        Task.detached(priority: .userInitiated) {
            let message: String
            do {
                let outputs = try await work()
                message = outputs.count == 1 ? "✓ Saved \(outputs[0].lastPathComponent)" : "✓ Saved \(outputs.count) files"
            } catch {
                message = "✕ \(error.localizedDescription)"
            }
            await MainActor.run { HUD.shared.finish(message) }
        }
    }
}
