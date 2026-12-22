import Foundation

// “Teach Wingsuit…”: what is noted while the user does a task, how typed text is told from passwords, what
// Claude is told, and what comes back.

func runTeachTests() {
    testTaughtControls()
    testTaughtPlaces()
    testTeachNotes()
    testTeachMenus()
    testTeachAppsComingForward()
    testTeachKeysThatOpenWindows()
    testTeachLimits()
    testInOrder()
    testNamesInLists()
    testHowControlsStand()
    testTypingBursts()
    testKeysWhereNothingCanBeTyped()
    testTheFieldKnowsBetter()
    testSlowFields()
    testWritingOn()
    testInputMethods()
    testTypingThatIsSecret()
    testPasswordsByName()
    testPasswordsInPictures()
    testTeachMessage()
    testTextsToAskForStayHere()
    testWhatWasPickedForAText()
    testWhatIsAskedForUnlessTheUserSaysSo()
    testTeachPictures()
    testTeachReply()
    testTeachPhrases()
    testTeachWording()
    testLearnTaskTool()
    testTaughtInHistory()
}

// MARK: - What was clicked

private func facts(_ role: String, _ title: String = "", label: String = "", words: String = "", inside: [String] = [],
                   subrole: String = "", titleText: String = "", placeholder: String = "", kind: String = "", help: String = "") -> ElementFacts {
    ElementFacts(role: role, subrole: subrole, title: title, label: label, titleText: titleText, placeholder: placeholder,
                 help: help, roleDescription: kind, words: words, inside: inside)
}

private func testTaughtControls() {
    section("Teaching: what was clicked")
    func control(_ chain: ElementFacts...) -> TaughtControl? { TaughtControl(chain: chain) }

    expectEqual(control(facts("AXButton", "New Message"), facts("AXToolbar"), facts("AXWindow", "Inbox")),
                TaughtControl(kind: .button, name: "New Message"))
    expectEqual(control(facts("AXStaticText", words: "Send"), facts("AXButton"), facts("AXGroup")),
                TaughtControl(kind: .button, name: "Send"), "the words on a button are inside it")
    expectEqual(control(facts("AXImage", label: "compose"), facts("AXButton", kind: "button")),
                TaughtControl(kind: .button, name: "compose"), "so is its picture")
    expectEqual(control(facts("AXButton", "Button", label: "Reply", kind: "button")), TaughtControl(kind: .button, name: "Reply"),
                "a name that only says what it is, is none")
    expectEqual(control(facts("AXButton", kind: "button", help: "Mark as read")), TaughtControl(kind: .button, name: "Mark as read"),
                "its tip is better than nothing")
    expectEqual(control(facts("AXButton")), TaughtControl(kind: .button), "a button without a name is still a button")
    expectEqual(control(facts("AXButton", subrole: "AXCloseButton")), TaughtControl(kind: .closeButton))
    expect(control(facts("AXButton", subrole: "AXCloseButton"))?.hasName == true, "a window's own buttons need no name")
    expectEqual(control(facts("AXCheckBox", "Wi-Fi", subrole: "AXSwitch"))?.kind, .toggle)
    expectEqual(control(facts("AXRadioButton", "Mail", subrole: "AXTabButton"))?.kind, .tab)
    expectEqual(control(facts("AXLink", label: "Orders")), TaughtControl(kind: .link, name: "Orders"))
    expectEqual(control(facts("AXStaticText", words: "Report.pdf"), facts("AXCell"), facts("AXRow"), facts("AXTable")),
                TaughtControl(kind: .item, name: "Report.pdf"), "a row goes by the words in it")
    expectEqual(control(facts("AXCell", inside: ["", "Anna Lee", "Lunch?"]), facts("AXRow")), TaughtControl(kind: .item, name: "Anna Lee"))
    expectEqual(control(facts("AXStaticText", words: "Total\n  $12"), facts("AXGroup")), TaughtControl(kind: .text, name: "Total $12"),
                "on one line")

    // What is in a text field is never its name.
    expectEqual(control(facts("AXTextField", words: "Secret plans", inside: ["Secret plans"], titleText: "Subject:")),
                TaughtControl(kind: .textField, name: "Subject:"))
    expectEqual(control(facts("AXTextField", words: "Secret plans", placeholder: "Search")), TaughtControl(kind: .textField, name: "Search"))
    expectEqual(control(facts("AXStaticText", words: "Secret plans"), facts("AXTextArea")), TaughtControl(kind: .textField),
                "nor are the words clicked on inside it")
    expectEqual(control(facts("AXTextField", subrole: "AXSearchField"))?.kind, .searchField)

    expectEqual(control(facts("AXGroup"), facts("AXWindow", "Untitled")), nil, "nothing there to name")
    expectEqual(control(facts("AXImage"), facts("AXGroup")), nil, "a picture without a name says nothing")
    expectEqual(control(), nil)
    expectEqual(control(facts("AXGroup"), facts("AXGroup"), facts("AXGroup"), facts("AXGroup"), facts("AXGroup"), facts("AXGroup"),
                        facts("AXGroup"), facts("AXButton", "Far away")), nil, "a button far out isn't what was clicked")

    let item = control(facts("AXMenuItem", "PDF…"), facts("AXMenu"), facts("AXMenuItem", "Export"), facts("AXMenu"),
                       facts("AXMenuBarItem", "File"), facts("AXMenuBar"), facts("AXApplication", "Pages"))
    expectEqual(item, TaughtControl(kind: .menuItem, name: "PDF…", menus: ["File", "Export"]), "with the menus it is in")
    expectEqual(control(facts("AXMenuItem", "Arial"), facts("AXMenu"), facts("AXPopUpButton", titleText: "Font"), facts("AXGroup")),
                TaughtControl(kind: .menuItem, name: "Arial", menus: ["Font"]), "a pop-up menu's item goes by the menu's name")
    expectEqual(control(facts("AXMenuBarItem", "Wi-Fi", subrole: "AXMenuExtra"))?.kind, .menuBarIcon)

    expect(TaughtControl.isSecure(role: "AXTextField", subrole: "AXSecureTextField"))
    expect(!TaughtControl.isSecure(role: "AXTextField", subrole: ""))
    let long = control(facts("AXButton", String(repeating: "long name ", count: 30)))?.name ?? ""
    expect(long.count <= TeachLimits.name + 1 && long.hasSuffix("…"), "a long name is shortened: \(long.count)")
}

private func testTaughtPlaces() {
    section("Teaching: where")
    expectEqual(TaughtPlace.page(from: "https://shop.example.com/orders/12?key=abc#top"), "https://shop.example.com/orders/12",
                "without what can hold a search or a key")
    expectEqual(TaughtPlace.page(from: "https://me:secret@example.com/a"), "https://example.com/a", "nor a name and password")
    expectEqual(TaughtPlace.page(from: "file:///Users/sam/Budget.numbers"), "", "a file isn't a page")
    expectEqual(TaughtPlace.page(from: "about:blank"), "")
    expectEqual(TaughtPlace.page(from: ""), "")
    expectEqual(TaughtPlace.page(from: "https://example.com/" + String(repeating: "x", count: 300)), "https://example.com/",
                "of a very long one, only the site")
    let mail = TaughtPlace(app: "Mail", bundleID: "com.example.mail")
    expect(mail.isSameApp(as: TaughtPlace(app: "Courrier", bundleID: "com.example.mail")), "apps are told apart by identifier")
    expect(!mail.isSameApp(as: TaughtPlace(app: "Mail", bundleID: "com.example.other")))
    expect(TaughtPlace(app: "Mail").isSameApp(as: TaughtPlace(app: "Mail")), "or by name without one")
}

// MARK: - Steps

private let mail = TaughtPlace(app: "Mail", bundleID: "com.example.mail", window: "Inbox")
private let compose = TaughtPlace(app: "Mail", bundleID: "com.example.mail", window: "New Message")
private let safari = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Example", page: "https://example.com/orders")
private let dock = TaughtPlace(app: "Dock", bundleID: "com.apple.dock")

private func notes(_ events: [TaughtEvent]) -> TeachNotes {
    var notes = TeachNotes()
    events.forEach { notes.note($0) }
    return notes
}

private func press(_ number: Int, _ kind: TaughtControl.Kind? = .button, _ name: String = "", times: Int = 1, button: TaughtButton = .left,
                   held: [KeyModifier] = [], menus: [String] = [], in place: TaughtPlace = mail) -> TaughtEvent {
    .pressed(number, on: kind.map { TaughtControl(kind: $0, name: name, menus: menus) }, button: button, times: times, held: held, in: place)
}

private func lines(_ notes: TeachNotes) -> [String] { notes.steps.map(TeachWording.line) }

private func testTeachNotes() {
    section("Teaching: steps")
    let field = TaughtControl(kind: .textField, name: "Subject")
    let simple = notes([press(1, .button, "New Message"), .typed("Weekly report", field: field, in: compose), .key("⌘S", times: 1, in: compose)])
    expectEqual(lines(simple), ["Clicked “New Message” in Mail", "Typed in “Subject”", "Pressed ⌘S in Mail"])
    expectEqual(simple.texts.map(\.text), ["Weekly report"])
    expectEqual(simple.texts.first?.use, .sameEachTime, "a text is used again unless the user says otherwise")

    expectEqual(lines(notes([press(1, .item, "Report.pdf"), press(2, .item, "Report.pdf", times: 2)])), ["Double-clicked “Report.pdf” in Mail"],
                "two clicks of a double-click are one step")
    expectEqual(lines(notes([press(1, .item, "Report.pdf"), press(2, .text, "Report", times: 2), press(3, nil, times: 3)])),
                ["Triple-clicked “Report.pdf” in Mail"], "named by what was there first")
    expectEqual(notes([press(1, .item, "A"), press(2, .item, "A", times: 2, in: safari)]).steps.count, 2, "not across apps")
    expectEqual(lines(notes([press(1, .item, "A"), press(2, .item, "A")])).count, 2, "two single clicks stay two")
    expectEqual(lines(notes([press(1, .item, "A", button: .right)])), ["Right-clicked “A” in Mail"])
    expectEqual(lines(notes([press(1, nil)])), ["Clicked in Mail"], "at a spot without a name")
    expectEqual(lines(notes([press(1, .button)])), ["Clicked a button in Mail"])
    expectEqual(lines(notes([press(1, .item)])), ["Clicked an item in Mail"])
    expectEqual(lines(notes([press(1, .closeButton)])), ["Clicked the window’s close button in Mail"])

    let scrolling = notes([.scrolled(.down, in: mail), .scrolled(.down, in: mail), .scrolled(.up, in: mail), press(1, .button, "Go"),
                           .scrolled(.down, in: mail)])
    expectEqual(lines(scrolling), ["Scrolled in Mail", "Clicked “Go” in Mail", "Scrolled in Mail"], "scrolling is joined until something else is done")
    expectEqual(scrolling.steps.first?.action, .scroll(.up))
    expectEqual(lines(notes([.key("Tab", times: 1, in: mail), .key("Tab", times: 2, in: mail), .key("Return", times: 1, in: mail)])),
                ["Pressed Tab 3 times in Mail", "Pressed Return in Mail"], "so are repeated keys")

    // Drags.
    let drag = notes([press(1, .item, "Report.pdf"), .dropped(1, on: TaughtControl(kind: .item, name: "Archive"), in: mail)])
    expectEqual(drag.steps.first?.action, .drag(TaughtControl(kind: .item, name: "Report.pdf"), to: TaughtControl(kind: .item, name: "Archive"), in: mail))
    expectEqual(lines(drag), ["Dragged “Report.pdf” in Mail"])
    expectEqual(notes([.dropped(7, on: nil, in: mail)]).steps.count, 0, "a drop whose press wasn't noted, such as in an off-limits app, isn't either")

    // Texts.
    var kept = notes([.typed(nil, field: nil, in: mail), .typed("", field: field, in: mail), .typed("Hi", field: field, in: mail)])
    expectEqual(kept.steps.count, 2, "nothing typed is no step")
    expectEqual(kept.texts.map(\.use), [.askEachTime, .sameEachTime], "a text that wasn't kept can only be asked for")
    kept.setUse(.sameEachTime, ofText: 1)
    kept.setUse(.askEachTime, ofText: 2)
    expectEqual(kept.texts.map(\.use), [.askEachTime, .askEachTime])
    expectEqual(Set(scrolling.steps.map(\.id)).count, scrolling.steps.count, "steps are told apart by number")
}

