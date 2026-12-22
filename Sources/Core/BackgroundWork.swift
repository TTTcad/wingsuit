import CoreGraphics
import Foundation

// Working in the background: Claude uses one app's window while the user goes on in another. Which requests ask for
// it, which window is meant, how an app has to be asked, and what isn't done this way because the user would notice.

/// Whether the user wants a request carried out in the background.
///
/// Claude goes by the words itself. What is found here decides what Wingsuit lets it do without a question, and whether the
/// glow around the screen, which says that Claude has taken it over, waits until it really has. With a phrase too few, the
/// prompt alone keeps Claude off the screen; with one too many, it has to ask somebody who may not even be there.
enum BackgroundWish: Equatable, Sendable {
    /// Nothing says so.
    case none
    /// Whenever it can be done, as chosen in Settings. Opening an app or a page the user wants to see is still fine.
    case always
    /// The request says so itself.
    case asked

    /// - Parameters:
    ///   - always: “Work in the background when possible” is on.
    static func of(_ request: String, always: Bool) -> BackgroundWish {
        switch place(in: request) {
        case .background?: return .asked
        case .screen?: return .none
        case nil: return always ? .always : .none
        }
    }

    /// Where the user's words say that something is to be done.
    enum Place: Equatable, Sendable {
        case background
        /// Where they can see it: “do it here instead”, “not in the background”.
        case screen
    }

    private static let phrases = [
        // English
        "in the background", "without taking over", "without taking my screen", "without touching my screen", "without touching my mouse", "without interrupting",
        "without disturbing", "don t take over", "dont take over", "do not take over", "don t interrupt", "dont interrupt", "behind my window",
        // French
        "en arriere plan", "a l arriere plan", "dans l arriere plan", "en tache de fond", "sans me deranger", "sans m interrompre", "sans prendre le controle",
        "sans prendre la main",
        // Spanish, Portuguese, German, Italian
        "en segundo plano", "em segundo plano", "im hintergrund", "in background", "in sottofondo", "in secondo piano",
    ]
    /// After “in the background”, these say that it is the background of something: a slide's, say.
    private static let ofSomething = ["of ", "de ", "du ", "des ", "d ", "do ", "da ", "del ", "della ", "der ", "von ", "vom ", "eines ", "einer "]

    /// “While I …”: what follows has to say that the user is at work at the Mac meanwhile. While they are at lunch or asleep, there
    /// is nobody to disturb, or to ask, and “while I’m at it” or “while I think of it” is about something else.
    private static let meanwhile = [
        "while i ", "while i m ", "while im ", "while i am ", "pendant que je ", "pendant que j ", "mientras ", "enquanto ", "enquanto eu ", "wahrend ich ", "mentre ", "mentre io ",
    ]
    /// How that begins, without a space at the end where a word can go on.
    private static let atWork = [
        // English
        "work ", "working ", "keep ", "do ", "doing ", "use ", "using ", "go on ", "going on ", "go through ", "going through ", "carry on ", "carrying on ",
        "get on with ", "getting on with ", "continu", "stay ", "write ", "writing ", "type ", "typing ", "read ", "reading ", "edit", "draw", "design", "code ", "coding ",
        "program", "play ", "playing ", "watch", "brows", "study", "finish", "answer", "reply", "email", "chat", "prepar", "review", "research", "search", "look ", "looking ",
        "listen", "present ", "presenting ", "practi", "fix", "focus", "concentrat", "busy ", "on a call ", "in a call ", "on the phone ", "talk", "in another ",
        // French
        "travaill", "fais ", "utilis", "me sers ", "ecri", "tape ", "lis ", "regard", "jou", "dessin", "etudi", "revis", "fini", "termin", "repond", "cherch", "ecout", "corrig",
        "redig", "navigu", "avance", "suis en train ", "suis en appel ", "suis au telephone ", "suis occupe", "m occupe", "reste ",
        // Spanish, Portuguese, German, Italian
        "trabaj", "sigo ", "escrib", "leo ", "hago ", "uso ", "estudi", "trabalh", "escrev", "leio ", "faco ", "estud", "arbeit", "weiter", "schreib", "lese ", "an ", "etwas ", "was ",
        "telefonier", "spiel", "lavor", "scriv", "leggo ", "faccio ", "studi",
    ]
    private static let atSport = ["work out ", "working out "]

