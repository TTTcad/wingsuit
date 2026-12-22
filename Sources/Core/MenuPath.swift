import Foundation

// choose_menu: picking an item from an app's menus by its titles, without opening them. Claude
// reads titles off a picture or knows them by heart, so they are matched forgivingly, but never so
// that something else than what was meant is chosen: when in doubt, Claude gets the titles that are there.

/// The way to a menu item, from the menu bar down, such as File › Export As….
struct MenuPath: Equatable {
    var titles: [String]
    /// Only items with these very titles will do: the user has seen them in a question, and allowed those.
    var isExact = false

    /// Deeper menus than this don't exist in any sensible app.
    static let deepest = 8
    /// The argument Wingsuit adds for `isExact`. Claude isn't told of it.
    static let exactArgument = "exactly_these_titles"

    init(titles: [String], isExact: Bool = false) {
        self.titles = titles
        self.isExact = isExact
    }

    /// Reads Claude's `path`: a list of titles, or one text such as "File > Export As…".
    init(_ arguments: ToolArguments) throws {
        let problem = ToolArguments.ArgumentError(description: "\"path\" must hold the titles from the menu bar down, such as [\"File\", \"Export As…\"].")
        guard let value = arguments.members["path"], !value.isNull else { throw problem }
        let parts: [String]
        if let text = value.stringValue, (try? JSONValue.parse(text))?.arrayValue == nil {
            parts = Self.split(text)
        } else {
            guard let list = (try? arguments.optionalArray("path")) ?? nil else { throw problem }
            parts = try list.map { entry in
                guard let title = entry.stringValue else { throw problem }
                return title
            }
        }
        titles = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { throw problem }
        guard titles.count <= Self.deepest else {
            throw ToolArguments.ArgumentError(description: "\"path\" holds \(titles.count) titles. Give at most \(Self.deepest).")
        }
        isExact = arguments.has(Self.exactArgument)
    }

    /// The app whose menus Claude names, rather than mean those of the app in front. Nil if it names none: models
    /// sometimes fill in what they could leave out, with nothing in it. Whoever asks whether an app is named asks here.
    static func namedApp(_ arguments: ToolArguments) throws -> String? {
        let name = try arguments.optionalString("app")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    private static func split(_ text: String) -> [String] {
        text.split { "›▸→»>".contains($0) }.map(String.init)
    }

    /// The item itself, as far as it fits beside Claude's cursor.
    var lastTitle: String { ActionDescriber.preview(titles.last ?? "", limit: 28) }

    /// “File › Export As…”, for the user.
    var shown: String { Self.shown(titles) }

    static func shown(_ titles: [String]) -> String {
        titles.map { ActionDescriber.preview($0, limit: 40) }.joined(separator: " › ")
    }
}

/// One line of a menu, or one title in the menu bar.
struct MenuEntry: Equatable {
    /// Empty for a line that only separates others.
    var title: String
    var isEnabled = true
    var isChecked = false
    var hasSubmenu = false
    /// The letter of its shortcut, such as "S", or what else stands for its key (`key(_:virtualKey:)`).
    var key: String?
    /// The keys held with it, as Accessibility counts them (see `isAlternate(key:modifiers:after:)`), and the key itself
    /// where it is one without a letter, such as an arrow.
    var modifiers = 0
    var keyCode: UInt16?
    /// What it does, by the name macOS has for it, such as "toggleFullScreen:": the same in every language.
    var action: String?
    /// Takes the place of the item above it only while a key such as Option is held. The user
    /// doesn't see it, and it can do more: “Shut Down” without its “…” doesn't ask first.
    var isAlternate = false

    /// What stands for the key of a shortcut: its letter or, for an arrow or a function key, the character macOS has for
    /// that. Should an app leave that empty, the number of the key does as well: without either, an item that everybody
    /// sees would pass for one that shows only with Option held.
    static func key(_ character: String?, virtualKey: Int?) -> String? {
        if let character, !character.isEmpty { return character }
        return virtualKey.map { "key \($0)" }
    }

