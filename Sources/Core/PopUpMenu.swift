import CoreGraphics
import Foundation

/// Choosing from a pop-up menu in a window. What is in one is only there while it is open, so it blinks up for a
/// moment, where the window is, and closes again whatever comes of it.
enum PopUpMenu {
    enum Outcome: Equatable, Sendable {
        case chosen(String)
        /// Nothing was chosen, and why, for Claude.
        case problem(String)
        /// The button was pressed, and no menu of the Mac's has come: one may still, if the app is slow, or it opened something
        /// in the window itself, as many a button on a web page does.
        case opensNone
        case gone
    }

    /// How long it gets to open, in seconds.
    static let patience = 1.2

    /// - Parameters:
    ///   - isOnPage: it is on a web page. What is in it then only stands for the menu that macOS shows, which is the one to
    ///     choose from: the page hears of that as of a click.
    ///   - refusal: why the item found isn't to be chosen all the same, if it isn't, by its title.
    ///   - openMenus: where the app has menus open right now, on the screen.
    static func choose(_ wanted: String, from button: AppElement, named name: String, isOnPage: Bool = false, refusal: (String) -> String? = { _ in nil },
                       openMenus: @escaping @Sendable () -> [CGRect] = { [] }, _ ui: AppInterface) -> Outcome {
        guard ui.isThere(button) else { return .gone }
        // The press only comes back once the menu has closed.
        let refused = Flag()
        if ui.isOwnProcess {
            if ui.perform(button, .press) == .notPossible { refused.set() }
        } else {
            DispatchQueue.global(qos: .userInitiated).async { if ui.perform(button, .press) == .notPossible { refused.set() } }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + patience
        var opened: AppElement?
        while opened == nil {
            opened = OpenMenu.find(from: isOnPage ? nil : button, at: openMenus(), ui)
            if opened != nil { break }
            guard !refused.isSet else { return .problem("Nothing was chosen: \(name) doesn't open this way.") }
            // Stopped, it is watched for all the same: see `ToolRouter.closeMenuThatComes`.
            guard ProcessInfo.processInfo.systemUptime < deadline, !ui.isStopped() else {
                opened = isOnPage && !ui.isStopped() ? OpenMenu.find(from: button, at: [], ui) : nil
                if opened != nil { break }
                return .opensNone
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard let menu = opened else { return .gone }
        let items = (ui.value(menu, .children)?.elements ?? []).prefix(500).map { item -> (element: AppElement, entry: MenuEntry) in
            let facts = (try? ui.values(item, [.title, .isEnabled, .children]).get()) ?? [:]
            return (item, MenuEntry(title: facts[.title]?.text ?? "", isEnabled: facts[.isEnabled]?.flag ?? true,
                                    hasSubmenu: !(facts[.children]?.elements ?? []).isEmpty))
        }
        let entries = items.map(\.entry)
        func close(_ why: String) -> Outcome {
            _ = ui.perform(menu, .cancel)
            return .problem("Nothing was chosen: " + why)
        }
        guard let found = MenuTitles.find(wanted, in: entries) else {
            return close("there is no “\(ActionDescriber.preview(wanted, limit: 60))” in \(name). It has: \(MenuTitles.listed(entries)).")
        }
        let title = entries[found].title
        if let refusal = refusal(title) {
            _ = ui.perform(menu, .cancel)
            return .problem(refusal)
        }
        guard entries[found].isEnabled else { return close("“\(title)” in \(name) is dimmed right now.") }
        guard !entries[found].hasSubmenu else { return close("“\(title)” in \(name) opens another menu, which can't be used this way.") }
        switch ui.perform(items[found].element, .press) {
        case nil, .noAnswer: return .chosen(title)
        case .gone, .notPossible, .notAllowed: return close("“\(title)” in \(name) doesn't take a press this way.")
        }
    }

    /// Set from another thread.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
    }
}

/// A menu of the Mac's that an app has open. It lies over whatever the user is doing and takes their keys and clicks until it
/// has closed, whatever app they are in.
enum OpenMenu {
    /// The open menu that came of pressing a button: in the button itself, as with a pop-up menu, or, for a button that puts one
    /// up in its own way, wherever on the screen it is.
    static func find(from button: AppElement?, at places: [CGRect], _ ui: AppInterface) -> AppElement? {
        func isMenu(_ element: AppElement) -> Bool { ui.value(element, .role)?.text == "AXMenu" }
        if let button, let inside = (ui.value(button, .children)?.elements ?? []).prefix(8).first(where: isMenu) { return inside }
        for place in places {
            // Up from what is in the middle of it, to the menu that the others came out of.
            var next = ui.element(CGPoint(x: place.midX, y: place.midY))
            var menu: AppElement?
            for _ in 0..<20 {
                guard let current = next, let facts = try? ui.values(current, [.role, .parent]).get() else { break }
                switch facts[.role]?.text {
                case "AXMenu": menu = current
                case "AXMenuItem": break
                default: next = nil; continue
                }
                next = facts[.parent]?.element
            }
            if let menu { return menu }
        }
        return nil
    }

    /// Closes it, with nothing chosen. False if there is none to be found, or it doesn't take that.
    static func close(from button: AppElement?, at places: [CGRect], _ ui: AppInterface) -> Bool {
        find(from: button, at: places, ui).map { ui.perform($0, .cancel) == nil } ?? false
    }
}
