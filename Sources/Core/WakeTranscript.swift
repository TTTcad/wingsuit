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
    /// Another recognition hears the sound with the words once more, and hasn't got as far yet: see `hearAgain`.
    private var isHearingAgain = false
    /// Recognition writes the words that called Wingsuit another way by now, and this is its last report.
    private var otherwise: String?
    /// The last report with the words in it was marked as the end of a phrase: what comes next is a new one.
    private var phraseEnded: Bool

    /// A report that holds the words again may have this many more words before them, as when
    /// recognition changes its mind about how it all began: “hey Wingsuit” may become “oh, hey Wingsuit”.
    static let moreWordsBefore = 2

    /// `text` is what recognition had heard when the words were made out, where they begin what is said; nil if
    /// they are not in it there. `startsMidway`: that recognition started in the middle of what was being said.
    /// `endsPhrase`: what it heard last is marked as the end of a phrase.
    init?(heard text: String, startsMidway: Bool = false, endsPhrase: Bool = false) {
        guard let match = WakePhrase.firstMatch(in: text, startsMidway: startsMidway, misheard: .unlessPlayed) else { return nil }
        wasMisheard = match.isMisheard
        withWords = text.trimmingCharacters(in: .whitespaces)
        wordsBefore = match.firstWord
        calledAt = match.firstWord
        phraseEnded = endsPhrase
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
        let written = WakePhrase.words(in: report)
        if isHearingAgain, written.count < WakePhrase.words(in: withWords).count { return }
        // The very sound that called Wingsuit may be written another way this time. It did call: only what follows counts.
        if nearest == nil, isHearingAgain || stillCalls(written) && (otherwise.map { SpokenText.isSame(report, as: $0) } == true || isRewritten(report, written.count)),
           let call = call(in: withWords) {
            isHearingAgain = false
            otherwise = report
            phraseEnded = endsPhrase
            let after = wordAfter(call, in: written)
            withWords = withWords[..<call.range.upperBound] + (after < written.count ? " " + report[written[after].range.lowerBound...] : "")
            return
        }
        isHearingAgain = false
        if let nearest {
            // Recognition wrote it all again, perhaps a little differently, or holds everything again after pauses.
            withWords = report
            phraseEnded = endsPhrase
            calledAt = nearest.firstWord
            later = SpokenText()
        } else {
            later.update(report, endsPhrase: endsPhrase)
        }
    }

    /// Whether something like “hey” is still where it was, or what the last report had there. Without it, the user says the sentence again after a
    /// pause, or one much like it: “what's the time… what's the time in Tokyo”. That goes after what came before, with all of its words.
    private func stillCalls(_ written: [WakePhrase.Word]) -> Bool {
        let beginning = written.prefix(calledAt + 1).map(\.key)
        return beginning.contains { WakePhrase.greetings.contains($0) || $0 == WakePhrase.misheardGreeting }
            || otherwise.map { WakePhrase.words(in: $0).prefix(calledAt + 1).map(\.key) == beginning } == true
    }

    /// Whether a report without the words that called Wingsuit is the same sentence all the same, as recognition has changed its mind about
    /// them: “Hey Wingsuit the” becomes “Hey Siri, what's the weather”. After a pause, hardly any of the words before would be there again,
    /// unless the user says them further on.
    private func isRewritten(_ report: String, _ words: Int) -> Bool {
        !isAnotherRecognition && !phraseEnded && later.withEnds.isEmpty && words >= WakePhrase.words(in: withWords).count
            && SpokenText.isSame(report, as: withWords) && WakePhrase.matches(in: report, misheard: .always).isEmpty
    }

    /// Where what follows the words that called Wingsuit begins in a report that has them another way. They can be fewer there, as when all
    /// that is left of “Hey Wingsuit” is “Hey”, or nothing: then the first word after them tells.
    private func wordAfter(_ call: WakePhrase.Match, in written: [WakePhrase.Word]) -> Int {
        let before = WakePhrase.words(in: withWords)
        guard call.wordAfter < before.count else { return call.wordAfter }
        let next = before[call.wordAfter].key
        let same = written.indices.filter { $0 >= call.firstWord && $0 < call.wordAfter && written[$0].key == next }
        return same.first { $0 > call.firstWord } ?? same.first ?? call.wordAfter
    }

    /// Whether another recognition can hear all the sound again that the one before heard: only if that is where the last words are
    /// from, and it hasn't begun again from nothing in between.
    var canHearAgain: Bool { isAnotherRecognition ? later.canHearAgain : later.withEnds.isEmpty }

    /// It does, and its reports take the place of what the one before made out, once they have got as far.
    mutating func hearAgain() {
        if isAnotherRecognition { return later.hearAgain() }
        isHearingAgain = true
        otherwise = nil
    }

    /// Another recognition takes over: its reports hold only what is said from now on.
    mutating func startOver() {
        isAnotherRecognition = true
        isHearingAgain = false
        otherwise = nil
        later.startOver()
    }

    /// Another recognition takes over, as the user goes on after a short pause: see `SpokenText.goOn`.
    mutating func goOn() {
        let isAfterSingleWord = WakePhrase.words(in: request).count == 1
        isAnotherRecognition = true
        isHearingAgain = false
        otherwise = nil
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
