import Foundation

/// Apps the user has put off limits, such as a password manager: Wingsuit never
/// looks at them or touches them. They are kept as bundle identifiers.
enum OffLimits {
    struct KnownApp: Equatable {
        let name: String
        /// Every identifier the app has had, newest first.
        let bundleIDs: [String]
    }

    /// Put off limits from the start, if they are installed.
    static let passwordManagers: [KnownApp] = [
        KnownApp(name: "1Password", bundleIDs: ["com.1password.1password", "com.agilebits.onepassword7",
                                                "com.agilebits.onepassword-osx"]),
        KnownApp(name: "Bitwarden", bundleIDs: ["com.bitwarden.desktop"]),
        KnownApp(name: "Dashlane", bundleIDs: ["com.dashlane.dashlanephonefinal", "com.dashlane.Dashlane"]),
        KnownApp(name: "Keychain Access", bundleIDs: ["com.apple.keychainaccess"]),
        KnownApp(name: "Passwords", bundleIDs: ["com.apple.Passwords"]),
        KnownApp(name: "KeePassXC", bundleIDs: ["org.keepassxc.keepassxc"]),
        KnownApp(name: "Enpass", bundleIDs: ["in.sinew.Enpass-Desktop", "in.sinew.Enpass-Desktop.App"]),
        KnownApp(name: "LastPass", bundleIDs: ["com.lastpass.lastpassmacdesktop", "com.lastpass.LastPass"]),
    ]

    /// Whether an app is on the list. Parts of a listed app count too, such as
    /// "com.1password.1password.helper" for "com.1password.1password".
    static func contains(_ list: [String], _ bundleID: String?) -> Bool {
        entry(in: list, for: bundleID) != nil
    }

    /// The entry of the list an app falls under.
    static func entry(in list: [String], for bundleID: String?) -> String? {
        guard let bundleID = bundleID?.lowercased(), !bundleID.isEmpty else { return nil }
        return list.first { entry in
            let entry = entry.lowercased()
            return !entry.isEmpty && (bundleID == entry || bundleID.hasPrefix(entry + "."))
        }
    }

    static func knownName(_ bundleID: String) -> String? {
        let wanted = bundleID.lowercased()
        return passwordManagers.first { $0.bundleIDs.contains { $0.lowercased() == wanted } }?.name
    }

    /// The list with the password managers installed since the last look added to it.
    /// Each is put on it only once: one the user takes off again stays off.
    /// `list` is nil the very first time.
    static func withInstalledPasswordManagers(_ list: [String]?, offered: [String],
                                               isInstalled: (String) -> Bool) -> (list: [String], offered: [String]) {
        var list = list ?? []
        var offered = offered
        for app in passwordManagers {
            for bundleID in app.bundleIDs where !offered.contains(bundleID) && isInstalled(bundleID) {
                offered.append(bundleID)
                if !contains(list, bundleID) { list.append(bundleID) }
            }
        }
        return (list, offered)
    }

    // MARK: What Claude is told

    /// Why an action was not done.
    static func refusal(_ appName: String) -> String {
        "That's in \(appName), which the user has put off limits. Don't use it; tell the user to do that part themselves."
    }

    /// Why keys were not pressed: the app in front, or a window of its that has the keyboard.
    static func keysRefusal(_ appName: String) -> String {
        "\(appName) has the keyboard, so the keys would go there, and the user has put it off limits. Don't use it; tell the user to do that part themselves. To work in another app, bring that app forward first, for example with open_app."
    }

    /// An action ended with an off-limits app in front, or with the keyboard: a click on
    /// its icon, a shortcut, or a link that opens it.
    static func cameForward(_ appName: String) -> String {
        "\(appName) came to the front after that, and the user has put it off limits. Don't use it, and don't bring it forward again; tell the user to do that part themselves."
    }

    /// An action of Claude's brought an off-limits app to the front, and Wingsuit hid it again.
    static func hiddenAgain(_ appName: String) -> String {
        "That brought \(appName) to the front, which the user has put off limits, so Wingsuit hid it again. Don't use it, and don't bring it forward another way, such as with Spotlight, the Dock, a shortcut or a link; tell the user to do that part themselves. Take a screenshot to see where things stand now."
    }

    /// An off-limits app opened after Claude's last action, and Wingsuit hid it before the next one.
    static func openedLate(_ appName: String) -> String {
        "Not done: \(appName), which the user has put off limits, opened after your last action and came to the front, so Wingsuit hid it again. Take a screenshot to see where things stand. Don't bring it forward again, such as with Spotlight, the Dock, a shortcut or a link; if the task needs it, tell the user to do that part themselves."
    }

    /// For a screenshot in which windows were left out.
    static func caption(hiddenApps names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let these = names.count == 1 ? "that app" : "these apps"
        return "Windows of \(listed(names)) are hidden for privacy: the user has put \(these) off limits."
    }

    /// "A", "A and B", "A, B and C".
    static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    // MARK: Names

    /// Whether a name Claude gave, for example to open an app, means this app: the same
    /// name, give or take case, accents, spaces and ".app", or with a version number added.
    static func namesMatch(_ requested: String, _ name: String) -> Bool {
        let wanted = simplified(requested)
        let candidate = simplified(name)
        guard !wanted.isEmpty, !candidate.isEmpty else { return false }
        if wanted == candidate { return true }
        return isVersioned(wanted, of: candidate) || isVersioned(candidate, of: wanted)
    }