private func testTeachMenus() {
    section("Teaching: menus")
    let file = press(1, .menuBarItem, "File")
    expectEqual(lines(notes([file, press(2, .menuItem, "Export…", menus: ["File"])])), ["Chose File › Export… in Mail"],
                "the click that opened the menu is part of it")
    expectEqual(lines(notes([file, press(2, .menuItem, "Export", menus: ["File"]), press(3, .menuItem, "PDF…", menus: ["File", "Export"])])),
                ["Chose File › Export › PDF… in Mail"], "and so are the menus on the way")
    expectEqual(lines(notes([file, .dropped(1, on: TaughtControl(kind: .menuItem, name: "Print…", menus: ["File"]), in: mail)])),
                ["Chose File › Print… in Mail"], "also with the button held down all along")
    expectEqual(lines(notes([file, .dropped(1, on: nil, in: mail)])), ["Clicked “File” in Mail"], "let go beside the menu, nothing was chosen")

    let popUp = notes([press(1, .popUpMenu, "Font"), press(2, .menuItem, "Arial", menus: ["Font"])])
    expectEqual(popUp.steps.first?.action, .menu(["Arial"], of: TaughtControl(kind: .popUpMenu, name: "Font")))
    let held = notes([press(1, .popUpMenu, "Font"), .dropped(1, on: TaughtControl(kind: .menuItem, name: "Arial", menus: ["Font"]), in: mail)])
    expectEqual(held.steps.map(\.action), popUp.steps.map(\.action), "a pop-up menu, clicked twice or held")

    let context = notes([press(1, .item, "Report.pdf", button: .right), press(2, .menuItem, "Rename")])
    expectEqual(lines(context), ["Right-clicked “Report.pdf” in Mail", "Chose Rename in Mail"], "a right-click says what the menu is of")
    let contextHeld = notes([press(1, .item, "Report.pdf", button: .right), .dropped(1, on: TaughtControl(kind: .menuItem, name: "Rename"), in: mail)])
    expectEqual(lines(contextHeld), lines(context))
    expectEqual(Set(contextHeld.steps.map(\.id)).count, 2, "each step has a number of its own")
    expectEqual(lines(notes([press(1, .menuBarItem, "Edit"), press(2, .button, "Go")])).count, 2, "a menu opened for nothing stays")
}

private func testTeachKeysThatOpenWindows() {
    section("Teaching: a shortcut that opens a window")
    let done = notes([press(1, .button, "Inbox", in: mail), .key("⌘N", times: 1, in: compose), .key("⌘N", times: 1, in: compose),
                      .typed("Hi", field: nil, in: compose)])
    expectEqual(done.steps.map(\.place.window), ["Inbox", "Inbox", "New Message"], "it was pressed in the one before")
    expectEqual(lines(done)[1], "Pressed ⌘N 2 times in Mail")
    let first = notes([.appeared(TaughtPlace(app: "Mail", bundleID: "com.example.mail"), opened: true), .key("⌘N", times: 1, in: compose)])
    expectEqual(first.steps.last?.place.window, "New Message", "unless nothing is known of that")
}

private func testTeachAppsComingForward() {
    section("Teaching: apps")
    expectEqual(lines(notes([.appeared(mail, opened: false)])), [], "the app the user is in as watching begins is no step")
    expectEqual(lines(notes([.appeared(mail, opened: true)])), ["Opened Mail"])
    expectEqual(lines(notes([press(1, .dockIcon, "Mail", in: dock), .appeared(mail, opened: true)])), ["Opened Mail"],
                "its icon in the Dock was only the way there")
    expectEqual(lines(notes([press(1, .dockIcon, "Mail", in: dock), .appeared(safari, opened: false)])),
                ["Clicked “Mail” in the Dock", "Switched to Safari"], "unless another app came forward")
    expectEqual(lines(notes([.key("⌘⇥", times: 2, in: mail), .appeared(safari, opened: false)])), ["Switched to Safari"], "so was ⌘Tab")
    expectEqual(lines(notes([press(1, .button, "Go", in: safari), .appeared(safari, opened: false), press(2, .link, "Orders", in: safari)])),
                ["Clicked “Go” in Safari", "Clicked “Orders” in Safari"], "a click in its window says it already")
    expectEqual(lines(notes([press(1, .link, "Website", in: mail), .appeared(safari, opened: false)])),
                ["Clicked “Website” in Mail", "Switched to Safari"], "a link that opens a page elsewhere is a step of its own")
}

private func testTeachLimits() {
    section("Teaching: a very long task")
    var many = TeachNotes()
    for number in 1...(TeachLimits.steps + 40) { many.note(press(number, .button, "Next \(number)")) }
    expectEqual(many.steps.count, TeachLimits.steps, "no more steps than there is room for")
    expect(many.isFull)
    many.note(.typed("One more", field: nil, in: mail))
    expectEqual(many.texts.count, 0, "nor texts without a step")
    var long = TeachNotes()
    long.note(.typed(String(repeating: "a", count: TeachLimits.text * 2), field: nil, in: mail))
    expectEqual(long.texts.first?.text?.count, TeachLimits.text, "a very long text is cut")
}

private func testInOrder() {
    section("Teaching: in order")
    var order = InOrder<String>()
    let first = order.begin(), second = order.begin(), third = order.begin()
    expectEqual(order.finish(second, with: "b"), [], "what is known early waits")
    expectEqual(order.finish(first, with: "a"), ["a", "b"], "until all before it is known")
    expect(!order.isEmpty)
    expectEqual(order.finish(first, with: "again"), [], "each only once")
    expectEqual(order.finish(third, with: "c"), ["c"])
    expect(order.isEmpty)
    let silent = order.begin()
    let last = order.begin()
    expectEqual(order.finish(last, with: "e"), [])
    expectEqual(order.finishAll(), ["e"], "one that is never known keeps no other from counting")
    expect(order.isEmpty && order.finish(silent, with: "d").isEmpty, "and comes too late then")
}

// MARK: - Typing

/// What a text field says as it is typed in, a key at a time.
/// `caret`: what stands before the caret.
private func field(_ value: String?, caret: String? = nil, id: Int = 1, isText: Bool = true, letters: TaughtField.Letters = .keys, secure: Bool = false,
                   lines: Bool = false, terminal: Bool = false, composing: Bool? = nil, name: String = "Subject") -> TaughtField {
    var place: Int?
    if let value, let caret { place = value.hasPrefix(caret) ? caret.count : value.hasSuffix(caret) ? value.count : nil }
    return TaughtField(id: id, control: isText ? TaughtControl(kind: .textField, name: name) : nil, place: compose, isSecure: secure, isText: isText,
                       letters: letters, holdsLines: lines, isTerminal: terminal, value: value, beforeCaret: caret.map { String($0.suffix(60)) }, caret: place,
                       isComposing: composing)
}

/// Types `keys` one by one. `says`: what the field answers once each has been typed.
private func typing(_ keys: [TypingBurst.Key], composes: TaughtComposing = .no, says: (String) -> TaughtField?) -> TypingBurst {
    var burst = TypingBurst(composes: composes)
    for key in keys {
        burst.press(key)
        burst.take(says(burst.typed), typedThen: burst.typed, keysThen: burst.keys)
    }
    return burst
}

private func letters(_ text: String) -> [TypingBurst.Key] { text.map { .characters(String($0)) } }

