import Foundation

/// What the field with the keyboard said when it was asked.
struct TaughtField: Equatable, Sendable {
    /// What becomes of letters typed where no text can be.
    enum Letters: Equatable, Sendable {
        /// They find something, as in a list of files.
        case find
        /// Each is a key that does something or nothing, such as Space in a video.
        case keys
        /// It can't be told. An app can draw a text of its own there, without saying so.
        case unclear
    }

    /// Tells one field from another.
    var id = 0
    /// Its name. Nil if what has the keyboard is no control of its own, such as a web page or a game.
    var control: TaughtControl?
    var place = TaughtPlace()
    /// It hides what is typed, as a password field does.
    var isSecure = false
    /// Text can be typed in it.
    var isText = false
    /// If no text can be.
    var letters = Letters.keys
    /// What is chosen in it, if it is a list: what the letters found.
    var chosen: TaughtControl?
    /// It holds several lines: Return makes a new one.
    var holdsLines = false
    /// A terminal: Return carries out the line, and what shows up after it isn't the user's.
    var isTerminal = false
    /// What is in it. Nil if it doesn't say, or if it is too much to read.
    var value: String?
    /// The last characters before the caret. Nil if it doesn't say.
    var beforeCaret: String?
    /// How many characters of `value` are before the caret. What comes after them can be only an offer to complete them.
    var caret: Int?
    /// An input method is in the middle of something there. Nil if it can't be told.
    var isComposing: Bool?

    /// A field for a password: it hides what is typed, or did so until the user had it shown.
    var isForPassword: Bool { isSecure || (isText && TaughtText.isForPassword(control)) }

    /// Terminals in which Accessibility tells what is on the screen.
    static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
                                         "org.alacritty", "com.github.wez.wezterm", "dev.warp.Warp-Stable", "co.zeit.hyper", "org.tabby"]
}

/// What Return does while an input method puts a text together.
enum TaughtComposing: Equatable, Sendable {
    /// None is in use: the keys are the text.
    case no
    /// It takes what was put together and does nothing else, as with Japanese.
    case returnSettles
    /// It takes that and goes to the app as well, as with Korean.
    case returnGoesThrough
}

/// What the user types in one place, put together from the keys and checked against what can then be read there.
///
/// The keys alone don't tell. A text can be corrected or completed as it is typed, or put together by an input method,
/// and it can be a password typed blind, as Terminal asks for one, in a field that doesn't call itself one. So the field
/// is asked again and again while the user types, as it may be gone or empty once they press Return, and each letter
/// counts only once it could be read there: a text is kept if it stood in an ordinary text field, in the field's own
/// words, and never on the word of the keys.
struct TypingBurst: Sendable {
    enum Key: Equatable, Sendable {
        case characters(String)
        case deleteBackward, deleteWord, deleteLine
        case lineBreak
        /// Moves the caret, and the like. After it, only the field can say what the text is.
        case edit
        /// ↑ or ↓: in a text of several lines, as above. In a field of one line, it goes through what is offered there.
        case vertical
        /// A letter held down. macOS offers accents for it, or it comes again: only the field can say which.
        case held
    }

    /// What a key came to where nothing can be typed.
    enum Press: Equatable, Sendable {
        case key(String, times: Int)
        /// Letters that found something, as in a list of files. Which ones isn't kept: they may have been anything.
        case finding
    }

    enum Outcome: Equatable, Sendable {
        /// A text in an ordinary text field, and how often Return was pressed right after it.
        case text(String, returns: Int)
        /// Something was typed, but Wingsuit can't tell what kind of field it was in, or what it came to.
        case notKept
        /// Keys pressed where nothing can be typed, such as Space in a video.
        case presses([Press])
        /// As if nothing had been typed: a password, or a text taken back again.
        case nothing
    }

    private struct Letter: Sendable {
        let character: Character
        /// It was pressed after a pause, as a key that does something by itself is.
        var isApart = false
        /// It stood in the field, to be read there.
        var wasSeen = false
        var isBlank: Bool { character.isWhitespace }
    }

    /// The letters of one run in a place where nothing can be typed: keys that do something there, or a password that nobody asked for.
    private struct Run: Sendable {
        private var count = 0
        private var different: Set<Character> = []
        private(set) var hasDigits = false
        /// Some of them followed one another at the pace of a word.
        private var isTogether = false
        /// Two different ones stand next to each other, as in a word, and one was pressed three times in a row, as in none.
        private var hasNeighbors = false
        private var hasThree = false
        private var last: (letter: Character, times: Int)?

        mutating func add(_ letters: some Sequence<Letter>) {
            for letter in letters {
                guard !letter.isBlank else { last = nil; continue }
                let isSame = last?.letter == letter.character
                hasNeighbors = hasNeighbors || last != nil && !isSame
                last = (letter.character, isSame ? (last?.times ?? 0) + 1 : 1)
                hasThree = hasThree || last?.times == 3
                isTogether = isTogether || count > 0 && !letter.isApart
                count += 1
                different.insert(letter.character)
                hasDigits = hasDigits || letter.character.isNumber
            }
        }

        var isEmpty: Bool { count == 0 }
        /// Whether each can be told by its name: a few can. More can only if they are no word, not even “papa”, looked up and typed letter
        /// by letter: each was pressed by itself, three different ones at most, and with others next to it only as in “j j j e”. A digit
        /// does nothing by itself in most places, but a code is made of them: it can be told if there is nothing else, neither here nor,
        /// if `isPart`, right before it or after it.
        func canBeTold(isPart: Bool) -> Bool {
            if hasDigits { return count == 1 && !isPart }
            return count <= TypingBurst.fewLetters || !isTogether && different.count <= TypingBurst.fewLetters && (!hasNeighbors || hasThree)
        }
    }

    /// The field as typing in it began.
    private struct Start: Sendable {
        let value: String
        /// What had been typed by then. Not all of it need have been there yet.
        let typed: String
        let caret: Int?
        let characters: [Character]

        init(value: String, typed: String, caret: Int?) {
            (self.value, self.typed, self.caret) = (value, typed, caret)
            characters = Array(value)
        }

        /// How many of the letters typed by then stand right before the caret, as far as can be told.
        var arrived: Int {
            guard let caret else { return 0 }
            let at = min(caret, characters.count)
            return at - (TypingBurst.starts(of: self, at: at).min() ?? at)
        }
    }

    /// An earlier go at typing in the same field, which this one may go on with.
    private struct Earlier: Sendable {
        let number: Int
        let field: Int
        let first: Start
        /// What was typed then, and how much since.
        let typed: [Character]
        var letters: Int
        /// It isn't sure where in the field it began.
        let isUnsure: Bool

        /// Whether a text has the beginning of what was typed then, as far as that is in doubt: it does, or is as long as all that was typed
        /// since, `more` letters after that included.
        func begins(in text: String, more: Int) -> Bool {
            !isUnsure || TypingBurst.simplified(text).contains(TypingBurst.simplified(String(typed.prefix(6)))) || text.count >= letters + more
        }
    }

    /// What the field of the last text says once all of that has arrived. While it says no more, the app hasn't carried out yet what the
    /// user did to go on from there, and nothing typed since can be in it.
    private struct Former: Sendable {
        /// Nil if nothing had answered by then: it can be any.
        let field: Int?
        /// Before the caret and after it, compared as `plain` has it.
        let before: String
        let after: String
        /// How long all of it is, with spaces.
        let length: Int
        /// How many of its last letters may still be on their way.
        let due: Int
        /// Whether that is all it says. It isn't known if the field never answered: something else can stand before it.
        let isAll: Bool
        /// Return or Tab ended it, which lead on from a field of one line. If the field has taken what was typed, as a name in a message's
        /// “To”, it is only ready for the next.
        let wasLeft: Bool
        /// That was a moment ago: the app may not have got there yet.
        let isRecent: Bool
        /// It ends in a word, with nothing behind it that would set apart what comes next.
        var endsInWord = false