    private static func simplified(_ name: String) -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // "/Applications/1Password.app" is 1Password too.
        if name.contains("/") { name = (name as NSString).lastPathComponent }
        name = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if name.hasSuffix(".app") { name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces) }
        return name
    }

    /// "1password 7" is "1password" with a version number.
    private static func isVersioned(_ longer: String, of shorter: String) -> Bool {
        guard longer.hasPrefix(shorter + " ") else { return false }
        let rest = longer.dropFirst(shorter.count + 1)
        return !rest.isEmpty && rest.allSatisfy { $0.isNumber || $0 == "." }
    }
}

/// A window on screen, as far as deciding what a picture leaves out goes.
struct WindowFacts: Equatable {
    let windowID: UInt32
    let bundleID: String?
    let appName: String
    let processID: Int32
    /// In screen points, from the top-left corner of the main display.
    let frame: CGRect
    let layer: Int
    var isOnScreen = true
}

/// What a picture of the screen leaves out: the apps the user has put off limits, and
/// Wingsuit itself, every window of it (the chat, its circles and glow, the listening dot,
/// the area picker, Settings, History and its dialogs, the menu bar icon).
struct CaptureExclusions: Equatable {
    /// Off-limits apps that are running: they are left out whole, windows that appear later included.
    var apps: [String] = []
    /// Wingsuit's own windows that were found among the windows, by number.
    var ownWindows: [UInt32] = []
    /// Off-limits apps that have windows on the display, by name, for the screenshot's caption.
    var hiddenAppNames: [String] = []

    /// The layer of the icons in the menu bar. An off-limits app's icon there is hidden too,
    /// but it is not worth telling Claude about.
    static let menuBarIconLayer = 25

    static func plan(windows: [WindowFacts], runningApps: [(bundleID: String, name: String)],
                     offLimits: [String], ownWindows: [UInt32], display: CGRect) -> CaptureExclusions {
        var plan = CaptureExclusions()
        let own = Set(ownWindows)
        plan.ownWindows = windows.map(\.windowID).filter(own.contains)
        guard !offLimits.isEmpty else { return plan }
        for app in runningApps where OffLimits.contains(offLimits, app.bundleID) && !plan.apps.contains(app.bundleID) {
            plan.apps.append(app.bundleID)
        }
        for window in windows where window.isOnScreen && OffLimits.contains(offLimits, window.bundleID) {
            guard window.layer != menuBarIconLayer, window.frame.width >= 8, window.frame.height >= 8,
                  window.frame.intersects(display) else { continue }
            let name = window.appName.isEmpty ? (window.bundleID ?? "") : window.appName
            if !name.isEmpty, !plan.hiddenAppNames.contains(name) { plan.hiddenAppNames.append(name) }
        }
        return plan
    }

    /// How the picture is filtered, by process and window number.
    struct Filter: Equatable {
        /// Apps left out whole: Wingsuit itself, and the off-limits apps that are running.
        var excludedApps: [Int32] = []
        /// Wingsuit's windows, left out one by one. Only when the screen capture doesn't list
        /// Wingsuit among its apps, so it can't be left out whole, which should not happen.
        var excludedWindows: [UInt32] = []
    }

    /// The filter for this plan. `apps`: the running apps that can be left out, as the
    /// screen capture lists them. `me`: Wingsuit's own process.
    func filter(windows: [WindowFacts], apps: [(bundleID: String, processID: Int32)], me: Int32) -> Filter {
        // Leaving out an app whole is the only way to leave out its windows that appear meanwhile,
        // such as a dialog of Wingsuit's, or a window of an off-limits app that has just opened.
        var excluded: [Int32] = []
        for app in apps where (app.processID == me || self.apps.contains(app.bundleID)) && !excluded.contains(app.processID) {
            excluded.append(app.processID)
        }
        guard !excluded.contains(me) else { return Filter(excludedApps: excluded) }
        var own = ownWindows
        for window in windows where window.processID == me && !own.contains(window.windowID) {
            own.append(window.windowID)
        }
        return Filter(excludedApps: excluded, excludedWindows: own)
    }
}

/// Wingsuit's own windows are left out of every picture, so Claude can't see them. A click
/// Claude aims at what it sees must not land in one of them instead, such as Settings or History.
enum OwnWindows {
    /// Whether one of Wingsuit's windows is in front at a point. `windows`: the windows on
    /// screen, front to back, without those nobody can see. `passThrough`: Wingsuit's windows
    /// that clicks go through, or that step aside for them, such as the chat bar, its overlay
    /// and the listening dot.
    static func cover(_ point: CGPoint, windows: [WindowFacts], me: Int32, passThrough: Set<UInt32>) -> Bool {
        for window in windows where window.isOnScreen && window.frame.contains(point) {
            guard window.processID == me else { return false }
            if !passThrough.contains(window.windowID) { return true }
        }
        return false
    }
}

/// The windows a press meets on its way down to the one that takes it.
enum PressedWindows {
    /// The windows met, front to back: Wingsuit's own (`me`), as some step aside for Claude's clicks, down to the
    /// first of another app.
    /// - Parameter next: the window that would take a press below the window with this number, or in front of all of
    ///   them for nil; nil if there is none.
    static func met(me: Int32, next: (UInt32?) -> WindowFacts?) -> [WindowFacts] {
        var met: [WindowFacts] = []
        while let window = next(met.last?.windowID), !met.contains(where: { $0.windowID == window.windowID }) {
            met.append(window)
            if window.processID != me { break }
        }
        return met
    }
}
