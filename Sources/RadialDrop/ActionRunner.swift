import AppKit
import Foundation

/// Runs a chosen action. Heavy work happens off the main thread so the
/// UI never freezes; the HUD shows progress and the result.
enum ActionRunner {
    private static var isRunning = false

    static func run(_ action: WheelAction, on files: [URL], wheel: WheelKind? = nil) {
        if let wheel { LastAction.remember(title: action.title, wheel: wheel) }

        switch action.work {
        case .immediate(let body):
            body(files)
        case .eachFile(let body):
            startEachFile(title: action.title, files: files, accepts: action.accepts, afterSuccess: action.afterSuccess, body: body)
        case .allFiles(let body):
            startAllFiles(title: action.title, files: files, accepts: action.accepts, afterSuccess: action.afterSuccess, body: body)
        }
    }

    static func runInBackground(_ title: String, work: @escaping () async throws -> [URL]) {
        startAllFiles(title: title, files: [], accepts: { _ in true }, body: { _ in try await work() })
    }

    private static func startEachFile(
        title: String,
        files: [URL],
        accepts: @escaping (URL) -> Bool,
        afterSuccess: (([URL]) -> Void)?,
        body: @escaping (URL) async throws -> [URL]
    ) {
        guard beginJob() else { return }
        HUD.shared.showProgress("\(title)…", cancellable: true)

        Task.detached(priority: .userInitiated) {
            var items: [JobItem] = []
            let accepted = files.filter(accepts)
            let skipped = files.filter { !accepts($0) }

            for file in skipped {
                items.append(JobItem(source: file, outputs: [], status: .skipped, detail: "Skipped — this action does not apply"))
            }

            do {
                try checkDiskSpace(for: accepted)
            } catch {
                await finish(title: title, items: accepted.map {
                    JobItem(source: $0, outputs: [], status: .failed, detail: error.localizedDescription)
                } + items)
                return
            }

            for (index, file) in accepted.enumerated() {
                if JobControl.shared.isCancelled {
                    items.append(JobItem(source: file, outputs: [], status: .cancelled, detail: "Cancelled"))
                    for leftover in accepted.dropFirst(index + 1) {
                        items.append(JobItem(source: leftover, outputs: [], status: .cancelled, detail: "Cancelled"))
                    }
                    break
                }

                await MainActor.run {
                    HUD.shared.showProgress("\(title) \(index + 1) of \(accepted.count)…", cancellable: true)
                }

                do {
                    try JobControl.shared.throwIfCancelled()
                    let outputs = try await body(file)
                    let names = outputs.map(\.lastPathComponent).joined(separator: ", ")
                    items.append(JobItem(source: file, outputs: outputs, status: .saved, detail: names.isEmpty ? "Saved" : names))
                } catch {
                    let cancelled = JobControl.shared.isCancelled || error.localizedDescription == "Cancelled"
                    items.append(JobItem(
                        source: file,
                        outputs: [],
                        status: cancelled ? .cancelled : .failed,
                        detail: cancelled ? "Cancelled" : error.localizedDescription
                    ))
                    if cancelled {
                        for leftover in accepted.dropFirst(index + 1) {
                            items.append(JobItem(source: leftover, outputs: [], status: .cancelled, detail: "Cancelled"))
                        }
                        break
                    }
                }
            }

            await finish(title: title, items: items, afterSuccess: afterSuccess)
        }
    }

    private static func startAllFiles(
        title: String,
        files: [URL],
        accepts: @escaping (URL) -> Bool,
        afterSuccess: (([URL]) -> Void)? = nil,
        body: @escaping ([URL]) async throws -> [URL]
    ) {
        guard beginJob() else { return }
        HUD.shared.showProgress("\(title)…", cancellable: true)

        Task.detached(priority: .userInitiated) {
            let accepted = files.filter(accepts)
            let skipped = files.filter { !accepts($0) }
            var items = skipped.map {
                JobItem(source: $0, outputs: [], status: .skipped, detail: "Skipped — this action does not apply")
            }

            do {
                try JobControl.shared.throwIfCancelled()
                try checkDiskSpace(for: accepted.isEmpty ? files : accepted)
                let outputs = try await body(accepted.isEmpty ? files : accepted)
                let source = accepted.first ?? files.first ?? outputs.first ?? URL(fileURLWithPath: "/")
                items.insert(JobItem(
                    source: source,
                    outputs: outputs,
                    status: .saved,
                    detail: outputs.map(\.lastPathComponent).joined(separator: ", ")
                ), at: 0)
            } catch {
                let cancelled = JobControl.shared.isCancelled || error.localizedDescription == "Cancelled"
                let source = accepted.first ?? files.first ?? URL(fileURLWithPath: "/")
                items.insert(JobItem(
                    source: source,
                    outputs: [],
                    status: cancelled ? .cancelled : .failed,
                    detail: cancelled ? "Cancelled" : error.localizedDescription
                ), at: 0)
            }

            await finish(title: title, items: items, afterSuccess: afterSuccess)
        }
    }

    private static func beginJob() -> Bool {
        if isRunning {
            HUD.shared.finish("A job is already running")
            return false
        }
        isRunning = true
        JobControl.shared.begin()
        HUD.shared.onCancel = { JobControl.shared.cancel() }
        return true
    }

    private static func finish(title: String, items: [JobItem], afterSuccess: (([URL]) -> Void)? = nil) async {
        let report = JobReport(title: title, items: items)
        await MainActor.run {
            isRunning = false
            HUD.shared.onCancel = nil
            // Email opens Mail next, so Finder should not jump in front of the compose window.
            JobResults.present(report, revealInFinder: afterSuccess == nil)
            if report.failedCount == 0, report.cancelledCount == 0, !report.outputs.isEmpty {
                afterSuccess?(report.outputs)
            }
        }
    }

    private static func checkDiskSpace(for files: [URL]) throws {
        guard let first = files.first else { return }
        let needed = files.reduce(Int64(0)) { $0 + (SizeEstimator.fileSize($1) ?? 0) }
        try SafeWrite.ensureFreeSpace(near: first, needing: max(needed, 20_000_000))
    }
}
