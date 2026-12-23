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
    /// How many words came before “Hey Wingsuit” in it, when the words were first heard; and how many may, in another report.
    private var wordsBefore: Int
    private var mostWordsBefore: Int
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
    /// The first two words of what was asked before that, if it is all heard anew: see `heardAnew`.
    private var askedBefore: [String] = []
    /// Recognition writes the words that called Wingsuit another way by now, or not at all, and this is its last report.
    private var otherwise: String?
    /// Where what was asked begins among the words of that.
    private var beganAt = 0
    /// Before it had the words, this recognition wrote “play” where “hey” is: it may do so again, as in “Play make it louder”.
    private var wrotePlay = false
    /// The last report with the words in it, or with what they are written as now, was marked as the end of a phrase: what comes next is a new one.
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
        mostWordsBefore = match.firstWord + Self.moreWordsBefore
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
        // “Play wingsuit” alone may also be the start of what the user asks for: not where they called, though, unless recognition has begun again.
        let hasNotEnded = hasFoundWords && !phraseEnded && later.withEnds.isEmpty && !SpokenText.isNewStart(report, after: withWords)
        let nearest = isAnotherRecognition ? nil : WakePhrase.matches(in: report, misheard: .unlessPlayed)
            .filter { $0.firstWord <= mostWordsBefore && (!$0.isDoubtful || wasMisheard || ($0.firstWord == calledAt && hasNotEnded)) }
            .min { abs($0.firstWord - wordsBefore) < abs($1.firstWord - wordsBefore) }
        let written = WakePhrase.words(in: report)
        if isHearingAgain, written.count < WakePhrase.words(in: withWords).count, hasFoundWords || written.allSatisfy({ isOfCall($0.key) }) { return }
        // The very sound that called Wingsuit may be written another way this time, or not at all. It did call: only what follows counts.
        if nearest == nil, isAllOfIt(report, written, endsPhrase: endsPhrase), let call = call(in: withWords) {
            isHearingAgain = false
            phraseEnded = endsPhrase
            later = SpokenText()
            let after = self.after(call, in: written)
            (otherwise, beganAt) = (report, after)
            withWords = withWords[..<call.range.upperBound] + (after < written.count ? " " + report[written[after].range.lowerBound...] : "")
            return
        }
        isHearingAgain = false
        if let nearest {
            // Recognition wrote it all again, perhaps a little differently, or holds everything again after pauses.
            withWords = report
            if let otherwise { wrotePlay = WakePhrase.words(in: otherwise).first?.key == WakePhrase.misheardGreeting }
            otherwise = nil
            phraseEnded = endsPhrase
            calledAt = nearest.firstWord
            if mostWordsBefore == .max { (wordsBefore, mostWordsBefore) = (nearest.firstWord, nearest.firstWord + Self.moreWordsBefore) }
            later = SpokenText()
        } else if let call = call(in: withWords), let first = firstOfRequest(in: report, written, call, endsPhrase: endsPhrase) {
            // With more to go by, it has changed its mind about the words themselves: “Hey, close the window” is all that is left of
            // “Hey Wingsuit close the window”. What was asked is the same.
            withWords = withWords[call.range] + (first < written.count ? " " + report[written[first].range.lowerBound...] : "")
            calledAt = 0
            (otherwise, beganAt) = (report, first)
            phraseEnded = endsPhrase
        } else {
            later.update(report, endsPhrase: endsPhrase)
        }
    }

    /// Whether a report without the words that called Wingsuit holds all of it once more, and has them another way, or not at all.
    private func isAllOfIt(_ report: String, _ written: [WakePhrase.Word], endsPhrase: Bool) -> Bool {
        if isHearingAgain { return true }
        guard !isAnotherRecognition else { return false }
        // Where all is heard anew, the first reports may be no more than a beginning, such as “A” for “A wingsuit”, and it may change its mind about any word.
        if !hasFoundWords, !phraseEnded, later.withEnds.isEmpty, let otherwise { return !SpokenText.isNewStart(report, after: otherwise) }
        guard stillCalls(written) else { return false }
        guard let otherwise else { return isRewritten(report, written.count) }
        let last = SpokenText.words(otherwise)
        // Once more was said after a pause, that is so only if all of the last one is there again.
        guard later.withEnds.isEmpty else { return SpokenText.words(report).starts(with: last) }
        // Nor is it after one that was marked, as with “open the” after “open the letter”: whoever says a phrase once more marks it again.
        let said = SpokenText.words(report)
        let goesOn = !phraseEnded && said.count >= last.count && said.starts(with: last.dropLast()) && last.last.map { said[last.count - 1].hasPrefix($0) } == true
        return goesOn || ((endsPhrase || !phraseEnded) && SpokenText.isSame(report, as: otherwise)) || isRewritten(report, written.count)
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

    /// Where what was asked begins in a report that has the words that called Wingsuit another way, or not at all: where it did in the last one, if this one
    /// begins as that did.
    private func after(_ call: WakePhrase.Match, in written: [WakePhrase.Word]) -> Int {
        let said = written.map(\.key)
        guard hasFoundWords else { return firstAfterCall(in: said, call) }
        if let otherwise, said.count > beganAt, said.starts(with: WakePhrase.words(in: otherwise).prefix(beganAt + 1).map(\.key)) { return beganAt }
        return wordAfter(call, in: written)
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

    /// What recognition can make of the name once it hears more, or louder, such as “Winston”, or “wind soup”. All of these were recorded.
    private static let nameHeardBadly: Set<String> = ["winston", "winsuit", "windsuit", "windsor", "wing", "wings", "wind", "win", "wink", "wednesday", "vincent", "visu", "siri"]
    private static let itsEndHeardBadly: Set<String> = ["suit", "suits", "suite", "soup", "shoot", "sue"]
    /// Of these, what hardly anybody begins a request with. The others count only after “hey” and the like: “Wednesday at noon” is one.
    private static let onlyTheName: Set<String> = ["winston", "winsuit", "windsuit", "windsor", "visu"]
    /// What the name's end comes after where nothing is left of “hey”: “a wind suit”, or “human soup”.
    private static let beforeItsEnd: Set<String> = ["wing", "wings", "wind", "win", "wink", "when", "human"]
    /// A request hardly ever begins with these. When recognition makes one out first, there may be another word before it: “the” becomes “what's the weather”.
    private static let articles: Set<String> = ["the", "a", "an", "le", "la", "les", "l", "un", "une"]

    /// It may be part of the words that called Wingsuit, or what recognition has made of it.
    private func isOfCall(_ word: String) -> Bool {
        WakePhrase.greetings.contains(word) || (wasMisheard && word == WakePhrase.misheardGreeting) || word.hasPrefix("wingsuit")
            || Self.nameHeardBadly.contains(word) || Self.itsEndHeardBadly.contains(word)
    }

    /// How many words at the beginning of a report are what is left of those that called Wingsuit; and whether the name is among them. Whatever may be
    /// asked is left alone: “say hi to Anna”, “find soup recipes” and “play some music” have nothing of them.
    private func leftOfCall(in said: [String], _ call: WakePhrase.Match) -> (count: Int, hasName: Bool) {
        /// How many words from there on are the name.
        func name(at index: Int) -> Int {
            guard index < said.count else { return 0 }
            let endsThere = index + 1 < said.count && Self.itsEndHeardBadly.contains(said[index + 1])
            if said[index].hasPrefix("wingsuit") { return 1 }
            if Self.nameHeardBadly.contains(said[index]) { return endsThere ? 2 : 1 }
            return endsThere ? 2 : Self.itsEndHeardBadly.contains(said[index]) ? 1 : 0
        }
        let greeting = said.prefix(WakePhrase.mostFillersBefore + 1).firstIndex { WakePhrase.greetings.contains($0) || $0 == WakePhrase.misheardGreeting }
        if let greeting, said[..<greeting].allSatisfy(WakePhrase.fillersBefore.contains) {
            let length = name(at: greeting + 1)
            if length > 0 { return (greeting + 1 + length, true) }
            // “Hey” alone is part of them. “He” or “play” may be what was said.
            let called = WakePhrase.words(in: withWords)[call.firstWord].key
            if said[greeting] != WakePhrase.misheardGreeting, said[greeting] == WakePhrase.greetingBeforePlural || said[greeting] == called { return (greeting + 1, false) }
            return (0, false)
        }
        guard let first = said.first else { return (0, false) }
        if first.hasPrefix("wingsuit") || Self.onlyTheName.contains(first) { return (name(at: 0), true) }
        let start = Self.articles.contains(first) ? 1 : 0
        if start == 1, said.count > 1, said[1].hasPrefix("wingsuit") { return (2, true) }
        if said.count > start + 1, Self.beforeItsEnd.contains(said[start]), Self.itsEndHeardBadly.contains(said[start + 1]) { return (start + 2, true) }
        return (0, false)
    }

    /// Where what was asked begins for a recognition that has heard all of it once more, and doesn't write the words that called Wingsuit as they are: where
    /// it did before, if that can be told, as “Hey when suit open Safari” still asks to open Safari. Otherwise after what is left of those words. If nothing
    /// is, it hasn't heard them, and all of it was asked.
    private func firstAfterCall(in said: [String], _ call: WakePhrase.Match) -> Int {
        guard let begins = said.first else { return 0 }
        let left = leftOfCall(in: said, call)
        if let asked = askedBefore.first {
            let isWhole = askedBefore.count < 2 ? !isOfCall(begins) : said.count < 2 || said[1] == askedBefore[1]
            if begins == asked, isWhole { return 0 }
            if let place = said.prefix(call.wordAfter + Self.moreWordsBefore + 1).dropFirst().firstIndex(of: asked),
               place <= left.count || (!left.hasName && !Self.articles.contains(asked)) { return place }
            if begins == asked { return 0 }
            // What the user said right before the words, in the same breath, is heard again, too.
            if askedBefore.count > 1, let place = said.indices.dropFirst().first(where: { isOfCall(said[$0 - 1]) && said[$0...].starts(with: askedBefore) }) { return place }
        }
        return left.count
    }

    /// Where in a report without the words what was asked begins, if it is all of it once more, although hardly anything is left of the words, or nothing:
    /// where the request is, right after that. Nil: it is something else. Whoever says something new after a pause, though much like what they said before, doesn't lose a word.
    private func firstOfRequest(in report: String, _ written: [WakePhrase.Word], _ call: WakePhrase.Match, endsPhrase: Bool) -> Int? {
        guard !isAnotherRecognition, !phraseEnded, otherwise == nil, later.withEnds.isEmpty else { return nil }
        let request = String(withWords[call.range.upperBound...]), asked = WakePhrase.words(in: request).map(\.key), said = written.map(\.key)
        // “Play wingsuit videos” is something to play: all of it was asked, also where it was only “Play Wingsuit foot” before.
        let isPlayed = wasMisheard && WakePhrase.matches(in: report, misheard: .always).contains { $0.firstWord == calledAt }
        if isPlayed { return asked.isEmpty ? nil : 0 }
        guard !asked.isEmpty else {
            guard WakePhrase.matches(in: report, misheard: .always).isEmpty else { return nil }
            let left = leftOfCall(in: said, call).count
            return left > 0 ? left : nil
        }
        func isLeft(_ word: String) -> Bool { isOfCall(word) || (wrotePlay && word == WakePhrase.misheardGreeting) }
        if SpokenText.isSame(report, as: request),
           let after = (1...call.wordAfter - call.firstWord + 1).first(where: { said.count > $0 && isLeft(said[$0 - 1]) && said.dropFirst($0).starts(with: asked.prefix(2)) }) { return after }
        // The same words and no more are said twice, unless this is the last report of the phrase.
        guard endsPhrase || said.count > asked.count else { return nil }
        let left = leftOfCall(in: said, call)
        // “He” was only the beginning of “Hey Siri, hello”.
        if asked.count == 1, left.hasName { return left.count }
        // The last word may only have been the beginning of one, too.
        let isAllThere = left.count == 0 && said.count >= asked.count && said.starts(with: asked.dropLast()) && said[asked.count - 1].hasPrefix(asked[asked.count - 1])
        return isAllThere || Self.holds(asked, in: said) ? 0 : nil
    }

    /// Whether all of the words are there, in order, from the first on.
    private static func holds(_ words: [String], in said: [String]) -> Bool {
        guard said.first == words.first else { return false }
        var rest = words[...]
        for word in said where word == rest.first { rest = rest.dropFirst() }
        return rest.isEmpty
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

    /// What another recognition makes out that hears all of it again, from the words on or a little before them. It takes the place of this once it
    /// has caught up: see `CatchingUp`.
    var heardAnew: WakeTranscript {
        var transcript = self
        if isAnotherRecognition {
            transcript.later = later.heardAnew
        } else if let call = call(in: text) {
            // Should it write the words another way, they are the first it hears.
            transcript.askedBefore = WakePhrase.words(in: request).prefix(2).map(\.key)
            (transcript.withWords, transcript.calledAt, transcript.later) = (String(text[call.range]), 0, SpokenText())
            (transcript.isHearingAgain, transcript.otherwise, transcript.phraseEnded) = (true, nil, false)
            // Nobody knows what else it hears before them.
            (transcript.wordsBefore, transcript.mostWordsBefore) = (0, .max)
        }
        return transcript
    }

    /// The recognition that hears them again has written the words, so what is made out after them is what was asked. Before that, it may still be what was
    /// said before them.
    var hasFoundWords: Bool { isAnotherRecognition || mostWordsBefore < .max }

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
