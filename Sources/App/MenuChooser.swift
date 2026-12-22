import AppKit
import ApplicationServices

// Picking an item from an app's menus through Accessibility, without opening them: quicker than clicking
// through, and it works where the menu bar can't be seen, as in full screen. Asked for what is in a menu,
// an app fills it in and works out which items can be chosen, just as when the menu opens.
//
// Two things to know about it, both measured. Accessibility knows an item only by its place in the menu: once
// another is put in above it, the item that was found is that other one. So what is at that place is looked at
// again right before it is chosen. And an app brings a menu up to date only once a second or so, however often
// it is asked: an item that seems dimmed or missing may have been so a second ago.

/// An app whose menus can be used.
struct MenuApp: Equatable {
    var processID: pid_t
    var name: String
    var bundleID: String?
}

/// A place in the menu bar or in a menu, to go on from. Opaque: only the menus it came from know it.
struct MenuNode: @unchecked Sendable {
    fileprivate let element: AXUIElement?
    /// The menu it is in.
    fileprivate let menu: AXUIElement?
    /// Names it in the self-test's menus.
    let id: Int

    fileprivate init(_ element: AXUIElement, in menu: AXUIElement) {
        self.element = element
        self.menu = menu
        id = 0
    }

    /// For the self-test.
    init(id: Int) {
        element = nil
        menu = nil
        self.id = id
    }
}

/// What is in the menu bar, or in one menu, from top to bottom.
struct MenuLevel: Sendable {
    var nodes: [MenuNode] = []
    var entries: [MenuEntry] = []
    /// How many items the app says there are, should some not have told what they are.
    var count = 0
}

/// What is at a place at this moment.
struct MenuPlace: Equatable, Sendable {
    var title: String
    var isEnabled: Bool
    /// How many items there are in its menu.
    var count: Int
}

/// How long reading a menu may go on. Whoever reads it looks at this before every item: each answer of a busy app can
/// take a while, and a menu can be long.
final class MenuLimit: Sendable {
    private let end: Double
    private let isStopped = Locked(false)

    init(seconds: Double) {
        end = ProcessInfo.processInfo.systemUptime + seconds
    }

    func stop() { isStopped.withValue { $0 = true } }

    var isOver: Bool { isStopped.withValue { $0 } || ProcessInfo.processInfo.systemUptime >= end }
}

/// An app's menus. Each question can take the app a moment to answer, so none is asked on the main thread.
struct MenuSource: Sendable {
    /// The titles in the menu bar. Nil if the app has no menu bar, or doesn't answer.
    var bar: @Sendable (MenuLimit) -> MenuLevel?
    /// What is in the menu under a title or an item. Nil if there is none, or no answer.
    var under: @Sendable (MenuNode, MenuLimit) -> MenuLevel?
    /// What is at a place now. Nil if there is no answer.
    var now: @Sendable (MenuNode) -> MenuPlace?
    /// Chooses the item at a place. False if the app didn't take it.
    var press: @Sendable (MenuNode) -> Bool
}

/// What choosing needs of the Mac. The self-test puts in apps and menus of its own.
@MainActor
struct MenuHooks {
    /// The app in front, whose menus the menu bar shows. Never Wingsuit itself.
    var appInFront: () -> MenuApp?
    /// A running app by name.
    var app: (_ name: String) -> MenuApp?
    /// Asks macOS to bring an app to the front. Whether it did is looked at afterwards.
    var bringForward: (MenuApp) async -> Void
    var menus: (MenuApp) -> MenuSource

    /// There are no apps and no menus: what the self-test starts from, so it never uses the user's.
    static let none = MenuHooks(appInFront: { nil }, app: { _ in nil }, bringForward: { _ in },
                                menus: { _ in MenuSource(bar: { _ in nil }, under: { _, _ in nil }, now: { _ in nil }, press: { _ in false }) })

    /// Used instead of the Mac's own while set, by the self-test.
    static var override: MenuHooks?

    static var current: MenuHooks { override ?? (SafeMode.isOn || AppPaths.testRoot != nil ? .none : .live) }