        init?(of burst: TypingBurst, wasLeft: Bool, isRecent: Bool) {
            (field, self.wasLeft, self.isRecent) = (burst.field?.id, wasLeft && !burst.wasTaken, isRecent)
            if let whole = burst.whole, let due = burst.left == nil ? whole.more : burst.due {
                (before, after, self.due) = (TypingBurst.plain(whole.before), TypingBurst.plain(whole.after), due)
                (length, isAll) = (whole.before.count + whole.after.count, true)
                endsInWord = whole.before.last?.isWhitespace == false
            } else if let last = burst.left ?? burst.latest {
                // The keys don't tell what it came to, or the app has put it another way since. A terminal shows what the command came to.
                guard burst.field?.isTerminal != true else { return nil }
                (before, after, length, due, isAll) = (TypingBurst.plain(last), "", last.count, 0, true)
                endsInWord = last.last?.isWhitespace == false
            } else if !burst.needsField, !burst.run.isEmpty {
                (before, after, length, isAll) = (TypingBurst.plain(burst.typed), "", burst.typed.count, false)
                endsInWord = burst.typed.last?.isWhitespace == false
                due = max(before.count - 1, 0)
            } else {
                return nil
            }
        }

        enum Since {
            /// It says no more than the last text left there.
            case nothing
            /// As many of the letters typed since stand right behind that, but for spaces.
            case typedOn(letters: Int)
            case something
        }

        /// What came to the field since. `typed`: the letters there have been since then.
        func since(in answer: TaughtField, typed: String) -> Since {
            guard let words = answer.value ?? answer.beforeCaret else { return .something }
            let caret = answer.value == nil ? words.count : answer.caret ?? words.count
            let now = (before: TypingBurst.plain(String(words.prefix(caret))), after: TypingBurst.plain(String(words.dropFirst(caret))))
            /// Whether it says that. Of one that holds too much to be read, only the last part before the caret is known.
            func says(_ text: String, _ rest: String, _ other: String) -> Bool {
                guard isAll else { return text.hasSuffix(other) }
                return answer.value == nil ? text.suffix(40) == other.suffix(40) : text + rest == other
            }
            let new = TypingBurst.plain(typed)
            if (0...due).contains(where: { says(now.before, now.after, before.dropLast($0) + after) }) {
                // Of spaces alone, it shows by its length whether they have arrived.
                return new.isEmpty && (answer.value == nil || !isAll || words.count > length) ? .something : .nothing
            }
            // Return can have emptied it, as in a chat: then it is for the next text.
            guard !new.isEmpty, !(before + after).isEmpty else { return .something }
            var arrived = (1...new.count).last { now.before.hasSuffix(new.prefix($0)) && says(String(now.before.dropLast($0)), now.after, before + after) }
            // It doesn't say where the caret is: they can stand anywhere in it.
            if arrived == nil, isAll, answer.caret == nil, let value = answer.value {
                arrived = TypingBurst.count(of: new, in: TypingBurst.plain(value), besides: before + after)
            }
            return arrived.map(Since.typedOn) ?? .something
        }
    }

    /// An input method, such as one for Japanese, makes the text out of the keys: they aren't the text.
    let composes: TaughtComposing
    private(set) var field: TaughtField?
    /// The text, as the keys alone would have it.
    private var letters: [Letter] = []
    /// How many keys there have been, to tell whether an answer of the field's is from after the last one.
    private(set) var keys = 0
    /// Everything pressed, in order, for a place where nothing can be typed. Of a longer run of letters, only the beginning.
    private var log: [Entry] = []
    /// ↑ and ↓ pressed last, before the field had said what it is.
    private var openVerticals: [Press] = []
    /// The caret was moved: the keys alone can no longer say what the text is.
    private var wasEdited = false
    private var needsField: Bool { wasEdited || composes != .no }
    private var first: Start?
    /// It isn't sure where in it the typing began: the field first answered with nothing of what had been typed by then, or with that
    /// corrected already.
    private var beganSomewhere = false
    /// What it held after the last key, and when it was asked last, which may have been before that.
    private var latest: String?
    private var lastValue: String?
    /// Its last answer while the user typed, whichever it gives of its words, and how many of the letters can be in that at most.
    private var lastAnswer: (words: String, caret: Int?, letters: Int)?
    /// What stood in place of the letters typed, up to the caret, when the field was asked last, and which letters those were.
    private var written: (text: [Character], letters: [Character])?
    private var comparedValue: String?
    /// What it holds now that the user has left it, if that is still what was typed there.
    private var afterwards: String?
    /// What it held when it was asked last after that, also if it is something else.
    private var left: String?
    /// How many of the letters have come to what an earlier go left there. Without a caret, that shows only by comparing the two.
    private var added = 0
    /// What it held just before Return was pressed last, and how many letters there were after it.
    private var atBreak: (value: String, letters: Int)?
    /// Return was pressed, and may only have settled what an input method was putting together. With what the field held
    /// before it, how many letters there were, and how many keys with it.
    private var openReturn: (value: String?, letters: Int, keys: Int)?
    private var hasTypedSinceReturn = false
    /// Whether an input method was in the middle of something, and after how many keys it was asked.
    private var composing: (is: Bool, keys: Int)?
    /// The field's words when it was first asked, whichever it gives, how often it gave them, and whether they
    /// changed while the user typed.
    private var wordsAtFirst: String?
    private var answers = 0
    private var hasChanged = false
    /// How often in a row it should have shown what was typed, and didn't.
    private var missing = 0
    /// Where the line break is that sent what was written before it.
    private var sentAt: Int?
    /// A letter was taken away, and the field didn't show it when it was asked after that.
    private var doubtsDelete = false
    private(set) var isSecret = false
    /// A password field has the keyboard now, though the user did nothing since that would have led there.
    private(set) var isFollowedByPassword = false
    /// The field was asked only once the user had gone elsewhere: the letters need not have gone there.
    private var isGuessed = false
    /// Return or Tab had led on from this field, as far as the user knew, and the letters went there all the same.
    private var isTypedOn = false
    /// The same, but it can have been long since. Set apart from what was there, as in “cats with hats”, that is a text. If a password field
    /// turns up next, it was meant for that all the same.
    private(set) var mayBePassword = false
    /// All the letters there were: `log` has only the beginning of a longer run.
    private var run = Run()
    /// How many of them had been typed when a place without text said last that it has the keyboard.
    private var stayed = 0
    /// The keys pressed in such a place that led to this field, and which it was: “/” puts the caret in a search. Nil if they can't be told.
    private var opened: [Press]? = []
    private(set) var openedFrom: TaughtPlace?
    /// It was typed right before something else, or right after it, with nothing in between but Tab, Return or ⌫: together, they can be
    /// what each by itself is too short for.
    var isPart = false
    /// Nil once a key has changed what was there before, or may have: then it no longer says the same.
    private var former: Former?
    private var earlier: [Earlier] = []

    private enum Entry: Equatable, Sendable {
        case letters(String)
        case lineBreak
        case key(String, times: Int)

        var isLetters: Bool { if case .letters = self { return true } else { return false } }
        /// Letters that aren't only spaces.
        var isWord: Bool { if case .letters(let text) = self { return !TypingBurst.isBlank(text) } else { return false } }
    }

    init(composes: TaughtComposing = .no) {
        self.composes = composes
    }

    var typed: String { String(letters.map(\.character)) }

    /// Anything was typed that could be a text, rather than only keys that change one.
    var hasLetters: Bool { !letters.isEmpty || log.contains(where: \.isLetters) }

    /// Whether Return belongs to the text, as a new line of it.
    var takesLineBreaks: Bool { field.map { $0.isText && $0.holdsLines && !$0.isTerminal } ?? false }

    /// The field has said what it is, and no text can be typed there.
    var isNoText: Bool { field.map { !$0.isText } ?? false }
    /// It is a list, in which letters find something.
    var isInList: Bool { isNoText && field?.letters == .find }
    /// It is a text field of one line, in which ↑ and ↓ go through what is offered.
    var hasOneLine: Bool { field.map { $0.isText && !$0.holdsLines } ?? false }

    /// What was pressed so far is no part of a text after all, or it has ended one: it is a step by now.
    var isOver: Bool {
        guard let field, !isSecret else { return false }
        guard field.isText else {
            if case .key? = log.last { return true }
            return !openVerticals.isEmpty
        }
        guard hasLetters else { return !openVerticals.isEmpty && !field.holdsLines || !earlier.contains { $0.field == field.id } }
        return !field.holdsLines && (!openVerticals.isEmpty || letters.last?.character.isNewline == true)
    }