    /// What takes that back, or lets Claude have the screen: in whole words, wherever in the request. Only what says it plainly.
    /// For anything else there is Claude, who can tell Wingsuit so (bring_to_front's user_agreed).
    private static let onScreen = [
        // English
        "not in the background", "not in background", "instead of in the background", "don t do it in the background", "don t do that in the background",
        "don t do this in the background", "don t work in the background", "stop working in the background", "in the foreground",
        "do it here", "do this here", "do that here", "here instead", "do it on my screen", "do it on the screen", "do that on my screen", "on my screen instead",
        "on the screen instead", "take over the screen", "take over my screen", "take over the mac", "take over my mac", "use the whole screen",
        // French
        "pas en arriere plan", "pas a l arriere plan", "pas en tache de fond", "au premier plan", "fais le ici", "fais ca ici", "fais cela ici", "ici plutot", "plutot ici",
        "sur mon ecran plutot", "plutot sur mon ecran", "fais le sur mon ecran", "prends le controle", "prends la main", "tu peux prendre mon ecran", "tu peux utiliser mon ecran",
        // Spanish, Portuguese, German, Italian
        "no en segundo plano", "en primer plano", "hazlo aqui", "mejor aqui", "nao em segundo plano", "em primeiro plano", "faz aqui", "faca aqui",
        "nicht im hintergrund", "im vordergrund", "mach es hier", "mach das hier", "lieber hier", "non in background", "non in sottofondo", "in primo piano", "fallo qui",
    ] + ["you can", "you may"].flatMap { may in
        ["have", "take", "use"].flatMap { verb in ["the screen", "my screen", "the mouse", "my mouse", "my mac"].map { "\(may) \(verb) \($0)" } }
    }
    /// Before one of these, they turn it round, as in “don’t take over my screen”.
    private static let turnsRound = [" don t", " dont", " do not", " not", " never", " without", " ne", " nicht"]

    static func isAsked(_ request: String) -> Bool { place(in: request) == .background }

    /// Where the words say that it is to be done, if they do. Said more than once, as in “not here, in the background”, the last counts.
    static func place(in request: String) -> Place? {
        let words = " " + request.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        /// Every place in the request where one of these is, with what comes before and after as it has to be.
        func places(_ beginnings: [String], _ isMeant: (_ before: Substring, _ after: Substring) -> Bool) -> [Range<String.Index>] {
            beginnings.flatMap { beginning -> [Range<String.Index>] in
                var found: [Range<String.Index>] = [], from = words.startIndex
                while let next = words.range(of: " " + beginning, range: from..<words.endIndex) {
                    if isMeant(words[..<next.lowerBound], words[next.upperBound...]) { found.append(next) }
                    from = next.upperBound
                }
                return found
            }
        }
        let background = places(phrases) { _, after in !ofSomething.contains { after.hasPrefix(" " + $0) } }
            + places(meanwhile) { _, after in atWork.contains(where: after.hasPrefix) && !atSport.contains(where: after.hasPrefix) }
        let screen = places(onScreen) { before, after in after.hasPrefix(" ") && !turnsRound.contains(where: before.hasSuffix) }
        // One can be part of the other: “not in the background”, and “don’t take over the screen”.
        func isWithin(_ place: Range<String.Index>, _ others: [Range<String.Index>]) -> Bool {
            others.contains { $0 != place && $0.lowerBound <= place.lowerBound && $0.upperBound >= place.upperBound }
        }
        let last = (background.filter { !isWithin($0, screen) }.map { ($0.lowerBound, Place.background) }
                    + screen.filter { !isWithin($0, background) }.map { ($0.lowerBound, Place.screen) }).max { $0.0 < $1.0 }
        return last?.1
    }
}

/// What an app is made with, as far as it matters for working in it from outside.
enum AppEngine: Equatable, Sendable {
    /// AppKit, SwiftUI, and whatever else says what is in its windows without being told to.
    case standard
    /// Chrome, Edge, Brave, Arc and the like.
    case chromium
    /// Apps that are web pages in a window of their own, such as Slack or Visual Studio Code.
    case electron
    /// Firefox and its relatives.
    case gecko
    /// Safari, and other browsers that draw pages the way it does.
    case webKit