    /// Whether an item with this shortcut stands in for the one above it. macOS doesn't say so
    /// outright, but such an item always differs from the one above only by its modifier keys.
    /// - Parameters:
    ///   - modifiers: as Accessibility counts them: 1 for Shift, 2 for Option, 4 for Control, 8 for no Command.
    static func isAlternate(key: String?, modifiers: Int, after above: (key: String?, modifiers: Int)?) -> Bool {
        guard let key, !key.isEmpty else {
            // Without a letter of its own, an ordinary item goes with no Shift, Option or Control either.
            return modifiers & 7 != 0
        }
        guard let above, above.key == key else { return false }
        return modifiers & 2 != 0 && above.modifiers & 2 == 0
    }
}

enum MenuTitles {
    /// The entry `wanted` stands for, if there is one. The surest match first: the very same title, then
    /// give or take case, accents, kinds of quotes, “…” at the end, a count macOS adds, and so on.
    /// `isAppMenu`: the menu named after the app, where “Quit” and a few others have its name after them.
    /// `isExact`: only the very same title will do, also of an item that shows only with a key held.
    static func find(_ wanted: String, in entries: [MenuEntry], isAppMenu: Bool = false, isExact: Bool = false) -> Int? {
        let asked = Asked(wanted)
        guard !asked.bare.isEmpty else { return nil }
        if isExact { return best(entries.indices.filter { oneLine(entries[$0].title) == asked.exact }, entries) }
        let ways: [(MenuEntry) -> Bool] = [
            { oneLine($0.title) == asked.exact },
            { folded($0.title) == asked.folded },
            { bare(folded($0.title)) == asked.bare },
            // “System Settings…, 1 update”: the count macOS adds to a title comes after a comma.
            { withoutNotes(folded($0.title)).contains(asked.bare) },
            // “Quit” for “Quit Safari”, and “Hide” and “About”, which comes first, in any language: by their shortcuts.
            { entry in isAppMenu && folded(entry.title).hasPrefix(asked.bare + " ")
                && (["Q", "H"].contains(entry.key?.uppercased()) || entry == entries.first) },
            // “Undo” for “Undo Typing”: the items for ⌘Z and ⇧⌘Z say what they undo, in any language.
            { $0.key?.uppercased() == "Z" && folded($0.title).hasPrefix(asked.bare + " ") },
        ]
        let seen = entries.indices.filter { !entries[$0].title.isEmpty && !entries[$0].isAlternate }
        for way in ways {
            if let index = best(seen.filter { way(entries[$0]) }, entries) { return index }
        }
        // Written a little differently, such as “E-mail” for “Email”: only if there is no doubt which one it is.
        let alike = seen.filter { loose(folded(entries[$0].title)) == asked.loose }
        if !asked.loose.isEmpty, alike.count == 1 { return alike[0] }
        // One that shows only with a key held, only by its exact title. Of two such twins, the one that asks first.
        let hidden = entries.indices.filter { entries[$0].isAlternate }
        guard let index = best(hidden.filter { folded(entries[$0].title) == asked.folded }, entries) else { return nil }
        return hidden.first { folded(entries[$0].title) == asked.bare + "…" } ?? index
    }

    /// The title in the menu bar for `wanted`. The menu named after the app can have a shorter
    /// name than the app itself, such as Code for Visual Studio Code.
    static func findMenu(_ wanted: String, in bar: [MenuEntry], app: String, isExact: Bool = false) -> Int? {
        if let index = find(wanted, in: bar, isExact: isExact) { return index }
        if isExact { return nil }
        let asked = bare(folded(wanted))
        if ["\u{F8FF}", "\u{1F34E}"].contains(wanted.trimmingCharacters(in: .whitespaces)) || asked == "apple menu" { return bar.isEmpty ? nil : 0 }
        // The menu bar begins with the Apple menu, then the app's own.
        return bar.count > 1 && OffLimits.namesMatch(wanted, app) ? 1 : nil
    }

    /// Of several with the same title, the first that can be chosen.
    private static func best(_ found: [Int], _ entries: [MenuEntry]) -> Int? {
        found.first { entries[$0].isEnabled } ?? found.first
    }

    private struct Asked {
        let exact: String, folded: String, bare: String, loose: String

        init(_ wanted: String) {
            exact = MenuTitles.oneLine(wanted)
            folded = MenuTitles.folded(wanted)
            bare = MenuTitles.bare(folded)
            loose = MenuTitles.loose(folded)
        }
    }

    // MARK: Simplifying titles