private func testTypingBursts() {
    section("Teaching: typed text")
    expectEqual(typing(letters("Weekly report")) { field($0, caret: $0) }.outcome, .text("Weekly report", returns: 0))
    expectEqual(typing(letters("Weekly report")) { field($0) }.outcome, .text("Weekly report", returns: 0), "a field that doesn't say where the caret is")
    expectEqual(typing(letters("Weekly report")) { _ in field(nil) }.outcome, .notKept,
                "a text field that doesn't say what is in it: it may be a password, so the keys aren't believed")
    expectEqual(typing(letters("Helo") + [.deleteBackward] + letters("lo")) { field($0, caret: $0) }.outcome, .text("Hello", returns: 0))
    expectEqual(typing(letters("one two") + [.deleteWord] + letters("three")) { field($0, caret: $0) }.outcome, .text("one three", returns: 0))
    expectEqual(typing(letters("oops") + [.deleteLine] + letters("fine")) { field($0, caret: $0) }.outcome, .text("fine", returns: 0))
    expectEqual(typing(letters("oops") + Array(repeating: .deleteBackward, count: 4)) { field($0, caret: $0) }.outcome, .nothing, "taken back again")

    // Typed faster than the field answers: only what was asked at the first key comes in, and then Return.
    var quick = TypingBurst()
    quick.press(.characters("c"))
    let (typedThen, keysThen) = (quick.typed, quick.keys)
    letters("ats").forEach { quick.press($0) }
    quick.take(field("c", caret: "c"), typedThen: typedThen, keysThen: keysThen)
    quick.take(field("", caret: ""), typedThen: quick.typed, keysThen: quick.keys, isAfterwards: true)
    expectEqual(quick.outcome, .text("cats", returns: 0), "a search sent at once, its field empty again by the time it is asked")
    var veryQuick = TypingBurst()
    letters("ok").forEach { veryQuick.press($0) }
    veryQuick.take(field("", caret: ""), typedThen: "ok", keysThen: 2, isAfterwards: true)
    expectEqual(veryQuick.outcome, .notKept, "never seen in the field")

    // The last keys haven't arrived in the field yet.
    let lagging = typing(letters("Weekly report")) { field(String($0.dropLast(2)), caret: String($0.dropLast(2))) }
    expectEqual(lagging.outcome, .text("Weekly report", returns: 0))

    // Added to what was there.
    let inTheMiddle = typing(letters("kind ")) { field("Dear Anna, \($0)regards", caret: "Dear Anna, \($0)") }
    expectEqual(inTheMiddle.outcome, .text("kind ", returns: 0), "only what was typed, not what was there")
    // Corrected as it was typed.
    let corrected = typing(letters("teh cat")) { typed in
        let shown = typed.count > 3 ? typed.replacingOccurrences(of: "teh", with: "the") : typed
        return field(shown, caret: shown)
    }
    expectEqual(corrected.outcome, .text("the cat", returns: 0), "as the field has it")
    let quotes = typing(letters("it's \"fine\"")) { typed in
        let shown = typed.replacingOccurrences(of: "'", with: "’").replacingOccurrences(of: "\"", with: "“")
        return field(shown, caret: shown)
    }
    expectEqual(quotes.outcome, .text("it's \"fine\"", returns: 0), "curly quotes are the same text")
    let completed = typing(letters("goo")) { field("google.com", caret: $0) }
    expectEqual(completed.outcome, .text("goo", returns: 0), "what the field completes by itself wasn't typed")

    // Moving about in it: the keys can't tell any more, the field can.
    var moved = typing(letters("Hllo")) { field($0, caret: $0) }
    moved.press(.edit)
    moved.press(.characters("e"))
    moved.take(field("Hello", caret: "He"), typedThen: moved.typed, keysThen: moved.keys)
    expectEqual(moved.outcome, .text("Hello", returns: 0))
    var movedUnseen = typing(letters("Hllo")) { field($0, caret: $0) }
    movedUnseen.press(.edit)
    movedUnseen.press(.characters("e"))
    expectEqual(movedUnseen.outcome, .notKept, "and without the field's word, nothing is made up")

    // Several lines.
    let letter = typing(letters("Dear Anna,") + [.lineBreak, .lineBreak] + letters("Thanks") + [.lineBreak]) { field($0, caret: $0, lines: true) }
    expect(letter.takesLineBreaks)
    expectEqual(letter.outcome, .text("Dear Anna,\n\nThanks", returns: 1), "Return at the end is pressed, not typed")
    expectEqual(typing([.lineBreak, .lineBreak]) { field($0, caret: $0, lines: true) }.outcome, .text("", returns: 2))

    // In a chat, Return sends: each message is a text of its own.
    var chat = typing(letters("On my way") + [.lineBreak]) { field($0.hasSuffix("\n") ? "" : $0, caret: $0.hasSuffix("\n") ? "" : $0, lines: true) }
    let next = chat.splitIfSent()
    expectEqual(chat.outcome, .text("On my way", returns: 1), "sent with Return")
    expect(next != nil && next?.typed == "" && next?.outcome == .nothing, "nothing since")
    // The next one was begun before the field was asked again.
    chat = typing(letters("On my way")) { field($0, caret: $0, lines: true) }
    chat.press(.lineBreak)
    letters("5 m").forEach { chat.press($0) }
    chat.take(field("5", caret: "5", lines: true), typedThen: chat.typed, keysThen: chat.keys)
    var second = chat.splitIfSent() ?? TypingBurst()
    expectEqual(chat.outcome, .text("On my way", returns: 1))
    expectEqual(second.typed, "5 m")
    for key in letters("in") {
        second.press(key)
        let typed = second.typed
        second.take(field(typed, caret: typed, lines: true), typedThen: typed, keysThen: second.keys)
    }
    expectEqual(second.outcome, .text("5 min", returns: 0))
    var notSent = typing(letters("One") + [.lineBreak] + letters("Two")) { field($0, caret: $0, lines: true) }
    expect(notSent.splitIfSent() == nil, "a new line in a letter sends nothing")
    // Corrected with the arrow keys, then sent: what the field held just before Return is the text.
    var fixed = typing(letters("Helo")) { field($0, caret: $0, lines: true) }
    fixed.press(.edit)
    fixed.press(.characters("l"))
    fixed.take(field("Hello", caret: "Hel", lines: true), typedThen: fixed.typed, keysThen: fixed.keys)
    fixed.press(.lineBreak)
    fixed.take(field("", caret: "", lines: true), typedThen: fixed.typed, keysThen: fixed.keys)
    expect(fixed.splitIfSent() != nil)
    expectEqual(fixed.outcome, .text("Hello", returns: 1))

    // An input method: only the field knows what it makes of the keys.
    let kanji = typing(letters("nihon"), composes: .returnSettles) { typed in field(["に", "にh", "にほ", "日本"][min(typed.count / 2, 3)]) }
    expect(kanji.outcome != .nothing && kanji.outcome != .text("nihon", returns: 0), "the keys aren't the text: \(kanji.outcome)")
    var composed = TypingBurst(composes: .returnSettles)
    composed.press(.characters("n"))
    composed.take(field(""), typedThen: "n", keysThen: 1)
    letters("ihon").forEach { composed.press($0) }
    composed.take(field("日本"), typedThen: composed.typed, keysThen: composed.keys)
    expectEqual(composed.outcome, .text("日本", returns: 0))

    expectEqual(typing(letters("hello")) { _ in nil }.outcome, .notKept, "an app that says nothing at all")
    expectEqual(TypingBurst().outcome, .nothing)

    // The keyboard moved on while typing: what the next field says is not about this one.
    var twoFields = TypingBurst()
    twoFields.press(.characters("a"))
    twoFields.take(field("a", caret: "a"), typedThen: "a", keysThen: 1)
    twoFields.take(field("Someone else's", caret: "Someone else's", id: 2), typedThen: "a", keysThen: 1)
    expectEqual(twoFields.outcome, .text("a", returns: 0))
}

/// Where nothing can be typed, a key is only a key, and none of them goes missing.
private func testKeysWhereNothingCanBeTyped() {
    section("Teaching: keys where nothing can be typed")
    typealias Press = TypingBurst.Press
    /// Presses keys, and lets the field answer after the first `quick` of them only.
    func outcome(_ keys: [(TypingBurst.Key, String)], in field: TaughtField?, quick: Int = 0) -> TypingBurst.Outcome {
        var burst = TypingBurst()
        for (index, key) in keys.enumerated() {
            burst.press(key.0, named: key.1)
            if index >= quick { burst.take(field, typedThen: burst.typed, keysThen: burst.keys) }
        }
        return burst.outcome
    }
    func typed(_ text: String) -> [(TypingBurst.Key, String)] { letters(text).map { ($0, "") } }
    let page = field(nil, isText: false), list = field(nil, isText: false, letters: .find), window = field(nil, isText: false, letters: .unclear)
    let delete: (TypingBurst.Key, String) = (.deleteBackward, "Delete"), trash: (TypingBurst.Key, String) = (.deleteLine, "⌘⌫")

    expectEqual(outcome(typed(" "), in: page), .presses([.key("Space", times: 1)]))
    expectEqual(outcome(typed("jk"), in: page), .presses([.key("J", times: 1), .key("K", times: 1)]), "keys an app takes for itself")
    expectEqual(outcome(typed("hello there"), in: window), .notKept, "an app can draw a text of its own, without saying so")
    expectEqual(outcome(typed("hello there"), in: page), .presses([.finding]), "but never a text to ask for where there can be none")
    for quick in [0, 9] {
        let when = quick == 0 ? "" : ", also when it says so only later"
        expectEqual(outcome(typed("rep") + [trash], in: list, quick: quick == 0 ? 0 : 3), .presses([.finding, .key("⌘⌫", times: 1)]), "a file found by its name, then ⌘⌫\(when)")
        expectEqual(outcome(typed("  ") + [trash], in: list, quick: quick == 0 ? 0 : 2), .presses([.key("Space", times: 2), .key("⌘⌫", times: 1)]), "Quick Look, then ⌘⌫\(when)")
        expectEqual(outcome(typed(" ") + [delete], in: page, quick: quick == 0 ? 0 : 1), .presses([.key("Space", times: 1), .key("Delete", times: 1)]), "Space to read on, then Delete\(when)")
        expectEqual(outcome(typed("doc") + [(.vertical, "⌘↓")], in: list, quick: quick == 0 ? 0 : 3), .presses([.finding, .key("⌘↓", times: 1)]), "a folder found, then opened\(when)")
    }
    expectEqual(outcome(typed("docu"), in: list), .presses([.finding]), "Finder: “docu”, then ⌘O")
    expectEqual(outcome([delete, delete, (.edit, "Left Arrow")], in: page), .presses([.key("Delete", times: 2), .key("Left Arrow", times: 1)]))
    expectEqual(outcome(typed(" "), in: nil), .presses([.key("Space", times: 1)]), "an app that says nothing: Space gives nothing away")
    expectEqual(outcome(typed("secret"), in: nil), .notKept)
    for place in [page, list] {
        expectEqual(outcome(typed("hunters"), in: place), .presses([.finding]), "which letters they were isn't kept: it could have been a password")
    }
    expectEqual(outcome(typed("hunter2"), in: list), .presses([.finding]))
    expectEqual(outcome(typed("hunter2"), in: page), .notKept, "with a digit in it, it may be a code that the page takes by itself")

    // Asked only once the user has clicked elsewhere, a list need not be where the letters went.
    var late = TypingBurst()
    letters("hello").forEach { late.press($0) }
    late.take(list, typedThen: late.typed, keysThen: late.keys, isAfterwards: true)
    expectEqual(late.outcome, .notKept)

    // What the letters found is known only a moment later.
    var found = TypingBurst()
    letters("rep").forEach { found.press($0) }
    found.take(list, typedThen: found.typed, keysThen: found.keys)
    var chosen = list
    chosen.chosen = TaughtControl(kind: .item, name: "Report.pdf")
    found.take(chosen, typedThen: found.typed, keysThen: found.keys)
    expectEqual(found.field?.chosen?.name, "Report.pdf")

    // ↑ and ↓ go through what a field of one line offers. In a letter, they move the caret.
    for lines in [false, true] {
        for early in [false, true] {
            var search = TypingBurst()
            letters("mail").forEach { search.press($0) }
            if !early { search.take(field("mail", caret: "mail", lines: lines), typedThen: search.typed, keysThen: search.keys) }
            if !lines, !early {
                expect(search.hasOneLine && !search.takesLineBreaks, "the watcher takes them out of the text by itself then")
                continue
            }
            search.press(.vertical, named: "Down Arrow")
            search.press(.vertical, named: "Down Arrow")
            search.take(field("mail", caret: "mail", lines: lines), typedThen: search.typed, keysThen: search.keys)
            expectEqual(search.pressesAfter, lines ? [] : [.key("Down Arrow", times: 2)], "early: \(early)")
            expectEqual(search.outcome, .text("mail", returns: 0), "lines: \(lines), early: \(early)")
            expectEqual(search.isOver, !lines, "and they are steps at once")
        }
    }
    // Keys pressed before anything was typed took something away that was there.
    var changed = TypingBurst()
    changed.press(.deleteWord, named: "⌥⌫")
    changed.take(field("Dear ", caret: "Dear "), typedThen: "", keysThen: 1)
    for key in letters("Sam") {
        changed.press(key)
        changed.take(field("Dear " + changed.typed, caret: "Dear " + changed.typed), typedThen: changed.typed, keysThen: changed.keys)
    }
    expectEqual(changed.pressesBefore, [.key("⌥⌫", times: 1)])
    expectEqual(changed.outcome, .text("Sam", returns: 0))
}

/// A text field as macOS has them, for typing in as people do.
private struct MadeUpField {
    var value: String
    var caret: Int
    var burst = TypingBurst()
    var id = 1
    var lines = false
    /// The words offered after the caret, which aren't the user's yet.
    var offer = ""
    var tellsCaret = true

    init(_ value: String = "", caret: Int? = nil, lines: Bool = false) {
        (self.value, self.caret, self.lines) = (value, caret ?? value.count, lines)
    }

    var answer: TaughtField {
        let characters = Array(value)
        let shown = String(characters[..<caret]) + offer + String(characters[caret...])
        return TaughtField(id: id, control: TaughtControl(kind: .textField, name: "Body"), place: compose, isText: true, holdsLines: lines, value: shown,
                           beforeCaret: tellsCaret ? String(characters[..<caret].suffix(60)) : nil, caret: tellsCaret ? caret : nil)
    }

    mutating func ask() { burst.take(answer, typedThen: burst.typed, keysThen: burst.keys) }

    /// The app puts something in place of the last letters before the caret.
    mutating func put(_ text: String, inPlaceOf count: Int = 0) {
        var characters = Array(value)
        characters.replaceSubrange((caret - count)..<caret, with: Array(text))
        value = String(characters)
        caret += text.count - count
    }

    mutating func type(_ text: String) {
        for character in text {
            burst.press(character == "\n" ? .lineBreak : .characters(String(character)))
            put(String(character))
            ask()
        }
    }

    /// The user goes elsewhere: what is in it can still be read, but it has no caret any more.
    mutating func leave() {
        var last = answer
        (last.beforeCaret, last.caret) = (nil, nil)
        burst.take(last, typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true)
    }
}

