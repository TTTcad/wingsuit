import Foundation

/// Puts together what the user has said from the reports of speech recognition.
///
/// Every report normally holds everything since the microphone was turned on.
/// Recognition on this Mac begins again from nothing after a pause, though, and
/// the words before the pause would be lost. It says so: about two seconds after
/// the last word comes a report that is marked as the end of a phrase.
///
/// A line break in a report is the user's own: recognition can write one where they say “new line”. It stays,
/// also beside such a pause, and never stands for one.
struct SpokenText: Equatable {
    /// Marks such a pause, for whoever needs to tell where it was: a character recognition never writes.
    static let pauseMark: Character = "\u{0C}"

    /// What was said before the pauses.
    private var settled = ""
    private var current = ""
    /// The last report was marked as the end of a phrase.
    private(set) var phraseEnded = false
    /// The last phrase that did, by its words, once another has begun. `settled` ends with it.
    private var lastPhrase: [String]?
    /// What is being said now may be the rest of the sentence before: see `goOn`.
    private var mayBeRestOfSentence = false
    /// That sentence is a single word, such as “stop” or “pause”.
    private var isAfterSingleWord = false
    /// What the recognition before had made out of what the next one hears once more: see `hearAgain`.
    private var standIn: String?
    /// The recognition whose reports come has begun again from nothing since it took over.
    private var hasBegunAgain = false
    /// What was said before any sound that can be heard again, as with another microphone; and whether what follows it may be the rest of
    /// the sentence.
    private var fromBefore = ""
    private var goesOnFromBefore = false
    /// What goes between what was said before such a pause and after it.
    let pause: String

    /// `marksPauses`: `pauseMark` goes between what was said before a pause and after it, when recognition began again
    /// from nothing, to tell where the user may have started saying something new. Otherwise a space does.
    init(marksPauses: Bool = false) {
        pause = marksPauses ? String(Self.pauseMark) : " "
    }

