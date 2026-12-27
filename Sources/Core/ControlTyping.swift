import Foundation

// Text without the keyboard: put straight into a field, at its caret, by the ways Accessibility has for it. An app can say
// yes to one of them and do nothing, or show it only later, so the field is looked at afterwards. A text is never put in
// another way as well by itself: it would be there twice.

/// Places in a text, counted as macOS counts them (in UTF-16 units).
enum TextPlace {
    /// The word at a place, or beside it. Nil in between words.
    static func word(in text: String, at place: Int) -> NSRange? {
        let whole = text as NSString
        guard place >= 0, place <= whole.length else { return nil }
        func isWordly(_ index: Int) -> Bool {
            guard index >= 0, index < whole.length else { return false }
            let character = whole.substring(with: whole.rangeOfComposedCharacterSequence(at: index))
            return character.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } || character == "'" || character == "’"
        }
        var start = isWordly(place) ? place : place - 1
        guard isWordly(start) else { return nil }
        var end = start
        while isWordly(start - 1) { start -= 1 }
        while isWordly(end) { end += 1 }
        return whole.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
    }

    /// All of a text, if it is one word. Nil for a longer one.
    static func onlyWord(of text: String) -> NSRange? {
        let whole = NSRange(location: 0, length: text.utf16.count)
        return word(in: text, at: 0) == whole ? whole : nil
    }

    /// The line at a place, up to its line break and without it.
    static func line(in text: String, at place: Int) -> NSRange? {
        let whole = text as NSString
        guard place >= 0, place <= whole.length else { return nil }
        var start = 0, end = 0
        whole.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: place, length: 0))
        return NSRange(location: start, length: max(end - start, 0))
    }

    /// `text` with `new` in place of a range of it. Nil if the range isn't in it.
    static func replacing(_ range: NSRange, in text: String, with new: String) -> String? {
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= (text as NSString).length else { return nil }
        return (text as NSString).replacingCharacters(in: range, with: new)
    }
}

/// What a field holds, as far as it says, and where its caret is.
struct TextState: Equatable, Sendable {
    var text: String?
    var length: Int?
    var selection: NSRange?

    /// Whether anything about it can be told at all.
    var saysSomething: Bool { text != nil || length != nil }

    /// Longer texts are compared by their length alone: each time, the app would have to hand over all of it.
    private static let longest = 60_000

    init(text: String? = nil, length: Int? = nil, selection: NSRange? = nil) {
        self.text = text
        self.length = length ?? text.map(\.utf16.count)
        self.selection = selection
    }

    init(of element: AppElement, _ ui: AppInterface) {
        let facts = (try? ui.values(element, [.characterCount, .selectedRange]).get()) ?? [:]
        selection = facts[.selectedRange]?.range
        let count = facts[.characterCount]?.count
        text = (count ?? 0) <= Self.longest ? ui.value(element, .value)?.text : nil
        length = text.map(\.utf16.count) ?? count
    }

    /// What it would hold with `new` typed where the caret is: over what is selected, or at the end if it doesn't say.
    func typing(_ new: String) -> TextState? {
        guard let text else { return nil }
        let place = selection ?? NSRange(location: text.utf16.count, length: 0)
        guard let after = TextPlace.replacing(place, in: text, with: new) else { return nil }
        return TextState(text: after, selection: NSRange(location: place.location + new.utf16.count, length: 0))
    }

    /// Whether typing `new` shows in what it holds now. An app may have made something else of it, such as curly
    /// quotes or a phone number with dashes: any change will do, and typing the same over itself is none.
    func tookIn(_ new: String, now: TextState) -> Bool {
        if let text, let after = now.text { return after != text || typing(new)?.text == text }
        if let length, let after = now.length {
            return after != length || selection.map { $0.length == new.utf16.count } ?? false
        }
        return false
    }
}

