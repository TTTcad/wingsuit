import AppKit

/// The apps on this Mac, by name, for “open Safari”. They are read on another thread when Wingsuit starts, and again
/// when an app comes or goes, so that finding one by name never waits for the disk. Only names, identifiers and places
/// are read, and they stay in memory.
@MainActor
final class InstantAppCatalog {
    private(set) var apps = InstantApps.none

    private var reading: Task<Void, Never>?
    /// Something changed while the apps were being read.
    private var readsAgain = false
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var observer: NSObjectProtocol?
    /// An installer puts an app there in many steps: it is waited for until it has been quiet for this long, in seconds.
    private static let settling = 2.0

    /// Reads the apps and keeps an eye on the folders they are in. Never in the self-test's safe mode.
    func start() {
        guard !SafeMode.isOn, observer == nil else { return }
        read(after: 0)
        for folder in Self.folders where folder.changes {
            let descriptor = Darwin.open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }    // not every Mac has ~/Applications
            let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            watcher.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read(after: Self.settling) } }
            watcher.setCancelHandler { close(descriptor) }
            watcher.resume()
            watchers.append(watcher)
        }
        // One that is opened from somewhere else, such as an external disk.
        let launched = NSWorkspace.didLaunchApplicationNotification
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: launched, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.activationPolicy == .regular, let bundleID = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                guard let self, !self.apps.apps.contains(where: { $0.bundleID.lowercased() == bundleID.lowercased() }) else { return }
                self.read(after: Self.settling)
            }
        }
    }

    func stop() {
        reading?.cancel()
        watchers.forEach { $0.cancel() }
        watchers = []
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    /// Apps of the self-test's own, instead of the Mac's.
    func use(_ made: [InstantApp]) {
        apps = InstantApps(made)
    }

    private func read(after seconds: Double) {
        guard reading == nil else {
            readsAgain = true
            return
        }
        reading = Task { [weak self] in
            if seconds > 0 { await snooze(seconds) }
            guard !Task.isCancelled else { return }
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { app -> InstantApp? in
                guard let bundleID = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return InstantApp(bundleID: bundleID, name: name, path: app.bundleURL?.path)
            }
            let me = Bundle.main.bundleIdentifier ?? ""
            let found = await Task.detached(priority: .utility) { () -> InstantApps in
                // The phrases take a moment to get ready too, the first time.
                InstantParser.warmUp()
                return InstantApps((Self.installed() + running).filter { $0.bundleID != me })
            }.value
            guard let self, !Task.isCancelled else { return }
            self.apps = found
            Log.write("Knows \(found.apps.count) apps by name")
            self.reading = nil
            if self.readsAgain {
                self.readsAgain = false
                self.read(after: Self.settling)
            }
        }
    }

    // MARK: Reading

    /// Where apps are: first those the user put there. `depth`: how many folders inside each are looked into.
    private nonisolated static let folders: [(path: String, depth: Int, changes: Bool)] = [
        ("/Applications", 2, true), (NSHomeDirectory() + "/Applications", 2, true), ("/System/Applications", 1, false),
        ("/System/Cryptexes/App/System/Applications", 0, false), ("/System/Library/CoreServices/Applications", 0, false),
    ]

    nonisolated static func installed() -> [InstantApp] {
        var found: [InstantApp] = []
        func look(in folder: String, depth: Int) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            for name in names.sorted() where !name.hasPrefix(".") {
                let path = folder + "/" + name
                if name.lowercased().hasSuffix(".app") {
                    if let app = app(at: path) { found.append(app) }
                } else if depth > 0 {
                    var isFolder = ObjCBool(false)
                    if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue { look(in: path, depth: depth - 1) }
                }
            }
        }
        for folder in folders { look(in: folder.path, depth: folder.depth) }
        if let finder = app(at: "/System/Library/CoreServices/Finder.app") { found.append(finder) }
        return found
    }

    private nonisolated static func app(at path: String) -> InstantApp? {
        guard let info = info(at: path), let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        // Helpers that only ever work in the background can't be opened to any effect.
        if (info["LSBackgroundOnly"] as? NSNumber)?.boolValue == true || info["LSBackgroundOnly"] as? String == "1" { return nil }
        func withoutEnding(_ name: String) -> String { name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name }
        let file = withoutEnding((path as NSString).lastPathComponent)
        // As the Finder shows it, in the user's language.
        let name = withoutEnding(FileManager.default.displayName(atPath: path))
        let others = [file, info["CFBundleDisplayName"] as? String, info["CFBundleName"] as? String].compactMap { $0 }
        return InstantApp(bundleID: bundleID, name: name.isEmpty ? file : name, path: path, otherNames: others.filter { $0 != name && !$0.isEmpty })
    }

    /// What an app says about itself. Read straight from its file: a `Bundle` for each would stay in memory for good.
    private nonisolated static func info(at path: String) -> [String: Any]? {
        func read(_ file: String) -> [String: Any]? {
            guard let data = FileManager.default.contents(atPath: file) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        }
        if let info = read(path + "/Contents/Info.plist") { return info }
        // An iPhone or iPad app is wrapped in one for the Mac.
        let wrapper = path + "/Wrapper"
        guard let inside = (try? FileManager.default.contentsOfDirectory(atPath: wrapper))?.first(where: { $0.hasSuffix(".app") }) else { return nil }
        return read(wrapper + "/" + inside + "/Info.plist")
    }
}
