import Foundation

/// What was said with “Hey Wingsuit” and after it, put together from the reports of speech recognition.
///
/// Each report normally holds everything since recognition started, the words themselves included, and is
/// worked out again and again as more is said. Recognition on this Mac begins again from nothing after a
/// pause, though (see `SpokenText`). A report without the words is then what was said after the pause,
/// and goes after what came before; even right after the words, when there is too little before the pause
/// for `SpokenText` to tell. So does what is heard by another recognition, once the one that heard the
/// words has ended by itself.
struct WakeTranscript: Equatable {
    /// The report in which the words are, as recognition last wrote it.
    private var withWords: String
    /// How many words came before “Hey Wingsuit” in it, when the words were first heard.
    private let wordsBefore: Int
    /// Where the words that called Wingsuit are among the words of `withWords`, as recognition last wrote it.
    /// Found once where they begin what is said; in later reports, wherever they are about where they were, as
    /// recognition may change its mind about the punctuation before them: “loud. Hey Wingsuit” may become
    /// “loud, hey Wingsuit”.
    private var calledAt: Int
    /// They were heard as “play Wingsuit” (see `WakePhrase.misheardGreeting`) when they were made out.
    private let wasMisheard: Bool
    /// What was said after pauses, when recognition began again from nothing.
    private var later = SpokenText()
    /// The recognition that heard the words has ended: all that comes now was said after them.
    private var isAnotherRecognition = false

    /// A report that holds the words again may have this many more words before them, as when
    /// recognition changes its mind about how it all began: “hey Wingsuit” may become “oh, hey Wingsuit”.
    static let moreWordsBefore = 2

    /// `text` is what recognition had heard when the words were made out, where they begin what is said; nil if
    /// they are not in it there. `startsMidway`: that recognition started in the middle of what was being said.
    init?(heard text: String, startsMidway: Bool = false) {
        guard let match = WakePhrase.firstMatch(in: text, startsMidway: startsMidway, misheard: .unlessPlayed) else { return nil }
        wasMisheard = match.isMisheard
        withWords = text.trimmingCharacters(in: .whitespaces)
        wordsBefore = match.firstWord
        calledAt = match.firstWord
    }

    /// Takes the next report of speech recognition. `endsPhrase`: it is marked as the end of a phrase (see `SpokenText`).
    mutating func update(_ report: String, endsPhrase: Bool = false) {
        guard !report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Line breaks at its ends stay, as in `SpokenText`: the user said them.
        let report = report.trimmingCharacters(in: .whitespaces)
        // The words, about where they were: the nearest, as others may come before them, as in “et wingsuit” in
        // “parapente et wingsuit. Hey Wingsuit”.
        // “Play wingsuit” alone may also be the start of what the user asks for.
        let nearest = isAnotherRecognition ? nil : WakePhrase.matches(in: report, misheard: .unlessPlayed)
            .filter { $0.firstWord <= wordsBefore + Self.moreWordsBefore && (!$0.isDoubtful || wasMisheard) }
            .min { abs($0.firstWord - wordsBefore) < abs($1.firstWord - wordsBefore) }
        if let nearest {
            // Recognition wrote it all again, perhaps a little differently, or holds everything again after pauses.
            withWords = report
            calledAt = nearest.firstWord
            later = SpokenText()
        } else {
            later.update(report, endsPhrase: endsPhrase)
        }
    }

    /// Another recognition takes over: its reports hold only what is said from now on.
    mutating func startOver() {
        isAnotherRecognition = true
        later.startOver()
    }

    /// Another recognition takes over, as the user goes on after a short pause: see `SpokenText.goOn`.
    mutating func goOn() {
        let isAfterSingleWord = WakePhrase.words(in: request).count == 1
        isAnotherRecognition = true
        if later.withEnds.isEmpty {
            // What was said so far is all in one report.
            later = SpokenText()
            later.update(withWords)
            withWords = ""
        }
        later.goOn(afterSingleWord: isAfterSingleWord)
    }

    /// Everything heard, the words included.
    var text: String {
        SpokenText.joined(withWords, later.withEnds, by: later.pause).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What was said after the words; after the second time, when they were said twice in a row.
    var request: String {
        let text = self.text
        guard let match = call(in: text) else { return "" }
        return WakePhrase.requestText(after: match, in: text)
    }

    /// The words that called Wingsuit. Whatever came after them: that they did is settled.
    private func call(in text: String) -> WakePhrase.Match? {
        WakePhrase.matches(in: text, misheard: .always).first { $0.firstWord >= calledAt }
    }

    /// What was said after the last time the words were said, as “stop” in “Hey Wingsuit, what's… hey Wingsuit, stop”.
    /// Once the user has called Wingsuit, the words said again further on call it again, wherever they are.
    var afterLast: String {
        let text = self.text
        guard let match = WakePhrase.matches(in: text, misheard: .unlessPlayed).last(where: { $0.firstWord >= calledAt }) ?? call(in: text) else { return "" }
        return WakePhrase.requestText(after: match, in: text)
    }
}
