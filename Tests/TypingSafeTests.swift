import Foundation

// Teaching: a password that isn't typed where the app says there is one, or not by the time it is typed. Nothing of it may pass for a text
// or for keys, however late the app answers.

func runTypingSafeTests() {
    testAnswersFromBefore()
    testPasswordFieldsThatTurnUp()
    testFormsThatGoOnByThemselves()
    testLettersThatAreInTheFieldByChance()
    testSomethingLikeATerminal()
    testLettersWhereNoTextIs()
    testKeysPressedByThemselves()
    testKeysThatOpenATextField()
    testLettersBeforeAPasswordField()
    testDotsButTheLastLetter()
    testNumbersInGroups()
    testTextsThatLoseAnEnd()
    testGoingOnInAnAppThatIsBehind()
    testReadingWhileTheUserTypes()
}

private let page = TaughtPlace(app: "Web", bundleID: "com.example.web", window: "Sign in", page: "https://example.com/login")

/// What a text field says. `caret`: what stands before the caret.
private func field(_ value: String?, caret: String? = nil, id: Int = 1, lines: Bool = false, terminal: Bool = false, name: String = "Email") -> TaughtField {
    TaughtField(id: id, control: TaughtControl(kind: .textField, name: name), place: page, isText: true, holdsLines: lines, isTerminal: terminal, value: value,
                beforeCaret: caret.map { String($0.suffix(60)) }, caret: caret?.count)
}
/// A password field, and places where nothing can be typed.
private let password = TaughtField(id: 2, place: page, isSecure: true)
private func place(_ letters: TaughtField.Letters) -> TaughtField { TaughtField(id: 9, place: page, letters: letters) }

private extension String {
    /// The last of them for which something holds.
    func suffix(while holds: (Character) -> Bool) -> Substring { suffix(reversed().prefix(while: holds).count) }
}

private func press(_ text: String, _ burst: inout TypingBurst) {
    for character in text { burst.press(character == "\n" ? .lineBreak : .characters(String(character))) }
}
/// Types `text`, and has the field answer after each key.
private func typed(_ text: String, into burst: TypingBurst = TypingBurst(), says: (String) -> TaughtField?) -> TypingBurst {
    var burst = burst
    for character in text {
        press(String(character), &burst)
        burst.take(says(burst.typed), typedThen: burst.typed, keysThen: burst.keys)
    }
    return burst
}
private func plainly(_ text: String) -> TypingBurst { typed(text) { field($0, caret: $0) } }
/// The field is asked twice more once the user has gone elsewhere.
private func leave(_ burst: inout TypingBurst, _ answer: TaughtField) {
    for _ in 0..<2 { burst.take(answer, typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true) }
}
/// Typed after another text. `wasLeft`: which ended with Return or Tab.
private func after(_ other: TypingBurst, wasLeft: Bool, isRecent: Bool = true) -> TypingBurst {
    var burst = TypingBurst()
    burst.mayGoOn(from: other, number: 1, wasLeft: wasLeft, isRecent: isRecent)
    return burst
}

/// Types `password` after `name`, with one answer meanwhile, which is still about the field of the name: to a question from when `asked` letters were
/// typed, and with `there` of them typed by then.
private func behind(_ password: String, after name: String, asked: Int, there: Int, isFilledIn: Bool, wasLeft: Bool, says: TaughtField? = nil) -> TypingBurst {
    var burst = isFilledIn ? TypingBurst() : after(plainly(name), wasLeft: wasLeft)
    var question = (typed: "", keys: 0)
    for (index, letter) in password.enumerated() {
        press(String(letter), &burst)
        if index + 1 == asked { question = (burst.typed, burst.keys) }
        if index + 1 == there { burst.take(says ?? field(name, caret: name), typedThen: question.typed, keysThen: question.keys) }
    }
    return burst
}

/// The app hasn't carried out yet what the user did to go on from a text, and still answers for its field.
private func testAnswersFromBefore() {
    section("Typing: answers about the field before")
    for (name, password) in [("sam", "sam123"), ("sam", "sam"), ("admin", "admin1"), ("sam@example.com", "Welcome1"), ("sam@example.com", "comet7"), ("10482", "4829"),
                             ("10482", "2913"), ("sam", "hunter2")] {
        for (isFilledIn, wasLeft) in [(false, true), (false, false), (true, true)] where !(isFilledIn && password == name) {
            for there in 1...password.count {
                for asked in 1...there {
                    var burst = behind(password, after: name, asked: asked, there: there, isFilledIn: isFilledIn, wasLeft: wasLeft)
                    let which = "“\(password)” after “\(name)”, \(isFilledIn ? "filled in" : wasLeft ? "Tab" : "a click"), asked with \(asked), there \(there)"
                    // The page is gone by the time it is asked once more, or it is still there.
                    if isFilledIn { leave(&burst, field(name)) }
                    expect([.notKept, .nothing].contains(burst.outcome), "\(which): \(burst.outcome)")
                    leave(&burst, field(name))
                    expect([.notKept, .nothing].contains(burst.outcome), "\(which), and asked once more: \(burst.outcome)")
                }
            }
        }
    }
    // Nothing answered while it was typed, and the field of the name does afterwards.
    var silent = TypingBurst()
    press("Welcome1", &silent)
    leave(&silent, field("sam@example.com", caret: "sam@example.com"))
    expectEqual(silent.outcome, .notKept, "a few of the same letters in it say nothing")

    // With a slip in it. And with only one answer after the first letters, which are those of the name that was filled in.
    var slip = after(plainly("adam"), wasLeft: true)
    for key in ["adam1", "4", "⌫", "23"] {
        if key == "⌫" { slip.press(.deleteBackward, named: "Delete") } else { press(key, &slip) }
        slip.take(field("adam", caret: "adam"), typedThen: slip.typed, keysThen: slip.keys)
    }
    leave(&slip, field("adam"))
    expectEqual(slip.outcome, .notKept)
    var filledIn = TypingBurst()
    press("jdoe", &filledIn)
    filledIn.take(field("jdoe", caret: "jdoe"), typedThen: "j", keysThen: 1)
    press("01", &filledIn)
    filledIn.take(field("jdoe"), typedThen: filledIn.typed, keysThen: filledIn.keys, isAfterwards: true)
    expectEqual(filledIn.outcome, .notKept)

    // An ordinary text in the next field is that field's, however late the app gets there.
    var next = after(plainly("Anna"), wasLeft: true)
    press("Smi", &next)
    next.take(field("Anna", caret: "Anna"), typedThen: "S", keysThen: 1)
    expectEqual(next.field, nil)
    press("th", &next)
    next.take(field("Smith", caret: "Smith", id: 3), typedThen: "Smi", keysThen: 3)
    expectEqual(next.outcome, .text("Smith", returns: 0))
    expectEqual(next.field?.id, 3)
    // Of the name, the last letters were still on their way, too.
    var slow = TypingBurst()
    press("s", &slow)
    slow.take(field("s", caret: "s"), typedThen: "s", keysThen: 1)
    press("am", &slow)
    var password = after(slow, wasLeft: true)
    for said in ["s", "sa", "sam"] {
        press(["s": "s", "sa": "am", "sam": "0"][said]!, &password)
        password.take(field(said, caret: said), typedThen: password.typed, keysThen: password.keys)
    }
    leave(&password, field("sam"))
    expectEqual(password.outcome, .notKept, "“sam0”, while “sam” is only just arriving")

    // What had been there before says the same again: a chat is empty again after Return, and a click puts the caret where it was.
    var sent = plainly("ok")
    leave(&sent, field(""))
    expectEqual(typed("ok", into: after(sent, wasLeft: true)) { field($0, caret: $0) }.outcome, .text("ok", returns: 0), "the same message again")
    let more = typed(" there", into: after(plainly("Hello"), wasLeft: false)) { field("Hello" + $0, caret: "Hello" + $0) }
    expectEqual(more.outcome, .text(" there", returns: 0), "gone on with after a click")
    expectEqual(more.goesOn.map(\.text), ["Hello there"])
}