    private static func oneLine(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Without what is easily mistaken: case, accents, straight or curly quotes, "..." for “…”.
    private static func folded(_ title: String) -> String {
        var title = oneLine(title).replacingOccurrences(of: "...", with: "…")
        for (kinds, plain) in [("‘’‛′`", "'"), ("“”„″«»", "\""), ("‐‑–—−", "-")] {
            title = String(title.map { kinds.contains($0) ? Character(plain) : $0 })
        }
        return title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Without the “…” that says a dialog follows.
    private static func bare(_ folded: String) -> String {
        var title = Substring(folded)
        while let last = title.last, last == "…" || last.isWhitespace { title.removeLast() }
        return String(title)
    }

    /// The title as it would be without a count macOS puts after it, after a comma. Anything else that comes after a
    /// comma belongs to the title: “Close, Don’t Save” is not “Close”.
    private static func withoutNotes(_ folded: String) -> [String] {
        var starts: [String] = []
        var from = folded.startIndex
        while let comma = folded.range(of: ", ", range: from..<folded.endIndex) {
            if folded[comma.upperBound...].first?.isNumber == true { starts.append(bare(String(folded[..<comma.lowerBound]))) }
            from = comma.upperBound
        }
        return starts.filter { !$0.isEmpty }
    }

    /// Without what only sets off words: quotes, brackets, spaces, a hyphen inside a word and dots at the end. Never
    /// without a sign that can be all there is between two items, such as C and C#, +10% and -10%, or 1.5 and 15.
    private static func loose(_ folded: String) -> String {
        let title = Array(bare(folded))
        var kept = ""
        for (index, character) in title.enumerated() {
            if character.isWhitespace || "'\"()[]{}".contains(character) { continue }
            if character == "-", index > 0, index + 1 < title.count, title[index - 1].isLetter, title[index + 1].isLetter { continue }
            kept.append(character)
        }
        return kept
    }

    // MARK: What Claude is told

    /// As much of a menu as is worth telling: enough to find the right title.
    static let mostListed = 60
    static let longestList = 1500

    /// "New, Open…, Open Recent ▸, Save (dimmed), Show Toolbar ✓", and apart from these, items that may only
    /// show while Option is held.
    static func listed(_ entries: [MenuEntry]) -> String {
        var shown: [String] = []
        var length = 0
        let all = entries.filter { !$0.title.isEmpty && !$0.isAlternate }
        for entry in all {
            var words = ActionDescriber.preview(oneLine(entry.title), limit: 60)
            if entry.hasSubmenu { words += " ▸" }
            if entry.isChecked { words += " ✓" }
            if !entry.isEnabled { words += " (dimmed)" }
            guard shown.count < mostListed, length + words.count < longestList else { break }
            shown.append(words)
            length += words.count + 2
        }
        let more = all.count - shown.count
        let hidden = entries.filter(\.isAlternate).prefix(12).map { ActionDescriber.preview(oneLine($0.title), limit: 60) }
        return shown.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
            + (hidden.isEmpty ? "" : "; perhaps only with Option held: \(hidden.joined(separator: ", "))")
    }

    /// `parents`: the titles down to the menu that was looked in, none for the menu bar itself.
    static func notThere(_ wanted: String, under parents: [String], in entries: [MenuEntry]) -> String {
        let title = ActionDescriber.preview(wanted, limit: 60)
        if parents.isEmpty {
            // Every one of them is a menu: that goes without saying.
            return "Nothing was chosen: there is no menu “\(title)”. The menus are: \(listed(entries.map { MenuEntry(title: $0.title) }))."
        }
        let list = listed(entries)
        guard !list.isEmpty else {
            return "Nothing was chosen: \(MenuPath.shown(parents)) is empty right now. If it takes a moment to fill, try once more."
        }
        return "Nothing was chosen: there is no “\(title)” in \(MenuPath.shown(parents)). It has: \(list). Give the path again with a title from this list, if one is right."
    }

    /// The path ends at a menu rather than at something in it.
    static func isMenu(_ titles: [String], _ entries: [MenuEntry]) -> String {
        let list = listed(entries)
        return "Nothing was chosen: \(MenuPath.shown(titles)) is a menu, not an item. " + (list.isEmpty ? "It is empty right now." : "It has: \(list).")
    }

    /// The path goes on after something that has no menu under it.
    static func isNoMenu(_ titles: [String]) -> String {
        "Nothing was chosen: \(MenuPath.shown(titles)) is an item, with no menu under it. Leave out what comes after it, if it is the one you want."
    }

    static func dimmed(_ titles: [String]) -> String {
        "Nothing was chosen: \(MenuPath.shown(titles)) is dimmed right now, so it can't be chosen. Something else may have to be selected or done first."
    }

    /// Each time the item was about to be chosen, another had taken its place.
    static func keepsChanging(_ titles: [String]) -> String {
        "Nothing was chosen: the menu keeps changing, so something else than \(MenuPath.shown(titles)) could have been chosen. Wait a moment, then do it once more."
    }

    static func tooSlow(_ app: String) -> String {
        "Nothing was chosen: \(app) takes too long to say what is in its menus. It may be busy: wait a moment and do it once more, or do it another way."
    }
}
