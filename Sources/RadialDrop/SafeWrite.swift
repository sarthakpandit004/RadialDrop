import Foundation

/// Writes outputs safely: work lands on a temporary sibling, then moves into place.
/// A crash or cancel therefore cannot leave a half-written file under the final name.
enum SafeWrite {
    static func temporaryURL(near destination: URL) -> URL {
        destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).radialdrop-partial")
    }

    static func commit(temporary: URL, to destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            throw ToolError("Refusing to overwrite \(destination.lastPathComponent)")
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    static func removeIfPresent(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Copies Finder dates from the source so a cleaned file does not look newly created.
    static func preserveDates(from source: URL, to destination: URL) {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        guard let values = try? source.resourceValues(forKeys: keys) else { return }
        var updated = destination
        var next = URLResourceValues()
        next.creationDate = values.creationDate
        next.contentModificationDate = values.contentModificationDate
        try? updated.setResourceValues(next)
    }

    static func ensureFreeSpace(near file: URL, needing bytes: Int64) throws {
        let values = try file.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let free = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
        guard free > bytes + 50_000_000 else {
            throw ToolError("Not enough free disk space for this job")
        }
    }
}

/// Desktop, Documents, and Downloads are protected by macOS privacy controls.
/// Child tools such as ffmpeg often cannot open those files even after the app can.
enum FileAccess {
    static func ensureReadable(_ url: URL) throws {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            try handle.close()
        } catch {
            throw mapped(error, url: url)
        }
    }

    /// Copies a readable file into a temporary folder that command-line tools can open.
    static func stagedCopy(of input: URL) throws -> URL {
        try ensureReadable(input)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("radialdrop-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appendingPathComponent(input.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: input, to: staged)
            return staged
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw mapped(error, url: input)
        }
    }

    static func removeStaged(_ staged: URL) {
        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
    }

    static func mapped(_ error: Error, url: URL) -> Error {
        let text = error.localizedDescription
        let nsError = error as NSError
        let denied = text.localizedCaseInsensitiveContains("operation not permitted")
            || text.localizedCaseInsensitiveContains("not permitted")
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EPERM))
            || (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError)
        guard denied else { return error }
        return ToolError(permissionMessage(for: url))
    }

    static func permissionMessage(for url: URL) -> String {
        let folder = protectedFolderName(for: url) ?? "this folder"
        return "Allow \(folder) access for RadialDrop in System Settings › Privacy & Security › Files and Folders"
    }

    private static func protectedFolderName(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if path.hasPrefix(home + "/Desktop/") || path == home + "/Desktop" { return "Desktop" }
        if path.hasPrefix(home + "/Documents/") || path == home + "/Documents" { return "Documents" }
        if path.hasPrefix(home + "/Downloads/") || path == home + "/Downloads" { return "Downloads" }
        return nil
    }
}