/// The keyboard gets to the password field only while the password is being typed, or the user got ahead of the page.
private func testPasswordFieldsThatTurnUp() {
    section("Typing: a password field that turns up")
    func expectNothing(_ burst: TypingBurst, _ message: String) {
        expect(burst.isFollowedByPassword || burst.isSecret, message)
        expectEqual(burst.outcome, .nothing, message)
        expect(burst.goesOn.isEmpty && burst.pressesBefore.isEmpty, message)
    }
    for name in ["sam", "sam@example.com"] {
        for text in ["M", "Mon", "Monk", "sam1", "hunter2"] {
            for (isFilledIn, wasLeft) in [(false, true), (false, false), (true, true)] {
                var burst = behind(text, after: name, asked: 1, there: text.count, isFilledIn: isFilledIn, wasLeft: wasLeft)
                burst.take(password, typedThen: burst.typed, keysThen: burst.keys)
                if !burst.isSecret, burst.field != nil { leave(&burst, field(name)) }
                let which = "“\(text)” after “\(name)”, \(isFilledIn ? "filled in" : wasLeft ? "Tab" : "a click")"
                // With just that in the field, it could be what was typed there, before the form went on by itself.
                if isFilledIn, text.hasPrefix(name) { expectEqual(burst.outcome, .notKept, which) } else { expectNothing(burst, which) }
            }
        }
    }
    for (what, before) in [("page", place(.keys)), ("window", place(.unclear)), ("list", place(.find))] {
        for text in ["h", "hun", "hunter2"] {
            var burst = typed(text) { _ in before }
            burst.take(password, typedThen: burst.typed, keysThen: burst.keys)
            expectNothing(burst, "“\(text)”, typed while a \(what) still had the keyboard")
        }
    }
    // macOS says so, before the app has answered at all: typed after another text, or not.
    var early = after(plainly("sam"), wasLeft: true)
    press("hun", &early)
    early.passwordFollows()
    expectNothing(early, "nothing but the field of the name could have answered")
    var unknown = TypingBurst()
    press("10482", &unknown)
    unknown.passwordFollows()
    expectEqual(unknown.outcome, .notKept, "but something else may have been asked for before the password")
    // Said by a click in it.
    var clicked = typed("hun") { field("sam" + $0, caret: "sam" + $0) }
    clicked.turnsOutSecret()
    press("ter2", &clicked)
    clicked.take(field("samhunter2", caret: "samhunter2"), typedThen: clicked.typed, keysThen: clicked.keys)
    expect(clicked.isSecret && clicked.typed.isEmpty && clicked.field?.value == nil, "from then on, nothing is held on to")

    // The address and Return: until the next page is there, its field takes the first letters of the password, or all of it.
    let address = "sam@example.com"
    for wasLeft in [true, false] {
        var burst = typed("hunter2", into: after(plainly(address), wasLeft: wasLeft)) { field(address + $0, caret: address + $0) }
        leave(&burst, field(address + "hunter2"))
        expectEqual(burst.outcome, wasLeft ? .notKept : .text("hunter2", returns: 0), wasLeft ? "typed on where Return had led on from" : "typed on after a click")
        expectEqual(burst.goesOn.isEmpty, wasLeft)
        burst.passwordFollows()
        if wasLeft { expectNothing(burst, "and then the password field is there") }
    }
    // Nothing had answered while the address was typed, or only once it was left, or without saying what the field holds.
    for (isLate, isKnown) in [(true, true), (false, true), (false, false)] {
        var name = TypingBurst()
        press(address, &name)
        if isLate { leave(&name, field(address)) } else if isKnown { name.take(field(nil), typedThen: "s", keysThen: 1) }
        for password in ["hunter2", "4829", "s", "sam1"] {
            let burst = typed(password, into: after(name, wasLeft: true)) { field(address + $0, caret: address + $0) }
            expectEqual(burst.outcome, .notKept, "“\(password)”, answered at last: \(isLate), field known: \(isKnown)")
            let next = typed(password, into: after(name, wasLeft: true)) { field($0, caret: $0, id: 3) }
            // If it isn't known where the address was typed, an “s” can be the beginning of that, which is only just arriving.
            expectEqual(next.outcome, isKnown || !address.hasPrefix(password) ? .text(password, returns: 0) : .notKept, "in the next field, “\(password)” is a text")
            let lines = typed(password, into: after(name, wasLeft: true)) { field(address + "\n" + $0, caret: address + "\n" + $0, lines: true) }
            expectEqual(lines.outcome, isLate || !address.hasPrefix(password) ? .text(password, returns: 0) : .notKept, "and on the next line, too")
        }
    }
    // A while later, a search is gone on with. But a page can take that long, too: if a password field turns up then, it was for that.
    var late = typed(" with hats", into: after(plainly("cats"), wasLeft: true, isRecent: false)) { field("cats" + $0, caret: "cats" + $0) }
    leave(&late, field("cats with hats"))
    expect(late.outcome == .text(" with hats", returns: 0) && late.mayBePassword, "\(late.outcome)")
    late.passwordFollows()
    expectNothing(late, "with a password field right behind it")
    for (before, text, isKept) in [("cats", "hunter2", false), (address, "hunter2", false), (address, "#hunter2", false), (address, "-hunter2", false), ("example.com", "/news", true),
                                   ("cats ", "and dogs", true), ("sam", ", anna", true), ("10482", "2913", false)] {
        let later = typed(text, into: after(plainly(before), wasLeft: true, isRecent: false)) { field(before + $0, caret: before + $0) }
        expectEqual(later.outcome, isKept ? .text(text, returns: 0) : .notKept, "“\(text)” behind “\(before)”, a while after Return")
    }
    let subject = TaughtControl(kind: .textField, name: "Email")
    let typedOn: [TaughtEvent] = [.typed("sam", field: subject, in: page, by: TaughtTyping(number: 1, field: 1)), .key("Return", times: 1, in: page),
                                  .typed("hunter2", field: subject, in: page, by: TaughtTyping(number: 2, field: 1, mayBePassword: true)), .key("Return", times: 1, in: page)]
    func texts(_ events: [TaughtEvent]) -> [String?] {
        var notes = TeachNotes()
        events.forEach { notes.note($0) }
        return notes.texts.map(\.text)
    }
    expectEqual(texts(typedOn), ["sam", "hunter2"])
    let next = TaughtPlace(app: "Web", bundleID: "com.example.web", window: "Password", page: "https://example.com/password")
    expectEqual(texts(typedOn + [.secret(in: next)]), ["sam", nil], "and also if it turns up only after Return")
    let press = TaughtEvent.pressed(1, on: TaughtControl(kind: .button, name: "Search"), button: .left, times: 1, held: [], in: page)
    expectEqual(texts(typedOn + [press, .secret(in: next)]), ["sam", "hunter2"], "but not once something else was done")
    expectEqual(texts(typedOn + [.secret(in: TaughtPlace(app: "Mail", bundleID: "com.example.mail"))]), ["sam", "hunter2"], "or in another app")
    // If the field has taken it, it is ready for more: the names of several people, with a comma or as bubbles.
    for (name, taken) in [("sam", "Sam Lee, "), ("sam", "sam, "), ("sam", "\u{fffc}"), ("sam@example.com", "sam@example.com; "), ("sam", "")] {
        var first = plainly(name)
        leave(&first, field(taken))
        let next = typed("anna", into: after(first, wasLeft: true)) { field(taken + $0, caret: taken + $0) }
        expectEqual(next.outcome, .text("anna", returns: 0), "after “\(name)” has become “\(taken)”")
    }
    // But one that was only completed can still be on its way to the next page.
    for completed in ["sam@example.com", "Sam"] {
        var first = plainly("sam")
        leave(&first, field(completed))
        let next = typed("hunter2", into: after(first, wasLeft: true)) { field(completed + $0, caret: completed + $0) }
        expectEqual(next.outcome, .notKept, "after “sam” has become “\(completed)”")
    }
    let search = typed("dogs", into: after(plainly("cats"), wasLeft: true)) { field($0, caret: $0) }
    expectEqual(search.outcome, .text("dogs", returns: 0), "in place of what was there, it is another text")
}

