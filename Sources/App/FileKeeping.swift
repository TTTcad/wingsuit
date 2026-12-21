import Foundation

/// Keeps copies of Wingsuit's own files next to them, and deletes them again (see `KeptCopies`).
/// The log never holds a file's name beyond what it is for, nor anything in it.
enum FileKeeping {
    /// Keeps `file` as it is under a new name next to it, never in place of an earlier copy: moved
    /// there, or copied. Returns where, or nil if it could not be kept. `what` names it in the log,
    /// such as "memory".
    @discardableResult
    static func keepCopy(of file: URL, reason: KeptCopies.Reason, move: Bool, what: String) -> URL? {
        let manager = FileManager.default
        let folder = file.deletingLastPathComponent()
        let name = KeptCopies.name(base: file.deletingPathExtension().lastPathComponent, reason: reason, date: Date()) {
            manager.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        let copy = folder.appendingPathComponent(name)
        do {
            if move {
                try manager.moveItem(at: file, to: copy)
            } else {
                try manager.copyItem(at: file, to: copy)
            }
            // For the user's eyes only, as the file itself is.
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            return copy
        } catch {
            Log.write("The \(what) file could not be kept as a copy (error \((error as NSError).code))")
            return nil
        }
    }

    /// The copies kept of `file`, with why each was kept.
    static func copies(of file: URL) -> [(url: URL, reason: KeptCopies.Reason)] {
        let folder = file.deletingLastPathComponent()
        let base = file.deletingPathExtension().lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().compactMap { name in
            KeptCopies.reason(ofCopy: name, of: base).map { (folder.appendingPathComponent(name), $0) }
        }
    }

    /// Deletes every copy kept of `file`. Returns how many could not be deleted.
    @discardableResult
    static func removeCopies(of file: URL, what: String) -> Int {
        var left = 0
        for copy in copies(of: file) {
            do {
                try FileManager.default.removeItem(at: copy.url)
            } catch {
                left += 1
                Log.write("A copy of the \(what) file could not be deleted (error \((error as NSError).code))")
            }
        }
        return left
    }
}