enum ControlTyping {
    /// The ways to put a text into a field.
    enum Way: Hashable, Sendable {
        /// In place of what is selected, or at the caret, as typing does; and the same in the way that Safari's pages have for it.
        case atCaret
        case onPage
        /// All that the field holds, put in anew with the text in it.
        case anew
        /// As keys sent to the app.
        case keys
    }

    /// How putting a text into a field went.
    enum Outcome: Equatable, Sendable {
        /// `isSure`: the field shows it. Some don't say what they hold.
        case done(isSure: Bool)
        /// The app took it without a word against it, and the field doesn't show it: it may be there or not, or still be on its
        /// way. What the field held before.
        case unclear(TextState, Way)
        /// Neither of the ways without keys is open: keys sent to the app are left. What the field held before.
        case needsKeys(TextState)
        /// None is left.
        case noWay
        case gone
        /// The app said nothing before anything was put in: none of it is there.
        case silent
        /// It fell silent while it was put in.
        case noAnswer
    }

    static let passwordMessage = "Nothing was typed: that is a password field. What goes into it is for the user to type: ask them to do that part themselves."
    static let tabMessage = "Nothing was typed: a tab can't move on to the next field this way. Give each field its own text: click it, then type into it."
    static let linesMessage = "Nothing was typed: that field takes one line. Type one line at a time, with press_enter if it is to be entered."

    /// Why this text can't go into this kind of field without keys, if it can't.
    static func problem(_ text: String, in kind: ControlKind) -> String? {
        if kind == .password { return passwordMessage }
        guard kind.isOneLine else { return nil }
        if text.contains("\t") { return tabMessage }
        return text.contains(where: \.isNewline) ? linesMessage : nil
    }

    /// Puts a text into a field, where its caret is, by the first way that the app takes, and looks whether it is there.
    /// - Parameters:
    ///   - isLong: a text of several lines, which often has more to it than its words, such as pictures, colours and
    ///     checklists: the way that puts all of it in anew comes last then, after keys, and only while there is nothing in it.
    ///   - vain: the ways that have done nothing in this field.
    ///   - chromes: the window it is in, if Chrome's engine draws the field.
    ///   - patience: how long the field gets to show it, in seconds.
    static func type(_ text: String, into element: AppElement, isLong: Bool, besides vain: Set<Way> = [], chromes: AppElement? = nil, patience: Double, _ ui: AppInterface) -> Outcome {
        switch ui.values(element, [.role]) {
        case .failure(.gone): return .gone
        case .failure(.noAnswer): return .silent
        default: break
        }
        if let chromes { ui.catchUp(chromes) }
        let before = TextState(of: element, ui)
        // Chrome's engine says yes to a text at the caret and does nothing with it. Put in anew, a text with bold in it reads as if all were
        // there, and the page has none of it. Keys arrive in all of its fields.
        let ways = chromes != nil ? [Way.keys] : [.onPage, .atCaret] + (isLong ? [.keys, .anew] : [.anew, .keys])
        for way in ways where !vain.contains(way) {
            let value: (ElementAttribute, String)
            switch way {
            case .keys: return .needsKeys(before)
            case .onPage:
                value = (.textOperation, text)
                // It goes to wherever the caret of the page is.
                guard ui.isSettable(element, .textOperation), WindowInUse.put(in: element, ui) else { continue }
            case .atCaret: value = (.selectedText, text)
            case .anew:
                // Looked at once more, just before: what has got into it since would be lost as well.
                guard let after = before.typing(text)?.text, !isLong || (before.text ?? "").isEmpty && (TextState(of: element, ui).text ?? "").isEmpty else { continue }
                value = (.value, after)
            }
            guard ui.isSettable(element, value.0) else { continue }
            switch ui.set(element, value.0, .text(value.1)) {
            case .gone: return .gone
            case .notPossible, .notAllowed: continue    // it was turned down: nothing of it is there
            // It may be on its way.
            case .noAnswer: return shows(text, in: element, since: before, patience: patience, ui) ? .done(isSure: true) : .noAnswer
            case nil: break
            }
            guard before.saysSomething else { return .done(isSure: false) }
            guard shows(text, in: element, since: before, patience: patience, ui) else { return .unclear(before, way) }
            if way == .anew, let selection = before.typing(text)?.selection { _ = ui.set(element, .selectedRange, .range(selection)) }
            return .done(isSure: true)
        }
        return .noWay
    }