/// A form can go on to the password by itself, once the number before it is complete.
private func testFormsThatGoOnByThemselves() {
    section("Typing: a form that goes on to the password by itself")
    var number = plainly("10482")
    number.take(password, typedThen: number.typed, keysThen: number.keys)
    leave(&number, field("10482"))
    expectEqual(number.outcome, .text("10482", returns: 0), "all of it stands in its field")
    // The first digits of the password were typed by the time the app said so.
    var more = plainly("10482")
    press("29", &more)
    more.take(password, typedThen: more.typed, keysThen: more.keys)
    leave(&more, field("10482"))
    expectEqual(more.outcome, .notKept)
    // The page is behind: some of it was seen, or an empty field.
    for said in ["", "1", "104"] {
        var late = TypingBurst()
        press("10482", &late)
        late.take(field(said, caret: said), typedThen: "1", keysThen: 1)
        late.passwordFollows()
        leave(&late, field(said))
        expectEqual(late.outcome, .notKept, "to be asked for, with “\(said)” there")
    }
    // The first digits of the PIN are like the last ones of the number, which is all that ever stood in its field.
    for (number, pin) in [("42769536", "9543"), ("66374536", "536"), ("11380606", "0"), ("10482", "2")] {
        for tellsCaret in [true, false] {
            var both = TypingBurst()
            for digit in number + pin {
                press(String(digit), &both)
                let said = String(both.typed.prefix(number.count))
                both.take(field(said, caret: tellsCaret ? said : nil), typedThen: both.typed, keysThen: both.keys)
            }
            leave(&both, field(number))
            expectEqual(both.outcome, .notKept, "“\(number)”, and “\(pin)” elsewhere, caret: \(tellsCaret)")
        }
    }
    // Sent with Return, which empties the field before the last digit was seen there.
    var sent = TypingBurst()
    press("10482", &sent)
    sent.take(field("1048", caret: "1048"), typedThen: "1048", keysThen: 4)
    leave(&sent, field(""))
    expectEqual(sent.outcome, .text("10482", returns: 0))
    for (text, shown) in [("25", "$25.00"), ("12252026", "12/25/2026"), ("5145550199", "+1 514-555-0199")] {
        var formatted = plainly(text)
        leave(&formatted, field(shown))
        expect(formatted.outcome != .notKept && formatted.outcome != .nothing, "“\(text)”, shown as “\(shown)”: \(formatted.outcome)")
    }
}

/// In a field with words in it, a few of the letters can be there already.
private func testLettersThatAreInTheFieldByChance() {
    section("Typing: letters that are there by chance")
    for said in ["Kode com", "Welcome", "Card 1104"] {
        for text in ["comet7", "com1", "Welcome1", "4829", "0419"] {
            for tellsCaret in [true, false] {
                var burst = typed(text) { _ in field(said, caret: tellsCaret ? said : nil, name: "Kode") }
                expect(!"\(burst.outcome)".contains(text.suffix(2)), "“\(text)” in “\(said)”, caret: \(tellsCaret): \(burst.outcome)")
                leave(&burst, field(said, name: "Kode"))
                expect(!"\(burst.outcome)".contains(text.suffix(2)), "“\(text)” in “\(said)”, caret: \(tellsCaret), and asked once more: \(burst.outcome)")
            }
        }
    }
    // A number, of which only the first digit was ever seen, can be a code. A word that is sent at once is still a word.
    for (text, isKept) in [("4829", false), ("482", false), ("42", true), ("cats", true)] {
        var burst = TypingBurst()
        press(text, &burst)
        let first = String(text.prefix(1))
        burst.take(field(first, caret: first), typedThen: first, keysThen: 1)
        burst.take(field("", caret: ""), typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true)
        expectEqual(burst.outcome, isKept ? .text(text, returns: 0) : .notKept, "of “\(text)”, only “\(first)”")
    }
    // A short word behind others is known from a last look, too.
    var short = TypingBurst()
    press("is", &short)
    short.take(field("Re: i", caret: "Re: i"), typedThen: "i", keysThen: 1)
    var unsure = short
    leave(&short, field("Re: is"))
    expectEqual(short.outcome, .text("is", returns: 0))
    leave(&unsure, field("Re: i"))
    expectEqual(unsure.outcome, .notKept)
    // But a space at the end, or something else that never shows, confirms nothing.
    for text in ["my ", "sa ", "my dog ", "a  "] {
        var blind = TypingBurst()
        for character in text {
            press(String(character), &blind)
            if character != " " || text.filter({ $0 == " " }).count > 1 { blind.take(field("sam", caret: "sam"), typedThen: blind.typed, keysThen: blind.keys) }
        }
        leave(&blind, field("sam"))
        expect([.notKept, .nothing].contains(blind.outcome), "“\(text)” in “sam”: \(blind.outcome)")
    }
    // Of a code with a field for each digit, the last field can hold the rest of it after a slip.
    var code = TypingBurst()
    for (index, digit) in "018344".enumerated() {
        press(String(digit), &code)
        let shown = index < 3 ? String(digit) : String("018344".prefix(index + 1).suffix(index - 2))
        code.take(field(shown, caret: shown, id: 20 + min(index, 3), name: "Digit"), typedThen: code.typed, keysThen: code.keys)
    }
    expectEqual(code.outcome, .notKept)
    // Typed into words that are there, and seen as it was typed.
    let added = typed("kind ") { field("Dear Anna, \($0)regards", caret: "Dear Anna, \($0)") }
    expectEqual(added.outcome, .text("kind ", returns: 0))
}

