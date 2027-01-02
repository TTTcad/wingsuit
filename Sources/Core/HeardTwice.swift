import Foundation

/// The user said it out loud, and speech recognition wrote it down.
struct SpokenWords: Equatable, Sendable {
    /// Another reading of the same words: see `HeardTwice`.
    var other: String?

    /// Of several things said one after another. Nil: none was.
    static func together(_ all: [SpokenWords]) -> SpokenWords? {
        let others = all.compactMap(\.other)
        return all.isEmpty ? nil : SpokenWords(other: others.isEmpty ? nil : others.joined(separator: " … "))
    }

    /// Whether `part` stands in `text`, as whole words.
    static func holds(_ text: String, _ part: String) -> Bool {
        guard !part.isEmpty else { return false }
        // Japanese, Chinese and Thai have no spaces between words, and Korean adds endings to them.
        func goesOn(_ character: Character?) -> Bool {
            guard let character, let first = character.unicodeScalars.first?.value, character.isLetter || character.isNumber else { return false }
            return ![0x0E00...0x0E7F, 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x3FFFF].contains { $0.contains(first) }
        }
        var from = text.startIndex
        while let found = text.range(of: part, options: .caseInsensitive, range: from..<text.endIndex) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            if !(goesOn(before) && goesOn(part.first)), !(goesOn(after) && goesOn(part.last)) { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }
}

/// Two recognitions hear the same request. One follows along word by word, and tells when it is over; the other, newer one (see `SecondHearing`)
/// makes out far more of it where there is noise, in a big room and with a Bluetooth headset, but says so only a moment after the end.
enum HeardTwice {
    /// Once the microphone is off, the newer one is waited for no longer than this, in seconds: as a rule it takes a quarter of one.
    static let longestWait = 0.9
    /// Words made out by the newer one alone need more than one, or to go with a voice: a cough is no “yes”.
    static let fewestWordsAlone = 2

    struct Words: Equatable {
        var text: String
        /// Another reading of the same words, if there is one that differs by more than how it is written. Claude is told.
        var other: String?
        /// Only one of the two has heard it like this: the other heard something else, or nothing. That is no “yes” to a question.
        var isDisputed: Bool

        init(_ text: String, other: String? = nil, isDisputed: Bool? = nil) {
            self.text = text
            self.other = other
            self.isDisputed = isDisputed ?? (other != nil)
        }
    }

    /// `live`: what the one that follows along has made out. `second`: what the newer one has, in the end; nil if it hasn't come to one. `isLiveOver`: the one
    /// that follows along has said its last word, too.
    static func words(live: String, second: String?, isLiveOver: Bool = true) -> Words {
        let live = live.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let second = second?.trimmingCharacters(in: .whitespacesAndNewlines), !SpokenText.words(second).isEmpty else { return Words(live) }
        let one = SpokenText.words(live), two = SpokenText.words(second)
        if one.isEmpty { return length(two) >= fewestWordsAlone ? Words(second, isDisputed: true) : Words("") }
        if isSame(one, two) { return Words(live) }
        // “New line” is a line break for the one that follows along, and words for the other. And where the newer one has lost much of
        // it, it has gone wrong altogether.
        if live.contains(where: \.isNewline) || length(two) * 2 < length(one) { return Words(live, other: second) }
        // The beginning of the same words is no other reading of them. In the middle of the last word it is one, unless that was still to come.
        let isBeginning = two.count > one.count && letters(Array(two.prefix(one.count))) == letters(one) || !isLiveOver && letters(two).hasPrefix(letters(one))
        return isBeginning ? Words(second, isDisputed: true) : Words(second, other: live)
    }

    /// What was said before the sound the newer one heard, and what that made out.
    static func joined(_ before: String, _ second: String) -> String { before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? second : SpokenText.joined(before, second, by: " ") }

    /// Whether the newer one's words are to be taken as soon as they are there, without waiting for the other's last.
    static func isSecondTaken(live: String, second: String) -> Bool {
        let taken = words(live: live, second: second)
        return !taken.text.isEmpty && (taken.text == second.trimmingCharacters(in: .whitespacesAndNewlines) || isSame(SpokenText.words(live), SpokenText.words(second)))
    }

    /// The same words, however they are written: “side-by-side” and “Side by side”.
    private static func isSame(_ one: [String], _ two: [String]) -> Bool { one == two || letters(one) == letters(two) }

    private static func letters(_ words: [String]) -> String {
        words.joined().filter { $0.isLetter || $0.isNumber }.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// In words. Japanese and Chinese have none that could be told apart by their spaces: two of their characters are about one.
    private static func length(_ words: [String]) -> Int {
        words.reduce(0) { length, word in
            let characters = word.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) }.count
            return length + (characters == 0 ? 1 : (characters + 1) / 2)
        }
    }
}