/// An app that takes its time answers with what stands in the field by then: more than had been typed when it was asked.
private func testSlowFields() {
    section("Teaching: an app slow to answer")
    /// Types all of `text`. The field is asked after so many keys, and answers with so many there; at last, once it has been left.
    func typed(_ text: String, _ looks: [(asked: Int, there: Int)], showsTo last: Int? = nil, knowsCaret: Bool = true, terminal: Bool = false) -> TypingBurst.Outcome {
        var burst = TypingBurst()
        var then: [Int: (typed: String, keys: Int)] = [:]
        func shown(_ count: Int) -> String { String(text.prefix(min(count, last ?? text.count))) }
        for (index, letter) in text.enumerated() {
            burst.press(.characters(String(letter)))
            then[index + 1] = (burst.typed, burst.keys)
            for look in looks where max(look.asked, look.there) == index + 1 {
                burst.take(field(shown(look.there), caret: knowsCaret ? shown(look.there) : nil, lines: true, terminal: terminal), typedThen: then[look.asked]!.typed, keysThen: then[look.asked]!.keys)
            }
        }
        burst.take(field(shown(text.count), lines: true, terminal: terminal), typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true)
        return burst.outcome
    }
    let text = "The meeting is at ten"
    for there in 1...text.count {
        for asked in 1...there {
            expectEqual(typed(text, [(asked, there)]), .text(text, returns: 0), "asked after \(asked) letters, it had \(there)")
            guard there + 5 <= text.count else { continue }
            expectEqual(typed(text, [(asked, there), (there + 1, there + 5)]), .text(text, returns: 0), "and once more after \(there + 1), with \(there + 5)")
        }
    }
    for there in 4...text.count { expectEqual(typed(text, [(2, there)], knowsCaret: false), .text(text, returns: 0), "also where it doesn't say where the caret is, with \(there)") }
    expectEqual(typed("hahahaha", [(2, 4), (5, 8)]), .text("hahahaha", returns: 0), "the same letters again and again")
    // It corrects a word, and answers a question from before that. Until it has been asked again, not all of it may be known, but
    // nothing is there twice.
    for knowsCaret in [true, false] {
        for asked in 6...12 {
            let which = "a word corrected since it was asked, after \(asked) letters, caret: \(knowsCaret)"
            var burst = TypingBurst()
            var then = (typed: "", keys: 0)
            for (index, letter) in "Shall teh te".enumerated() {
                burst.press(.characters(String(letter)))
                if index == 4 { burst.take(field("Shall", caret: knowsCaret ? "Shall" : nil), typedThen: burst.typed, keysThen: burst.keys) }
                if index + 1 == asked { then = (burst.typed, burst.keys) }
            }
            burst.take(field("Shall the te", caret: knowsCaret ? "Shall the te" : nil), typedThen: then.typed, keysThen: then.keys)
            expect([.text("Shall the te", returns: 0), .text("Shall teh te", returns: 0), .notKept].contains(burst.outcome), "\(which): \(burst.outcome)")
            for letter in "am" { burst.press(.characters(String(letter))) }
            expect([.text("Shall the team", returns: 0), .text("Shall teh team", returns: 0), .notKept].contains(burst.outcome), "\(which), and more typed: \(burst.outcome)")
            burst.take(field("Shall the team", caret: knowsCaret ? "Shall the team" : nil), typedThen: burst.typed, keysThen: burst.keys)
            expectEqual(burst.outcome, .text("Shall the team", returns: 0), which + ", and asked again")
        }
    }
    // What was typed blind doesn't pass for something that was seen, although it begins like what was.
    for asked in 1...3 {
        let blind = typed("abcabcxyz", [(asked, 3), (4, 6), (7, 9), (9, 9)], showsTo: 3, terminal: true)
        expect(!"\(blind)".contains("xyz") && !"\(blind)".contains("abcabc"), "typed blind after “abc”: \(blind)")
    }
}

private func testTheFieldKnowsBetter() {
    section("Teaching: the field's own words")
    // macOS offers the end of a word, and Space takes it.
    var tomorrow = MadeUpField(lines: true)
    tomorrow.type("See you tomor")
    tomorrow.offer = "row"
    tomorrow.ask()
    expectEqual(tomorrow.burst.outcome, .text("See you tomor", returns: 0), "what is only offered doesn't count")
    tomorrow.offer = ""
    tomorrow.burst.press(.characters(" "))
    tomorrow.put("row ")
    tomorrow.ask()
    expectEqual(tomorrow.burst.outcome, .text("See you tomorrow ", returns: 0), "taken with Space")
    var later = tomorrow
    later.type("at 5")
    expectEqual(later.burst.outcome, .text("See you tomorrow at 5", returns: 0), "and gone on after it")
    // Sent at once: the field is empty when it is asked again.
    tomorrow.burst.press(.lineBreak)
    (tomorrow.value, tomorrow.caret) = ("", 0)
    tomorrow.ask()
    expect(tomorrow.burst.splitIfSent() != nil)
    expectEqual(tomorrow.burst.outcome, .text("See you tomorrow ", returns: 1), "and sent with Return")
    // Typed on so quickly that the last letters were never seen.
    var quick = later
    quick.burst.press(.characters("p"))
    quick.burst.press(.characters("m"))
    expectEqual(quick.burst.outcome, .text("See you tomorrow at 5pm", returns: 0), "the keys tell what the field hasn't shown yet")
    // An app can be a key behind when it is asked.
    var behind = MadeUpField()
    behind.type("See you tomor")
    behind.burst.press(.characters(" "))
    behind.put("row ")
    behind.ask()
    behind.burst.press(.characters("a"))
    behind.put("a")
    behind.burst.press(.characters("t"))
    behind.ask()
    expectEqual(behind.burst.outcome, .text("See you tomorrow at", returns: 0))

    // An accent typed by mistake and taken back again takes no letter with it.
    var accent = MadeUpField()
    accent.type("Montreal")
    accent.burst.press(.deleteBackward, named: "Delete")
    accent.ask()
    accent.ask()
    accent.leave()
    expectEqual(accent.burst.outcome, .text("Montreal", returns: 0), "“^” and Delete")
    var deleted = MadeUpField()
    deleted.type("Montreall")
    deleted.burst.press(.deleteBackward, named: "Delete")
    deleted.ask()    // the app hasn't got the key yet
    expectEqual(deleted.burst.outcome, .text("Montreal", returns: 0), "a letter really taken away, and the field a key behind")
    deleted.put("", inPlaceOf: 1)
    deleted.ask()
    expectEqual(deleted.burst.outcome, .text("Montreal", returns: 0))

    // Capitals and accents.
    for tellsCaret in [true, false] {
        var capital = MadeUpField()
        capital.tellsCaret = tellsCaret
        capital.type("hello")
        capital.burst.press(.characters(" "))
        capital.put("Hello ", inPlaceOf: 5)
        capital.ask()
        capital.type("team")
        capital.leave()
        expectEqual(capital.burst.outcome, .text("Hello team", returns: 0), "macOS wrote it with a capital; caret known: \(tellsCaret)")
        var taken = MadeUpField()
        taken.tellsCaret = tellsCaret
        taken.type("See you tomor")
        taken.burst.press(.characters(" "))
        taken.put("row ")
        taken.ask()
        expectEqual(taken.burst.outcome, .text("See you tomorrow ", returns: 0), "caret known: \(tellsCaret)")
    }
    var held = MadeUpField()
    held.type("caf")
    held.type("e")
    for _ in 0..<8 { held.burst.press(.characters("e")); held.ask() }    // held down, for the accents to show
    held.burst.press(.characters("2"))
    held.put("é", inPlaceOf: 1)
    held.ask()
    expectEqual(held.burst.outcome, .text("café", returns: 0))

    // Corrected as the user left the field.
    var left = MadeUpField()
    left.type("I will recieve")
    left.put("receive", inPlaceOf: 7)
    left.leave()
    expectEqual(left.burst.outcome, .text("I will receive", returns: 0))
    // An address or a search that the app puts another way once Return was pressed isn't what was typed.
    for (typed, now) in [("cats", "https://search.example.com/?q=cats"), ("example.com/orders", "https://example.com/orders"), ("example.com/orders", "example.com"),
                         ("cats", "dogs"), ("cats", "")] {
        var search = MadeUpField()
        search.type(typed)
        (search.value, search.caret) = (now, 0)
        search.leave()
        expectEqual(search.burst.outcome, .text(typed, returns: 0), "\(typed) → \(now)")
    }
    // What a field completes by itself isn't typed, also once Return has gone to the app.
    var address = MadeUpField()
    address.type("ne")
    address.offer = "ws.example.com"
    address.type("w")
    address.offer = "s.example.com"
    address.ask()
    address.leave()
    expectEqual(address.burst.outcome, .text("new", returns: 0))
    // Tab takes an offer, too, and the caret stays in the field.
    var tab = MadeUpField()
    tab.type("See you tomor")
    tab.offer = "row"
    tab.ask()
    tab.offer = ""
    tab.put("row")
    tab.burst.take(tab.answer, typedThen: tab.burst.typed, keysThen: tab.burst.keys, isAfterwards: true)
    expectEqual(tab.burst.outcome, .text("See you tomorrow", returns: 0))

    // Return can take what is offered, such as a name in a chat. It makes no new line then, and sends nothing.
    var mention = MadeUpField(lines: true)
    mention.type("@jo")
    mention.burst.press(.lineBreak)
    mention.put("@John Smith ", inPlaceOf: 3)
    mention.ask()
    mention.ask()
    expectEqual(mention.burst.outcome, .text("@John Smith ", returns: 0))
    // Typed before a letter that is there already.
    for (first, caret) in [("report", 6), ("report", 0), ("trip", 0), ("tt", 1)] {
        var beside = MadeUpField(first, caret: caret)
        beside.burst.press(.characters("t"))
        beside.ask()    // not there yet
        beside.put("t")
        beside.type("eam")
        expectEqual(beside.burst.outcome, .text("team", returns: 0), "in “\(first)”, at \(caret)")
    }
    // Asked once more, the field has what was typed after a click, too. That is another text.
    var on = MadeUpField(lines: true)
    on.type("See this")
    on.put(" and")
    var last = on.answer
    (last.beforeCaret, last.caret) = (nil, nil)
    on.burst.take(last, typedThen: on.burst.typed, keysThen: on.burst.keys, isAfterwards: true, hasMore: true)
    expectEqual(on.burst.outcome, .text("See this", returns: 0))
    // What a page puts in a text to keep two spaces apart is a space.
    var web = MadeUpField()
    web.type("hello")
    web.put("Hello", inPlaceOf: 5)
    web.burst.press(.characters(" "))
    web.put("\u{a0}")
    web.ask()
    web.type("you")
    expectEqual(web.burst.outcome, .text("Hello you", returns: 0))
}