/// One that isn't on the list of terminals: Return is a new line of the same text there.
private func testSomethingLikeATerminal() {
    section("Typing: something like a terminal")
    for (command, password) in [("su - admin", "admin1"), ("login anna", "anna99"), ("ssh sam@host", "sam123"), ("sudo ls", "hunter2")] {
        for late in 0...6 {
            for every in 1...6 {
                let all = Array(command + "\n" + password)
                func shown(_ count: Int) -> String { "% " + String(all.prefix(min(count, command.count + 1))) + (count > command.count ? "Password:" : "") }
                var burst = TypingBurst(), questions = [(typed: "", keys: 0)]
                for (index, letter) in all.enumerated() {
                    press(String(letter), &burst)
                    questions.append((burst.typed, burst.keys))
                    let asked = index + 1 - late
                    guard asked > 0, asked % every == 0 else { continue }
                    burst.take(field(shown(index + 1), caret: shown(index + 1), lines: true), typedThen: questions[asked].typed, keysThen: questions[asked].keys)
                }
                burst.take(field(shown(all.count), lines: true), typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true)
                expect(!"\(burst.outcome)".contains(password), "“\(password)” after “\(command)”, \(late) keys late, asked at every \(every): \(burst.outcome)")
            }
        }
    }
    // It doesn't say where the caret is, and the name is in what it asks: the password begins with that.
    var hinted = TypingBurst()
    for letter in "su - sam\nsam99" {
        press(String(letter), &hinted)
        let lines = hinted.typed.split(separator: "\n", omittingEmptySubsequences: false)
        hinted.take(field("% " + lines[0] + (lines.count > 1 ? "\nPassword for sam: " : ""), lines: true), typedThen: hinted.typed, keysThen: hinted.keys)
    }
    expect(!"\(hinted.outcome)".contains("sam99"), "\(hinted.outcome)")
    let twoLines = typed("Dear Anna,\nsee you") { field($0, lines: true) }
    expectEqual(twoLines.outcome, .text("Dear Anna,\nsee you", returns: 0), "an ordinary text of two lines there")
    // In a terminal that is known for one: the password was begun before the prompt was there.
    let shell = "sam@mac ~ % su - sam"
    var burst = after(typed("su - sam") { field("sam@mac ~ % " + $0, caret: "sam@mac ~ % " + $0, lines: true, terminal: true) }, wasLeft: true)
    for (letters, screen) in [("sam", shell), ("9", shell + "\n"), ("9", shell + "\nPassword:")] {
        press(letters, &burst)
        burst.take(field(screen, caret: screen, lines: true, terminal: true), typedThen: burst.typed, keysThen: burst.keys)
    }
    expect([.notKept, .nothing].contains(burst.outcome), "\(burst.outcome)")
    // The prompt is there, and the password is typed blind: the terminal's own words are nobody's text.
    var asked = TypingBurst()
    for letter in "summer seven" {
        press(String(letter), &asked)
        let screen = asked.typed.count < 3 ? "% ssh sam\n" : "% ssh sam\nEnter passphrase for key '/Users/sam/.ssh/id': "
        asked.take(field(screen, lines: true, terminal: true), typedThen: asked.typed, keysThen: asked.keys)
    }
    expect([.notKept, .nothing].contains(asked.outcome), "\(asked.outcome)")
    // Nothing had answered while the command was typed, and what is seen of it is no part of the password.
    var unseen = TypingBurst()
    press("ssh sam", &unseen)
    var early = after(unseen, wasLeft: true)
    for (letter, screen) in zip("sam12", ["% ss", "% ssh", "% ssh s", "% ssh sa", "% ssh sam"]) {
        press(String(letter), &early)
        early.take(field(screen, caret: screen, lines: true, terminal: true), typedThen: early.typed, keysThen: early.keys)
    }
    leave(&early, field("% ssh sam\n", lines: true, terminal: true))
    expect([.notKept, .nothing].contains(early.outcome), "\(early.outcome)")
    let command = typed("ls", into: after(typed("ls") { field("% " + $0, caret: "% " + $0, lines: true, terminal: true) }, wasLeft: true)) {
        field("% ls\nfile\n% " + $0, caret: "% ls\nfile\n% " + $0, lines: true, terminal: true)
    }
    expectEqual(command.outcome, .text("ls", returns: 0), "the same command again")
}

private func testLettersWhereNoTextIs() {
    section("Typing: letters and digits where no text is")
    typealias Press = TypingBurst.Press
    func outcome(_ text: String, in place: TaughtField, isAfterwards: Bool = false) -> TypingBurst.Outcome {
        var burst = TypingBurst()
        for part in text.split(separator: "⌫", omittingEmptySubsequences: false).enumerated() {
            if part.offset > 0 { burst.press(.deleteBackward, named: "Delete") }
            press(String(part.element), &burst)
        }
        burst.take(place, typedThen: burst.typed, keysThen: burst.keys, isAfterwards: isAfterwards)
        return burst.outcome
    }
    let (keys, window, list) = (place(.keys), place(.unclear), place(.find))
    expectEqual(outcome("jk", in: keys), .presses([.key("J", times: 1), .key("K", times: 1)]), "letters are keys that do something")
    expectEqual(outcome("#", in: window), .presses([.key("#", times: 1)]))
    expectEqual(outcome("jkjk", in: keys), .presses([.finding]), "up to three of them")
    expectEqual(outcome("jkjk", in: window), .notKept)
    for text in ["48", "44", "1111", "4829", "a1", "4a", "hunter2", "Tr0ub4dor&3"] {
        expectEqual(outcome(text, in: keys), .notKept, "a digit is told only if it is all there is: “\(text)” may be a code, or part of a password")
        expectEqual(outcome(text, in: window), .notKept)
        expectEqual(outcome(text, in: list), .presses([.finding]), "in a list, what “\(text)” finds is told")
    }
    expectEqual(outcome("48⌫29", in: keys), .notKept, "a slip in the middle of it changes nothing")
    for text in ["4⌫8", "4⌫"] { expectEqual(outcome(text, in: keys), .notKept) }
    expectEqual(outcome("abc⌫d", in: window), .notKept)
    expectEqual(outcome("abc⌫d", in: keys), .presses([.finding, .key("Delete", times: 1), .finding]))
    for text in ["a", "abc", "4"] {
        for place in [keys, window, list] { expectEqual(outcome(text, in: place, isAfterwards: true), .notKept, "asked only afterwards, the letters need not have gone there") }
    }
    for text in ["of my the", "correct horse battery staple", "a b c d"] {
        expectEqual(outcome(text, in: window), .notKept, "words with spaces between them: “\(text)”")
        expect(!"\(outcome(text, in: keys))".contains("key(\""), "\(outcome(text, in: keys))")
    }
    expectEqual(outcome("  ", in: keys), .presses([.key("Space", times: 2)]), "spaces give nothing away")
    expect(typed("j") { _ in list }.isInList && !typed("j") { _ in keys }.isInList && !typed("j") { _ in window }.isInList, "only in a list does a pause begin something new")
}