    /// Return now may only settle what an input method is putting together, and then goes no further.
    var returnMaySettle: Bool {
        guard composes == .returnSettles, hasTypedSinceReturn else { return false }
        // The field has said, after the last key, that there is nothing to settle.
        if let composing, composing.keys == keys, !composing.is { return false }
        return true
    }

    /// `name`: the key's, as the notes have it, for when nothing can be typed there after all. `isApart`: after a pause.
    mutating func press(_ key: Key, named name: String = "", isApart: Bool = false) {
        let maySettle = key == .lineBreak && returnMaySettle
        keys += 1
        let before = latest
        latest = nil    // what the field held is from before this key
        afterwards = nil
        guard !isSecret else { return }
        // If more is typed, they were part of writing.
        if key != .vertical { closeVerticals() }
        if case .characters(let characters) = key { run.add(characters.map { Letter(character: $0, isApart: isApart) }) }
        if !run.isEmpty, [.deleteBackward, .deleteWord, .deleteLine].contains(key) { isPart = true }
        note(key, name)
        switch key {
        case .characters(let characters):
            letters += characters.prefix(max(TeachLimits.text - letters.count, 0)).map { Letter(character: $0, isApart: isApart) }
            hasTypedSinceReturn = true
        case .lineBreak:
            // Whatever came of an earlier one would have shown by now.
            openReturn = maySettle ? (before ?? lastValue, letters.count, keys) : nil
            if !maySettle { addBreak(at: letters.count, after: before) }
            hasTypedSinceReturn = false
        case .deleteBackward:
            // With nothing typed yet, it takes away what was there before. That isn't part of this.
            if letters.isEmpty { former = nil } else { letters.removeLast() }
        case .deleteWord:
            while letters.last?.isBlank == true { letters.removeLast() }
            while letters.last?.isBlank == false { letters.removeLast() }
            former = nil
        case .deleteLine:
            while let last = letters.last, !last.character.isNewline { letters.removeLast() }
            former = nil
        case .edit:
            wasEdited = true
            former = nil
        case .vertical:
            wasEdited = field != nil || wasEdited
            former = nil
        case .held:
            former = nil
        }
    }

    private mutating func closeVerticals() {
        guard !openVerticals.isEmpty else { return }
        for case .key(let name, let times) in openVerticals { log.append(.key(name, times: times)) }
        openVerticals = []
        wasEdited = true
    }

    private mutating func note(_ key: Key, _ name: String) {
        if key == .vertical, field == nil { return openVerticals.add(.key(name, times: 1)) }
        if case .characters(let characters) = key {
            guard case .letters(let so)? = log.last else { return log.append(.letters(characters)) }
            // Whether they can be told is all that counts, but for spaces, each of which is a key of its own.
            if so.count <= Self.fewLetters || Self.isBlank(characters) || run.canBeTold(isPart: isPart) { log[log.count - 1] = .letters(so + characters) }
        } else if key == .lineBreak {
            log.append(.lineBreak)
        } else if case .key(name, let times)? = log.last {
            log[log.count - 1] = .key(name, times: times + 1)
        } else if !name.isEmpty {
            log.append(.key(name, times: 1))
        }
    }

    private mutating func addBreak(at index: Int, after value: String?) {
        if let value { atBreak = (value, index + 1) }
        letters.insert(Letter(character: "\n"), at: min(index, letters.count))
    }

    // MARK: Going on from an earlier go

    /// What came of typing in the same field before, for when the user only put the caret somewhere else in between: then
    /// both are one text, which is what the field holds now that it didn't at first. `number` tells it from others. `wasLeft`: Return
    /// or Tab ended it, and nothing else was done since. `isRecent`: that was a moment ago.
    mutating func mayGoOn(from other: TypingBurst, number: Int, wasLeft: Bool = false, isRecent: Bool = true) {
        guard !other.isSecret, !other.isNoText else { return }
        former = Former(of: other, wasLeft: wasLeft, isRecent: isRecent)
        guard let field = other.field, !field.isTerminal else { return }
        earlier = other.earlier.filter { $0.field == field.id }.map { go in
            var go = go
            go.letters += other.letters.count
            return go
        }
        guard let first = other.first else { return }
        // With nothing in the field then, all of it is what was typed.
        earlier.append(Earlier(number: number, field: field.id, first: first, typed: other.letters.map(\.character), letters: other.letters.count,
                               isUnsure: other.beganSomewhere && !Self.isBlank(first.value)))
    }

    /// What each earlier go comes to with this one: the number it goes by, and all that has been written since it began.
    /// Empty if this is another field, or if what was there before the user wrote anything isn't all there any more.
    var goesOn: [(number: Int, text: String)] {
        guard !isSecret, !isTypedOn, !isFollowedByPassword, opened?.isEmpty == true, let field, field.isText, var now = latest ?? valueBeforeReturn else { return [] }
        // The last letters may still have been on their way. Without them, it isn't all of the text.
        if let whole, let due, due > 0 {
            guard keysTell else { return [] }
            now = whole.before + whole.after
        } else if due == nil, !needsField, let first, let new = Self.inserted(in: Array(now), since: first, typed: letters.map(\.character)),
                  Self.lacksTheEnd(new, typed: typed) {
            return []
        }
        return earlier.compactMap { go in
            guard go.field == field.id, let text = Self.inserted(in: Array(now), since: go.first, typed: go.typed),
                  text.count <= (go.letters + letters.count) * 3 + 40, go.begins(in: text, more: letters.count) else { return nil }
            // Return at the end is pressed, not typed.
            return (go.number, Self.clean(String(text.reversed().drop(while: \.isNewline).reversed())))
        }
    }

    /// The one part of what a field holds that wasn't in it before the user wrote anything. Nil if some of what was is gone.
    private static func inserted(in now: [Character], since first: Start, typed: [Character]) -> String? {
        let old = first.characters
        var carets = first.caret.map { [$0] } ?? []
        if first.caret == nil {
            // Where the field is no longer what it was, or a little before: what follows can be the same by chance.
            let changed = zip(now, old).prefix { $0 == $1 }.count
            carets = Array(max(changed - 12, 0)...min(changed + first.typed.count, old.count))
        }
        var best: (text: ArraySlice<Character>, alike: Int)?
        for caret in carets where caret <= old.count {
            let after = old[caret...]
            guard now.count >= after.count, now.suffix(after.count).elementsEqual(after) else { continue }
            for start in starts(of: first, at: caret) where now.count >= start + after.count && now[..<start].elementsEqual(old[..<start]) {
                let text = now[start..<(now.count - after.count)]
                let alike = zip(text, typed).prefix { simplified($0) == simplified($1) }.count
                if best.map({ alike >= $0.alike }) ?? true { best = (text, alike) }
            }
        }
        return best.map { String($0.text) }
    }

    /// Where typing may have begun: some of what had been typed by the first look can have been there already, right before the caret.
    private static func starts(of first: Start, at caret: Int) -> [Int] {
        let early = Array(first.typed)
        return (0...min(early.count, caret)).filter { arrived in
            zip(first.characters[(caret - arrived)..<caret], early).allSatisfy { simplified($0) == simplified($1) }
        }.map { caret - $0 }
    }

    // MARK: What the field says