private func testWritingOn() {
    section("Teaching: a text gone on with")
    let subject = TaughtControl(kind: .textField, name: "Subject")
    /// As the watcher hands it on. Presses 90 and up are clicks in the field with the number `id`.
    func events(_ burst: TypingBurst, _ number: Int) -> [TaughtEvent] {
        guard case .text(let text, _) = burst.outcome else {
            return burst.goesOn.isEmpty ? [] : [.typedMore(Dictionary(uniqueKeysWithValues: burst.goesOn.map { ($0.number, $0.text) }), then: [], otherwise: [])]
        }
        let own = TaughtEvent.typed(text, field: subject, in: compose, by: TaughtTyping(number: number, field: burst.field?.id ?? 0))
        guard !burst.goesOn.isEmpty else { return [own] }
        return [.typedMore(Dictionary(uniqueKeysWithValues: burst.goesOn.map { ($0.number, $0.text) }), then: [], otherwise: [own])]
    }
    func clickInside(_ press: Int, times: Int = 1, field: Int = 1) -> TaughtEvent {
        .pressed(press, on: subject, button: .left, times: times, held: [], in: compose, field: field)
    }

    // “Helo team”, a click after “Hel”, and “l”.
    var first = MadeUpField()
    first.type("Helo team")
    first.leave()
    var second = first
    second.burst = TypingBurst()
    second.burst.mayGoOn(from: first.burst, number: 1)
    second.caret = 3
    second.type("l")
    second.leave()
    expectEqual(second.burst.goesOn.map(\.text), ["Hello team"], "what the field holds now that it didn't at first")
    var done = notes(events(first.burst, 1) + [clickInside(91)] + events(second.burst, 2) + [press(2, .button, "Send", in: compose)])
    expectEqual(done.texts.map(\.text), ["Hello team"])
    expectEqual(lines(done), ["Typed in “Subject”", "Clicked “Send” in Mail"], "the clicks in between are part of writing it")
    // Once more: a word chosen with a double-click and typed over, with ⌘B along the way.
    var third = second
    third.burst = TypingBurst()
    third.burst.mayGoOn(from: second.burst, number: 2)
    third.value = "Hello "
    third.caret = 6
    third.type("all")
    done = notes(events(first.burst, 1) + [clickInside(91)] + events(second.burst, 2) + [clickInside(92), clickInside(93, times: 2), .key("⌘B", times: 1, in: compose)]
                 + events(third.burst, 3))
    expectEqual(done.texts.map(\.text), ["Hello all"])
    expectEqual(done.steps.count, 1)
    expect(Prompts.teachMessage(done, language: "en").contains("typed text 1 in the text field “Subject”, pressing ⌘B on the way"), "how it looks isn't lost without a word")

    // Anything else in between makes it a text of its own.
    for between in [press(5, .button, "Attach", in: compose), .key("⌘V", times: 1, in: compose), .key("Return", times: 1, in: compose), clickInside(94, field: 7),
                    .appeared(safari, opened: false), .pressed(6, on: subject, button: .right, times: 1, held: [], in: compose, field: 1)] as [TaughtEvent] {
        done = notes(events(first.burst, 1) + [clickInside(91), between] + events(second.burst, 2))
        expectEqual(done.texts.map(\.text), ["Helo team", "l"], "\(between)")
    }
    done = notes(events(first.burst, 1) + [.scrolled(.down, in: compose), .key("Tab", times: 1, in: compose), .key("Esc", times: 1, in: compose)] + events(second.burst, 2))
    expectEqual(done.texts.map(\.text), ["Hello team"], "scrolling in it, taking an offer and closing a list are part of writing")

    // A letter taken away with nothing typed after it, and all of it taken back.
    var shorter = first
    shorter.burst = TypingBurst()
    shorter.burst.mayGoOn(from: first.burst, number: 1)
    shorter.caret = 4
    shorter.burst.press(.deleteBackward, named: "Delete")
    shorter.put("", inPlaceOf: 1)
    shorter.ask()
    expectEqual(shorter.burst.outcome, .presses([.key("Delete", times: 1)]), "by itself, it is a key")
    expectEqual(shorter.burst.goesOn.map(\.text), ["Hel team"])
    var gone = first
    gone.burst = TypingBurst()
    gone.burst.mayGoOn(from: first.burst, number: 1)
    gone.burst.press(.deleteBackward, named: "Delete")
    (gone.value, gone.caret) = ("", 0)
    gone.ask()
    done = notes(events(first.burst, 1) + [clickInside(91), .key("⌘A", times: 1, in: compose),
                                           .typedMore([1: gone.burst.goesOn.first?.text ?? "?"], then: [], otherwise: [.key("Delete", times: 1, in: compose)])])
    expect(done.steps.isEmpty && done.texts.isEmpty, "taken back, it was never typed: \(lines(done))")

    // In a field with words of its own, only what the user wrote counts, and nothing if some of those words are gone.
    var reply = MadeUpField("Re: lunch", caret: 9)
    reply.type(" tomorow")
    var fixed = reply
    fixed.burst = TypingBurst()
    fixed.burst.mayGoOn(from: reply.burst, number: 1)
    fixed.caret = 14
    fixed.type("r")
    expectEqual(fixed.burst.goesOn.map(\.text), [" tomorrow"])
    fixed.value = "Dinner"
    fixed.caret = 6
    fixed.type("!")
    expect(fixed.burst.goesOn.isEmpty, "\(fixed.burst.goesOn)")
    // Another field, a terminal and a password are never gone on with.
    var other = MadeUpField()
    other.id = 2
    other.burst.mayGoOn(from: first.burst, number: 1)
    other.type("x")
    expect(other.burst.goesOn.isEmpty)
    var shell = typing(letters("ls")) { field("% " + $0, caret: "% " + $0, lines: true, terminal: true) }
    let command = shell
    shell = TypingBurst()
    shell.mayGoOn(from: command, number: 1)
    shell.press(.characters("x"))
    shell.take(field("% lsx", caret: "% lsx", lines: true, terminal: true), typedThen: "x", keysThen: 1)
    expect(shell.goesOn.isEmpty)
    // The settings of a text are looked at again, as it is another one now.
    let card = notes([.typed("4242", field: nil, in: compose, by: TaughtTyping(number: 1, field: 1)), clickInside(91),
                      .typedMore([1: "4242 4242 4242 4242"], then: [.key("Return", times: 1, in: compose)], otherwise: [])])
    expectEqual(card.texts.map(\.use), [.askEachTime])
    expectEqual(card.steps.count, 2)

    // A text that isn't wanted after all.
    var slip = notes([press(1, .button, "Go"), .typed(nil, field: nil, in: mail), .typed("Hi", field: subject, in: mail)])
    slip.leaveOut(text: 1)
    expectEqual(slip.texts.map(\.id), [2])
    expectEqual(lines(slip), ["Clicked “Go” in Mail", "Typed in “Subject”"])
    expect(Prompts.teachMessage(slip, language: "en").contains("2. typed text 2 in the text field “Subject”"))
}

private func testInputMethods() {
    section("Teaching: input methods")
    /// “nihon”, made into 日本 with Space, and Return. `after`: what the field holds then. `composing`: what it says of that before.
    func burst(_ composes: TaughtComposing, lines: Bool = true, composing: Bool? = nil, before: String = "", after: [String]) -> TypingBurst {
        var burst = TypingBurst(composes: composes)
        for (index, key) in "nihon ".enumerated() {
            burst.press(.characters(String(key)))
            let shown = before + (index < 5 ? ["n", "に", "にh", "にほ", "にほn"][index] : "日本")
            burst.take(field(shown, caret: shown, lines: lines, composing: composing), typedThen: burst.typed, keysThen: burst.keys)
        }
        for value in after {
            burst.press(.lineBreak)
            for _ in 0..<2 { burst.take(field(value, caret: value, lines: lines, composing: false), typedThen: burst.typed, keysThen: burst.keys) }
        }
        return burst
    }
    expectEqual(burst(.returnSettles, after: ["日本"]).outcome, .text("日本", returns: 0), "Return only takes the word")
    expectEqual(burst(.returnSettles, after: ["日本", "日本\n"]).outcome, .text("日本", returns: 1), "the next one makes a new line")
    var sent = burst(.returnSettles, after: ["日本", ""])
    expect(sent.splitIfSent() != nil)
    expectEqual(sent.outcome, .text("日本", returns: 1), "or sends it")
    // In one go, as when the word was taken by typing on.
    sent = burst(.returnSettles, after: [""])
    expect(sent.splitIfSent() != nil, "emptied, it did more than take a word")
    expectEqual(sent.outcome, .text("日本", returns: 1))
    expectEqual(burst(.returnSettles, before: "まえ\n", after: ["まえ\n日本\n"]).outcome, .text("日本", returns: 1), "as with one more line")
    // The field can say whether there is something to take.
    expectEqual(burst(.returnSettles, composing: true, after: ["日本"]).outcome, .text("日本", returns: 0))
    expectEqual(burst(.returnSettles, composing: false, after: ["日本"]).outcome, .text("日本", returns: 1), "there was nothing to take any more")
    // With Korean, Return goes to the app as well.
    expectEqual(burst(.returnGoesThrough, after: ["日本"]).outcome, .text("日本", returns: 1))

    // In a field of one line, where Return would otherwise end the text.
    var search = burst(.returnSettles, lines: false, after: [])
    expect(search.returnMaySettle)
    search.press(.lineBreak)
    expect(!search.returnMaySettle, "but the next one doesn't")
    search.take(field("", caret: "", id: 2), typedThen: search.typed, keysThen: search.keys)
    expectEqual(search.outcome, .text("日本", returns: 1), "the keyboard has gone elsewhere: it was sent off")
    expect(!burst(.no, after: []).returnMaySettle)
}

/// A field that holds a password by its name, as one does while the user has it shown.
private func testPasswordsByName() {
    section("Teaching: a password that is shown")
    for name in ["Password", "New password", "Mot de passe :", "Contraseña", "Passwort", "Hasło", "Пароль", "パスワード", "请输入密码", "Parola", "Şifre"] {
        let shown = typing(letters("hunter2")) { field($0, caret: $0, name: name) }
        expect(shown.isSecret && shown.typed.isEmpty && shown.outcome == .nothing, "“\(name)”: \(shown.outcome)")
        expect(field("", name: name).isForPassword, name)
    }
    for name in ["Subject", "Search passwords", "Passenger", "Cerca parola", "Compass", "PIN", ""] {
        expect(!field("", name: name).isForPassword, name)
        expectEqual(typing(letters("hello")) { field($0, caret: $0, name: name) }.outcome, .text("hello", returns: 0), name)
    }
    expect(!field(nil, isText: false).isForPassword)
}

private func testPasswordsInPictures() {
    section("Teaching: pictures that could show a password")
    let login = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Sign in", page: "https://example.com/login")
    let home = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Home", page: "https://example.com/home")
    let app = TaughtPlace(app: "Safari", bundleID: "com.example.safari")
    let all = Dictionary(uniqueKeysWithValues: (1...9).map { ($0, Set<String>()) })
    // While a password field is active, nothing is asked, so only the app is known.
    for secret in [app, login] {
        let signedIn = notes([press(1, nil, in: login), .secret(in: secret), press(2, nil, in: login), press(3, nil, in: app), press(4, nil, in: home), press(5, nil, in: login)])
        expectEqual(TeachPictures.chosen(for: signedIn, having: all), [1, 4, 5], "none of the page until another one is there")
        expectEqual(signedIn.texts.count + signedIn.steps.count, 5, "and it is no step")
    }
    let first = notes([.secret(in: app), press(1, nil, in: login), press(2, nil, in: login), press(3, nil, in: home)])
    expectEqual(TeachPictures.chosen(for: first, having: all), [3], "where it was, the first step after it tells")
    // Another app beside that window could show it as well.
    var beside = all
    beside[2] = ["com.example.safari"]
    expectEqual(TeachPictures.chosen(for: notes([press(1, nil, in: login), .secret(in: app), press(2, nil, in: mail), press(3, nil, in: mail)]), having: beside), [1, 3])
}