/// Keys that do something where nothing can be typed, such as “e” in a list of mails: four of them, each pressed by itself, are four steps.
private func testKeysPressedByThemselves() {
    section("Typing: keys pressed by themselves")
    typealias Press = TypingBurst.Press
    /// `apart`: with a pause before each. `isPart`: something else was typed right before.
    func outcome(_ text: String, in place: TaughtField, apart: (Int) -> Bool = { _ in true }, isPart: Bool = false) -> TypingBurst.Outcome {
        var burst = TypingBurst()
        burst.isPart = isPart
        for (index, letter) in text.enumerated() {
            burst.press(.characters(String(letter)), isApart: apart(index))
            burst.take(place, typedThen: burst.typed, keysThen: burst.keys)
        }
        return burst.outcome
    }
    let (keys, window) = (place(.keys), place(.unclear))
    for place in [keys, window] {
        expectEqual(outcome("eeee", in: place), .presses([.key("E", times: 4)]), "four mails archived")
        expectEqual(outcome("jjje", in: place), .presses([.key("J", times: 3), .key("E", times: 1)]))
        expectEqual(outcome("i o e i", in: place), .presses("I,Space,O,Space,E,Space,I".split(separator: ",").map { .key(String($0), times: 1) }), "marks in a film")
        expectEqual(outcome("5", in: place), .presses([.key("5", times: 1)]), "five stars")
        expectEqual(outcome("5", in: place, isPart: true), .notKept, "but not if more was typed before it")
        // A word of three different letters is a word, at the pace of one, also with a pause in it.
        for word in ["anna", "banana", "asdasd", "aaaaaa", "papa", "lalala"] {
            for pause in 0..<word.count {
                let found = outcome(word, in: place) { $0 == pause }
                expectEqual(found, place.letters == .keys ? .presses([.finding]) : .notKept, "“\(word)” with a pause at \(pause)")
            }
            expect(!"\(outcome(word, in: place) { $0 != 2 })".contains("key("), "“\(word)”, with only two of them together")
            // Nor letter by letter, as somebody types what they read off their phone.
            if word != "aaaaaa" { expect(!"\(outcome(word, in: place))".contains("key("), "“\(word)”, each after a pause") }
        }
        for text in ["emma", "root", "test", "otto", "jkle", "wxyz", "5555", "12", "a1"] {
            expect(!"\(outcome(text, in: place))".contains("key("), "nor a word of a few letters, or a code: “\(text)”")
        }
    }
}

/// “/” on a web page puts the caret in its search, and “c” opens a new message.
private func testKeysThatOpenATextField() {
    section("Typing: a key that opens a text field")
    typealias Press = TypingBurst.Press
    /// Types `key` where nothing can be typed, and then `text`, which goes to a field that has the keyboard from when the app has carried out the
    /// key. It answers after every letter, `late` keys behind.
    func typing(_ key: String, _ text: String, in opener: TaughtField.Letters, late: Int = 0, before: String = "", tellsCaret: Bool = true) -> TypingBurst {
        var burst = TypingBurst()
        press(key, &burst)
        burst.take(place(opener), typedThen: burst.typed, keysThen: burst.keys)
        for (index, letter) in text.enumerated() {
            press(String(letter), &burst)
            let there = before + text.prefix(max(index + 1 - late, 0))
            burst.take(field(there, caret: tellsCaret ? there : nil, name: "Search"), typedThen: burst.typed, keysThen: burst.keys)
        }
        leave(&burst, field(before + text, name: "Search"))
        return burst
    }
    for opener in [TaughtField.Letters.keys, .unclear, .find] {
        for (key, text, named) in [("/", "cats", "/"), ("c", "sam@example.com", "C"), ("c", "carl", "C"), (" ", "Report", "Space"), ("n", "Milk", "N"), ("/", "a", "/"), ("/", "2026", "/")] {
            // Behind a space, one that was pressed before can't be told from it, and is harmless.
            for (late, before, tellsCaret) in [(0, "", true), (0, "", false), (1, "", true), (2, "", true), (0, "Re: ", true)] where late < text.count && (key != " " || before.isEmpty) {
                let burst = typing(key, text, in: opener, late: late, before: before, tellsCaret: tellsCaret)
                let which = "“\(key)”, then “\(text)”, \(late) late, behind “\(before)”, caret \(tellsCaret), \(opener)"
                expectEqual(burst.outcome, .text(text, returns: 0), which)
                expectEqual(burst.pressesOpening, [.key(named, times: 1)], which)
            }
        }
    }
    // Several keys, the last of which opens it.
    var several = TypingBurst()
    for key in ["j", "j", "/"] {
        several.press(.characters(key), isApart: true)
        several.take(place(.keys), typedThen: several.typed, keysThen: several.keys)
    }
    several = typed("cats", into: several) { field(String($0.suffix(while: { $0 != "/" })), caret: String($0.suffix(while: { $0 != "/" })), name: "Search") }
    expectEqual(several.pressesOpening, [.key("J", times: 2), .key("/", times: 1)])
    expectEqual(several.outcome, .text("cats", returns: 0))
    // Nothing was typed there: it was only a key.
    var only = TypingBurst()
    press("c", &only)
    only.take(place(.keys), typedThen: "c", keysThen: 1)
    for _ in 0..<2 { only.take(field("", caret: "", name: "To"), typedThen: "c", keysThen: 1) }
    expectEqual(only.outcome, .presses([.key("C", times: 1)]))
    // The user was quick, or the first answer came too early: all of it stands in the field.
    var early = TypingBurst()
    press("c", &early)
    early.take(place(.keys), typedThen: "c", keysThen: 1)
    early = typed("ats", into: early) { field($0, caret: $0, name: "Search") }
    expect(early.outcome == .text("cats", returns: 0) && early.pressesOpening.isEmpty, "\(early.outcome), \(early.pressesOpening)")

    // A password begun before its page is there: the first letters went to the page, and nothing of them is told but if a text follows.
    for opener in [TaughtField.Letters.keys, .unclear] {
        for (first, rest) in [("h", "unter2"), ("hu", "nter2"), ("hun", "ter2"), ("48", "29")] {
            for how in ["dots", "dots but the last", "says nothing", "blind", "password", "another"] {
                var burst = TypingBurst()
                press(first, &burst)
                burst.take(place(opener), typedThen: burst.typed, keysThen: burst.keys)
                for (index, letter) in rest.enumerated() {
                    press(String(letter), &burst)
                    let said: TaughtField = switch how {
                    case "dots": field(String(repeating: "•", count: index + 1), caret: String(repeating: "•", count: index + 1), name: "Code")
                    case "dots but the last": field(String(repeating: "•", count: index) + String(letter), caret: String(repeating: "•", count: index) + String(letter), name: "Code")
                    case "says nothing": field(nil, name: "Code")
                    case "blind": field("sam", caret: "sam", name: "Code")
                    case "password": password
                    default: field("hello", caret: "hello", name: "Code")
                    }
                    burst.take(said, typedThen: burst.typed, keysThen: burst.keys)
                    if burst.isFollowedByPassword { break }
                }
                let which = "“\(first)|\(rest)”, \(how), \(opener)"
                expect([.notKept, .nothing].contains(burst.outcome) || burst.outcome == .presses([.finding]), "\(which): \(burst.outcome)")
                expect(burst.pressesOpening.isEmpty, "\(which): \(burst.pressesOpening)")
            }
        }
    }
}