    /// Takes in what the field said. `typedThen` and `keysThen`: `typed` and `keys` when it was asked. An app that is slow to answer
    /// tells how it stands by the time it does, which can be with more letters than that.
    /// `isAfterwards`: the key or click that ended typing had already gone to the app, which may have emptied the
    /// field, or given the keyboard to another. `hasMore`: the user has typed something else since, which can be in it, too.
    mutating func take(_ answer: TaughtField?, typedThen: String, keysThen: Int, isAfterwards: Bool = false, hasMore: Bool = false) {
        guard let answer else { return }
        /// It shows all of the letters behind what an earlier go left there.
        var showsAll = false
        if let former, answer.isText, former.field ?? answer.id == answer.id, field == nil || !hasChanged && !letters.contains(where: \.wasSeen) {
            switch former.since(in: answer, typed: typed) {
            // It is from before the app carried out what led on from there, and tells nothing of what is typed now.
            case .nothing: return
            case .typedOn(let count):
                (mayBePassword, hasChanged) = (former.wasLeft && !answer.holdsLines && !answer.isTerminal, true)
                // Nobody goes on with a text by writing straight onto its last word: “sam@example.comhunter2”.
                let isSetApart = !former.endsInWord || letters.first.map { $0.isBlank || ",;/".contains($0.character) } == true
                isTypedOn = mayBePassword && (former.isRecent || !isSetApart)
                for index in letters.indices.filter({ !letters[$0].isBlank }).prefix(count) {
                    letters[index].wasSeen = true
                    added = index + 1
                }
                showsAll = letters.dropFirst(added).allSatisfy(\.isBlank)
            case .something: break
            }
        }
        var typedThen = typedThen
        // A key such as “/” has put the caret in a text field: what was typed from there on is a text of its own.
        if !isAfterwards, let cut = opens(answer, typedThen) {
            typedThen = String(typedThen.dropFirst(cut))
            begin(at: cut)
        }
        let asked = Array(typedThen)
        // It says the very same as before, though more has been typed: none of that is there, and what looks like it does so by chance.
        // So too once the user has gone elsewhere, when it no longer says where the caret is: what it didn't show until then, it doesn't now.
        let isStill = lastAnswer.map { last in
            guard (answer.value ?? answer.beforeCaret) == last.words, isAfterwards || answer.caret == last.caret else { return false }
            return letters.dropFirst(last.letters).contains { !$0.isBlank } || isAfterwards && missing > 0 && !hasChanged
        } == true
        // If nothing has come to it but some of the letters, these are there, and no others.
        let arrived = isAfterwards || field?.id != answer.id ? nil : arrived(in: answer.value)
        if let arrived { for index in 0..<arrived { letters[index].wasSeen = true } }
        let then = isAfterwards || isStill || composes != .no ? asked
            : arrived.map { Array(letters.prefix(max($0, asked.count)).map(\.character)) } ?? reached(by: answer, since: asked)
        // With all of them there, what it said is from after the last key.
        let keysThen = then.count > asked.count && then.count == letters.count && keys - keysThen == then.count - asked.count ? keys : keysThen
        let look = composes != .no ? .unclear : isStill ? .absent : arrived.map { Look(arrived: $0, of: then) } ?? Self.look(for: then, in: answer)
        if field?.id != answer.id {
            if field != nil, !isAfterwards, case .seen(let range) = look, range.count >= min(then.count, 3) {
                field = answer    // an app can make its field anew while the user types in it
            } else if field != nil {
                if !isAfterwards, answer.isForPassword || isMasked(answer.value, typedThen) { return passwordFollows() }
                // The keyboard has moved on, and what was typed since isn't here.
                if !isAfterwards {
                    missing += 1
                    // Return sent it away, so it did more than settle a word.
                    if let open = openReturn, keysThen >= open.keys { settle(open) }
                }
                return
            } else if isAfterwards, answer.isText, !look.hasAll(of: then), !showsAll {
                return    // it may be another field than the one that was typed in, with a few of the same letters
            } else {
                field = answer
                // Nor need this be where the letters went.
                if isAfterwards { field?.letters = .unclear; isGuessed = true }
            }
        }
        if answer.isForPassword || isMasked(answer.value, typedThen) || isMasked(answer.beforeCaret, typedThen) { isSecret = true }
        guard !isSecret else { return forgetTexts() }
        guard answer.isText else {
            field?.chosen = answer.chosen    // the letters may have found it only now
            if !isAfterwards { stayed = asked.count }
            return
        }
        if answer.holdsLines { closeVerticals() }
        if !isAfterwards, let isComposing = answer.isComposing { composing = (isComposing, keysThen) }
        if isAfterwards {
            left = answer.value
            // What was typed since the last look stands there now, or some of it, and nothing else has changed.
            let new = letters.indices.filter { $0 >= lastAnswer?.letters ?? 0 && !letters[$0].isBlank }
            if let due, due < new.count {
                for index in new.dropLast(due) { letters[index].wasSeen = true }
                hasChanged = true
                if due == 0 { missing = 0 }
            }
        }
        // It still looks as it did when typing began.
        if isAfterwards, let wordsAtFirst, answer.value ?? answer.beforeCaret == wordsAtFirst { answers += 1 }
        // A terminal has carried out the line by now, and shows what came of it.
        if isAfterwards, answer.isTerminal { return }

        if !isAfterwards, let words = answer.value ?? answer.beforeCaret {
            answers += 1
            var there = arrived ?? then.count
            if arrived == nil, case .seen(let range) = look { there = range.upperBound }
            lastAnswer = (words, answer.caret, isStill ? lastAnswer?.letters ?? 0 : max(there, min(added, letters.count)))
            if let wordsAtFirst { hasChanged = hasChanged || words != wordsAtFirst } else { wordsAtFirst = words }
        }
        switch look {
        case .seen(let range):
            let unchanged = zip(then, letters).prefix { $0 == $1.character }.count
            for index in range where index < unchanged { letters[index].wasSeen = true }
            missing = 0
        case .absent:
            if !isAfterwards || isStill { missing += 1 }
        case .unclear:
            break
        }
        guard let value = answer.value, !hasMore else { return }
        var didSettle = false
        if let open = openReturn, keysThen >= open.keys, Self.didMore(than: open.value ?? "", now: value) {
            settle(open)
            didSettle = true
        }
        if first == nil, !isAfterwards {
            // Some of the letters may have come since it was asked, or have been taken back.
            let now = letters.map(\.character), isPrompt = now == asked
            let starts = (isPrompt ? [asked] : [now, asked]).map { Start(value: value, typed: String($0), caret: answer.caret) }
            let best = starts.max { $0.arrived < $1.arrived } ?? starts[0]
            first = best
            // The first letters are often on their way when a field answers right away.
            let isTold = answer.caret == nil ? isPrompt : best.arrived > 0
            beganSomewhere = !isTold && (!isPrompt || asked.count > Self.mostUnseen)
            if !look.isSeen, let arrived = self.arrived(in: value) { lastAnswer?.letters = max(arrived, min(added, letters.count)) }
        }
        // Afterwards it may hold something else, or nothing: then it says nothing of the text any more.
        let tells = !isAfterwards || look.isSeen || showsAll || (!Self.isBlank(value) && (lastValue.map { Self.goesOn(from: $0, in: value) } ?? needsField))
        if keysThen == keys, tells { latest = value }
        if !isAfterwards {
            lastValue = value
            noticeSending(didSettle ? letters.map(\.character) : then, value: value)
        }
        if sentAt == nil, !needsField { noteWritten(value, caret: answer.caret, then: then, isAfterwards: isAfterwards) }
    }

    /// How many of the letters went to a place without text before this field had the keyboard. Nil if that can't be told, or if all of
    /// them are here.
    private func opens(_ answer: TaughtField, _ typedThen: String) -> Int? {
        guard let field, !field.isText, answer.isText, answer.id != field.id, composes == .no, !answer.isForPassword, !isMasked(answer.value, typedThen),
              log.allSatisfy(\.isLetters), let words = answer.beforeCaret ?? answer.value.map({ String($0.suffix(60)) }) else { return nil }
        let typed = letters.map { Self.simplified($0.character) }, there = words.map(Self.simplified)
        /// How many of the letters from `start` on stand at the end of what is there. The last of them may still be on their way.
        func arrived(from start: Int) -> Int {
            (1...max(min(typed.count - start, there.count), 1)).last { count in
                start + count <= typed.count && count <= there.count && there.suffix(count).elementsEqual(typed[start..<(start + count)])
            } ?? 0
        }
        // As a rule, they went there until it was asked last. A few before that may not have been carried out by then.
        var best = (start: min(stayed, typed.count), count: arrived(from: min(stayed, typed.count)))
        for start in (0..<best.start).reversed() where arrived(from: start) > best.count { best = (start, arrived(from: start)) }
        // Or a few more did, before it was asked again.
        for start in typed.indices.dropFirst(stayed + 1) {
            let count = arrived(from: start)
            if count > best.count, start + count >= typed.count - 2, count >= 3 || count == there.count { best = (start, count) }
        }
        return best.start > 0 && best.count > 0 ? best.start : nil
    }