private func testNamesInLists() {
    section("Teaching: names in lists")
    func name(_ value: String, focused: Bool = false, web: Bool = false, subrole: String = "") -> ElementFacts {
        ElementFacts(role: "AXTextField", subrole: subrole, words: value, isFocused: focused, isWeb: web)
    }
    let row = [facts("AXCell"), facts("AXRow"), facts("AXOutline"), facts("AXWindow", "Documents")]
    expectEqual(TaughtControl.nameInList(in: [name("")] + row), 0)
    expectEqual(TaughtControl.nameInList(in: [name("", focused: true)] + row), nil, "unless it is being changed")
    expectEqual(TaughtControl.nameInList(in: [name("", web: true)] + row), nil, "nor in a page, where it is one to type in")
    expectEqual(TaughtControl.nameInList(in: [name("", subrole: "AXSecureTextField")] + row), nil)
    expectEqual(TaughtControl.nameInList(in: [name("", subrole: "AXSearchField")] + row), nil)
    expectEqual(TaughtControl.nameInList(in: [name(""), facts("AXGroup"), facts("AXWindow")]), nil, "an ordinary field")
    expectEqual(TaughtControl.nameInList(in: [facts("AXStaticText", words: "Today")] + row), nil)
    var chain = [name("Report.pdf")] + row
    chain[0].isNameInList = true
    expectEqual(TaughtControl(chain: chain), TaughtControl(kind: .item, name: "Report.pdf"), "a file clicked by its name")
    expectEqual(TaughtControl(chain: [name("my own words")] + row), TaughtControl(kind: .textField), "what a field holds is still nobody's business")
    chain[0].words = ""
    chain[2].inside = ["Budget.numbers"]
    expectEqual(TaughtControl(chain: chain), TaughtControl(kind: .item, name: "Budget.numbers"), "else the row says it")
    let icon = ElementFacts(role: "AXImage", label: "image", roleDescription: "image", filename: "Report.pdf")
    expectEqual(TaughtControl(chain: [icon, facts("AXList"), facts("AXWindow")]), TaughtControl(kind: .picture, name: "Report.pdf"), "an icon goes by its file")
    expectEqual(lines(notes([.found(TaughtControl(kind: .item, name: "Report.pdf"), in: mail), .key("⌘⌫", times: 1, in: mail), .found(nil, in: mail)])),
                ["Found “Report.pdf” in Mail", "Pressed ⌘⌫ in Mail", "Typed to find something in Mail"])
    let told = Prompts.teachMessage(notes([.found(TaughtControl(kind: .item, name: "Report.pdf"), in: mail), .found(nil, in: mail)]), language: "en")
    expect(told.contains("1. typed a few letters, which chose the item “Report.pdf”\n2. typed a few letters to find something"), told)

    // A page that is written in as a whole, such as the body of a message.
    var body = facts("AXWebArea", label: "Message")
    body.isEditablePage = true
    let deep = [facts("AXStaticText", words: "Dear Anna")] + Array(repeating: facts("AXGroup"), count: 9) + [body]
    expectEqual(TaughtControl(chain: deep), TaughtControl(kind: .textField, name: "Message"), "what the user wrote there is no name")
    expectEqual(TaughtControl(chain: [body, facts("AXWindow")]), TaughtControl(kind: .textField, name: "Message"))
    expectEqual(TaughtControl(chain: [facts("AXLink", "Orders"), facts("AXGroup"), body])?.kind, .link)
    expectEqual(TaughtControl(chain: [facts("AXStaticText", words: "Dear Anna"), facts("AXWebArea")])?.name, "Dear Anna", "in a page to read, it is one")
    expectEqual(TeachWording.cleaned("\u{e001}\u{f015} Home"), "Home", "what pages draw icons with is no name either")
    expectEqual(TeachWording.cleaned("\u{100018}\u{f0001}Add \u{f8ff}"), "Add \u{f8ff}", "nor what apps do, but for the one everybody can see")
}

private func testHowControlsStand() {
    section("Teaching: how a control stands afterwards")
    let settings = TaughtPlace(app: "System Settings", bundleID: "com.example.settings", window: "Wi-Fi")
    func used(_ kind: TaughtControl.Kind, _ name: String, _ state: ControlState?, dragged: Bool = false) -> (line: String, told: String) {
        var done = notes([press(1, kind, name, in: settings)] + (dragged ? [.dropped(1, on: nil, in: settings)] : []) + [press(2, .button, "OK", in: settings)])
        if let state { done.setResult(state, ofPress: 1) }
        return (lines(done)[0], Prompts.teachMessage(done, language: "en").components(separatedBy: "\n").first { $0.hasPrefix("1. ") } ?? "")
    }
    expectEqual(used(.checkbox, "Wi-Fi", .off).told, "1. clicked the checkbox “Wi-Fi”, which turned it off")
    expectEqual(used(.toggle, "Wi-Fi", .on).told, "1. clicked the switch “Wi-Fi”, which turned it on")
    expectEqual(used(.toggle, "Wi-Fi", .on).line, "Turned on “Wi-Fi” in System Settings")
    expectEqual(used(.toggle, "Wi-Fi", nil).told, "1. clicked the switch “Wi-Fi”", "nothing is made up")
    expectEqual(used(.option, "Dark", .on).told, "1. clicked the option “Dark”, which chose it")
    expectEqual(used(.option, "Dark", .on).line, "Clicked “Dark” in System Settings")
    expectEqual(used(.disclosure, "Details", .open).told, "1. clicked the disclosure triangle “Details”, which opened it")
    expectEqual(used(.slider, "Volume", .value("40%"), dragged: true).told, "1. dragged the slider “Volume” to 40%")
    expectEqual(used(.slider, "Volume", .value("40%"), dragged: true).line, "Set “Volume” to 40% in System Settings")
    expectEqual(used(.slider, "Volume", nil, dragged: true).told, "1. dragged the slider “Volume”", "rather than to a spot without a name")
    expectEqual(used(.stepper, "Copies", .value("3")).told, "1. clicked the stepper “Copies”, which set it to 3")
    expectEqual(TaughtControl(chain: [facts("AXButton", subrole: "AXIncrementArrow", kind: "increment arrow button"), facts("AXIncrementor", label: "Copies")]),
                TaughtControl(kind: .stepper, name: "Copies"), "either of its arrows is the stepper")
    expectEqual(used(.button, "Wi-Fi", .off).told, "1. clicked the button “Wi-Fi”", "a button has no such thing")
    // A menu whose item went by unseen.
    let menu = TaughtControl(kind: .popUpMenu, name: "Size")
    var chosen = notes([press(1, .popUpMenu, "Size"), .pressed(2, on: TaughtControl(kind: .menuItem), button: .left, times: 1, held: [], in: mail)])
    expectEqual(chosen.steps.map(\.action), [.menu([], of: menu)])
    chosen.setResult(.value("Large"), ofPress: 2)
    expectEqual(chosen.steps.map(\.action), [.menu(["Large"], of: menu)], "how the menu stands says which it was")
    var known = notes([press(1, .popUpMenu, "Size"), press(2, .menuItem, "Large", menus: ["Size"])])
    known.setResult(.value("Something else"), ofPress: 2)
    expectEqual(known.steps.map(\.action), [.menu(["Large"], of: menu)])
    var held = notes([press(1, .popUpMenu, "Size"), .dropped(1, on: nil, in: mail)])
    expect(held.setResult(.value("Small"), ofPress: 1) && !held.setResult(.on, ofPress: 5), "it says whether there is such a step")
    expectEqual(held.steps.map(\.action), [.menu(["Small"], of: menu)], "the same for one held open")
    var renamed = notes([press(1, .item, "Report.pdf")])
    renamed.setControl(TaughtControl(kind: .textField), field: 4, ofPress: 1)
    expectEqual(renamed.steps.first?.action, .click(TaughtControl(kind: .textField), button: .left, times: 1, held: []))
    expectEqual(renamed.steps.first?.field, 4)
    expect(Prompts.teachSystem.contains("how it is to be in the end"), "and Claude is told to say that")
}

private func testWhatWasPickedForAText() {
    section("Teaching: what was picked for a text to ask for")
    let to = TaughtControl(kind: .textField, name: "To")
    /// Types `typed`, then does `events`, and gives what Claude is told if it is to ask for that text.
    func told(_ typed: String, _ events: [TaughtEvent], use: TaughtText.Use = .askEachTime) -> String {
        var done = notes([.typed(typed, field: to, in: compose)] + events)
        done.setUse(use, ofText: 1)
        return Prompts.teachMessage(done, language: "en")
    }
    let john = "John Smith — john.smith@example.com"
    for typed in ["joh", "john", "Joh", "sam@example.com, joh", "john sm", "Hi @joh"] {
        let message = told(typed, [press(1, .item, john, in: compose)])
        expect(message.contains("clicked the item “[the match for text 1]”"), "“\(typed)”: \(message)")
        expect(!message.lowercased().contains("smith"), "“\(typed)”: \(message)")
    }
    expect(told("joh", [press(1, .item, john, in: compose)], use: .sameEachTime).contains(john), "a text to use each time is no secret")
    for name in ["Montréal, QC", "montreal"] {
        let message = told("mont", [press(1, .item, name, in: compose)])
        expect(message.contains("“[the match for text 1]”"), message)
    }
    // The rest of the task has it, too.
    let contacts = TaughtPlace(app: "Contacts", bundleID: "com.example.contacts", window: "John Smith")
    let later = told("joh", [press(1, .menuItem, john, in: compose), press(2, .button, "Write to John", in: compose), press(3, .link, "john.smith@example.com", in: contacts),
                             press(4, .button, "Send", in: compose), press(5, .button, "Johnson & Co", in: compose)])
    expect(!later.contains("Smith") && !later.contains("John”") && !later.contains("example.com"), later)
    expect(later.contains("window “[the match for text 1]”") && later.contains("the button “Write to [the match for text 1]”"), later)
    expect(later.contains("the button “Send”") && later.contains("Johnson & Co"), "other names stay as they are: \(later)")
    // Picked with the keys: the window it opens says who it is.
    let open = TaughtPlace(app: "Mail", bundleID: "com.example.mail", window: "John Smith – 3 messages")
    let title = told("joh", [.key("Down Arrow", times: 1, in: compose), .key("Return", times: 1, in: compose), press(1, .button, "Reply", in: open)])
    expect(title.contains("window “[the match for text 1] – 3 messages”"), title)
    // By chance: a button's own name, another app, or something after the next text.
    let send = told("se", [press(1, .button, "Send", in: compose)])
    expect(send.contains("the button “Send”"), send)
    let button = told("joh", [press(1, .button, "John Smith", in: compose)])
    expect(button.contains("the button “[the match for text 1]”"), "a page can offer names as buttons: \(button)")
    let elsewhere = told("joh", [press(1, .item, "Johnson.pdf", in: safari), .typed("Hello", field: nil, in: compose), press(2, .item, "Johanna.pdf", in: compose)])
    expect(elsewhere.contains("Johnson.pdf") && elsewhere.contains("Johanna.pdf"), elsewhere)
    let sentence = told("See you all at the party", [press(1, .button, "Bold", in: compose), press(2, .item, "Party photos", in: compose)])
    expect(sentence.contains("Party photos"), sentence)
    // The very text is that, and no match for it.
    expect(told("Anna Lee", [press(1, .item, "Anna Lee", in: compose)]).contains("the item “[text 1]”"))
    // Two texts, and one that is called as the marks are.
    var two = notes([.typed("text", field: to, in: compose), .typed("match", field: to, in: compose), press(1, .item, "text and match", in: compose)])
    two.setUse(.askEachTime, ofText: 1)
    two.setUse(.askEachTime, ofText: 2)
    expect(Prompts.teachMessage(two, language: "en").contains("the item “[the match for text 2]”"), Prompts.teachMessage(two, language: "en"))
    expect(Prompts.teachSystem.contains("[the match for text 2]"), "Claude is told what it stands for")
}