private func testLettersBeforeAPasswordField() {
    section("Typing: letters right before a password field")
    func steps(_ events: [TaughtEvent]) -> [String] {
        var notes = TeachNotes()
        events.forEach { notes.note($0) }
        return notes.steps.map(TeachWording.line)
    }
    let other = TaughtPlace(app: "Mail", bundleID: "com.example.mail")
    let letters: [TaughtEvent] = ["H", "U", "N"].map { .key($0, times: 1, in: page) }
    let click = TaughtEvent.pressed(1, on: TaughtControl(kind: .button, name: "Sign In"), button: .left, times: 1, held: [], in: page)
    expectEqual(steps([click] + letters + [.secret(in: page)]), ["Clicked “Sign In” in Web"], "the user saw nothing come up, and clicked in the field")
    expectEqual(steps([click] + letters + [.secret(in: TaughtPlace(app: "Web", bundleID: "com.example.web"))]), ["Clicked “Sign In” in Web"], "also as macOS says it, without a window")
    expectEqual(steps([click, .key("Tab", times: 1, in: page), .secret(in: page)]), ["Clicked “Sign In” in Web", "Pressed Tab in Web"], "keys with a name stay")
    expectEqual(steps(letters + [click, .secret(in: page)]).count, 4, "and so do letters pressed for something else")
    expectEqual(steps([.key("J", times: 1, in: other), .secret(in: page)]), ["Pressed J in Mail"])
}

private func testDotsButTheLastLetter() {
    section("Typing: dots, but for the letter typed last")
    for dot in ["•", "●", "*"] {
        for text in ["4829", "hunter2"] {
            func shown(_ typed: String) -> String { String(repeating: dot, count: max(typed.count - 1, 0)) + typed.suffix(1) }
            let burst = typed(text) { field(shown($0), caret: shown($0), name: "Kode") }
            expect(burst.isSecret && burst.typed.isEmpty, "“\(shown(text))” is a password")
            // Asked only for the first one, and then once the user has gone on.
            var quick = TypingBurst()
            press(text, &quick)
            quick.take(field(String(text.prefix(1)), caret: String(text.prefix(1)), name: "Kode"), typedThen: String(text.prefix(1)), keysThen: 1)
            leave(&quick, field(shown(text), name: "Kode"))
            expectEqual(quick.outcome, .nothing)
        }
    }
    for text in ["**bold** text", "***", "* first", "•• two"] { expectEqual(plainly(text).outcome, .text(text, returns: 0), "typed like that, “\(text)” is a text") }
    // An app makes a bullet of a star or a dash.
    let list = typed("- milk") { typed in
        let shown = typed.count > 1 ? "• " + typed.dropFirst(2) : typed
        return field(shown, caret: shown, lines: true)
    }
    expect(!list.isSecret && list.outcome != .nothing, "so is a list with bullets: \(list.outcome)")
}

/// A field that puts the number of a card in groups. Without some of its digits, it wouldn't be known for one, and would go to Claude.
private func testNumbersInGroups() {
    section("Typing: a number put in groups")
    func grouped(_ digits: some StringProtocol) -> String { digits.enumerated().map { $0.offset > 0 && $0.offset % 4 == 0 ? " \($0.element)" : "\($0.element)" }.joined() }
    let card = "4242424242424242"
    var kept = 0
    for asked in 1...8 {
        for there in asked...15 {
            for last in [15, 16] {
                var burst = TypingBurst(), question = (typed: "", keys: 0)
                for (index, digit) in card.enumerated() {
                    press(String(digit), &burst)
                    if index + 1 == asked { question = (burst.typed, burst.keys) }
                    guard index + 1 == there else { continue }
                    burst.take(field(grouped(card.prefix(there)), caret: grouped(card.prefix(there))), typedThen: question.typed, keysThen: question.keys)
                }
                // The last one may still be on its way as the user goes on.
                leave(&burst, field(grouped(card.prefix(last))))
                guard case .text(let text, _) = burst.outcome else { continue }
                kept += 1
                expectEqual(text.filter(\.isNumber), card, "asked with \(asked), there \(there), \(last) at last: \(text)")
                expect(TaughtText.looksPrivate(text, in: nil), "\(text) isn’t known for the number of a card")
            }
        }
    }
    expect(kept > 0)
    expectEqual(typed(card) { field(grouped($0), caret: grouped($0)) }.outcome, .text(grouped(card), returns: 0), "as the field has it")
    let phone = typed("5145550199") { typed in
        let shown = typed.count < 4 ? typed : "(\(typed.prefix(3))) \(typed.dropFirst(3))"
        return field(shown, caret: shown)
    }
    expectEqual(phone.outcome, .text("(514) 5550199", returns: 0))
}