    /// The text begins here: what was typed before was pressed where it opened this field.
    private mutating func begin(at cut: Int) {
        var before = Run()
        before.add(letters[..<cut])
        let log: [Entry] = [.letters(String(letters[..<cut].map(\.character)))]
        if case .presses(let presses) = outcome(of: log, before) { opened = presses } else { opened = nil }
        openedFrom = field?.place
        letters.removeSubrange(..<cut)
        run = Run()
        run.add(letters)
        self.log = letters.isEmpty ? [] : [.letters(typed)]
        field = nil
        (missing, stayed, added) = (0, 0, 0)
    }

    /// The letters typed by the time the field answered: `asked`, those there were when it was asked, or some more that stand in it
    /// by now. As many as match the longest part of it, up to the last one; if that can be said of several, the fewest: what was
    /// typed blind must never pass for something that was seen.
    private func reached(by answer: TaughtField, since asked: [Character]) -> [Character] {
        guard answer.isText, letters.count > asked.count else { return asked }
        let now = letters.map(\.character)
        guard now.starts(with: asked) else { return asked }
        let plain = answer.beforeCaret == nil ? answer.value.map(Self.simplified) : nil
        var best = (count: asked.count, matching: 0)
        // The last key or two may still have been on their way.
        if case .seen(let range) = Self.look(for: asked, in: answer, plain: plain) { best.matching = range.count }
        for count in (asked.count + 1)...now.count {
            guard case .seen(let range) = Self.look(for: Array(now[..<count]), in: answer, plain: plain), range.upperBound == count,
                  range.count > best.matching else { continue }
            best = (count, range.count)
        }
        return Array(now[..<best.count])
    }

    /// How many of the letters stand in it, if they are all that has come to it since it first answered. Nil if it says something else.
    private func arrived(in value: String?) -> Int? {
        guard !needsField, let first, let value, let new = Self.inserted(in: Array(value), since: first, typed: letters.map(\.character)),
              new.count <= letters.count, zip(new, letters).allSatisfy({ Self.simplified($0) == Self.simplified($1.character) }) else { return nil }
        return new.count
    }

    /// What it says once all that was typed has arrived, by its last answer and the keys since, and how many letters came with those.
    /// Nil if the keys don't tell, or if it never answered.
    private var whole: (before: String, after: String, more: Int)? {
        guard !needsField, let last = lastAnswer else { return nil }
        let words = Array(last.words), caret = min(last.caret ?? words.count, words.count), more = letters.dropFirst(last.letters).map(\.character)
        return (String(words[..<caret] + more), String(words[caret...]), Self.plain(String(more)).count)
    }

    /// How many of those were still on their way when it was asked last, now that the user has left it. Nil if it held something else.
    private var due: Int? {
        guard let whole, let left = left.map(Self.plain) else { return nil }
        let (before, after) = (Self.plain(whole.before), Self.plain(whole.after))
        return (0...whole.more).first { before.dropLast($0) + after == left }
    }

    /// Whether the field, asked after Return, has made something else of what was typed, and stands ready for more: it is empty, or a comma
    /// or a bubble is where the text was. One that only has it completed or corrected needn't have been left yet.
    private var wasTaken: Bool {
        guard let left, due == nil else { return false }
        guard let last = left.last(where: { !$0.isWhitespace }) else { return true }
        return last == "\u{fffc}" || last.isPunctuation && last != letters.last(where: { !$0.isBlank })?.character
    }

    /// How many of the letters stand somewhere in a text, if it is the same as `other` but for them. Both as `plain` has them.
    private static func count(of letters: String, in text: String, besides other: String) -> Int? {
        let (new, now, old) = (Array(letters), Array(text), Array(other))
        let count = now.count - old.count
        guard count > 0, count <= new.count else { return nil }
        let before = zip(now, old).prefix { $0 == $1 }.count, after = zip(now.reversed(), old.reversed()).prefix { $0 == $1 }.count
        guard before + after >= old.count else { return nil }
        return (max(old.count - after, 0)...before).contains { now[$0..<($0 + count)].elementsEqual(new[..<count]) } ? count : nil
    }

    /// Return did more than settle a word: it made a new line, or sent what was written.
    private static func didMore(than before: String, now: String) -> Bool {
        isBlank(now) && !isBlank(before) || now.filter(\.isNewline).count > before.filter(\.isNewline).count
    }

    private mutating func settle(_ open: (value: String?, letters: Int, keys: Int)) {
        openReturn = nil
        addBreak(at: open.letters, after: open.value)
    }

    /// A password field has the keyboard now, though nothing was pressed or clicked that would have ended typing. What was typed last
    /// was the beginning of the password, as a rule, before the app was ready for it. The field it went to can still be asked.
    mutating func passwordFollows() { isFollowedByPassword = true }

    /// The user has clicked in a password field, or the app says that it is one: nothing of what is typed is held on to.
    mutating func turnsOutSecret() {
        isSecret = true
        forgetTexts()
    }

    /// Nothing of a password is held on to, not even until typing ends.
    private mutating func forgetTexts() {
        letters = []
        log = []
        run = Run()
        (opened, openedFrom) = ([], nil)
        openVerticals = []
        first = nil
        latest = nil
        lastValue = nil
        lastAnswer = nil
        written = nil
        comparedValue = nil
        afterwards = nil
        left = nil
        former = nil
        atBreak = nil
        openReturn = nil
        wordsAtFirst = nil
        earlier = []
        field?.value = nil
        field?.beforeCaret = nil
        field?.caret = nil
    }

    private enum Look {
        /// Which of the letters stand in the field.
        case seen(Range<Int>)
        /// They should, and don't.
        case absent
        /// It can't be told.
        case unclear

        /// The first of them have arrived. The last key or two may still be on their way.
        init(arrived count: Int, of typed: [Character]) {
            let there = 0..<min(count, typed.count)
            self = typed[there].contains { !$0.isWhitespace } && count >= typed.count - 2 ? .seen(there) : typed.contains { !$0.isWhitespace } ? .absent : .unclear
        }

        var isSeen: Bool { if case .seen = self { return true } else { return false } }
        /// All of them do, as far as is looked at.
        func hasAll(of typed: [Character]) -> Bool { if case .seen(let range) = self { return range.count >= min(typed.count, 60) } else { return false } }
    }

    /// Looks for what was typed last: right before the caret or, if the field doesn't say where the caret is,
    /// anywhere in it. The last key or two may not have got there yet.
    /// `plain`: what the field holds, simplified, if that is known.
    private static func look(for typed: [Character], in answer: TaughtField, plain: String? = nil) -> Look {
        guard typed.contains(where: { !$0.isWhitespace }) else { return .unclear }
        let start = max(typed.count - 62, 0)
        let wanted = typed[start...].map(simplified)
        func seen(_ range: Range<Int>) -> Look? {
            typed[range].contains { !$0.isWhitespace } ? .seen(range) : nil
        }
        if let before = answer.beforeCaret?.suffix(62).map(simplified) {
            for end in (max(wanted.count - 2, 1)...wanted.count).reversed() {
                var length = 0
                while length < min(end, before.count), wanted[end - 1 - length] == before[before.count - 1 - length] { length += 1 }
                if length >= min(3, end), let found = seen(start + end - length..<start + end) { return found }
            }
            return .absent
        }
        guard let value = answer.value else { return .unclear }
        // Only on the line that is being typed: with the end of the one before, a few letters could match by chance.
        let from = max(start, (typed.lastIndex(where: \.isNewline) ?? -1) + 1)
        let line = Array(wanted[(from - start)...])
        let text = plain ?? simplified(value)
        // In a field that holds more than what was typed, a few letters can turn up anywhere.
        let least = text.count > 200 ? 5 : text.count > line.count + 2 ? 3 : 1
        guard line.count >= least, line.contains(where: { $0 != " " }) else { return .unclear }
        for end in (max(line.count - 2, 1)...line.count).reversed() {
            for length in [end, 30, 12, 6, 3] where length <= end && length >= min(max(least, 3), end) && length >= least {
                if text.contains(line[(end - length)..<end].joined()), let found = seen(from + end - length..<from + end) { return found }
            }
        }
        return .absent
    }

    // MARK: The field's own words

