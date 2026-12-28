import Foundation

/// Shared cancellation for the job currently running.
final class JobControl: @unchecked Sendable {
    static let shared = JobControl()

    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    func begin() {
        lock.lock()
        cancelled = false
        process = nil
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = process
        lock.unlock()
        running?.terminate()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func track(_ process: Process?) {
        lock.lock()
        self.process = process
        lock.unlock()
    }

    func throwIfCancelled() throws {
        if isCancelled { throw ToolError("Cancelled") }
    }
}