private func testTextsThatLoseAnEnd() {
    section("Typing: a text that would lose its beginning or its end")
    // The field answers with letters typed since it was asked: each of them counts once.
    for tellsCaret in [true, false] {
        for isTerminal in [true, false] {
            for (asked, there) in [(1, 2), (1, 3), (2, 3), (2, 5)] {
                for start in ["", "% ", "anna@mac ~ % "] {
                    var burst = TypingBurst()
                    for (index, letter) in "sudo ls".enumerated() {
                        press(String(letter), &burst)
                        guard index + 1 == there else { continue }
                        burst.take(field(start + burst.typed, caret: tellsCaret ? start + burst.typed : nil, lines: isTerminal, terminal: isTerminal),
                                   typedThen: String(burst.typed.prefix(asked)), keysThen: asked)
                    }
                    leave(&burst, field(start + "sudo ls" + (isTerminal ? "\n" : ""), lines: isTerminal, terminal: isTerminal))
                    let which = "behind “\(start)”, asked with \(asked), there \(there), caret \(tellsCaret), terminal \(isTerminal)"
                    expect([.text("sudo ls", returns: 0), .notKept].contains(burst.outcome), "\(which): \(burst.outcome)")
                }
            }
        }
    }
    // So too in a long text, in which a few letters say nothing: twice asked, and each time there are more of them.
    let letter = String(repeating: "Dear Anna, this is a letter. ", count: 12)
    var added = TypingBurst()
    for (index, character) in "we meet".enumerated() {
        press(String(character), &added)
        if index == 1 || index == 3 { added.take(field(letter + added.typed, lines: true), typedThen: String(added.typed.dropLast()), keysThen: index) }
    }
    leave(&added, field(letter + "we meet", lines: true))
    expect([.text("we meet", returns: 0), .notKept].contains(added.outcome), "\(added.outcome)")
    // The app was busy as typing began, and had corrected some of it when it first answered.
    var busy = TypingBurst()
    press("Monday i recieve ", &busy)
    busy.take(field("Monday I receive ", caret: "Monday I receive "), typedThen: busy.typed, keysThen: busy.keys)
    busy = typed("Dear is", into: busy) { field("Monday I receive " + $0.dropFirst(17), caret: "Monday I receive " + $0.dropFirst(17)) }
    expectEqual(busy.outcome, .notKept, "“Dear is” isn’t all of it")
    // The user goes on before the last letters have arrived.
    for missing in 0...3 {
        for tellsCaret in [true, false] {
            let text = "Shall teh team open", shown = "Shall the team open"
            var burst = typed(text) { typed in
                let shown = String(shown.prefix(max(typed.count - 3, 0)))
                return typed.count > 10 || typed.count < 7 ? field(shown, caret: tellsCaret ? shown : nil) : nil
            }
            leave(&burst, field(String(shown.dropLast(missing))))
            expect([.text(shown, returns: 0), .text(text, returns: 0), .notKept].contains(burst.outcome), "\(missing) letters on their way, caret: \(tellsCaret): \(burst.outcome)")
        }
    }
    // One that was taken away is gone.
    var deleted = plainly("report ix")
    deleted.press(.deleteBackward, named: "Delete")
    deleted.take(field("report ix", caret: "report ix"), typedThen: deleted.typed, keysThen: deleted.keys)
    leave(&deleted, field("report i"))
    expectEqual(deleted.outcome, .text("report i", returns: 0))
}

/// The user clicks in a field they had typed in, and goes on, in an app that is behind.
private func testGoingOnInAnAppThatIsBehind() {
    section("Typing: going on in the same field, in an app that is behind")
    /// Types `first`, clicks behind it and types `more`. The app shows everything `late` keys later, and `atLast` of them are missing in the end.
    func outcome(_ first: String, _ more: String, late: Int, atLast: Int, corrected: (String) -> String = { $0 }) -> (TypingBurst.Outcome, [String]) {
        let start = "Dear Anna, "
        var (one, two) = (TypingBurst(), TypingBurst())
        func shown(_ count: Int) -> TaughtField { field(start + corrected(String((first + more).prefix(max(count, 0)))), caret: start + corrected(String((first + more).prefix(max(count, 0))))) }
        for (index, character) in first.enumerated() {
            press(String(character), &one)
            one.take(shown(index + 1 - late), typedThen: one.typed, keysThen: one.keys)
        }
        leave(&one, shown(first.count - max(late - 1, 0)))
        two.mayGoOn(from: one, number: 1)
        for (index, character) in more.enumerated() {
            press(String(character), &two)
            two.take(shown(first.count + index + 1 - late), typedThen: two.typed, keysThen: two.keys)
        }
        leave(&two, shown((first + more).count - atLast))
        return (two.outcome, two.goesOn.map(\.text))
    }
    for (first, more) in [("open the", " team"), ("notes", " a"), ("report", " for Monday"), ("ten", "th"), ("be I", " open the")] {
        for late in 0...8 {
            for atLast in 0...late {
                let (own, joined) = outcome(first, more, late: late, atLast: atLast)
                let which = "“\(first)” and “\(more)”, \(late) keys late, \(atLast) missing in the end: \(own), \(joined)"
                expect(joined.allSatisfy { $0 == first + more }, "all of it, or not joined: \(which)")
                expect([.text(more, returns: 0), .notKept].contains(own), "what was typed since is told, or asked for: \(which)")
                if atLast == 0, late < more.count { expectEqual(joined, [first + more], which) }
            }
        }
    }
    // A letter left out is put in with a click, in a field that doesn't say where the caret is, or in an app that is behind.
    for (without, letter, place) in [("Meetin notes for Tuesday", "g", 6), ("Invoie March", "c", 5), ("Lunchwith Sam", " ", 5), ("42 ain Street", "M", 3), ("ten", "n", 2)] {
        let text = String(without.prefix(place)) + letter + String(without.dropFirst(place))
        for tellsCaret in [true, false] {
            for late in 0...1 {
                var (one, two) = (typed(without) { field($0, caret: tellsCaret ? $0 : nil) }, TypingBurst())
                leave(&one, field(without))
                two.mayGoOn(from: one, number: 1)
                press(letter, &two)
                func said(_ text: String, _ caret: Int) -> TaughtField { field(text, caret: tellsCaret ? String(text.prefix(caret)) : nil) }
                if late > 0 { two.take(field(without, caret: tellsCaret ? String(without.prefix(place)) : nil), typedThen: letter, keysThen: 1) }
                var full = said(text, place + 1)
                if tellsCaret { full.caret = place + 1 }
                for _ in 0...late { two.take(full, typedThen: letter, keysThen: 1) }
                leave(&two, field(text))
                expectEqual(two.goesOn.map(\.text), [text], "“\(letter)” put into “\(without)”, caret \(tellsCaret), \(late) late: \(two.outcome)")
            }
        }
    }
    // The first answer came before the first letter: nothing was there then, so that nothing of it can be missing.
    var (one, two) = (TypingBurst(), TypingBurst())
    press("42", &one)
    one.take(field("", caret: ""), typedThen: "4", keysThen: 1)
    one = typed(" Man Street", into: one) { field($0, caret: $0) }
    leave(&one, field("42 Man Street"))
    two.mayGoOn(from: one, number: 1)
    press("i", &two)
    var full = field("42 Main Street", caret: "42 Mai")
    full.caret = 6
    two.take(full, typedThen: "i", keysThen: 1)
    leave(&two, field("42 Main Street"))
    expectEqual(two.goesOn.map(\.text), ["42 Main Street"])
    // Three goes at one text, of which the second was seen only as the user left it.
    for tellsCaret in [true, false] {
        var goes = [plainly("Invoice"), TypingBurst(), TypingBurst()]
        leave(&goes[0], field("Invoice"))
        goes[1].mayGoOn(from: goes[0], number: 1)
        press(" x", &goes[1])
        leave(&goes[1], field("Invoice x", caret: tellsCaret ? "Invoice x" : nil))
        expectEqual(goes[1].goesOn.map(\.text), ["Invoice x"], "caret \(tellsCaret)")
        goes[2].mayGoOn(from: goes[1], number: 2)
        goes[2] = typed(" and more", into: goes[2]) { field("Invoice x" + $0, caret: tellsCaret ? "Invoice x" + $0 : nil) }
        leave(&goes[2], field("Invoice x and more"))
        expectEqual(goes[2].goesOn.filter { $0.number == 1 }.map(\.text), ["Invoice x and more"], "caret \(tellsCaret)")
    }
    // Return has emptied the field by the second look: the text is what the first one showed.
    for more in [" to", " and more"] {
        var (first, second) = (plainly("team notes"), TypingBurst())
        leave(&first, field("team notes"))
        second.mayGoOn(from: first, number: 1)
        press(more, &second)
        second.take(field("team notes" + more, caret: "team notes" + more), typedThen: second.typed, keysThen: second.keys, isAfterwards: true)
        second.take(field("", caret: ""), typedThen: second.typed, keysThen: second.keys, isAfterwards: true)
        expectEqual(second.goesOn.map(\.text), ["team notes" + more])
    }
    let corrected = outcome("see teh", " team", late: 0, atLast: 0) { $0.replacingOccurrences(of: "teh ", with: "the ") }
    expectEqual(corrected.1, ["see the team"], "a word corrected only as the user goes on")
    // Where the first go began isn't known, as the app was busy: then what it holds isn't joined to a text without its beginning.
    var busy = TypingBurst()
    press("Monday i recieve ", &busy)
    busy.take(field("Monday I receive ", caret: "Monday I receive "), typedThen: busy.typed, keysThen: busy.keys)
    busy = typed("it", into: busy) { field("Monday I receive " + $0.dropFirst(17), caret: "Monday I receive " + $0.dropFirst(17)) }
    let next = typed(" today", into: after(busy, wasLeft: false)) { field("Monday I receive it" + $0, caret: "Monday I receive it" + $0) }
    expect(next.goesOn.isEmpty && next.outcome == .text(" today", returns: 0), "\(next.goesOn), \(next.outcome)")
}