    /// Keeps what stands in the field in place of the letters typed so far: it can have corrected or completed them.
    /// `then`: those letters.
    private mutating func noteWritten(_ value: String, caret: Int?, then: [Character], isAfterwards: Bool) {
        guard let first else {
            if isAfterwards { afterwards = value }
            return
        }
        defer { if !isAfterwards { comparedValue = value } }
        let text: [Character]
        if let caret {
            guard let found = Self.written(in: value, to: caret, since: first, for: then) else { return written = nil }
            text = found
        } else if isAfterwards {
            // Without a caret, what is only offered can't be told from what was typed. But what is in the field once the user
            // has left it, and wasn't while they typed, is no offer.
            if value != lastValue { afterwards = value }
            return
        } else if let written, value == comparedValue, written.letters.starts(with: then) {
            text = written.text    // a letter was taken away, and nothing has changed
        } else {
            guard let found = Self.written(in: value, since: first, for: then) else { return written = nil }
            text = found
        }
        // Return can have emptied it: what it held before that is the text.
        guard !text.isEmpty else { return }
        // Where a word was corrected, the letters don't show how far it got, and more of them can have come since it was asked.
        let now = letters.map(\.character)
        let isAsTyped = zip(text, then).allSatisfy { Self.simplified($0) == Self.simplified($1) }
        let hasMore = text.count > then.count && text.count <= now.count && zip(text, now).allSatisfy { Self.simplified($0) == Self.simplified($1) }
        let then = isAfterwards || !now.starts(with: then) ? then : hasMore ? Array(now[..<text.count]) : isAsTyped ? then : now
        if let written, then.count < written.letters.count, text == written.text, !doubtsDelete {
            // A letter was taken away, and is still there. An app can be a key behind: if so, it isn't the next time.
            doubtsDelete = true
            return
        }
        doubtsDelete = false
        let count = arrived(of: then, in: text)
        // Only at the caret: elsewhere, a password typed blind could match a prompt by chance.
        if caret != nil, let former = written, then.starts(with: former.letters) {
            let isAccent = text.count == former.text.count && text != former.text && zip(text, former.text).allSatisfy { Self.simplified($0) == Self.simplified($1) }
            // These have just shown up behind what was there: read right at the caret. Or they chose an accent for the letter
            // before them, as when a key is held down: then there is nothing more of them to see.
            if text.starts(with: former.text) && text.count > former.text.count || isAccent, count > former.letters.count, count <= letters.count {
                if isAccent || zip(then[former.letters.count..<count], text.suffix(count - former.letters.count)).allSatisfy({ Self.simplified($0) == Self.simplified($1) }) {
                    for index in former.letters.count..<count where letters[index].character == then[index] { letters[index].wasSeen = true }
                    missing = 0
                }
            }
        }
        written = (text, Array(then.prefix(count)))
    }

    /// What stands in a field from where typing began to the caret. Nil if that can't be told, as what was before it has
    /// changed as well.
    private static func written(in value: String, to caret: Int, since first: Start, for typed: [Character]) -> [Character]? {
        guard let began = first.caret, began <= first.characters.count else { return nil }
        let now = Array(value.prefix(caret))
        let unchanged = zip(now, first.characters).prefix { $0 == $1 }.count
        var best: (text: [Character], alike: Int)?
        // What fits the keys best tells how many of the letters were there at the first look.
        for start in starts(of: first, at: began) where start <= unchanged {
            let text = Array(now[start...])
            let alike = zip(text, typed).prefix { simplified($0) == simplified($1) }.count
            if best.map({ alike >= $0.alike }) ?? true { best = (text, alike) }
        }
        // Nothing like what was typed: it is something else.
        guard let best, best.alike > 0 || typed.count < 3 || best.text.isEmpty else { return nil }
        return best.text
    }

    /// The same for a field that doesn't say where the caret is. More letters behind those typed may only be offered.
    private static func written(in value: String, since first: Start, for typed: [Character]) -> [Character]? {
        guard !typed.isEmpty else { return nil }
        let now = Array(value), wanted = typed.map(simplified)
        // As they were typed, or all but the last few, where the field is no longer what it was.
        let changed = zip(now, first.characters).prefix { $0 == $1 }.count
        let from = max(changed - typed.count, 0), to = min(changed + typed.count * 3 + 40, now.count)
        guard from < to else { return nil }
        let there = now[from..<to].map(simplified)
        for count in (max(typed.count - mostUnseen, 1)...typed.count).reversed() where count <= there.count {
            // If it is only a key or two behind, it holds no more than that.
            guard count == typed.count || (0...first.typed.count).contains(count - (now.count - first.characters.count)) else { continue }
            let part = wanted[..<count]
            let places = (0...(there.count - count)).filter { there[$0] == part.first && there[$0..<($0 + count)].elementsEqual(part) }
            if let place = places.min(by: { abs(from + $0 - changed) < abs(from + $1 - changed) }) { return Array(now[(from + place)..<(from + place + count)]) }
        }
        let new = Array(new(in: value, since: first, typed: typed))
        return new.count <= typed.count * 3 + 40 ? new : nil
    }

    /// What a field holds that it didn't as typing began.
    private static func new(in value: String, since first: Start, typed: [Character]) -> String {
        inserted(in: Array(value), since: first, typed: typed) ?? added(to: first.value, in: value, after: first.typed)
    }

    /// How many of the letters typed are in what stands in the field: the last few may be on their way.
    private func arrived(of then: [Character], in text: [Character]) -> Int {
        let typed = then.map(Self.simplified), there = text.map(Self.simplified)
        if let written, then.starts(with: written.letters) {
            // Nothing has changed: whatever was typed since isn't there.
            if text == written.text { return written.letters.count }
            // An accent was chosen, with a key that is no letter of the text.
            if there == written.text.map(Self.simplified) { return typed.count }
            // Since the last look, some more have got there.
            if text.starts(with: written.text) {
                let more = there[written.text.count...], due = typed[written.letters.count...]
                if due.starts(with: more) { return written.letters.count + more.count }
            }
        } else if let written, written.letters.starts(with: then) {
            return typed.count    // some were only taken away
        }
        if typed.count > there.count, typed.starts(with: there) { return there.count }
        // Something was corrected or completed, which leaves the other words alone: so many words, so many spaces.
        let words = typed.split(separator: " ", omittingEmptySubsequences: false)
        let last = there.reversed().prefix { $0 != " " }.reversed()
        let spaces = there.filter { $0 == " " }.count
        guard spaces < words.count else { return typed.count }
        let before = words[..<spaces].reduce(0) { $0 + $1.count + 1 }
        if words[spaces].starts(with: last) { return before + last.count }
        return before + words[spaces].count    // that word itself was
    }

    /// The text in the field's own words, with the last letters it hadn't shown yet. Nil if it never said where the caret is.
    private var inFieldsWords: String? {
        guard let written else { return nil }
        let now = letters.map(\.character)
        let same = zip(written.letters, now).prefix { $0 == $1 }.count
        let removed = written.letters.count - same
        // Letters taken away since then are gone from the field too, unless they had been corrected.
        guard removed <= written.text.count, zip(written.text.suffix(removed), written.letters.suffix(removed)).allSatisfy({
            Self.simplified($0) == Self.simplified($1)
        }) else { return nil }
        return String(written.text.dropLast(removed) + now[same...])
    }

    /// A field changes quotes, dashes and capitals as it likes.
    private static func simplified(_ character: Character) -> String {
        if let ascii = character.asciiValue, ascii > 32 { return String(character.lowercased()) }    // most of them, and quickly
        switch character {
        case "’", "‘", "ʼ": return "'"
        case "“", "”", "«", "»": return "\""
        case "–", "—": return "-"
        case _ where character.isWhitespace: return " "
        default: return String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        }
    }

    private static func simplified(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for character in text {
            // Letter by letter, only what isn't plain takes any time.
            if let ascii = character.asciiValue, ascii > 32 {
                result.unicodeScalars.append(Unicode.Scalar((65...90).contains(ascii) ? ascii + 32 : ascii))
            } else {
                result += simplified(character)
            }
        }
        return result
    }

    /// The same letters, whichever quotes, dashes and spaces the field has made of them. Other capitals are other letters here.
    private static func isSame(_ text: String, _ other: String) -> Bool {
        func plain(_ character: Character) -> Character {
            let simple = simplified(character)
            return simple.count == 1 && "'\"- ".contains(simple) ? Character(simple) : character
        }
        return text.count == other.count && zip(text, other).allSatisfy { $0 == $1 || plain($0) == plain($1) }
    }

    /// As above, and without spaces: a field can put some in, as between the groups of a number.
    private static func plain(_ text: String) -> String { simplified(text).filter { $0 != " " } }