    /// `frameworks`: the names of what is in the app's Frameworks folder.
    static func of(bundleID: String?, frameworks: [String]) -> AppEngine {
        let id = bundleID?.lowercased() ?? ""
        if frameworks.contains("Electron Framework.framework") { return .electron }
        if ["org.mozilla.", "org.torproject.torbrowser", "app.zen-browser", "net.waterfox", "io.gitlab.librewolf"].contains(where: id.hasPrefix) { return .gecko }
        if ["com.apple.safari", "com.kagi.kagimacos", "com.duckduckgo.macos.browser"].contains(where: id.hasPrefix) { return .webKit }
        let chromium = ["com.google.chrome", "org.chromium.", "com.microsoft.edgemac", "com.brave.browser", "com.vivaldi.", "com.operasoftware.", "company.thebrowser."]
        if chromium.contains(where: id.hasPrefix) || frameworks.contains(where: { name in
            ["Google Chrome", "Chromium", "Microsoft Edge", "Brave Browser", "Vivaldi", "Opera", "Chromium Embedded"].contains { name == "\($0) Framework.framework" }
        }) { return .chromium }
        return .standard
    }

    /// What has to be switched on before it says what is in its windows, the surest first.
    var switches: [ElementAttribute] {
        switch self {
        case .standard, .webKit: return []
        case .electron: return [.manualAccessibility]
        case .chromium: return [.enhancedInterface, .manualAccessibility]
        case .gecko: return [.enhancedInterface]
        }
    }

    /// Its windows hold web pages.
    var isForPages: Bool { self != .standard }

    /// Chrome's engine draws them.
    var isChromes: Bool { self == .chromium || self == .electron }

    /// It stops drawing a window that nobody can see, so a picture of one that is covered may be an old one.
    var drawsOnlyWhatIsSeen: Bool { isForPages }

    /// How long a field gets to show what was put into it, in seconds, before that counts as unclear. The apps that keep
    /// their pages in another process hear of it later than the Mac's own controls, most of all while they are covered.
    var patience: Double { isForPages ? 3 : 1.5 }

    /// How long it takes to say what is in its windows once it has been told to, in seconds, at most.
    var wakingTime: Double {
        switch self {
        case .standard: return 0
        case .webKit: return 0.4
        case .electron, .gecko: return 2.5
        case .chromium: return 4    // it waits a couple of seconds to see whether that was meant
        }
    }

    /// Whether a window says what is on its page by now.
    static func isAwake(_ window: AppElement, _ ui: AppInterface) -> Bool {
        var waiting = [window]
        var looked = 0
        while !waiting.isEmpty, looked < 600 {
            let element = waiting.removeFirst()
            looked += 1
            guard let facts = try? ui.values(element, [.role, .children]).get() else { continue }
            let children = facts[.children]?.elements ?? []
            if facts[.role]?.text == "AXWebArea", !children.isEmpty { return true }
            waiting += children.prefix(60)
        }
        return false
    }
}

/// Whether anything of a window can be seen, by what lies in front of it.
enum WindowSight {
    /// - Parameters:
    ///   - windows: those in front of it, in any order.
    ///   - displays: what of it lies beyond all of them can't be seen either.
    static func isCovered(_ frame: CGRect, by windows: [CGRect], on displays: [CGRect]) -> Bool {
        var inSight = displays.map { $0.intersection(frame) }.filter(isSomething)
        for window in windows where !inSight.isEmpty { inSight = inSight.flatMap { rest(of: $0, without: window) } }
        return inSight.isEmpty
    }

    /// Half a point is what is lost in rounding. One is enough for an app to draw its window.
    private static func isSomething(_ rect: CGRect) -> Bool { !rect.isNull && rect.width > 0.5 && rect.height > 0.5 }

    private static func rest(of rect: CGRect, without window: CGRect) -> [CGRect] {
        let part = rect.intersection(window)
        guard isSomething(part) else { return [rect] }
        return [CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: part.minY - rect.minY),
                CGRect(x: rect.minX, y: part.maxY, width: rect.width, height: rect.maxY - part.maxY),
                CGRect(x: rect.minX, y: part.minY, width: part.minX - rect.minX, height: part.height),
                CGRect(x: part.maxX, y: part.minY, width: rect.maxX - part.maxX, height: part.height)].filter { $0.width > 0.5 && $0.height > 0.5 }
    }
}