/// The answers of a field come one after the other, and the user types on meanwhile.
private func testReadingWhileTheUserTypes() {
    section("Typing: a field read while the user types")
    /// Reads a field that holds `first` when it is asked for the caret, and `then` when it is asked for the words.
    func read(_ first: (words: String, caret: Int?), then: (words: String, caret: Int?), tellsWords: Bool = true) -> (field: TaughtField, questions: [String]) {
        var field = TaughtField(id: 1, isText: true), questions: [String] = []
        field.read { withWords in
            questions.append(withWords ? "words" : "caret")
            let now = withWords ? then : first
            return FieldWords(count: (now.words as NSString).length, caret: now.caret, words: withWords && tellsWords ? now.words : nil)
        } part: { part in
            questions.append("\(part)")
            return (first.words as NSString).substring(with: NSRange(location: part.lowerBound, length: part.count))
        }
        return (field, questions)
    }
    let (typed, questions) = read(("hel", 3), then: ("hello", 5))
    expect(typed.value == "hello" && typed.caret == 5 && typed.beforeCaret == "hello", "what was typed in between isn't taken for something behind the caret: \(typed)")
    expectEqual(questions, ["caret", "words"], "without another question")
    expectEqual(read(("Dear Anna", 5), then: ("Dear Anna", 5)).field.beforeCaret, "Dear ")
    expectEqual(read(("né👍🏽", 6), then: ("né👍🏽e", 7)).field.caret, 4, "macOS counts otherwise than people do")
    let untold = read(("hel", nil), then: ("hello", nil)).field
    expect(untold.value == "hello" && untold.caret == nil && untold.beforeCaret == nil, "a field that doesn't say where the caret is")
    expectEqual(read(("hello", 3), then: ("hello", 99)).field.caret, nil)
    // Too much to read, or no words: only what is before the caret.
    let long = String(repeating: "word ", count: 5000)
    let (part, asked) = read((long, 100), then: (long, 100))
    expect(part.value == nil && part.beforeCaret?.count == 60 && asked == ["caret", "40..<100"], "\(asked)")
    expectEqual(read(("hello", 3), then: ("hello", 3), tellsWords: false).field.beforeCaret, "hel")
    // It turns out to be too long only with the words.
    var sudden = TaughtField(id: 1, isText: true)
    sudden.read { FieldWords(count: nil, caret: nil, words: $0 ? long + "the end" : nil) } part: { _ in nil }
    expect(sudden.value == nil && sudden.beforeCaret?.hasSuffix("word the end") == true && sudden.beforeCaret?.count == 60)
    // An input method.
    for (unsettled, isComposing) in [(nil, nil), (0, false), (2, true)] as [(Int?, Bool?)] {
        var composing = TaughtField(id: 1, isText: true)
        composing.read { FieldWords(count: 2, caret: 2, unsettled: unsettled, words: $0 ? "にほ" : nil) } part: { _ in nil }
        expectEqual(composing.isComposing, isComposing)
    }
    // A letter typed since the caret was asked for would otherwise be lost: what a number put in groups came to in such an app.
    var burst = TypingBurst()
    for (index, digit) in "4111111111111111".enumerated() {
        press(String(digit), &burst)
        guard [4, 15, 16].contains(index + 1) else { continue }
        func grouped(_ count: Int) -> String { ["4111", "4111 1111 1111 11", "4111 1111 1111 1111"][count == 4 ? 0 : count == 15 ? 1 : 2] }
        let whole = grouped(index + 1)
        burst.take(read((String(whole.dropLast()), whole.count - 1), then: (whole, whole.count)).field, typedThen: burst.typed, keysThen: burst.keys)
    }
    expect([.notKept, .text("4111 1111 1111 1111", returns: 0), .text("4111111111111111", returns: 0)].contains(burst.outcome), "\(burst.outcome)")

    // The time was up before the app had said what else it is.
    expectEqual(ElementFacts().takesText(as: "AXTextField"), nil, "then it isn't known, rather than no text")
    expectEqual(ElementFacts(role: "AXTextField").takesText(as: "AXTextField"), true)
    expectEqual(ElementFacts(role: "AXButton").takesText(as: "AXButton"), false)
    expectEqual(ElementFacts(role: "AXWebArea").takesText(as: "AXWebArea"), false)
    expectEqual(ElementFacts(role: "AXWebArea", isEditablePage: true).takesText(as: "AXWebArea"), true)
}