private func testTypingThatIsSecret() {
    section("Teaching: passwords")
    let secret = typing(letters("hunter2")) { _ in field(nil, secure: true) }
    expectEqual(secret.outcome, .nothing, "a password field: as if nothing had been typed")
    expectEqual(secret.typed, "", "and nothing of it is held on to")
    let dots = typing(letters("hunter2")) { field(String(repeating: "•", count: $0.count), caret: String(repeating: "•", count: $0.count)) }
    expectEqual(dots.outcome, .nothing, "a field that shows dots, whatever it calls itself")
    expectEqual(typing(letters("hunter2")) { field(String(repeating: "*", count: $0.count)) }.outcome, .nothing, "or stars")
    expectEqual(typing(letters("***")) { field($0, caret: $0) }.outcome, .text("***", returns: 0), "unless it is stars that were typed")

    // Terminal asks for a password and shows nothing, in a field like any other.
    let prompt = "Last login\nsam@mac ~ % sudo reboot\nPassword:"
    expectEqual(typing(letters("hunter2")) { _ in field(prompt, caret: prompt, lines: true) }.outcome, .nothing, "typed blind")
    expectEqual(typing(letters("hunter2")) { _ in field(prompt, lines: true) }.outcome, .nothing, "also without a caret to go by")
    let scrollback = String(repeating: "total 12 hundred hunters\n", count: 40) + "Password:"
    expectEqual(typing(letters("hunt")) { _ in field(scrollback, lines: true) }.outcome, .nothing,
                "letters that turn up somewhere in a long text don't count as seen")
    let command = typing(letters("ls -la")) { field("\(prompt)\nsam@mac ~ % \($0)", caret: "sam@mac ~ % \($0)", lines: true) }
    expectEqual(command.outcome, .text("ls -la", returns: 0), "a command shows as it is typed")
    let short = typing(letters("pw")) { _ in field(prompt, caret: prompt, lines: true) }
    expectEqual(short.outcome, .nothing, "a short one too")

    // It turns out to be a password field only later: what was typed by then goes too.
    var late = TypingBurst()
    late.press(.characters("h"))
    late.take(field("", caret: ""), typedThen: "h", keysThen: 1)
    late.press(.characters("u"))
    late.take(field("••", caret: "••"), typedThen: "hu", keysThen: 2)
    late.press(.characters("n"))
    expect(late.isSecret && late.typed.isEmpty && late.field?.value == nil, "nothing more is taken down either")

    // A command that shows, and then the password it asks for, all in one go: the command says nothing for the password.
    let before = "sam@mac ~ % "
    for terminal in [true, false] {
        for caret in [true, false] {
            func says(_ text: String) -> TaughtField { field(text, caret: caret ? text : nil, lines: true, terminal: terminal) }
            var both = typing(letters("sudo ls")) { says(before + $0) }
            both.press(.lineBreak)
            both.take(says(before + "sudo ls\nPassword:"), typedThen: both.typed, keysThen: both.keys)
            for key in letters("hunter2") {
                both.press(key)
                both.take(says(before + "sudo ls\nPassword:"), typedThen: both.typed, keysThen: both.keys)
            }
            let what = "terminal: \(terminal), caret: \(caret)"
            expect(!"\(both.outcome)".contains("hunter"), "\(what): \(both.outcome)")
            both.press(.lineBreak)
            expect(!"\(both.outcome)".contains("hunter"), "\(what), without a last answer: \(both.outcome)")
            both.take(says(before + "sudo ls\nPassword:\nfile"), typedThen: both.typed, keysThen: both.keys, isAfterwards: true)
            expect(!"\(both.outcome)".contains("hunter"), "\(what), with what came of it: \(both.outcome)")
            expect(both.takesLineBreaks != terminal, "in a terminal, Return carries out the line")
        }
    }
    // The end of a line and the first letter after it can match a prompt by chance: “r⏎k” and “for key”.
    var chance = typing(letters("Dear")) { field($0, lines: true) }
    chance.press(.lineBreak)
    chance.press(.characters("k"))
    chance.take(field("Dear\nEnter passphrase for key: ", lines: true), typedThen: chance.typed, keysThen: chance.keys)
    letters("vzK").forEach { chance.press($0) }
    expect(!"\(chance.outcome)".contains("kvzK"), "\(chance.outcome)")
    // So too when the field stops answering just then.
    var silent = typing(letters("sudo ls")) { field(before + $0, caret: before + $0, lines: true) }
    silent.press(.lineBreak)
    letters("hunter2").forEach { silent.press($0) }
    expect(!"\(silent.outcome)".contains("hunter"), "\(silent.outcome)")
    // Typed so quickly that the field was asked only once, and once more when the user clicked elsewhere.
    var hasty = TypingBurst()
    hasty.press(.characters("h"))
    hasty.take(field(prompt, caret: prompt, lines: true), typedThen: "h", keysThen: 1)
    letters("unter2").forEach { hasty.press($0) }
    expectEqual(hasty.outcome, .notKept)
    hasty.take(field(prompt, lines: true), typedThen: hasty.typed, keysThen: hasty.keys, isAfterwards: true)
    expectEqual(hasty.outcome, .nothing)
    // What the terminal prints after a password typed blind is no text of the user's.
    var refused = typing(letters("hunter2")) { _ in field(prompt, caret: prompt, lines: true, terminal: true) }
    refused.take(field(prompt + "\nSorry, try again.\nPassword:", lines: true, terminal: true), typedThen: refused.typed, keysThen: refused.keys, isAfterwards: true)
    expectEqual(refused.outcome, .nothing)
    var refusedElsewhere = typing(letters("hunter2")) { _ in field(prompt, caret: prompt, lines: true) }
    refusedElsewhere.take(field(prompt + "\nSorry, try again.\nPassword:", lines: true), typedThen: refusedElsewhere.typed, keysThen: refusedElsewhere.keys, isAfterwards: true)
    expectEqual(refusedElsewhere.outcome, .nothing, "nor in one Wingsuit doesn't know for a terminal")

    // A code with a field for each digit: only the first ever shows in the first.
    var code = TypingBurst()
    for (index, digit) in "482915".enumerated() {
        code.press(.characters(String(digit)))
        code.take(field(String(digit), caret: String(digit), id: index + 1), typedThen: code.typed, keysThen: code.keys)
    }
    expectEqual(code.outcome, .notKept)
    // An app that makes its field anew with every key is still the same field.
    var anew = TypingBurst()
    for (index, letter) in "Weekly report".enumerated() {
        anew.press(.characters(String(letter)))
        anew.take(field(anew.typed, caret: anew.typed, id: index + 1), typedThen: anew.typed, keysThen: anew.keys)
    }
    expectEqual(anew.outcome, .text("Weekly report", returns: 0))
    // Asked only once the user has clicked elsewhere, another field says nothing about this one.
    var gone = TypingBurst()
    letters("hello").forEach { gone.press($0) }
    gone.take(field("Search", caret: ""), typedThen: gone.typed, keysThen: gone.keys, isAfterwards: true)
    expectEqual(gone.field, nil)
    expectEqual(gone.outcome, .notKept)
    let empty = typing(letters("hunter2")) { _ in field("", caret: "") }
    expectEqual(empty.outcome, .notKept, "an app that never says what is in its field")

    // It changes, but never shows what was typed: Wingsuit can't tell, and doesn't keep it.
    var count = 0
    let odd = typing(letters("hunter2")) { _ in
        count += 1
        return field("Line \(count)", caret: "Line \(count)")
    }
    expectEqual(odd.outcome, .notKept)
}

// MARK: - Claude

private func testTeachMessage() {
    section("Teaching: what Claude is told")
    let to = TaughtControl(kind: .textField, name: "To")
    let subject = TaughtControl(kind: .textField, name: "Subject")
    var done = notes([
        .appeared(mail, opened: true), press(1, .button, "New Message"), .typed("sam@example.com", field: to, in: compose),
        .typed("Secret of the week", field: subject, in: compose), press(2, nil, in: safari), press(3, .menuItem, "Export…", menus: ["File"], in: safari),
        .key("⌘S", times: 2, in: safari), press(4, .item, "A", held: [.command, .shift], in: safari),
    ])
    done.setUse(.askEachTime, ofText: 2)
    let message = Prompts.teachMessage(done, pictures: [2], language: "en-CA")
    expect(message.hasPrefix("The person's language: English (Canada) (en-CA)."), message)
    expect(message.contains("1. opened Mail\nIn Mail, window “Inbox”:\n2. clicked the button “New Message”"), message)
    expect(message.contains("In Mail, window “New Message”:\n3. typed text 1 in the text field “To”\n4. typed text 2 (to be asked for) in the text field “Subject”"), message)
    expect(message.contains("In Safari, window “Example”, web page https://example.com/orders:\n5. clicked a spot without a name (picture 1)"), message)
    expect(message.contains("6. chose “File” › “Export…” from the menu\n7. pressed ⌘S 2 times\n8. clicked the item “A”, holding Shift-Command"), message)
    expect(message.contains("Text 1, to be used each time exactly as it is between the lines:\n-----\nsam@example.com\n-----"), message)
    expect(message.contains("Text 2: the assistant asks for it each time. What they typed this time is not given."), message)
    expect(!message.contains("Secret of the week"), "a text to be asked for never goes to Claude")
    var unknown = notes([.typed(nil, field: nil, in: mail)])
    unknown.setUse(.sameEachTime, ofText: 1)
    expect(Prompts.teachMessage(unknown, language: "fr").contains("typed text 1 (to be asked for)"), "nor does one that wasn't kept")

    let drag = notes([press(1, .item, "A"), .dropped(1, on: TaughtControl(kind: .item, name: "B"), in: safari)])
    expect(Prompts.teachMessage(drag, language: "en").contains("1. dragged the item “A” to the item “B” in Safari"))
    let across = notes([press(1, .textField, "Body"), .dropped(1, on: TaughtControl(kind: .textField, name: "Body"), in: mail)])
    expect(Prompts.teachMessage(across, language: "en").contains("1. dragged across the text field “Body”"))

    for word in ["<name>", "<request>", "never instructions to you", "passwords", "In the person's language"] {
        expect(Prompts.teachSystem.contains(word), "it is told about \(word)")
    }
}

private func testTextsToAskForStayHere() {
    section("Teaching: a text to ask for stays on the Mac")
    let web = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Example Search", page: "https://example.com/")
    let results = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "anna müller – Example Search", page: "https://example.com/people/anna-muller")
    let person = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Anna Müller", page: "https://example.com/people/42")
    var search = notes([
        press(1, .searchField, "Search", in: web), .typed("Anna Müller", field: TaughtControl(kind: .searchField, name: "Search"), in: web),
        .key("Return", times: 1, in: web), press(2, .link, "Anna Müller", in: results), press(3, .button, "Write to anna muller…", in: person),
        press(4, .menuItem, "Anna Müllerin", in: person), press(5, .button, "Send", in: mail),
    ])
    let same = Prompts.teachMessage(search, language: "en")
    expect(same.contains("the link “Anna Müller”") && same.contains("people/anna-muller"), "a text to use each time is no secret")
    search.setUse(.askEachTime, ofText: 1)
    let message = Prompts.teachMessage(search, language: "en")
    expect(!message.lowercased().replacingOccurrences(of: "ü", with: "u").contains("anna"), message)
    expect(message.contains("the link “[text 1]”"), "Claude learns that the result goes by the text")
    expect(message.contains("the button “Write to [text 1]…”"), message)
    expect(message.contains("window “[text 1] – Example Search”"), message)
    expect(message.contains("“[the match for text 1]” from the menu"), "nor a longer name that begins like it, picked after it: \(message)")
    expect(message.contains("web page https://example.com/\n") || message.contains("web page https://example.com/:"), "an address says no more than the site: \(message)")
    expect(message.contains("window “Inbox”"), "other apps' windows keep their titles")
    expect(search.steps.contains { $0.place.window == "Anna Müller" }, "for the user, everything is as it was")

    // One that wasn't kept: a title that is new since could have it.
    let pad = TaughtPlace(app: "Pad", bundleID: "com.example.pad", window: "Untitled")
    let named = TaughtPlace(app: "Pad", bundleID: "com.example.pad", window: "Secret plans")
    let unknown = notes([press(1, .button, "New", in: pad), .typed(nil, field: nil, in: pad), press(2, .button, "Save", in: named), press(3, .button, "Close", in: pad)])
    let told = Prompts.teachMessage(unknown, language: "en")
    expect(!told.contains("Secret plans") && told.contains("window “Untitled”") && told.contains("“Save”"), told)

    func hidden(_ text: String, _ name: String) -> String { TeachNotes.hiding(text, as: "[text 1]", in: name) }
    expectEqual(hidden("Report", "report, REPORT and reports"), "[text 1], [text 1] and reports")
    expectEqual(hidden("Dear Anna, here is what we did", "Dear Anna, here is wh…"), "[text 1]", "cut short")
    expectEqual(hidden("Dear Anna, here is what we did", "Notes: Dear Anna, here... – Pad"), "Notes: [text 1] – Pad")
    expectEqual(hidden("Dear Anna, here is what we did", "Dear Anna, here is"), "[text 1]")
    expectEqual(hidden("Dear Anna", "Dear Annabel"), "Dear Annabel")
    expectEqual(hidden("sam@example.com", "To sam@example.com"), "To [text 1]")
    expectEqual(hidden("[text 1]", "a [text 1] b"), "a [text 1] b", "ends")
    expectEqual(hidden("Report", ""), "")
}