/// Which app a name stands for, when it isn't quite the name of any: “Chrome” for “Google Chrome”.
enum AppNameGuess {
    /// The one app whose name has all the words asked for. Nil if there is none, or more than one.
    static func pick(_ requested: String, among names: [String]) -> Int? {
        let wanted = words(requested)
        guard !wanted.isEmpty else { return nil }
        let similar = names.indices.filter { wanted.isSubset(of: words(names[$0])) }
        return similar.count == 1 ? similar[0] : nil
    }

    /// Whether a name can be meant for this app: its own, or some of its words.
    static func isMeant(_ requested: String, for name: String) -> Bool {
        OffLimits.namesMatch(requested, name) || pick(requested, among: [name]) != nil
    }

    private static func words(_ name: String) -> Set<String> {
        Set(name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0 != "app" })
    }
}

/// A window of the app Claude works in.
struct BackgroundWindow: Equatable, Sendable {
    var element: AppElement
    var title = ""
    /// What sort of window it is, such as "AXStandardWindow" or "AXDialog".
    var kind = "AXStandardWindow"
    var frame = CGRect.zero
    var isMinimized = false
    /// The one the app itself takes to be in use.
    var isMain = false
    /// Nothing else in the app can be used until it has gone.
    var isModal = false

    /// One people work in: not a palette or something invisible.
    var isUsual: Bool {
        ["AXStandardWindow", "AXDialog", "AXSystemDialog"].contains(kind) && frame.width >= 80 && frame.height >= 40
    }

    /// Whether it is a small window of the app that lies over another, such as a palette or the bubble in which a browser asks
    /// about a password. If it belongs to that one (`ScreenWindow.belongings`), the picture of it shows it.
    func isPalette(over frame: CGRect) -> Bool {
        !isUsual && !isMinimized && ScreenWindow.isOver(self.frame, frame)
    }

    /// The windows of an app, or nil if it doesn't answer. Those in another Space are mostly left out: apps only
    /// tell of the ones in the Space the user is in.
    static func all(of ui: AppInterface) -> [BackgroundWindow]? {
        guard let facts = try? ui.values(ui.app, [.windows, .mainWindow, .focusedWindow]).get() else { return nil }
        let main = facts[.mainWindow]?.element ?? facts[.focusedWindow]?.element
        var elements = facts[.windows]?.elements ?? []
        for known in [facts[.focusedWindow]?.element, main].compactMap({ $0 }) where !elements.contains(known) { elements.insert(known, at: 0) }
        return elements.prefix(100).compactMap { one($0, of: ui, isMain: $0 == main) }
    }

    /// One window as it is now, or nil once it has gone.
    static func one(_ element: AppElement, of ui: AppInterface, isMain: Bool = false) -> BackgroundWindow? {
        guard let facts = try? ui.values(element, [.role, .subrole, .title, .position, .size, .isMinimized, .isModal]).get(),
              facts[.role]?.text == "AXWindow" else { return nil }
        return BackgroundWindow(element: element, title: facts[.title]?.text ?? "", kind: facts[.subrole]?.text ?? "",
                                frame: AppInterface.frame(facts) ?? .zero, isMinimized: facts[.isMinimized]?.flag ?? false,
                                isMain: isMain, isModal: facts[.isModal]?.flag ?? false)
    }
}

/// A window of an app as it lies on the screen.
struct ScreenWindow: Equatable, Sendable {
    /// macOS's own number for it.
    var number: UInt32
    /// How high it floats: 0 for ordinary windows, more for palettes and menus, which lie over all of those.
    var layer = 0
    var frame: CGRect

    /// Which windows lie over this one and belong to it, such as a dialog, a pop-over or an open menu. Another window of the app
    /// has such things as well, and they lie right over that one: the user may be signing in there.
    /// - Parameters:
    ///   - above: the app's windows over this one, the frontmost first.
    ///   - others: the app's other windows for work, and whatever else is known not to belong to this one.
    ///   - floating: while the user is in another window of the app, what floats over all of them is theirs, but for what is at these places:
    ///     that came up because of Claude. Nil while they are elsewhere.
    func belongings(_ above: [ScreenWindow], others: Set<UInt32>, floating: [CGRect]?) -> [ScreenWindow] {
        // From this one up, until the next of the others comes.
        let own = above.reversed().filter { $0.layer <= layer }.prefix { !others.contains($0.number) }
        let floats = above.filter { window in window.layer > layer && !others.contains(window.number) && floating?.contains(window.frame) != false }
        return (own + floats).filter { Self.isOver($0.frame, frame) }
    }