    /// Without what only a web page puts in a text, and nobody types.
    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\u{fffc}", with: "")
    }

    private static func bare(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// Dots or stars in place of the letters, but for the one typed last, which can show for a moment. Unless that is what was typed.
    private func isMasked(_ value: String?, _ typedThen: String) -> Bool {
        guard let value, let first = value.first, let last = value.last, let dots = ["•●⦁∙·◦⚫", "*"].first(where: { $0.contains(first) }),
              value.count > 1, value.dropLast().allSatisfy(dots.contains) else { return false }
        return (dots.contains(last) || !last.isWhitespace && value.count <= letters.count) && !typed.contains(value) && !typedThen.contains(value)
    }

    /// Whether it is the same text a moment later, with the last keys in it. An app may have put it another way,
    /// as with the brackets and dashes of a phone number.
    private static func goesOn(from earlier: String, in now: String) -> Bool {
        !isBlank(earlier) && zip(earlier, now).prefix { $0 == $1 }.count >= max(earlier.count - 2, 1)
    }

    /// Whether the end of what was typed is still on its way to a text: there are words missing, or some of the last one.
    private static func lacksTheEnd(_ text: String, typed: String) -> Bool {
        let (words, wanted) = (simplified(text).split(separator: " "), simplified(typed).split(separator: " "))
        guard words.count == wanted.count, let last = words.last, let due = wanted.last else { return words.count < wanted.count }
        return last.count < due.count && due.hasPrefix(last)
    }

    /// Whether a text is another one with its end completed, or its last words corrected.
    private static func isCorrected(_ text: String, from other: String) -> Bool {
        let (new, old) = (simplified(text), simplified(other))
        if new.hasPrefix(old) || bare(new).hasPrefix(bare(old)) { return true }
        let words = bare(new).split(separator: " "), former = bare(old).split(separator: " ")
        guard words.count == former.count, words.dropLast(2).elementsEqual(former.dropLast(2)) else { return false }
        return zip(words, former).suffix(2).allSatisfy { $0.first == $1.first && $0.count >= $1.count - 3 }
    }

    // MARK: Return that sends

    /// In a chat, Return sends what was written, and the field is empty again, or has only what was typed since.
    private mutating func noticeSending(_ then: [Character], value: String) {
        guard takesLineBreaks, let cut = then.lastIndex(where: \.isNewline), letters.count > cut,
              zip(then, letters).prefix(cut + 1).allSatisfy({ $0 == $1.character }) else { return }
        let hadText = needsField ? !Self.isBlank(atBreak?.value ?? "") : letters[..<cut].contains(where: \.wasSeen)
        let since = Self.bare(Self.simplified(String(then[(cut + 1)...])))
        // A field that holds much more than that was not emptied.
        guard hadText, Self.isBlank(value) || (!needsField && value.count <= since.count + 2) else { return }
        let shown = Self.bare(Self.simplified(value))
        if shown.isEmpty || since.hasPrefix(shown) { sentAt = cut }
    }

    /// Once Return has sent what was written before it, that is a text of its own: this becomes just that, and what has
    /// been typed since is returned. Nil if nothing was sent.
    mutating func splitIfSent() -> TypingBurst? {
        guard let cut = sentAt else { return nil }
        sentAt = nil
        guard letters.count > cut, letters[cut].character.isNewline else { return nil }
        var rest = TypingBurst(composes: composes)
        rest.letters = letters[(cut + 1)...].map { Letter(character: $0.character) }
        rest.run.add(rest.letters)
        rest.keys = rest.letters.count
        rest.log = rest.letters.isEmpty ? [] : [.letters(rest.typed)]
        rest.hasTypedSinceReturn = !rest.letters.isEmpty
        rest.field = field
        rest.first = Start(value: "", typed: "", caret: 0)
        letters.removeSubrange((cut + 1)...)
        latest = nil
        missing = 0
        return rest
    }

    // MARK: What it came to

    /// More letters than this where nothing can be typed are no longer keys pressed one by one. They could be a password
    /// that nobody asked for there, so they aren't held on to.
    private static let fewLetters = 3

    /// The keys that led to this field, from `openedFrom`. They can also have been the beginning of a password, if it isn't known that a
    /// text follows. Spaces give nothing away.
    var pressesOpening: [Press] {
        guard !isSecret, let opened, !opened.isEmpty else { return [] }
        if case .text = outcome { return opened }
        return opened.filter { if case .key(NamedKey.space.spokenName, _) = $0 { return true } else { return false } }
    }

    /// The keys pressed before anything was typed: they took away or passed over what was there already.
    var pressesBefore: [Press] {
        guard !isSecret, field?.isText == true, hasLetters else { return [] }
        return presses(of: Array(log.prefix { if case .key = $0 { return true } else { return false } }))
    }

    /// ↑ and ↓ after the text, in a field of one line: they went through what was offered for it.
    var pressesAfter: [Press] { !isSecret && hasOneLine ? openVerticals : [] }

    var outcome: Outcome {
        if isSecret { return .nothing }
        if isFollowedByPassword, letters.contains(where: { !$0.isBlank }), let outcome = outcomeBeforePassword { return outcome }
        // Nothing answered. What was typed may have been anything, a password too. Spaces and other keys give nothing away.
        guard let field else {
            guard letters.allSatisfy(\.isBlank) else { return .notKept }
            return log.contains(where: \.isWord) ? .nothing : outcome(of: presses(of: log) + openVerticals)
        }
        guard field.isText else { return outcome(of: log, run, then: openVerticals) }
        // Only keys that took something away, or moved the caret.
        guard hasLetters else { return outcome(of: presses(of: log)) }
        // Spaces and line breaks give nothing away, so they needn't be seen.
        if !needsField, letters.allSatisfy(\.isBlank) {
            let breaks = letters.filter(\.character.isNewline).count
            return breaks > 0 ? .text("", returns: breaks) : .nothing
        }
        // In a field with words in it that stays as it is all along, it was typed blind, as a password is.
        let isBlind = answers > 1 && !hasChanged && !Self.isBlank(wordsAtFirst ?? "")
        if !letters.contains(where: \.wasSeen), isBlind || !needsField { return isBlind ? .nothing : .notKept }
        if isTypedOn || isDoubtful || opened == nil { return .notKept }
        guard let text = whatWasTyped else { return .notKept }
        // In the field's own words, Return may have made no new line: it took a name that was offered, say.
        let returns = (keysTell ? text : typed).reversed().prefix { $0.isNewline }.count
        let body = String(text.reversed().drop(while: \.isNewline).reversed())
        if body.allSatisfy(\.isWhitespace) { return returns > 0 ? .text("", returns: returns) : .nothing }
        return .text(body, returns: returns)
    }

    /// What was typed went to this field: it has changed since, or holds nothing else.
    private var wentHere: Bool {
        guard !hasChanged else { return true }
        guard let wordsAtFirst, !Self.isBlank(wordsAtFirst) else { return false }
        return Self.plain(typed).hasPrefix(Self.plain(wordsAtFirst))
    }

    /// Some of it never showed, and what did can be there by chance: a password can have a few letters in a row with the address above it.
    private var isDoubtful: Bool {
        guard !needsField else { return false }
        let (seen, unseen) = (letters.filter { $0.wasSeen && !$0.isBlank }.count, letters.filter { !$0.wasSeen && !$0.isBlank }.count)
        // If it still says what it said at first, nothing typed since has gone there.
        if unseen > 0, !wentHere || !hasChanged && missing > 0 { return true }
        // A number can be a code, or have one right behind it, typed as the form went on by itself: all of it must have stood there,
        // however the field puts it. Emptied since, it can't tell any more, and most of it must do.
        guard let digits = Self.number(typed),
              ![latest, left, lastAnswer?.words].contains(where: { $0?.filter(\.isNumber).contains(digits) == true }) else { return false }
        return left?.contains(where: \.isNumber) == true || unseen > 1 && unseen * 3 >= seen + unseen
    }

    /// What it comes to with a password field right after it. Nil if it is a text all the same: a form can go on to the password by
    /// itself, once what it asks for before that is complete.
    private var outcomeBeforePassword: Outcome? {
        // Typed after another text, it was meant for the password, though nothing but the field of that text has answered.
        guard let field else { return former == nil ? .notKept : .nothing }
        guard field.isText, !mayBePassword else { return .nothing }
        // In a field that had words in it and never changed, nothing has come of it.
        guard wentHere else { return Self.isBlank(wordsAtFirst ?? "") ? .notKept : .nothing }
        return letters.allSatisfy { $0.wasSeen || $0.isBlank } ? nil : .notKept
    }

    private func outcome(of presses: [Press]) -> Outcome { presses.isEmpty ? .nothing : .presses(presses) }

    /// What keys come to where nothing can be typed.
    private func outcome(of log: [Entry], _ run: Run, then more: [Press] = []) -> Outcome {
        guard let field else { return .nothing }
        // In a list, letters find something, and are typed after one another for that.
        if field.letters == .find { return outcome(of: presses(of: log, naming: run.hasDigits ? 0 : 1) + more) }
        let canBeTold = run.isEmpty || !isGuessed && run.canBeTold(isPart: isPart)
        // A text after all, perhaps, in an app that doesn't say. It can be a password as well, looked up and typed a few letters at a time.
        if !canBeTold, field.letters == .unclear || isGuessed || run.hasDigits { return .notKept }
        return outcome(of: presses(of: log, naming: canBeTold ? .max : 0) + more)
    }

    /// `most`: the longest run of letters that is told letter by letter. A longer one only found something.
    private func presses(of log: [Entry], naming most: Int = 0) -> [Press] {
        var presses: [Press] = []
        for entry in log {
            switch entry {
            case .key(let name, let times):
                presses.add(.key(name, times: times))
            case .lineBreak:
                presses.add(.key(NamedKey.returnKey.spokenName, times: 1))
            case .letters(let text) where Self.isBlank(text):
                presses.add(.key(NamedKey.space.spokenName, times: text.count))
            case .letters(let text) where text.filter({ !$0.isWhitespace }).count > most:
                presses.add(.finding)
            case .letters(let text):
                for character in text { presses.add(.key(character == " " ? NamedKey.space.spokenName : String(character).uppercased(), times: 1)) }
            }
        }
        return presses
    }

    /// Return may have emptied the field: then what it held just before counts.
    private var valueBeforeReturn: String? {
        atBreak.flatMap { held in
            held.letters <= letters.count && letters[held.letters...].allSatisfy(\.character.isNewline) ? held.value : nil
        }
    }

    /// The text itself. Where it isn't sure at which place in the field it begins, what is found there counts only if it is like what
    /// the keys say, word by word: else it could begin in the middle, or have something twice.
    private var whatWasTyped: String? {
        guard let text = textAsFound else { return nil }
        // A terminal takes the keys as they are. If something else came up there, as when it asks for a password, it isn't what was typed.
        if field?.isTerminal == true, !needsField { return Self.isLike(text, typed) ? text : nil }
        // A field can put a number in groups, but never makes another of it.
        if !needsField, let number = Self.number(typed), let shown = Self.number(text) { return shown == number ? text : keysTell ? typed : nil }
        guard beganSomewhere, !needsField, !Self.isLike(text, typed) else { return text }
        return keysTell ? typed : nil
    }

    /// The digits of a text that is nothing but a number, such as that of a card or a phone. Nil for any other.
    private static func number(_ text: String) -> String? {
        guard text.contains(where: \.isNumber), text.allSatisfy({ $0.isNumber || $0.isWhitespace || "-–.()+/".contains($0) }) else { return nil }
        return text.filter(\.isNumber)
    }

    private static func isLike(_ text: String, _ typed: String) -> Bool {
        let (words, wanted) = (simplified(text).split(separator: " "), simplified(typed).split(separator: " "))
        return words.count == wanted.count && zip(words, wanted).allSatisfy { $0.first == $1.first }
    }

    /// What the keys say, in the field's own words or, if the keys don't tell, what the field holds that it didn't before.
    private var textAsFound: String? {
        guard keysTell else {
            guard let first, let latest = latest ?? valueBeforeReturn else { return nil }
            let added = Self.new(in: latest, since: first, typed: letters.map(\.character))
            // The beginning of it, without the rest, would pass for all of it.
            if !needsField, Self.lacksTheEnd(added, typed: typed) { return nil }
            return isPlausible(added) ? Self.clean(added) : letters.isEmpty && added.isEmpty ? "" : nil
        }
        let known = inFieldsWords
        // Corrected or completed as the user left the field.
        if let first, let afterwards {
            let added = Self.new(in: afterwards, since: first, typed: letters.map(\.character))
            if isPlausible(added), Self.isCorrected(added, from: known ?? typed), !Self.lacksTheEnd(added, typed: typed) {
                return Self.isSame(added, typed) ? typed : Self.clean(added)
            }
        }
        if let known, isPlausible(known) { return Self.isSame(known, typed) ? typed : Self.clean(known) }
        // It could never be compared as the user typed, or was asked only once they had left it.
        guard let first, let latest = latest ?? valueBeforeReturn else {
            guard let afterwards, Self.simplified(afterwards) == Self.simplified(typed), !Self.isSame(afterwards, typed) else { return typed }
            return Self.clean(afterwards)
        }
        let added = Self.new(in: latest, since: first, typed: letters.map(\.character))
        let (wanted, shown) = (Self.bare(Self.simplified(typed)), Self.bare(Self.simplified(added)))
        // It has the text, perhaps with more that is only offered, or lacks only the last keys, which hadn't arrived.
        if !isPlausible(added) || wanted.isEmpty || Self.simplified(latest).contains(wanted)
            || (wanted.hasPrefix(shown) && wanted.count - shown.count <= Self.mostUnseen) { return typed }
        return Self.clean(added)    // corrected as it was typed
    }

    /// The keys are the text, but for what the field made of them.
    private var keysTell: Bool { !needsField && !hidesSomething }

    /// A page that filled in something of its own would say much more than was typed.
    private func isPlausible(_ text: String) -> Bool { !text.isEmpty && text.count <= letters.count * 3 + 40 }

    /// How many letters in a row the field may not have shown: it isn't asked after every single key.
    private static let mostUnseen = 3

    /// Some of what was typed never stood in the field. It may be a password, typed blind after something else.
    private var hidesSomething: Bool {
        // Line by line: after a line break is where one is asked for a password. If the field doesn't say where the caret is, a few of
        // the letters can be there by chance, as in “Password for sam:”. Then all of the line must be.
        let findsAnywhere = lastAnswer.map { $0.caret == nil } ?? false
        for line in letters.split(whereSeparator: \.character.isNewline) where line.contains(where: { !$0.isBlank }) {
            guard line.contains(where: { $0.wasSeen && !$0.isBlank }) else { return true }
            if findsAnywhere, line.startIndex > 0, line.contains(where: { !$0.wasSeen && !$0.isBlank }) { return true }
        }
        var unseen = 0
        for letter in letters where !letter.isBlank {
            unseen = letter.wasSeen ? 0 : unseen + 1
            if unseen > Self.mostUnseen { return true }
        }
        // It was asked about the last ones, more than once, and didn't show them.
        return unseen > 0 && missing > 1
    }

    /// The part of `now` that isn't in `before`, along with what of `typed` had arrived in `before` already.
    static func added(to before: String, in now: String, after typed: String) -> String {
        let old = Array(before), new = Array(now)
        // All that was there had been typed, so all of it counts, however it was corrected since.
        if old.count <= typed.count, zip(old, typed).allSatisfy({ simplified($0) == simplified($1) }) { return now }
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > start, newEnd > start, old[oldEnd - 1] == new[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        // The last of `typed` may not have been there yet.
        let early = typed.map(simplified)
        var arrived = 0
        for missing in 0...mostUnseen where missing < early.count {
            var length = 0
            while length < min(early.count - missing, start), simplified(new[start - 1 - length]) == early[early.count - missing - 1 - length] { length += 1 }
            arrived = max(arrived, length)
        }
        start -= arrived
        return start < newEnd ? String(new[start..<newEnd]) : ""
    }
}

private extension Array where Element == TypingBurst.Press {
    /// The same key again is one step with the one before.
    mutating func add(_ press: TypingBurst.Press) {
        if case .key(let name, let times) = press, case .key(name, let before)? = last {
            self[count - 1] = .key(name, times: before + times)
        } else if press != .finding || last != .finding {
            append(press)
        }
    }
}
