import Foundation

// list_files: what is in a folder, in as few words as Claude needs to work with it.

/// What list_files is asked for.
struct FileListRequest: Equatable {
    static let usual = 300
    static let most = 1000

    var folder: String
    /// Also what is in the folders in it, however deep.
    var inside = false
    var limit = usual
    var skip = 0

    init(folder: String, inside: Bool = false, limit: Int = usual, skip: Int = 0) {
        self.folder = folder
        self.inside = inside
        self.limit = limit
        self.skip = skip
    }

    init(_ arguments: ToolArguments) throws {
        do {
            folder = try arguments.string("folder")
            inside = try arguments.optionalBool("inside") ?? false
            limit = min(max(try arguments.optionalInt("limit") ?? Self.usual, 1), Self.most)
            skip = max(try arguments.optionalInt("skip") ?? 0, 0)
        } catch let error as ToolArguments.ArgumentError {
            throw FileProblem(error.description)
        }
    }
}

/// What is in a folder.
struct FileListing: Equatable {
    struct Entry: Equatable {
        /// Its name, or the way to it from the folder listed.
        var path: String
        var facts: FileFacts
        /// For a folder: what is in it. Nil if it wasn't looked into.
        var inside: Inside?
        /// When it was put in the folder, if macOS keeps that.
        var added: Date?
        var isAlias = false
    }

    /// How much is in a folder. One with nothing but hidden files looks empty in the Finder, and isn't: it can hold somebody's
    /// settings, or all the versions of a project.
    enum Inside: Equatable {
        case nothing
        case onlyHidden
        case things(Int)
        /// It couldn't be opened.
        case closed

        init(_ names: [String]) {
            let seen = names.filter { !FileNames.isHidden($0) }.count
            self = seen > 0 ? .things(seen) : names.allSatisfy(FolderDisk.finderFiles.contains) ? .nothing : .onlyHidden
        }
    }

    /// Those shown, folders first unless what is inside them is listed too.
    var entries: [Entry]
    /// How many there are in all, shown or not.
    var folders: Int
    var files: Int
    /// How many came before the first one shown.
    var skipped = 0
    /// Not everything was looked at: there is a great deal, or it took too long.
    var isCutShort = false
    /// What is in the folder listed.
    var inside = Inside.nothing
    /// What the cloud drive it is in is called, for files that are only there.
    var cloud = CloudDrive.iCloud.name

    var total: Int { folders + files }
}

extension FolderDisk {
    /// The most files looked at for one listing, and the longest that may take.
    static let mostLookedAt = 20_000
    static let longestLook = 6.0

    /// Lists a folder. Hidden files are left out, and an app or another package is one file.
    func list(_ place: FilePlace, _ request: FileListRequest, isStopped: () -> Bool = { false }) throws -> FileListing {
        struct Seen {
            var path: String
            var place: FilePlace
            var facts: FileFacts
            var inside: FileListing.Inside?
        }
        let deadline = Date().addingTimeInterval(Self.longestLook)
        var seen: [Seen] = []
        var looked = 0
        var isCutShort = false

        func look(at place: FilePlace, _ path: String, isFirst: Bool) throws -> FileListing.Inside {
            let folder: OpenFolder
            let names: [String]
            do {
                folder = try open(place)
                names = try Self.names(in: folder)
            } catch let problem as FileProblem {
                // One that can't be looked into on the way is only listed.
                if isFirst { throw problem }
                return .closed
            }
            var here: [Seen] = []
            for name in names where !FileNames.isHidden(name) {
                looked += 1
                if looked > Self.mostLookedAt || Date() > deadline || isStopped() {
                    isCutShort = true
                    break
                }
                var found = stat()
                guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let facts = Self.facts(found, name: name, in: folder)
                guard !facts.isHidden, facts.kind != .other else { continue }
                here.append(Seen(path: path + name, place: place.child(name), facts: facts))
            }
            here.sort { left, right in
                if left.facts.isFolder != right.facts.isFolder { return left.facts.isFolder }
                return left.facts.name.localizedStandardCompare(right.facts.name) == .orderedAscending
            }
            for one in here {
                let index = seen.count
                seen.append(one)
                // Into the folders in it, but not onto another disk that shows up there.
                if request.inside, one.facts.isFolder, !one.facts.isOnlyInCloud, one.facts.identity.device == folder.identity.device,
                   one.place.names.count < PathReader.mostNames, !isCutShort {
                    seen[index].inside = try look(at: one.place, one.path + "/", isFirst: false)
                }
            }
            return FileListing.Inside(names)
        }
        let inside = try look(at: place, "", isFirst: true)

        let folders = seen.filter(\.facts.isFolder).count
        var entries: [FileListing.Entry] = []
        for one in seen.dropFirst(request.skip).prefix(request.limit) {
            // On a slow disk, this takes longest.
            if isStopped() {
                isCutShort = true
                break
            }
            var entry = FileListing.Entry(path: one.path, facts: one.facts, inside: one.inside)
            if one.facts.isFolder {
                if !request.inside, !one.facts.isOnlyInCloud { entry.inside = (try? names(at: one.place)).map(FileListing.Inside.init) ?? .closed }
            } else if let folder = try? open(one.place.parent) {
                let url = URL(fileURLWithPath: folder.path(of: one.facts.name))
                let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .isAliasFileKey])
                entry.added = values?.addedToDirectoryDate
                entry.isAlias = one.facts.kind == .file && values?.isAliasFile == true
            }
            entries.append(entry)
        }
        return FileListing(entries: entries, folders: folders, files: seen.count - folders, skipped: min(request.skip, seen.count), isCutShort: isCutShort,
                           inside: inside, cloud: FolderRules.cloudDrive(ofPath: self.folders.first { $0.id == place.folder }?.path ?? "").name)
    }
}

