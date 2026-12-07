import Foundation

/// Runs a chosen action. Heavy work happens on a background thread so the
/// UI never freezes; the HUD shows progress and the result.
enum ActionRunner {
    static func run(_ action: WheelAction, on files: [URL]) {
        switch action.work {
        case .immediate(let body):
            body(files)
        case .eachFile(let body):
            runInBackground(action.title) { try files.flatMap(body) }
        case .allFiles(let body):
            runInBackground(action.title) { try body(files) }
        }
    }

    private static func runInBackground(_ title: String, work: @escaping () throws -> [URL]) {
        HUD.shared.showProgress("\(title)…")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let outputs = try work()
                let message = outputs.count == 1 ? "Saved \(outputs[0].lastPathComponent)" : "Saved \(outputs.count) files"
                DispatchQueue.main.async { HUD.shared.finish("✓ \(message)") }
            } catch {
                DispatchQueue.main.async { HUD.shared.finish("✕ \(error.localizedDescription)") }
            }
        }
    }
}