    static let live = MenuHooks(
        appInFront: {
            let workspace = NSWorkspace.shared
            // With one of Wingsuit's windows in front, the menu bar still shows the menus of the app before.
            let app = [workspace.frontmostApplication, workspace.menuBarOwningApplication].compactMap { $0 }
                .first { $0.processIdentifier != getpid() }
            return app.map(MenuApp.init)
        },
        app: { name in
            let running = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != getpid() && $0.activationPolicy != .prohibited }
            func goesBy(_ app: NSRunningApplication) -> Bool {
                [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 }
                    .contains { OffLimits.namesMatch(name, $0) }
            }
            // An app with windows of its own, rather than a helper that goes by the same name.
            let found = running.first { $0.activationPolicy == .regular && goesBy($0) } ?? running.first(where: goesBy)
            return found.map(MenuApp.init)
        },
        bringForward: { app in
            guard let running = NSRunningApplication(processIdentifier: app.processID), !running.isTerminated else { return }
            if running.isHidden { running.unhide() }
            if NSRunningApplication.current.isActive { NSApp.yieldActivation(to: running) }
            if !running.activate(from: .current, options: []) { running.activate() }
            // macOS may turn an app in the background down. Opening it is never turned down.
            for _ in 0..<10 {
                if running.isActive { return }
                await snooze(0.03)
            }
            guard let url = running.bundleURL else { return }
            _ = await Subprocess.run("/usr/bin/open", ["-a", url.path], timeout: 10)
        },
        menus: { app in LiveMenus.source(app.processID) }
    )
}

extension MenuApp {
    init(_ app: NSRunningApplication) {
        self.init(processID: app.processIdentifier, name: app.localizedName ?? "The app", bundleID: app.bundleIdentifier)
    }
}

/// The real menus.
enum LiveMenus {
    /// How long an app gets for each answer, in seconds.
    private static let patience: Float = 1
    /// No menu worth choosing from by title is longer.
    private static let longest = 2000

    static func source(_ processID: pid_t) -> MenuSource {
        MenuSource(
            bar: { limit in
                let app = AXUIElementCreateApplication(processID)
                guard let bar = element(app, kAXMenuBarAttribute) else { return nil }
                return level(of: bar, limit)
            },
            under: { node, limit in
                // A title or an item holds its menu, and that holds the items.
                guard let element = node.element, let menu = children(of: element)?.first else { return nil }
                return level(of: menu, limit)
            },
            now: { node in
                guard let element = node.element, let menu = node.menu else { return nil }
                AXUIElementSetMessagingTimeout(menu, patience)
                var count: CFIndex = 0
                guard AXUIElementGetAttributeValueCount(menu, kAXChildrenAttribute as CFString, &count) == .success else { return nil }
                AXUIElementSetMessagingTimeout(element, patience)
                var answers: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(element, [kAXTitleAttribute, kAXEnabledAttribute] as CFArray, [], &answers) == .success,
                      let values = answers as? [Any], values.count == 2 else { return nil }
                return MenuPlace(title: title(values[0]), isEnabled: (values[1] as? NSNumber)?.boolValue ?? true, count: count)
            },
            press: { node in
                guard let element = node.element else { return false }
                AXUIElementSetMessagingTimeout(element, patience)
                switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
                case .success: return true
                // It took the press, and is busy with what came of it, such as a dialog.
                case .cannotComplete: return true
                default: return false
                }
            })
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(element, patience)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)    // checked just above
    }

    private static func children(of element: AXUIElement) -> [AXUIElement]? {
        AXUIElementSetMessagingTimeout(element, patience)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    /// An item's title, or nothing for a line that only separates others.
    private static func title(_ answer: Any) -> String {
        let title = answer as? String ?? ""
        return title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : title
    }

    /// Everything about an item is asked for at once: a long menu would take long one question at a time.
    private static let asked = [kAXTitleAttribute, kAXEnabledAttribute, kAXMenuItemMarkCharAttribute, kAXMenuItemCmdCharAttribute,
                                kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute, kAXMenuItemCmdVirtualKeyAttribute,
                                kAXIdentifierAttribute] as CFArray

    private static func level(of menu: AXUIElement, _ limit: MenuLimit) -> MenuLevel? {
        guard let items = children(of: menu) else { return nil }
        var level = MenuLevel(count: items.count)
        var above: (key: String?, modifiers: Int)?
        for item in items.prefix(longest) {
            if limit.isOver { return nil }
            AXUIElementSetMessagingTimeout(item, patience)
            var answers: CFArray?
            // What an item doesn't have, such as a shortcut, comes back as something that is no text and no number.
            let result = AXUIElementCopyMultipleAttributeValues(item, asked, [], &answers)
            // The app has stopped answering: waiting for it once is enough.
            if result == .cannotComplete { return nil }
            guard result == .success, let values = answers as? [Any], values.count == CFArrayGetCount(asked) else { continue }
            let title = title(values[0])
            let key = MenuEntry.key(values[3] as? String, virtualKey: (values[6] as? NSNumber)?.intValue)
            let modifiers = (values[4] as? NSNumber)?.intValue ?? 0
            level.nodes.append(MenuNode(item, in: menu))
            level.entries.append(MenuEntry(title: title,
                                           isEnabled: (values[1] as? NSNumber)?.boolValue ?? true,
                                           isChecked: !((values[2] as? String) ?? "").isEmpty,
                                           hasSubmenu: !((values[5] as? [Any]) ?? []).isEmpty, key: key, modifiers: modifiers,
                                           keyCode: (values[6] as? NSNumber).flatMap { UInt16(exactly: $0.intValue) }, action: values[7] as? String,
                                           isAlternate: !title.isEmpty && MenuEntry.isAlternate(key: key, modifiers: modifiers, after: above)))
            above = (key, modifiers)
        }
        return level
    }
}