    /// Whether a window lies over a part of another one that is worth speaking of.
    static func isOver(_ one: CGRect, _ other: CGRect) -> Bool {
        let shared = one.intersection(other)
        return !shared.isNull && shared.width >= 20 && shared.height >= 12
    }
}

enum WindowGuess {
    /// The window that is meant: the one with a title, or the one in use. Nil if there is none, or none by that title.
    static func pick(titled title: String?, among windows: [BackgroundWindow]) -> BackgroundWindow? {
        if let title = title.map(plain), !title.isEmpty {
            let titled = windows.filter { !$0.title.isEmpty }
            return titled.first { plain($0.title) == title } ?? titled.first { plain($0.title).contains(title) }
                ?? titled.first { title.contains(plain($0.title)) }
        }
        let usual = windows.filter(\.isUsual)
        return windows.first { $0.isModal && !$0.isMinimized } ?? usual.first { $0.isMain && !$0.isMinimized } ?? usual.first { !$0.isMinimized }
            ?? windows.first { !$0.isMinimized && $0.frame.width >= 80 && $0.frame.height >= 40 } ?? usual.first ?? windows.first
    }

    /// The window that something Claude did brought up, to go on in: a new document, or a dialog.
    /// - Parameter before: the windows there were.
    static func new(since before: Set<AppElement>, among windows: [BackgroundWindow]) -> BackgroundWindow? {
        let new = windows.filter { !before.contains($0.element) && $0.isUsual && !$0.isMinimized }
        return new.first(where: \.isModal) ?? new.first(where: \.isMain) ?? new.first
    }