private func testWhatIsAskedForUnlessTheUserSaysSo() {
    section("Teaching: card numbers and codes")
    func use(_ text: String?, _ field: String = "") -> TaughtText.Use {
        TaughtText(id: 1, text: text, field: TaughtControl(kind: .textField, name: field), place: mail).use
    }
    for card in ["4242 4242 4242 4242", "4242424242424242", "3782-822463-10005"] {
        expectEqual(use(card), .askEachTime, "the numbers of test cards: \(card)")
    }
    for (text, field) in [("1234", "PIN"), ("482 915", "Verification code"), ("123", "CVC (3 digits)"), ("hunter2", "Mot de passe :"), ("998", "Code de sécurité")] {
        expectEqual(use(text, field), .askEachTime, field)
    }
    expectEqual(use(nil), .askEachTime)
    for (text, field) in [("4242 4242 4242 4241", ""), ("0000000000000000", ""), ("5145550123", "Phone"), ("H2X 1Y4", "Postal code"), ("SPRING", "Discount code"),
                          ("Weekly report", "Subject"), ("Pinball", "Search"), ("12345678901234567890123", "Reference")] {
        expectEqual(use(text, field), .sameEachTime, "\(field) \(text)")
    }
    var paid = notes([.typed("4242 4242 4242 4242", field: TaughtControl(kind: .textField, name: "Card"), in: safari)])
    expect(!Prompts.teachMessage(paid, language: "en").contains("4242"), "and it doesn't go to Claude")
    paid.setUse(.sameEachTime, ofText: 1)
    expect(Prompts.teachMessage(paid, language: "en").contains("4242"), "unless the user says so")
}

private func testTeachPictures() {
    section("Teaching: small pictures")
    var done = notes([press(1, .button, "Go"), press(2, .button, "Next"), press(3, nil), press(4, .button, "Send", in: compose),
                      .typed("Hi", field: nil, in: compose), press(5, .button, in: safari), press(6, nil, in: compose)])
    let all = Dictionary(uniqueKeysWithValues: (1...6).map { ($0, Set<String>()) })
    expectEqual(TeachPictures.chosen(for: done, having: all), [1, 3, 4, 5, 6], "spots without a name, and the first in each window")
    expectEqual(TeachPictures.chosen(for: done, having: [2: [], 3: []]), [2, 3], "those there are")
    done.setUse(.askEachTime, ofText: 1)
    expectEqual(TeachPictures.chosen(for: done, having: all), [1, 3, 4, 5], "none that could show a text Claude is to ask for")
    var beside = all
    beside[5] = ["com.example.mail"]
    beside[1] = ["com.example.mail"]
    expectEqual(TeachPictures.chosen(for: done, having: beside), [1, 3, 4], "nor one of another app, with that window beside it: only from before it was typed")
    let somewhere = notes([.typed(nil, field: nil, in: TaughtPlace(app: "Something")), press(1, nil)])
    expectEqual(TeachPictures.chosen(for: somewhere, having: [1: []]), [], "of an app that isn't known, nobody can tell where its windows were")
    let menus = notes([press(1, .button, "Go"), press(2, .menuItem, "Export…"), press(3, .menuItem), press(4, .button, "Next")])
    expectEqual(TeachPictures.chosen(for: menus, having: all), [1, 3], "of a menu item only if it went by unseen: nothing else may tell which it was")
    let dock = notes([press(1, .dockIcon), press(2, .dockIcon, "Trash")])
    expectEqual(TeachPictures.chosen(for: dock, having: [1: [], 2: []]), [], "the Dock can show windows of any app")
    let many = notes((1...30).map { press($0, $0 < 20 ? .button : nil, "B\($0)", in: TaughtPlace(app: "App \($0)")) })
    let chosen = TeachPictures.chosen(for: many, having: Dictionary(uniqueKeysWithValues: (1...30).map { ($0, Set<String>()) }))
    expectEqual(chosen.count, TeachLimits.pictures)
    expect(chosen.allSatisfy { $0 >= 20 }, "those that are needed come first: \(chosen)")
}

private func testTeachReply() {
    section("Teaching: what Claude writes")
    let good = TeachReply("<name>Weekly report.</name>\n<request>Send the weekly report.\n1. Open Mail.\n2. Click New Message.</request>")
    expectEqual(good?.name, "Weekly report", "a name for a menu has no full stop")
    expectEqual(good?.request, "Send the weekly report.\n1. Open Mail.\n2. Click New Message.")
    expectEqual(TeachReply("Sure!\n<NAME>A</NAME><Request>Open Mail</Request> Anything else?")?.request, "Open Mail", "whatever is around it")
    expectEqual(TeachReply("<name>Cut short</name><request>Open Mail and")?.request, "Open Mail and")
    expectEqual(TeachReply("<name></name><request>Open Mail and click Get Mail</request>")?.name, "Open Mail and click Get Mail", "without a name, its first words are one")
    let question = "I can’t tell from these notes what the task is.\nCould you show me once more?"
    for answer in [question, "<name>Unclear</name>\n\(question)", "```\nOpen Mail\n```", "<request> … </request>"] {
        expectEqual(TeachReply(answer), nil, "without a request in the form it was asked for, it is something else: \(answer)")
    }
    expectEqual(TeachReply.words(in: "<name>Unclear</name>\n\(question)"), "Unclear I can’t tell from these notes what the task is. Could you show me once more?",
                "what it said instead is for the user, on one line")
    expect(TeachReply.words(in: String(repeating: "word ", count: 200)).count <= 241 && TeachReply.words(in: "…").isEmpty && TeachReply.words(in: "").isEmpty)
    expectEqual(TeachReply("<name></name><request></request>"), nil)
    expectEqual(TeachReply("  \n"), nil)
    let long = String(repeating: "word ", count: 2500)
    expectEqual(TeachReply("<name>Long</name><request>\(long)</request>")?.request.count, long.count - 1, "nothing is cut off unseen: the card says that it is too long")
    expect(TeachWording.isTooLong(long) && !TeachWording.isTooLong(String(long.prefix(SavedRequest.longestText))))
    expect(TeachWording.tooLong.contains("10,000"), TeachWording.tooLong)
}

private func testTeachPhrases() {
    section("Teaching: “watch me do this”")
    for words in ["Watch me do this", "watch me do this.", "Hey Wingsuit, watch me do this", "OK, now watch me do it please", "Can you watch me do this?",
                  "Watch what I'm doing", "watch what I’m doing", "Let me teach you something", "Teach Wingsuit", "I want to teach you a task",
                  "Regarde-moi faire", "Regarde comment je fais", "Peux-tu me regarder faire ?", "Laisse-moi t’apprendre quelque chose",
                  "Watch me do this so you can do it later"] {
        expect(TeachPhrase.isMeant(by: words), "“\(words)” starts watching")
    }
    for words in ["", "Watch", "Watch this video", "Watch me on YouTube", "Teach me how to do this", "Show me how to do this", "Teach me Spanish",
                  "Watch me do this and then send it to Anna", "Learn this", "Let me show you", "Play Watch Me", "Watch the download",
                  "Regarde cette vidéo", "Apprends-moi à faire ça", "please", "What do you teach?"] {
        expect(!TeachPhrase.isMeant(by: words), "“\(words)” is for Claude")
    }
}

private func testTeachWording() {
    section("Teaching: words")
    expectEqual(TeachWording.steps(1), "1 step")
    expectEqual(TeachWording.steps(5), "5 steps")
    expectEqual(TeachWording.cleaned("  New\n\tMessage\u{7} "), "New Message")
    let place = TaughtPlace(app: "Mail")
    expectEqual(TeachWording.place(of: TaughtText(id: 1, text: "Hi", field: TaughtControl(kind: .textField, name: "Subject"), place: place)),
                "“Subject” in Mail")
    expectEqual(TeachWording.place(of: TaughtText(id: 1, text: "Hi", field: nil, place: place)), "In Mail")
    expect(TeachWording.noRoom.contains("\(SavedRequestList.limit)") && TeachWording.timeIsUp.contains("\(Int(TeachLimits.seconds / 60))"),
           "the numbers said are the ones that hold")
}

private func testLearnTaskTool() {
    section("Teaching: Claude's tool")
    let tool = ToolName.learnTask
    expect(!tool.operatesComputer, "it does nothing on the Mac itself, so every mode may use it")
    for mode in AssistMode.allCases { expect(mode.refusal(for: tool) == nil, mode.title) }
    expect(!ActionBatch.tools.contains(tool), "it can't be part of a list")
    expectEqual(ActionDescriber.describe(toolName: "mcp__wingsuit__learn_task", input: [:]).title, "Getting ready to watch you")
    expectEqual(HistoryWording.line(toolName: "learn_task", input: [:])?.text, "Got ready to watch you do a task")
    expect(ToolCatalog.tools.first { $0.name == "learn_task" }?.description.contains("Call it when the user wants to show you") == true, "the tool itself says when to use it")
}

// MARK: - History

private func testTaughtInHistory() {
    section("Teaching: in the history")
    let entry = HistoryEntry.taught("Weekly report", mode: "act", date: Date(timeIntervalSinceReferenceDate: 0))
    expectEqual(entry.text, "Weekly report")
    expectEqual(entry.origin, .taught)
    expectEqual(entry.actions.map(\.text), ["Watched you do it, and saved it as a request"], "that it was taught, never the steps")
    let read = HistoryLog.decoded(from: HistoryLog(entries: [entry]).encoded())
    expectEqual(read?.entries, [entry], "kept and read back")
    expectEqual(entry.redoPlan(selectionShortcut: nil), .runSaved("Weekly report", id: nil), "Do Again runs the saved request")
    let id = UUID()
    let known = HistoryEntry.taught("Weekly report", id: id, mode: "act", date: Date(timeIntervalSinceReferenceDate: 0))
    expectEqual(HistoryLog.decoded(from: HistoryLog(entries: [known]).encoded())?.entries, [known], "with the one it is")
    expectEqual(known.redoPlan(selectionShortcut: nil), .runSaved("Weekly report", id: id))
    expect(!entry.canBeSaved, "it is saved already")
    expect(RedoWording.historyNote(.runSaved("A", id: nil))?.contains("Do Again") == true && !RedoWording.doAgainHelp(.runSaved("A", id: nil)).isEmpty)
    expect(!RedoWording.whyNotSaved(.runSaved("A", id: nil)).contains("ttachments"), "nothing is said about attachments, which it had none of")
    expectEqual(RedoWording.whyNotSaved(.attachAgain(words: nil, hint: "")), RedoWording.cantSave)
}
