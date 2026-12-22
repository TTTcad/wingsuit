import Foundation

// How the field the user types in is read while Wingsuit watches. An app answers one question after the other, and can take its
// time with each: what the user types in between, or a question it has no time left for, must not turn into something it never said.

/// What a text field says to one question. All of it is from the same moment.
struct FieldWords: Equatable, Sendable {
    /// How many characters it holds, as macOS counts them.
    var count: Int?
    /// How many of them are before the caret.
    var caret: Int?
    /// How many of them an input method hasn't settled yet. Some fields say that there are none by not saying anything.
    var unsettled: Int?
    /// What it holds. Nil if it wasn't asked for that, or didn't say.
    var words: String?
}

extension TaughtField {
    /// The longest text that is read whole, in characters. Of a longer one, only what is before the caret is.
    static let longest = 20_000
    /// How much of what is before the caret is looked at.
    private static let reach = 60

    /// Reads what is in it, and where the caret is. `ask` puts a question to it, with the words or without; `part` asks for a part of them.
    mutating func read(_ ask: (_ withWords: Bool) -> FieldWords, part: (Range<Int>) -> String?) {
        // How much there is comes first: it can be too much.
        let first = ask(false)
        isComposing = first.unsettled.map { $0 > 0 }
        // The caret once more, along with the words: a letter typed since would seem to stand behind it, and to have been there all along.
        let now = first.count ?? 0 <= Self.longest ? ask(true) : FieldWords()
        guard let words = now.words.map({ $0 as NSString }) else {
            if let caret = first.caret { beforeCaret = part(max(caret - Self.reach, 0)..<max(caret, 0)) }
            return
        }
        isComposing = now.unsettled.map { $0 > 0 }
        if words.length <= Self.longest { value = words as String }
        if let caret = now.caret, caret <= words.length {
            let before = words.substring(to: caret)
            beforeCaret = String(before.suffix(Self.reach))
            if value != nil { self.caret = before.count }
        } else if value == nil {
            beforeCaret = words.substring(from: max(words.length - Self.reach, 0))
        }
    }
}

extension ElementFacts {
    /// Whether text can be typed in it. `role`: what it said it is before it was asked for all the rest. Nil if that didn't come any more,
    /// as the time was up: a text field without a name could be one for a password, too, and is no place without text.
    func takesText(as role: String) -> Bool? {
        self.role.isEmpty && !role.isEmpty ? nil : TaughtControl.kind(self)?.isTextField == true
    }
}