/// Finds an item by its path, and chooses it.
@MainActor
enum MenuChooser {
    /// One title on the way to an item, or the item itself, just as it was found.
    struct Step: Sendable {
        var node: MenuNode
        var entry: MenuEntry
        /// Where it is in its menu, and how many items that had.
        var index: Int
        var count: Int
    }

    /// What came of looking for an item.
    enum Search {
        /// It is there and can be chosen: the way to it, from the menu bar down.
        case found([Step])
        /// It can't be chosen, and why, in words for Claude.
        case problem(String)
        /// `stopped` said so.
        case stopped
    }

    /// What came of choosing one.
    enum Choice {
        case chosen
        /// Something else is at its place by now, or on the way there, or it can't be chosen any more. Nothing was.
        case changed
        /// The app didn't take it, or doesn't answer.
        case refused
    }

    /// How long an item gets that isn't in its menu, or is dimmed: so many seconds after the first look, there is one more.
    /// That is longer than the second or so an app goes on answering from the last time it brought the menu up to date:
    /// something may have been selected since, or the app have come to the front. Some menus are also filled in only once
    /// they are asked for, from a disk or the network.
    static let patience = 1.2
    /// An item that turns up at the last moment gets a little longer, until its menu has been seen to stand still.
    private static let extraPatience = 0.5
    private static let lookInterval = 0.08
    /// How long one look at a menu may take, and all of them together. An app that needs longer is as good as hanging.
    static let longestLook = 3.0
    static let longestSearch = 8.0
    /// How often an item is looked for again whose menu changed just as it was to be chosen.
    static let tries = 4

    enum Look {
        case level(MenuLevel)
        case nothing, tooSlow, stopped
    }

