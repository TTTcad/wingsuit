import Foundation

/// Whether other people will see a change to files: in a cloud drive, a folder can be shared with them, and what is moved,
/// renamed or thrown away there changes for them as well.
struct FileSharing {
    let disk: FolderDisk
    /// The cloud drive a folder is in, by its path, and whether something in one is shared, as macOS has it.
    let cloudDrive: (String) -> CloudDrive?
    let isShared: (String) -> Bool
    var isStopped: () -> Bool = { false }

    /// The most looked at to find something shared in what goes away, and the longest that may take, in seconds.
    static let mostLookedAt = 20_000
    static let longestLook = 2.0

    /// What to add to the question about a list of changes if other people will see them, or nil if they won't.
    func remark(on plan: FilePlan) -> String? {
        // In a folder they have, too. Copying something out of one changes nothing there.
        let folders = plan.steps.flatMap { step in
            (step.action == .copy ? [] : [(step.onDisk ?? step.place).parent]) + (step.target.map { [$0.parent] } ?? [])
        }
        if isShared(folders) { return FileWording.sharedRemark }

        // Something they have, though the folder it is in is the user's own.
        let changed = plan.steps.filter { [.move, .rename, .trash].contains($0.action) }
        let kept = inCloud(changed.compactMap(\.onDisk))
        let deadline = Date().addingTimeInterval(Self.longestLook)
        var isSeen = true
        for step in changed {
            guard let place = step.onDisk, kept.contains(place.folder), let folder = try? disk.open(place.parent) else { continue }
            if isShared(folder.path(of: place.name)) { return changed.count == 1 ? FileWording.sharedItemRemark : FileWording.sharedItemsRemark }
            // What another folder is called is nobody else's business. Where it goes can be: to the Trash, or out of the drive.
            guard step.action != .rename, let item = step.item, item.kind == .folder || item.kind == .package else { continue }
            var isFound = false
            let sawAll = !item.isOnlyInCloud && FolderDisk.walk(place.name, in: folder, most: Self.mostLookedAt, until: deadline) { one in
                isFound = isShared(one.folder.path(of: one.name))
                // Nobody knows what is in a folder that isn't on this Mac.
                if one.isDirectory, FolderDisk.isOnlyInCloud(one.facts, one.name) { isSeen = false }
                return !isFound && !isStopped()
            }
            if isFound { return FileWording.sharedItemsRemark }
            isSeen = isSeen && sawAll
        }
        return isSeen ? nil : FileWording.maybeSharedRemark
    }

    /// Whether other people have one of these folders too, or one it is in, as far as they are there already.
    func isShared(_ folders: [FilePlace]) -> Bool {
        var asked: Set<FilePlace> = []
        let kept = inCloud(folders)
        return folders.contains { place in
            guard kept.contains(place.folder) else { return false }
            var place = place
            while asked.insert(place).inserted {
                if let folder = try? disk.open(place), isShared(folder.path) { return true }
                if place.isTop { break }
                place = place.parent
            }
            return false
        }
    }

    /// Which of the chosen folders these places are in are kept in a cloud drive. Only what is in one can be shared.
    private func inCloud(_ places: [FilePlace]) -> Set<UUID> {
        Set(places.map(\.folder)).filter { id in (try? disk.top(id)).map { cloudDrive($0.path) != nil } ?? false }
    }
}