    /// Whether the field shows the text by now, or within a moment: web browsers take one.
    static func shows(_ text: String, in element: AppElement, since before: TextState, chromes: AppElement? = nil, patience: Double, _ ui: AppInterface) -> Bool {
        guard before.saysSomething else { return false }
        return ui.waits(patience) {
            if before.tookIn(text, now: TextState(of: element, ui)) { return true }
            if let chromes { ui.catchUp(chromes) }
            return false
        }
    }

    /// Return, where the app has a way for it: in a field of one line, or, with no text being typed, the button that
    /// Return stands for. Nil if only the key itself is left.
    static func pressReturn(in element: AppElement?, _ kind: ControlKind?, window: AppElement, _ ui: AppInterface) -> ControlHand.Outcome? {
        if let element, let kind, kind.takesText {
            guard kind.isOneLine, ui.actions(element).contains(.confirm) else { return nil }
            switch ui.perform(element, .confirm) {
            case nil, .noAnswer: return .done("Pressed Return.")
            case .gone: return .gone
            case .notPossible, .notAllowed: return nil
            }
        }
        return button(.defaultButton, named: "Return", in: window, ui)
    }

    /// The buttons and links that Return or Space may press: the one that has the keyboard, and, but in a text of several lines, the one that
    /// Return stands for in the window or the dialog over it. For whoever has to know before it does.
    static func pressed(by key: NamedKey, typingIn kind: ControlKind?, window: AppElement, _ ui: AppInterface) -> [WindowControl] {
        guard key == .returnKey || key == .space else { return [] }
        let standsFor = key == .returnKey && kind != .textArea ? standing(for: .defaultButton, in: window, ui) : nil
        return [WindowInUse.focus(in: window, ui), standsFor].compactMap { $0 }.flatMap { ControlHand.pressed(by: $0, in: window, ui) }
    }

    /// The button that a key stands for, in the dialog over a window or in the window itself.
    private static func standing(for which: ElementAttribute, in window: AppElement, _ ui: AppInterface) -> AppElement? {
        let sheets = (ui.value(window, .children)?.elements ?? []).prefix(100).filter { ui.value($0, .role)?.text == "AXSheet" }
        return (sheets.reversed() + [window]).lazy.compactMap { ui.value($0, which)?.element }.first
    }

    /// Esc, where a dialog has a button for it. Nil if only the key itself is left.
    static func pressEscape(window: AppElement, _ ui: AppInterface) -> ControlHand.Outcome? {
        button(.cancelButton, named: "Esc", in: window, ui)
    }

    /// The button of a window, or of the dialog over it, that a key stands for.
    private static func button(_ which: ElementAttribute, named key: String, in window: AppElement, _ ui: AppInterface) -> ControlHand.Outcome? {
        guard let button = standing(for: which, in: window, ui) else { return nil }
        guard ui.value(button, .isEnabled)?.flag != false else {
            return .cannot("\(key) stands for a button that is dimmed right now.")
        }
        let name = WindowReader.look(at: button, of: ui)?.name ?? ""
        switch ui.perform(button, .press) {
        case nil: return .done("Pressed \(key)" + (name.isEmpty ? "." : ", which stands for “\(name)”."))
        case .noAnswer: return .done("Pressed \(key)" + (name.isEmpty ? "." : ", which stands for “\(name)”.") + " The app is still busy with it.")
        case .gone: return .gone
        case .notPossible, .notAllowed: return nil
        }
    }
}