    private static func plain(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What an app's menus and shortcuts can do to more than the app itself. Claude leaves these alone in the background.
enum BackgroundRules {
    static let clipboard = "The clipboard is the user's while you work in the background, and they may be using it right now. Read text from the picture or the list of controls and type it where it goes."
    static let screen = "That would change what is on the user's screen, or take the window out of sight."

    /// Why a menu item isn't chosen in the background, by the name of what it does; nil if it may be.
    static func refusal(action: String?) -> String? {
        guard let action else { return nil }
        if clipboardActions.contains(action) || copies(action) { return clipboard }
        return screenActions.contains(action) ? screen : nil
    }

    /// Whether an item copies something to the clipboard, by the name of what it does: “cmdCopyAsPathname:” in the Finder, “copyLink:”,
    /// “copyLinkToClipboard:”. Not “copyMessagesToMailbox:”, which copies them somewhere else.
    private static func copies(_ action: String) -> Bool {
        var name = action.drop { $0 == "_" }
        if let start = ["cmd", "perform", "on"].first(where: name.hasPrefix) { name = name.dropFirst(start.count) }
        let plain = name.lowercased()
        guard plain.hasPrefix("copy"), !plain.hasPrefix("copyright"), !plain.hasPrefix("copying") else { return false }
        return plain.contains("clipboard") || plain.contains("pasteboard") || name.range(of: "(To|Into)([A-Z:_]|$)", options: .regularExpression) == nil
    }

    /// The same for an item of the app's menus, also in an app that has names of its own for what its items do, as Firefox
    /// and those made with Qt or Java have: its shortcut tells.
    /// - Parameters:
    ///   - menu: which of the menus in the menu bar it is in, or is, counted from the Apple menu.
    ///   - menus: how many there are.
    static func refusal(for entry: MenuEntry, menu: Int, of menus: Int) -> String? {
        if let refusal = refusal(action: entry.action) { return refusal }
        guard !entry.hasSubmenu, entry.modifiers & 8 == 0, let key = entry.key?.lowercased(), key.count == 1, let character = key.first else { return nil }
        var modifiers: Set<KeyModifier> = [.command]
        for (bit, modifier) in [(1, KeyModifier.shift), (2, .option), (4, .control), (16, .function)] where entry.modifiers & bit != 0 { modifiers.insert(modifier) }
        guard let refusal = refusal(for: KeyCombo(modifiers: modifiers, key: .character(character))) else { return nil }
        // ⌘H and ⌘M hide and minimize in the menu named after the app and the one for windows, near the end. In another,
        // some apps have them stand for something of their own.
        if character == "h", menu != 1 { return nil }
        if character == "m", menu < max(menus - 3, 1) { return nil }
        return refusal
    }

    private static let clipboardActions: Set<String> = [
        "cut:", "paste:", "pasteAsPlainText:", "pasteAsRichText:", "pasteAndMatchStyle:", "pasteFont:", "pasteRuler:", "cmdCreateOrCopyiCloudLink:",
    ]
    private static let screenActions: Set<String> = [
        "toggleFullScreen:", "hide:", "hideOtherApplications:", "unhideAllApplications:", "performMiniaturize:", "miniaturizeAll:", "arrangeInFront:",
    ]

    /// The same for shortcuts that mean this in every app, whatever its menus say. `app`: the one it is for, if that matters.
    static func refusal(for combo: KeyCombo, in app: String? = nil) -> String? {
        guard case .character(let key) = combo.key else { return nil }
        switch (key, combo.modifiers) {
        // The path of a file. In other apps, it copies a style, say, which has a clipboard of its own.
        case ("c", [.command, .option]) where app?.lowercased() == "com.apple.finder": return clipboard
        case ("c", [.command]), ("x", [.command]), ("v", [.command]), ("v", [.command, .shift]), ("v", [.command, .option, .shift]): return clipboard
        case ("h", [.command]), ("h", [.command, .option]), ("m", [.command]), ("m", [.command, .option]), ("f", [.command, .control]), ("f", [.function]): return screen
        default: return nil
        }
    }

    /// The Apple menu comes first in the menu bar, and is about the whole Mac.
    static let appleMenu = "Nothing was chosen: the Apple menu is about the whole Mac, not about this app, so it isn't used in the background."
}

/// Whether a menu item is the one a shortcut stands for.
enum MenuShortcut {
    static func isMeant(_ combo: KeyCombo, by entry: MenuEntry) -> Bool {
        guard !entry.title.isEmpty else { return false }
        // 1 for Shift, 2 for Option, 4 for Control, 8 for no Command, 16 for Fn.
        func has(_ bit: Int) -> Bool { entry.modifiers & bit != 0 }
        guard combo.modifiers.contains(.command) == !has(8), combo.modifiers.contains(.option) == has(2),
              combo.modifiers.contains(.control) == has(4), combo.modifiers.contains(.function) == has(16) else { return false }
        let shift = combo.modifiers.contains(.shift)
        switch combo.key {
        case .named(let key):
            guard shift == has(1) else { return false }
            if let code = entry.keyCode { return code == key.keyCode }
            return entry.key.map { characters[key]?.contains($0) ?? false } ?? false
        case .character(let character):
            guard let shown = entry.key?.lowercased(), shown.count == 1, let key = shown.first else { return false }
            if key.isLetter || key.isNumber { return key == character && shift == has(1) }
            // “?” is ⇧/ on one keyboard and a key of its own on another, and apps write it either way.
            return key == character || shift && shifted[character] == key
        }
    }

    /// The characters menus write some keys with.
    private static let characters: [NamedKey: Set<String>] = [
        .returnKey: ["\r", "\n", "\u{3}"], .tab: ["\t", "\u{19}"], .space: [" "], .backspace: ["\u{8}", "\u{7F}"], .forwardDelete: ["\u{F728}"],
        .escape: ["\u{1B}"], .up: ["\u{F700}"], .down: ["\u{F701}"], .left: ["\u{F702}"], .right: ["\u{F703}"], .home: ["\u{F729}"],
        .end: ["\u{F72B}"], .pageUp: ["\u{F72C}"], .pageDown: ["\u{F72D}"],
    ]
    private static let shifted: [Character: Character] = [
        "/": "?", "=": "+", "[": "{", "]": "}", ",": "<", ".": ">", "-": "_", ";": ":", "'": "\"", "\\": "|", "`": "~", "1": "!", "8": "*",
    ]
}