    /// Everything heard so far.
    var text: String { withEnds.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The same, with the line breaks at its ends, which count once something more is said.
    var withEnds: String {
        let current = isBehind ? standIn ?? "" : self.current
        guard mayBeRestOfSentence, !settled.isEmpty, let rest = Self.restOfSentence(current, afterSingleWord: isAfterSingleWord)
        else { return Self.joined(settled, current, by: pause) }
        return Self.joined(Self.withoutEnd(settled), rest, by: pause)
    }

    /// How many words that is.
    var wordCount: Int { Self.words(text).count }

    /// `endsPhrase`: the report is marked as the end of a phrase.
    mutating func update(_ report: String, endsPhrase: Bool = false) {
        guard !report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let report = report.trimmingCharacters(in: .whitespaces)
        if !settled.isEmpty, Self.words(report).starts(with: Self.words(settled).prefix(3)) {
            settled = ""    // it holds everything again
        } else if endsPhrase, !phraseEnded || current.isEmpty, let lastPhrase, Self.words(report) == lastPhrase, lastPhrase.first != Self.words(current).first {
            // At the very end it may take back what it has only begun since, and say the phrase before that once more. That is there already.
            current = ""
            phraseEnded = true
            return
        } else if phraseEnded ? !Self.isSame(report, as: current) : Self.isNewStart(report, after: current) {
            settled = withEnds
            lastPhrase = phraseEnded ? Self.words(current) : nil
            mayBeRestOfSentence = false
            standIn = nil
            hasBegunAgain = true
        }
        current = report
        phraseEnded = endsPhrase
        if !isBehind { standIn = nil }
    }

    /// Whether another recognition can hear all the sound again that the one before heard: not once that has begun again from
    /// nothing, as what it heard before a pause can't be told from the rest then.
    var canHearAgain: Bool { !hasBegunAgain }

    /// It does, and its reports take the place of what the one before made out, once they have got as far.
    mutating func hearAgain() {
        if !isBehind { standIn = current }
        current = ""
        phraseEnded = false
    }

    /// The text of another recognition that hears all the sound again, from before the pauses, too: all but what was said before any of it.
    /// It takes the place of this one once it has caught up: see `CatchingUp`.
    var heardAnew: SpokenText {
        var text = SpokenText(marksPauses: pause == String(Self.pauseMark))
        (text.settled, text.fromBefore) = (fromBefore, fromBefore)
        (text.mayBeRestOfSentence, text.goesOnFromBefore, text.isAfterSingleWord) = (goesOnFromBefore, goesOnFromBefore, isAfterSingleWord)
        return text
    }

    /// It hears the sound again, and hasn't got as far yet.
    private var isBehind: Bool { standIn.map { Self.words(current).count < Self.words($0).count } ?? false }

    /// Another microphone has taken over: the reports to come hold only what is
    /// said from now on.
    mutating func startOver() {
        settled = withEnds
        lastPhrase = nil
        current = ""
        standIn = nil
        hasBegunAgain = false
        phraseEnded = false
        mayBeRestOfSentence = false
        (fromBefore, goesOnFromBefore) = (settled, false)
    }

    /// Another recognition takes over, as the user goes on after a short pause. The one before was told that this was all, and
    /// put an end to the sentence; the new one begins with a capital letter. “Turn the volume up.” and “To 30” are one sentence.
    /// `afterSingleWord`: all that was said so far is one word. As a rule, that is told from the text.
    mutating func goOn(afterSingleWord: Bool? = nil) {
        startOver()
        mayBeRestOfSentence = true
        goesOnFromBefore = true
        isAfterSingleWord = afterSingleWord ?? (Self.words(settled).count == 1)
    }

    /// Words that a sentence goes on with after a pause, and hardly ever begins with there.
    private static let goingOn: Set<String> = [
        "and", "or", "to", "for", "in", "on", "at", "with", "without", "from", "of", "by", "about", "into", "until", "as", "then", "but",
        "et", "ou", "puis", "à", "pour", "dans", "sur", "avec", "sans", "de", "du", "des", "en", "par", "jusqu", "mais",
    ]

    /// After a single word, such as “stop”, also those that begin what it is about: “the music”.
    private static let goingOnAfterSingleWord: Set<String> = [
        "the", "a", "an", "my", "this", "that", "these", "those", "it", "all", "everything",
        "le", "la", "les", "l", "un", "une", "mon", "ma", "mes", "ce", "cet", "cette", "ces", "tout", "tous", "toute", "toutes",
    ]

    /// `text` as the rest of a sentence, if it begins like one.
    private static func restOfSentence(_ text: String, afterSingleWord: Bool) -> String? {
        guard let first = text.first, first.isLetter,
              let word = words(text).first?.split(whereSeparator: { "'\u{2019}".contains($0) }).first.map(String.init),
              goingOn.contains(word) || (afterSingleWord && goingOnAfterSingleWord.contains(word)) else { return nil }
        return first.lowercased() + text.dropFirst()
    }

    /// `text` without the mark that ends its last sentence.
    private static func withoutEnd(_ text: String) -> String {
        guard let last = text.last, ".?!".contains(last), !text.hasSuffix("..") else { return text }
        return String(text.dropLast())
    }

    /// What was said before a pause and after it, with `pause` in between. A line break the user said there takes its place.
    static func joined(_ before: String, _ after: String, by pause: String) -> String {
        guard let last = before.last, let first = after.first else { return before + after }
        return before + (last.isNewline || first.isNewline ? "" : pause) + after
    }

    /// Once a phrase has ended, what comes next is a new one, however short either is. Only the very last report
    /// says the phrase once more; whether it does is told by its words, most of which are there again, in order.
    static func isSame(_ report: String, as phrase: String) -> Bool {
        let old = words(phrase), new = words(report)
        /// How many words of the phrase so far are found in the report up to each place, in order.
        var found = Array(repeating: 0, count: new.count + 1)
        for word in old {
            var before = 0
            for index in new.indices {
                let longest = word == new[index] ? before + 1 : max(found[index], found[index + 1])
                before = found[index + 1]
                found[index + 1] = longest
            }
        }
        return Double(found[new.count]) >= Double(old.count) * 0.6
    }

    /// For a Mac that doesn't mark the end of a phrase. Recognition often changes its mind about the last words, or
    /// about how a sentence began. A new start is much shorter and has nothing in common with it.
    static func isNewStart(_ report: String, after previous: String) -> Bool {
        let old = words(previous)
        let new = words(report)
        guard let first = new.first, old.count >= 3, new.count * 2 <= old.count else { return false }
        return first != old.first
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" }.map(String.init)
    }
}