    /// Looks for the item without choosing it.
    /// - Parameters:
    ///   - inStillMenu: only in a menu that looks the same twice in a row, also if the item is there at once.
    ///   - refusal: why something on the way to the item isn't to be chosen all the same, if it isn't: asked about each entry,
    ///     with the menu it is in or is, counted from the Apple menu, and how many there are.
    static func find(_ path: MenuPath, in app: MenuApp, _ menus: MenuSource, inStillMenu: Bool = false,
                     refusal: (_ entry: MenuEntry, _ menu: Int, _ menus: Int) -> String? = { _, _, _ in nil },
                     stopped: @escaping () -> Bool) async -> Search {
        let end = ProcessInfo.processInfo.systemUptime + longestSearch
        var way: [Step] = []
        var menusInBar = 0
        for (depth, wanted) in path.titles.enumerated() {
            let parent = way.last?.node
            // The menu bar begins with the Apple menu, then the one named after the app.
            let isAppMenu = depth == 1 && way.first?.index == 1
            func index(in level: MenuLevel) -> Int? {
                depth == 0 ? MenuTitles.findMenu(wanted, in: level.entries, app: app.name, isExact: path.isExact)
                    : MenuTitles.find(wanted, in: level.entries, isAppMenu: isAppMenu, isExact: path.isExact)
            }

            var level = MenuLevel()
            switch await look(under: parent, menus, until: end, stopped) {
            case .level(let seen): level = seen
            case .nothing: break
            case .tooSlow: return .problem(MenuTitles.tooSlow(app.name))
            case .stopped: return .stopped
            }
            if depth == 0, level.entries.isEmpty {
                return .problem("Nothing was chosen: \(app.name) has no menus, or isn't answering right now.")
            }

            var found = index(in: level)
            // Once a menu had to be waited for, it is chosen from only when it looks the same twice in a row: more items
            // may be on their way into it, and move the others along.
            var isStill = !inStillMenu
            // Something else in the menu may never stand still, such as a clock. The item itself has to.
            var staysInPlace = false
            var lookedAt = ProcessInfo.processInfo.systemUptime, lookTook = 0.0
            // By when the last look began, not by the clock: on a busy Mac a lot of time can pass between two of them.
            let last = lookedAt + patience
            waiting: while true {
                let canBeChosen = found.map { level.entries[$0].isEnabled } ?? false
                if canBeChosen, isStill { break }
                if lookedAt >= (canBeChosen ? last + extraPatience : last) { break }
                if found == nil, depth == 0 { break }    // the menu bar itself is always complete
                // With a very long menu, the app gets at least as much time for itself.
                await snooze(max(lookInterval, lookTook))
                if stopped() || Task.isCancelled { return .stopped }
                lookedAt = ProcessInfo.processInfo.systemUptime
                switch await look(under: parent, menus, until: end, stopped) {
                case .level(let again):
                    let place = index(in: again)
                    isStill = again.entries == level.entries
                    staysInPlace = place != nil && place == found && again.count == level.count
                    level = again
                    found = place
                case .nothing: break waiting
                case .tooSlow: return .problem(MenuTitles.tooSlow(app.name))
                case .stopped: return .stopped
                }
                lookTook = ProcessInfo.processInfo.systemUptime - lookedAt
            }

            guard let found else { return .problem(MenuTitles.notThere(wanted, under: way.map(\.entry.title), in: level.entries)) }
            let entry = level.entries[found]
            way.append(Step(node: level.nodes[found], entry: entry, index: found, count: level.count))
            let titles = way.map(\.entry.title)
            if depth == 0 { menusInBar = level.entries.count }
            if let refusal = refusal(entry, way[0].index, menusInBar) { return .problem(refusal) }
            guard entry.isEnabled else { return .problem(MenuTitles.dimmed(titles)) }
            guard isStill || staysInPlace else { return .problem(MenuTitles.keepsChanging(titles)) }

            let isLast = depth == path.titles.count - 1
            // A title in the menu bar always has a menu, and so has an item that says so.
            let hasMenu = depth == 0 || entry.hasSubmenu
            if isLast, !hasMenu { return .found(way) }
            guard hasMenu else { return .problem(MenuTitles.isNoMenu(titles)) }
            guard isLast else { continue }
            switch await look(under: level.nodes[found], menus, until: end, stopped) {
            case .level(let inside): return .problem(MenuTitles.isMenu(titles, inside.entries))
            case .nothing: return .problem(MenuTitles.isMenu(titles, []))
            case .tooSlow: return .problem(MenuTitles.tooSlow(app.name))
            case .stopped: return .stopped
            }
        }
        return .problem("Nothing was chosen: the path is empty.")
    }

    /// Chooses an item that was found, if it is still there. What is at its place, and at each place on the way there, is
    /// looked at right before, without anything in between: a menu can change at any moment.
    static func choose(_ way: [Step], _ menus: MenuSource) async -> Choice {
        await asking {
            guard let item = way.last else { return .refused }
            var now: MenuPlace?
            for step in way {
                now = menus.now(step.node)
                guard let now else { return .refused }
                guard now.title == step.entry.title else { return .changed }
            }
            // With more or fewer items in its menu than before, that is changing at this moment.
            guard let now, now.isEnabled, now.count == item.count else { return .changed }
            return menus.press(item.node) ? .chosen : .refused
        }
    }

    /// One look at the menu bar, or at the menu under a title or an item. Ends as soon as `stopped` says so.
    static func look(under node: MenuNode?, _ menus: MenuSource, until end: Double, _ stopped: @escaping () -> Bool) async -> Look {
        let limit = MenuLimit(seconds: min(longestLook, end - ProcessInfo.processInfo.systemUptime))
        let watch = Task { @MainActor in
            while !Task.isCancelled, !limit.isOver {
                if stopped() { return limit.stop() }
                await snooze(0.03)
            }
        }
        defer { watch.cancel() }
        let level = await asking { node.map { menus.under($0, limit) } ?? menus.bar(limit) }
        if stopped() || Task.isCancelled { return .stopped }
        if limit.isOver { return .tooSlow }
        return level.map(Look.level) ?? .nothing
    }

    /// Asks away from the main thread: an app that takes its time to answer never holds Wingsuit up.
    private static func asking<Answer: Sendable>(_ question: @escaping @Sendable () -> Answer) async -> Answer {
        await Task.detached(priority: .userInitiated) { question() }.value
    }
}
