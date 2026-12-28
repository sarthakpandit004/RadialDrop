import Foundation

enum ArchiveTools {
    /// Zips files or a folder with the system `ditto` tool. Originals are left in place.
    static func zip(_ files: [URL]) async throws -> [URL] {
        guard let first = files.first else { throw ToolError("Nothing to zip") }
        let folder = first.deletingLastPathComponent()
        let base = files.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        let output = FileNamer.available(folder.appendingPathComponent(base).appendingPathExtension("zip"))
        let temporary = SafeWrite.temporaryURL(near: output).appendingPathExtension("zip")
        var staging: URL?

        do {
            var arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent"]
            if files.count == 1 {
                arguments += [files[0].path, temporary.path]
            } else {
                // ditto zips one root; stage copies in a temp folder named Archive.
                let folderToZip = FileManager.default.temporaryDirectory.appendingPathComponent("radialdrop-zip-\(UUID().uuidString)")
                let root = folderToZip.appendingPathComponent("Archive")
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                staging = folderToZip
                for file in files {
                    let target = FileNamer.available(root.appendingPathComponent(file.lastPathComponent))
                    try FileManager.default.copyItem(at: file, to: target)
                }
                arguments += [root.path, temporary.path]
            }

            try await ExternalTool.ditto.run(arguments)
            try SafeWrite.commit(temporary: temporary, to: output)
            if let staging { try? FileManager.default.removeItem(at: staging) }
            return [output]
        } catch {
            SafeWrite.removeIfPresent(temporary)
            if let staging { try? FileManager.default.removeItem(at: staging) }
            throw error
        }
    }
}