// MARK: - In words

extension FileListing {
    /// The longest text of a list, in characters. The rest comes with the next call, as with a list of more files than asked for.
    static let mostText = 100_000

    /// For Claude: a line on the whole, then one for each file and folder. `withInside`: with what is in the folders, too.
    func text(_ name: String, withInside: Bool, most: Int = mostText, timeZone: TimeZone = .current) -> String {
        guard total > 0 else {
            if isCutShort { return "\(name) is empty, as far as could be seen." }
            return inside == .onlyHidden ? "\(name) isn't empty: it has hidden files in it, which are never listed. Say so before you throw it away."
                : "\(name) is empty."
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "yyyy-MM-dd"

        var lead = "\(name) has \(FileWording.count(folders, "folder")) and \(FileWording.count(files, "file"))"
            + (withInside ? ", with what is in its folders" : "") + ". Hidden files are left out."
        if isCutShort { lead += " There is more: not everything could be looked at." }
        var lines = [lead]
        var length = lead.utf16.count
        for entry in entries {
            let line = Self.line(entry, withInside: withInside, cloud: cloud, day)
            // As Claude Code counts it. There is always one, or the next call would come to the same.
            length += line.utf16.count + 1
            if length > most, lines.count > 1 { break }
            lines.append(line)
        }
        let next = skipped + lines.count - 1
        if entries.isEmpty {
            lines.append("There is nothing after the first \(skipped).")
        } else if next < total {
            lines.append("These are \(skipped + 1) to \(next) of \(total). For more, call list_files again with skip \(next).")
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ entry: Entry, withInside: Bool, cloud: String, _ day: DateFormatter) -> String {
        let facts = entry.facts
        var parts: [String] = []
        if facts.isFolder {
            switch entry.inside {
            case .nothing: parts.append("empty")
            case .onlyHidden: parts.append("only hidden files")
            // Those are listed right below, when that was asked for.
            case .things(let count): if !withInside { parts.append(FileWording.count(count, "item")) }
            case .closed: parts.append("can't be looked into")
            case nil: break
            }
        } else {
            parts.append(kind(entry))
            if facts.kind == .file { parts.append(TextClipping.size(Int(facts.size))) }
        }
        parts.append(day.string(from: facts.modified))
        if let added = entry.added, abs(added.timeIntervalSince(facts.modified)) > 86_400 { parts.append("added \(day.string(from: added))") }
        if facts.isOnlyInCloud { parts.append("only in \(cloud)") }
        if facts.isLocked { parts.append("locked") }
        return "\(entry.path)\(facts.isFolder ? "/" : "") (\(parts.joined(separator: ", ")))"
    }

    /// What kind of file it is, in a word or two, going by its name.
    static func kind(_ entry: Entry) -> String {
        let name = entry.facts.name
        if FileNames.isStillDownloading(name) { return "still downloading" }
        switch entry.facts.kind {
        case .link: return "link"
        case .package: return FileNames.split(name).extension.lowercased() == "app" ? "app" : kinds[FileNames.split(name).extension.lowercased()] ?? "package"
        case .file, .folder, .other: break
        }
        if entry.isAlias { return "alias" }
        return kinds[FileNames.split(name).extension.lowercased()] ?? "file"
    }

    private static let kinds: [String: String] = {
        let groups: [(String, String)] = [
            ("image", "jpg jpeg png gif heic heif webp tif tiff bmp svg ico avif raw cr2 cr3 nef arw dng psd ai eps sketch fig xcf"),
            ("video", "mp4 mov m4v avi mkv webm wmv flv mpg mpeg 3gp mts"),
            ("audio", "mp3 m4a aac wav aif aiff flac ogg opus wma mid midi caf"),
            ("PDF", "pdf"),
            ("document", "doc docx odt rtf rtfd pages dot dotx tex epub mobi azw3 xps"),
            ("spreadsheet", "xls xlsx xlsm ods numbers csv tsv"),
            ("presentation", "ppt pptx pps ppsx odp key"),
            ("text", "txt md markdown text log rst org srt vtt"),
            ("web page", "html htm mhtml webarchive url webloc"),
            ("code", "swift py js ts jsx tsx java c h cpp hpp m mm cs go rs rb php sh zsh bash sql lua r kt css scss json xml yaml yml toml plist ipynb"),
            ("archive", "zip rar 7z tar gz tgz bz2 xz zst tar.gz tar.bz2 tar.xz tar.zst jar"),
            ("disk image", "dmg iso img sparseimage sparsebundle"),
            ("installer", "pkg mpkg exe msi deb rpm apk ipa"),
            ("font", "ttf otf woff woff2 ttc"),
            ("3D model", "obj fbx stl blend gltf glb usdz usd 3mf step stp dae rbxm rbxmx rbxl"),
            ("email", "eml emlx msg"), ("calendar", "ics"), ("contact", "vcf"), ("torrent", "torrent"),
        ]
        var kinds: [String: String] = [:]
        for (kind, extensions) in groups { for end in extensions.split(separator: " ") { kinds[String(end)] = kind } }
        return kinds
    }()
}
