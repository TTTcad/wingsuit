import CoreGraphics
import Foundation

// Unit tests for working in an app's window in the background: reading its controls, their numbers, and what a
// click, some text, a key or a turn of the wheel comes to without the pointer and the keyboard. The app is made up.

func runBackgroundTests() {
    testAppsThatRunCommands()
    testReadingAWindow()
    testNamesOfControls()
    testRowsAndWebPages()
    testWhatIsLeftOut()
    testNumbersOfControls()
    testClicksWithoutThePointer()
    testDoubleClicksWithoutThePointer()
    testSelectingWithoutThePointer()
    testSlidersWithoutThePointer()
    testCaretsWithoutThePointer()
    testTypingWithoutTheKeyboard()
    testReturnWithoutTheKeyboard()
    testScrollingWithoutTheWheel()
    testWordsAndLines()
    testShortcutsInMenus()
    testWhatIsNotDoneInTheBackground()
    testWhichWindowIsMeant()
    testAppEngines()
    testAskingForTheBackground()
    testPopUpMenus()
    testNamesOfApps()
    testWindowsOfAnApp()
    testWakingAnApp()
    testWordsInTheBackground()
    testBackgroundTools()
    testWindowInUse()
    testNamelessButtons()
    testSlowLooks()
    testRowsThatGoOn()
    testDialogsAndPalettes()
    testClicksOnWebPages()
    testFieldsOnWebPages()
    testPagesWithLongTables()
    testTypingWhereChromesEngineDraws()
    testWindowsOutOfSight()
    testSwitchesThatTellLate()
    testNothingIsSelectedInstead()
    testMenusLeftOpen()
}

private typealias Node = PracticeInterface.Node

private func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }
private func button(_ title: String, _ x: CGFloat = 20, _ y: CGFloat = 20) -> Node {
    Node("AXButton", "", title, frame(x, y, 80, 24)).set { $0.actions = [.press] }
}
private func words(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 60, _ height: CGFloat = 16) -> Node {
    Node("AXStaticText", "", text, frame(x, y, width, height))
}
private func field(_ title: String, _ text: String, _ x: CGFloat = 20, _ y: CGFloat = 60, _ width: CGFloat = 300) -> Node {
    Node("AXTextField", "", title, frame(x, y, width, 24)).set { $0.text = text; $0.actions = [.confirm] }
}
private func area(_ title: String, _ text: String, _ x: CGFloat = 20, _ y: CGFloat = 100) -> Node {
    Node("AXTextArea", "", title, frame(x, y, 400, 100)).set { $0.text = text }
}
private func window(_ children: [Node]) -> Node { Node("AXWindow", "AXStandardWindow", "Practice", frame(0, 0, 600, 400), children) }
private func row(_ name: String, _ y: CGFloat, _ more: [Node] = []) -> Node {
    // Its cell says whether it is selected as well, as those of a Mac's tables do.
    let cell = Node("AXCell", "", "", frame(20, y, 200, 20), [words(name, 24, y + 2)] + more).set { $0.isSelected = false }
    return Node("AXRow", "AXTableRow", "", frame(20, y, 200, 20), [cell]).set { $0.isSelected = false }
}
private func read(_ app: PracticeInterface, _ window: Node) -> WindowContents { WindowReader.read(AppElement(window), of: app.interface) }
/// “button Save”, “text field Title: “Shopping””: the controls without their numbers.
private func lines(_ contents: WindowContents) -> [String] {
    contents.controls.map { String(ControlBook.line(0, $0).dropFirst(2)) }
}
private func said(_ outcome: ControlHand.Outcome) -> String {
    switch outcome {
    case .done(let words, _): return "done: \(words)"
    case .partly(let words, _): return "partly: \(words)"
    case .cannot(let words): return "cannot: \(words)"
    case .opensMenu(_, let words): return "menu: \(words)"
    case .gone: return "gone"
    case .noAnswer: return "no answer"
    }
}

// MARK: - Reading

private func testAppsThatRunCommands() {
    section("Apps made for running commands")
    for id in ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.ScriptEditor2"] { expect(CommandApps.contains(id), "\(id) runs commands") }
    for id in ["com.apple.Notes", "com.apple.shortcuts", "com.microsoft.VSCode", nil] { expect(!CommandApps.contains(id), "\(id ?? "an app without a name") doesn't count") }
    for name in ["Terminal", "terminal", "Terminal.app", "iTerm", "iTerm 2", "script editor"] { expect(CommandApps.hasOne(called: name), "“\(name)” is one") }
    for name in ["Notes", "Term", "Termius Notes", "Warped", "Hyperlapse", ""] { expect(!CommandApps.hasOne(called: name), "“\(name)” isn't") }
    // Those in which taught typing is told apart are terminals here, too.
    for id in TaughtField.terminals { expect(CommandApps.contains(id), "\(id) is a terminal everywhere") }
}

private func testReadingAWindow() {
    section("Background: what is in a window")
    let password = Node("AXTextField", "AXSecureTextField", "", frame(20, 90, 200, 24)).set { $0.text = "hunter2"; $0.label = "Password" }
    let main = window([
        Node("AXButton", "AXCloseButton", "", frame(8, 8, 14, 14)), Node("AXButton", "AXFullScreenButton", "", frame(40, 8, 14, 14)),
        button("Save"), button("Delete", 120).set { $0.isEnabled = false },
        field("Title", "Shopping"), password,
        Node("AXCheckBox", "", "Tick", frame(20, 130, 80, 20)).set { $0.number = 1 }, Node("AXCheckBox", "", "Half", frame(120, 130, 80, 20)).set { $0.number = 2 },
        Node("AXButton", "AXSwitch", "Wi-Fi", frame(220, 130, 40, 20)).set { $0.number = 0 },
        Node("AXPopUpButton", "", "", frame(20, 160, 100, 24)).set { $0.text = "Medium"; $0.label = "Size" },
        Node("AXSlider", "", "", frame(140, 160, 200, 20)).set { $0.number = 3; $0.label = "Volume"; $0.more = [.minimum: .number(0), .maximum: .number(10)] },
        Node("AXTabGroup", "", "", frame(20, 200, 300, 100), [
            Node("AXRadioButton", "", "First", frame(20, 200, 60, 20)).set { $0.number = 1 }, Node("AXRadioButton", "", "Second", frame(90, 200, 60, 20)).set { $0.number = 0 },
        ]),
        Node("AXScrollArea", "", "", frame(20, 310, 300, 80), [area("", "One\nTwo   Three", 20, 310), Node("AXScrollBar", "", "", frame(310, 310, 10, 80)).set { $0.number = 0 }]),
    ])
    let app = PracticeInterface([main])
    let contents = read(app, main)
    expectEqual(lines(contents), [
        "button “Save”", "text field “Title”: “Shopping”", "password field “Password”", "checkbox “Tick”: on", "checkbox “Half”: partly on",
        "switch “Wi-Fi”: off", "pop-up menu “Size”: Medium", "slider “Volume”: 3, from 0 to 10", "tab “First” (selected)", "tab “Second”",
        "text area: “One Two Three”",
    ])
    expectEqual(app.askedForPassword, 0, "a password field is never asked what is in it")
    expect(!contents.ranOut && !contents.stoppedAnswering && !contents.hasSheet && contents.leftOut == 0)

    // Time and patience.
    var clock = 0.0
    let slow = WindowReader.read(AppElement(main), of: app.interface, limits: .init(seconds: 5), now: { clock += 1; return clock })
    expect(slow.ranOut && slow.controls.count < contents.controls.count, "\(slow.controls.count)")
    app.set(silent: true)
    expect(read(app, main).stoppedAnswering)
    app.set()
    main.isGone = true
    expect(read(app, main).stoppedAnswering)
}

private func testNamesOfControls() {
    section("Background: the names of controls")
    let title = words("Full name:", 20, 180, 70)
    let main = window([
        words("Name:", 20, 20), field("", "", 90, 18, 200),
        words("Street", 20, 50, 200), field("", "Main", 20, 68, 200),
        words("Pick", 300, 20, 30), Node("AXPopUpButton", "", "", frame(340, 18, 100, 24)).set { $0.text = "One" },
        Node("AXCheckBox", "", "", frame(300, 60, 16, 16)).set { $0.number = 0 }, words("Remember me", 320, 60, 90),
        Node("AXSlider", "", "", frame(20, 120, 100, 20)).set { $0.number = 0.25 },
        Node("AXButton", "", "", frame(200, 120, 30, 24)).set { $0.more = [.help: .text("Show the sidebar")] },
        Node("AXButton", "", "", frame(240, 120, 60, 24), [Node("AXImage", "", "", frame(242, 122, 16, 16)).set { $0.label = "Pencil" }, words("Edit", 260, 122, 30)]),
        field("", "", 20, 150, 200).set { $0.more = [.placeholder: .text("Search all\nnotes")] },
        title, field("", "", 100, 180, 200).set { $0.more = [.titleElement: .element(AppElement(title))] },
        // Words name only what they are nearest to: not what is below them as well.
        words("Size", 20, 230, 40), Node("AXPopUpButton", "", "", frame(65, 226, 100, 24)).set { $0.text = "S" }, Node("AXTextField", "AXSecureTextField", "", frame(20, 252, 100, 24)),
        Node("AXButton", "", String(repeating: "long ", count: 40), frame(300, 200, 80, 24)),
        Node("AXTextField", "", "", frame(20, 300, 100, 24)).set { $0.text = String(repeating: "a", count: 5000) },
    ])
    let app = PracticeInterface([main])
    let shown = lines(read(app, main))
    expectEqual(shown.prefix(9).map { $0 }, [
        "text field “Name”: empty", "text field “Street”: “Main”", "pop-up menu “Pick”: One", "checkbox “Remember me”: off", "slider: 0.25",
        "button “Show the sidebar”", "button “Pencil, Edit”", "text field “Search all notes”: empty", "text field “Full name”: empty",
    ])
    expectEqual(shown[9...10].map { $0 }, ["pop-up menu “Size”: S", "password field"])
    expect(shown[11].count < 90 && shown[11].hasSuffix("…”"), shown[11])
    expect(shown[12].count < 130 && shown[12].hasSuffix("…”"), "\(shown[12].count)")
    expectEqual(WindowReader.cleaned("  a \u{FFFC}\n\u{200B} b  "), "a b")
    expectEqual(WindowReader.cleaned(" \n "), nil)
    expectEqual(WindowReader.cleaned("👩‍👩‍👧 family"), "👩‍👩‍👧 family")
}

private func testRowsAndWebPages() {
    section("Background: rows and web pages")
    let table = Node("AXTable", "", "", frame(20, 20, 200, 60), [
        row("Ideas", 20, [Node("AXButton", "", "Share", frame(160, 22, 40, 16)).set { $0.actions = [.press] }]), row("Shopping", 40), row("Far below", 400),
    ])
    table.children[1].isSelected = true
    let main = window([Node("AXScrollArea", "", "", frame(20, 20, 200, 60), [table]),
                       Node("AXList", "", "", frame(240, 20, 300, 200), [
                           Node("AXImage", "", "", frame(240, 20, 90, 90)).set { $0.label = "Beach"; $0.isSelected = false },
                           Node("AXGroup", "", "", frame(340, 20, 90, 90), [words("Forest", 342, 100)]).set { $0.isSelected = true },
                       ])])
    let app = PracticeInterface([main])
    expectEqual(lines(read(app, main)), ["row “Ideas, Share”", "button “Share”", "row “Shopping” (selected)", "item “Beach”", "item “Forest” (selected)"])

    let page = window([Node("AXScrollArea", "", "", frame(0, 0, 600, 400), [Node("AXWebArea", "", "Page", frame(0, -200, 600, 3000), [
        Node("AXLink", "", "", frame(20, 20, 100, 20), [words("Read more", 20, 20)]).set { $0.actions = [.press] },
        Node("AXGroup", "", "", frame(20, 60, 200, 40), [words("Add to cart", 22, 62)]).set { $0.actions = [.press] },
        Node("AXGroup", "", "", frame(20, 120, 200, 40), [words("Just words", 22, 122)]),
        // Without a size of its own, but with something in it.
        Node("AXGroup", "", "", .zero, [button("Deep", 20, 200)]),
        button("Scrolled away", 20, -100), button("Further down", 20, 900),
    ])])])
    let web = PracticeInterface([page])
    let contents = read(web, page)
    expectEqual(lines(contents), ["link “Read more”", "item “Add to cart”", "button “Deep”"])
    expect(contents.controls.allSatisfy(\.isInWebPage))
}

private func testWhatIsLeftOut() {
    section("Background: dialogs and long lists")
    let main = window([button("Behind"), Node("AXSheet", "", "", frame(100, 40, 300, 200), [button("OK", 120, 200), button("Cancel", 220, 200)])])
    let app = PracticeInterface([main])
    let contents = read(app, main)
    expectEqual(lines(contents), ["button “OK”", "button “Cancel”"])
    expect(contents.hasSheet)

    // The rows go before the buttons, and everything stays in its order.
    let many = window([Node("AXTable", "", "", frame(0, 0, 600, 400), (0..<200).map { row("Row \($0)", CGFloat($0)) }), button("Last", 20, 300)])
    let long = read(PracticeInterface([many]), many)
    expectEqual(long.controls.count, 150)
    expectEqual(long.leftOut, 51)
    expectEqual(long.controls.last?.name, "Last")
    expectEqual(long.controls.first?.name, "Row 0")
}

private func testNumbersOfControls() {
    section("Background: the numbers of controls")
    // A tab that only what it is in tells from a radio button.
    let second = Node("AXRadioButton", "", "Second", frame(100, 200, 60, 20)).set { $0.actions = [.press] }
    let withTabs = window([Node("AXTabGroup", "", "", frame(20, 200, 300, 100), [Node("AXRadioButton", "", "First", frame(20, 200, 60, 20)), second])])
    let tabsApp = PracticeInterface([withTabs])
    var tabs = ControlBook()
    tabs.take(read(tabsApp, withTabs))
    expectEqual(tabs.number(of: AppElement(second)).flatMap { tabs.control($0) }?.kind, .tab)
    if let number = tabs.number(of: AppElement(second)), let now = WindowReader.look(at: AppElement(second), of: tabsApp.interface) {
        expectEqual(tabs.likeness(number, now), .same, "looked at by itself, it is the same tab")
    } else { expect(false, "the tab is found") }

    let save = button("Save"), title = field("Title", "Shop"), late = button("Late", 300)
    let main = window([save, title, button("One", 120), button("Two", 220)])
    let app = PracticeInterface([main])
    var book = ControlBook()
    book.take(read(app, main))
    let caret = ControlBook.Caret(element: AppElement(title))
    expectEqual(book.listing(whole: true, caret: caret), """
    Its controls, by number:
    1 button “Save”
    2 text field “Title”: “Shop” (text goes here)
    3 button “One”
    4 button “Two”
    """)
    book.take(read(app, main))
    expectEqual(book.listing(whole: false, caret: caret), "Its controls are as before.")
    // Where text goes is told when it changes, and what it would take the place of.
    book.take(read(app, main))
    expectEqual(book.listing(whole: false, caret: .init(element: AppElement(title), selected: 4)), """
    Its controls are as before, except:
    2 text field “Title”: “Shop” (text goes here, in place of the 4 characters that are selected)
    """)
    title.text = "Shopping"
    main.remove(main.children[2])
    main.add([late])
    book.take(read(app, main))
    expectEqual(book.listing(whole: false), """
    Its controls are as before, except:
    2 text field “Title”: “Shopping”
    New:
    5 button “Late”
    Gone: 3
    """)
    expectEqual(book.control(5)?.name, "Late")
    expect(!book.isThere(3) && book.isThere(4), "a number never comes to mean something else")
    // Nearly everything is new: all of it is told.
    main.add((0..<20).map { button("New \($0)", CGFloat($0) * 5, 300) })
    book.take(read(app, main))
    expect(book.listing(whole: false).hasPrefix("Its controls, by number:\n1 button “Save”"))
    book.take(WindowContents(leftOut: 3, hasSheet: true, ranOut: true))
    let empty = book.listing(whole: false)
    expect(empty.hasPrefix(ControlBook.nothingListed) && empty.contains("3 more") && empty.contains("slow") && empty.contains("dialog"), empty)
    // No number is given twice, in whatever app.
    var other = ControlBook()
    other.next = book.next
    other.take(read(app, main))
    expectEqual(other.order.first, book.next)

    expectEqual(ControlBook.runs([5, 1, 2, 3, 9, 10]), "1–3, 5, 9, 10")

    // Whether a number still stands for the same thing.
    var rows = ControlBook()
    let ideas = row("Ideas", 20)
    let list = window([Node("AXTable", "", "", frame(20, 20, 200, 60), [ideas])])
    let lists = PracticeInterface([list])
    rows.take(read(lists, list))
    _ = rows.listing(whole: true)
    let seen = WindowReader.look(at: AppElement(ideas), of: lists.interface)
    expectEqual(seen.map { rows.likeness(1, $0) }, .same)
    ideas.children[0].children[0].title = "Something else"
    expectEqual(WindowReader.look(at: AppElement(ideas), of: lists.interface).map { rows.likeness(1, $0) }, .other)
}

// MARK: - Clicking

private func testClicksWithoutThePointer() {
    section("Background: clicks")
    let save = button("Save"), nested = words("Label", 122, 22)
    let menu = Node("AXPopUpButton", "", "", frame(20, 200, 100, 24)).set { $0.label = "Size" }
    let tick = Node("AXCheckBox", "", "Tick", frame(20, 130, 80, 20)).set { $0.number = 0; $0.actions = [.press] }
    let main = window([
        save, Node("AXButton", "", "", frame(120, 20, 80, 24), [nested]).set { $0.actions = [.press] }, button("Dimmed", 220).set { $0.isEnabled = false },
        words("Just words", 20, 300), menu, tick, Node("AXTextField", "AXSecureTextField", "Password", frame(20, 160, 100, 24)),
        Node("AXButton", "AXMinimizeButton", "", frame(30, 4, 14, 14)).set { $0.actions = [.press] }, button("Refuses", 320).set { $0.actions = [] },
    ])
    let app = PracticeInterface([main]), ui = app.interface, place = AppElement(main)
    func click(_ node: Node, _ click: ControlHand.Click = .init()) -> String { said(ControlHand.click(AppElement(node), click, in: place, ui)) }
    expectEqual(click(save), "done: Pressed the button “Save”.")
    // What was hit is some words in a button.
    expectEqual(click(nested), "done: Pressed the button “Label”.")
    expectEqual(click(tick), "done: Pressed the checkbox “Tick”: it is on now.")
    expectEqual(app.log, ["AXPress Save", "AXPress AXButton", "AXPress Tick"])
    app.forget()
    expectEqual(click(app.find("Dimmed")!), "cannot: The button “Dimmed” is dimmed right now, so it can't be used.")
    expect(click(app.find("Just words")!).hasPrefix("cannot: There is nothing at that spot"))
    expectEqual(click(menu), "menu: the pop-up menu “Size”")
    expect(click(app.find("Password")!).contains("is for the user to type"))
    expect(click(main.children[7]).contains("couldn't be seen"))
    expect(click(app.find("Refuses")!).contains("doesn't take a press"))
    expect(click(save, .init(holding: [.command])).contains("Keys can't be held"))
    expectEqual(app.log, [], "nothing was done for any of those")

    // At a point: the app answers with what is in its other window, which lies over this one.
    let over = Node("AXWindow", "AXStandardWindow", "Over", frame(0, 0, 600, 400), [button("Wrong")])
    let two = PracticeInterface([over, main])
    let hit = ControlHand.element(at: CGPoint(x: 40, y: 30), in: AppElement(main), two.interface)
    expectEqual((hit?.reference as? Node)?.title, "Save")
    expectEqual((ControlHand.element(at: CGPoint(x: 40, y: 30), in: AppElement(over), two.interface)?.reference as? Node)?.title, "Wrong")
    expect(ControlHand.element(at: CGPoint(x: 900, y: 30), in: AppElement(main), two.interface) == nil)

    // Something see-through lies over a button.
    let veiled = window([button("Under"), Node("AXGroup", "", "", frame(0, 0, 600, 400))])
    let veil = PracticeInterface([veiled])
    expectEqual((WindowReader.element(at: CGPoint(x: 40, y: 30), in: AppElement(veiled), of: veil.interface)?.reference as? Node)?.title, "Under")

    save.isGone = true
    expectEqual(click(save), "gone")
    app.set(silent: true)
    expectEqual(click(tick), "no answer")
}

private func testDoubleClicksWithoutThePointer() {
    section("Background: double-clicks")
    let opens = row("Letter", 20)
    opens.children[0].actions = [.open]
    let table = Node("AXTable", "", "", frame(20, 20, 200, 60), [opens, row("Other", 40)])
    let main = window([table, button("Save", 300), Node("AXImage", "", "Picture", frame(300, 100, 50, 50)).set { $0.actions = [.open] }])
    let app = PracticeInterface([main]), ui = app.interface
    func twice(_ node: Node) -> String { said(ControlHand.click(AppElement(node), .init(times: 2), in: AppElement(main), ui)) }
    expectEqual(twice(opens.children[0].children[0]), "done: Opened “Letter”.")
    expect(twice(table.children[1]).hasPrefix("cannot: Only selected the row “Other”: a double-click isn't possible"), twice(table.children[1]))
    expectEqual(twice(app.find("Picture")!), "done: Opened “Picture”.")
    expectEqual(twice(app.find("Save")!), "done: Pressed the button “Save”.")
    expectEqual(app.log.filter { $0.hasPrefix("AXOpen") }.count, 2)
}

private func testSelectingWithoutThePointer() {
    section("Background: selecting rows")
    let table = Node("AXTable", "", "", frame(20, 20, 200, 100), (0..<5).map { row("Row \($0)", 20 + CGFloat($0) * 20) })
    let main = window([table])
    let app = PracticeInterface([main]), ui = app.interface
    func click(_ index: Int, _ holding: Set<KeyModifier> = []) -> String {
        said(ControlHand.click(AppElement(table.children[index].children[0].children[0]), .init(holding: holding), in: AppElement(main), ui))
    }
    func chosen() -> [Int] { table.children.indices.filter { table.children[$0].isSelected == true } }
    expectEqual(click(1), "done: Selected the row “Row 1”.")
    expect(app.focused === table, "the keys that follow are meant for the list")
    expectEqual(click(3, [.command]), "done: Selected the row “Row 3”.")
    expectEqual(chosen(), [1, 3])
    expectEqual(click(1, [.command]), "done: Took the row “Row 1” out of the selection.")
    expectEqual(click(4, [.shift]), "done: Selected the row “Row 4”.")
    expectEqual(chosen(), [3, 4])
    expect(click(0, [.option]).contains("Only one row at a time"))
    expectEqual(click(0), "done: Selected the row “Row 0”.")
    expectEqual(chosen(), [0])

    // A list that only lets its rows be chosen one by one, as SwiftUI's do.
    table.refuses = [.selectedRows]
    expectEqual(click(2), "done: Selected the row “Row 2”.")
    expectEqual(chosen(), [2])
    expect(click(3, [.command]).contains("Only one row at a time"))
    table.children[4].ignores = [.isSelected]
    expect(click(4).contains("didn't take the selection"))
}

private func testSlidersWithoutThePointer() {
    section("Background: sliders and steppers")
    let slider = Node("AXSlider", "", "Volume", frame(100, 100, 200, 20), [Node("AXValueIndicator", "", "", frame(150, 100, 20, 20))])
        .set { $0.number = 3; $0.more = [.minimum: .number(0), .maximum: .number(10)] }
    let tall = Node("AXSlider", "", "Height", frame(400, 100, 20, 200)).set { $0.number = 0; $0.more = [.orientation: .text("AXVerticalOrientation")] }
    let stepper = Node("AXIncrementor", "", "Copies", frame(100, 200, 20, 30)).set { $0.number = 1; $0.actions = [.increment, .decrement] }
    let bar = Node("AXScrollBar", "", "", frame(580, 0, 20, 400)).set { $0.number = 0 }
    let main = window([slider, tall, stepper, bar])
    let app = PracticeInterface([main]), ui = app.interface
    func click(_ node: Node, _ x: CGFloat?, _ y: CGFloat = 110) -> String {
        said(ControlHand.click(AppElement(node), .init(point: x.map { CGPoint(x: $0, y: y) }), in: AppElement(main), ui))
    }
    expectEqual(click(slider, 250), "done: Set the slider “Volume” to 7.50, from 0 to 10.")
    // Its handle is a part of it.
    expectEqual(click(slider.children[0], 200), "done: Set the slider “Volume” to 5, from 0 to 10.")
    expect(click(slider, nil).contains("click it by x and y"))
    expectEqual(click(tall, 410, 150), "done: Set the slider “Height” to 0.75.")
    expectEqual(click(stepper, 110, 205), "done: Stepped it up: it is 2 now.")
    expectEqual(click(stepper, 110, 225), "done: Stepped it down: it is 1 now.")
    expectEqual(click(bar, 590, 100), "done: Scrolled there.")
    expectEqual(bar.number, 0.25)
    expectEqual(said(ControlHand.selectText(from: CGPoint(x: 160, y: 110), to: CGPoint(x: 280, y: 110), in: AppElement(main), ui)),
                "done: Set the slider “Volume” to 9, from 0 to 10.")
}

// MARK: - Text

private func testCaretsWithoutThePointer() {
    section("Background: putting the caret somewhere")
    let title = field("Title", "hello big world"), empty = field("Empty", "", 20, 90), notes = area("Notes", "one two\nthree four")
    let inRow = field("", "Name in a list", 24, 302, 100)
    let list = Node("AXTable", "", "", frame(20, 300, 200, 40), [Node("AXRow", "AXTableRow", "", frame(20, 300, 200, 24), [inRow]).set { $0.isSelected = false }])
    let main = window([title, empty, notes, list, field("Refuses", "x", 20, 350).set { $0.refuses = [.isFocused, .value, .selectedRange] }])
    let app = PracticeInterface([main]), ui = app.interface
    func click(_ node: Node, _ x: CGFloat? = nil, _ times: Int = 1) -> String {
        said(ControlHand.click(AppElement(node), .init(point: x.map { CGPoint(x: $0, y: node.frame.midY) }, times: times), in: AppElement(main), ui))
    }
    expectEqual(click(title), "done: Put the caret in the text field “Title”, at the end of its text.")
    expectEqual(title.selection, NSRange(location: 15, length: 0), "not all of it, which a Mac's text fields select by themselves")
    expectEqual(click(title, 20 + 55), "done: Put the caret in the text field “Title”, where you clicked.")
    expectEqual(title.selection.location, 5)
    expectEqual(click(title, 20 + 75, 2), "done: Selected the word there in the text field “Title”. Typing replaces it.")
    expectEqual(title.selection, NSRange(location: 6, length: 3))
    expectEqual(click(title, 20 + 75, 3), "done: Selected all the text in the text field “Title”. Typing replaces it.")
    expectEqual(title.selection, NSRange(location: 0, length: 15))
    expectEqual(click(notes, 20 + 95, 3), "done: Selected the line there in the text area “Notes”. Typing replaces it.")
    expectEqual(notes.selection, NSRange(location: 8, length: 10))
    expectEqual(click(empty), "done: Put the caret in the text field “Empty”, which is empty.")
    expect(app.focused === empty)
    // A name in a list is there to pick the row by.
    expectEqual(click(inRow), "done: Selected the row “Name in a list”.")
    expect(click(app.find("Refuses")!).contains("doesn't take the keyboard"))
    // It is asked which place that is, and answers with the beginning whatever it is asked.
    title.more[.rangeAtPoint] = nil
    if case .done(_, let into) = ControlHand.click(AppElement(title), .init(), in: AppElement(main), ui) { expect(into == AppElement(title)) } else { expect(false) }

    // The keyboard is somewhere else at first: a field only takes a selection once it has it.
    _ = click(empty)
    expect(app.focused === empty && !ui.isSettable(AppElement(title), .selectedRange))
    expectEqual(said(ControlHand.selectText(from: CGPoint(x: 20 + 60, y: 72), to: CGPoint(x: 20 + 90, y: 72), in: AppElement(main), ui)),
                "done: Selected 3 characters in the text field “Title”. Typing replaces them.")
    expectEqual(title.selection, NSRange(location: 6, length: 3))
    expect(said(ControlHand.selectText(from: CGPoint(x: 40, y: 72), to: CGPoint(x: 40, y: 150), in: AppElement(main), ui)).contains("Dragging needs the pointer"))
}

private func testTypingWithoutTheKeyboard() {
    section("Background: typing")
    let title = field("Title", "hello world")
    let main = window([title])
    let app = PracticeInterface([main]), ui = app.interface, element = AppElement(title)
    _ = ui.set(element, .isFocused, .flag(true))
    _ = ui.set(element, .selectedRange, .range(NSRange(location: 5, length: 0)))
    func type(_ text: String, isLong: Bool = false, besides vain: Set<ControlTyping.Way> = []) -> ControlTyping.Outcome {
        ControlTyping.type(text, into: element, isLong: isLong, besides: vain, patience: 0.05, ui)
    }
    func way(_ outcome: ControlTyping.Outcome) -> ControlTyping.Way? { if case .unclear(_, let way) = outcome { return way } else { return nil } }
    expectEqual(type(", big"), .done(isSure: true))
    expectEqual(title.text, "hello, big world")
    expectEqual(title.selection.location, 10, "the caret goes along")
    expectEqual(type(" 🎉"), .done(isSure: true))
    expectEqual(title.text, "hello, big 🎉 world")
    // Over what is selected, also when it is the same again.
    _ = ui.set(element, .selectedRange, .range(NSRange(location: 0, length: 5)))
    expectEqual(type("hello"), .done(isSure: true))
    expectEqual(title.text, "hello, big 🎉 world")

    // It says yes and shows nothing: no other way is tried by itself, as the text may still be on its way.
    title.text = "ab"
    title.ignores = [.selectedText]
    _ = ui.set(element, .selectedRange, .range(NSRange(location: 1, length: 0)))
    app.forget()
    expectEqual(way(type("X")), .atCaret)
    expectEqual(app.log, [], "nothing else was done")
    // Known to do nothing in this field, it is left out: all of the text is put in anew, with the new part at the caret.
    expectEqual(type("X", besides: [.atCaret]), .done(isSure: true))
    expectEqual(title.text, "aXb")
    expectEqual(title.selection.location, 2)
    expectEqual(app.log, ["filled Title with “aXb”"])
    // In a longer text, keys come before that.
    if case .needsKeys(let before) = type("Y", isLong: true, besides: [.atCaret]) { expectEqual(before.text, "aXb") } else { expect(false) }
    testTypingIntoLongTexts()
    expectEqual(title.text, "aXb")
    // A way that the app turns down is another matter: nothing can have come of it, so the next one follows at once.
    title.ignores = []
    title.refuses = [.selectedText]
    expectEqual(type("Z"), .done(isSure: true))
    expectEqual(title.text, "aXZb")
    title.refuses = []
    title.text = "aXb"
    // Neither way does anything.
    title.ignores = [.selectedText, .value]
    expectEqual(way(type("Y", besides: [.atCaret])), .anew)
    if case .needsKeys = type("Y", besides: [.atCaret, .anew]) {} else { expect(false) }
    expectEqual(type("Y", besides: [.atCaret, .anew, .keys]), .noWay)

    // An app that says nothing about its text can't be checked.
    title.ignores = []
    title.more = [.value: .flag(false), .characterCount: .flag(false)]
    expectEqual(TextState(), TextState())
    expect(!TextState().saysSomething)
    title.more = [:]
    title.isGone = true
    expectEqual(type("Z"), .gone)
    title.isGone = false
    app.set(silent: true)
    expectEqual(type("Z"), .silent, "an app that says nothing beforehand has been given nothing")
    app.set()
    var hangs = app.interface
    hangs.set = { _, _, _ in .noAnswer }
    expectEqual(ControlTyping.type("Z", into: AppElement(title), isLong: false, patience: 0.05, hangs), .noAnswer, "one that falls silent on the way may have it")

    // What makes something else of the text took it all the same.
    let before = TextState(text: "555", selection: NSRange(location: 3, length: 0))
    expect(before.tookIn("1234", now: TextState(text: "555-1234")))
    expect(!before.tookIn("1234", now: before))
    expect(TextState(length: 100_000, selection: NSRange(location: 0, length: 0)).tookIn("abc", now: TextState(length: 100_003)))
    expect(!TextState(length: 100_000, selection: NSRange(location: 0, length: 0)).tookIn("abc", now: TextState(length: 100_000)))

    expect(ControlTyping.problem("secret", in: .password)?.contains("password field") == true)
    expect(ControlTyping.problem("a\tb", in: .textField)?.contains("tab") == true)
    expect(ControlTyping.problem("a\nb", in: .search)?.contains("one line") == true)
    expectEqual(ControlTyping.problem("a\nb\tc", in: .textArea), nil)
    expectEqual(ControlTyping.problem("plain", in: .textField), nil)
}

private func testReturnWithoutTheKeyboard() {
    section("Background: Return and Esc")
    let title = field("Title", "x"), notes = area("Notes", "y"), ok = button("Continue", 300)
    let main = window([title, notes, ok])
    let app = PracticeInterface([main]), ui = app.interface, place = AppElement(main)
    func pressReturn(_ node: Node?, _ kind: ControlKind?) -> String? { ControlTyping.pressReturn(in: node.map { AppElement($0) }, kind, window: place, ui).map(said) }
    expectEqual(pressReturn(title, .textField), "done: Pressed Return.")
    expectEqual(app.log, ["AXConfirm Title"])
    expectEqual(pressReturn(notes, .textArea), nil, "a line break, which only the key makes")
    expectEqual(pressReturn(nil, nil), nil)
    main.more[.defaultButton] = .element(AppElement(ok))
    expectEqual(pressReturn(nil, nil), "done: Pressed Return, which stands for “Continue”.")
    ok.isEnabled = false
    expectEqual(pressReturn(nil, nil), "cannot: Return stands for a button that is dimmed right now.")
    // A dialog over the window comes first.
    let cancel = button("Cancel", 120, 200)
    main.add([Node("AXSheet", "", "", frame(100, 40, 300, 200), [cancel]).set { $0.more[.cancelButton] = .element(AppElement(cancel)) }])
    expectEqual(ControlTyping.pressEscape(window: place, ui).map(said), "done: Pressed Esc, which stands for “Cancel”.")
}

private func testScrollingWithoutTheWheel() {
    section("Background: scrolling")
    let bar = Node("AXScrollBar", "", "", frame(410, 100, 10, 200)).set { $0.number = 0 }
    let long = Node("AXTextArea", "", "Long", frame(20, 100, 390, 1200)).set { $0.text = "…" }
    let inside = Node("AXScrollArea", "", "", frame(20, 100, 400, 200), [long, bar]).set { $0.more = [.verticalBar: .element(AppElement(bar))] }
    let main = window([inside, button("Outside")])
    let app = PracticeInterface([main]), ui = app.interface
    func scroll(_ node: Node, _ way: ScrollWay, _ notches: Int) -> ControlScrolling.Outcome {
        ControlScrolling.scroll(AppElement(node), way, notches: notches, in: AppElement(main), ui)
    }
    expectEqual(scroll(long, .down, 5), .done("Scrolled down."))
    expectEqual(bar.number, 0.25, "250 of the 1000 points there are to go")
    expectEqual(scroll(long, .down, 30), .done("Scrolled down, to the bottom."))
    expectEqual(scroll(long, .down, 1), .done("It is at the bottom already."))
    expectEqual(scroll(long, .up, 4), .done("Scrolled up."))
    expect(abs((bar.number ?? 0) - 0.8) < 0.0001)
    expectEqual(scroll(long, .right, 1), .needsWheel)
    expectEqual(scroll(app.find("Outside")!, .down, 1), .needsWheel)
    bar.isEnabled = false
    expectEqual(scroll(long, .down, 1), .done("Nothing there scrolls that way: all of it can be seen."))
    expectEqual(ControlScrolling.place(from: 0.5, .down, notches: 2, room: nil), 0.56)
    expectEqual(ControlScrolling.place(from: 0.5, .left, notches: 100, room: 100), 0)

    // A web page without a bar: something about so far on is brought into view.
    let far = (0..<20).map { index in words("Line \(index)", 20, 100 + CGFloat(index) * 50, 200, 20).set { $0.actions = [.scrollToVisible] } }
    let page = window([Node("AXScrollArea", "", "", frame(0, 0, 600, 400), [Node("AXWebArea", "", "", frame(0, 0, 600, 1200), far)])])
    let web = PracticeInterface([page])
    // It moves as it is told to.
    var real = web.interface
    let perform = real.perform
    real.perform = { element, action in
        let trouble = perform(element, action)
        if action == .scrollToVisible { web.change { app in app.all.filter { $0.title.hasPrefix("Line") }.forEach { $0.frame.origin.y -= 100 } } }
        return trouble
    }
    expectEqual(ControlScrolling.scroll(AppElement(far[0]), .down, notches: 4, in: AppElement(page), real), .done("Scrolled down."))
    expectEqual(web.log, ["AXScrollToVisible Line 10"], "about 200 points further than what can be seen")
}

private func testWordsAndLines() {
    section("Background: words and lines")
    let text = "Don't stop, café 🎉!\nNext line"
    func word(_ place: Int) -> String? { TextPlace.word(in: text, at: place).map { (text as NSString).substring(with: $0) } }
    expectEqual(word(2), "Don't")
    expectEqual(word(5), "Don't", "at its end")
    expectEqual(word(14), "café")
    expectEqual(word(17), nil)
    expectEqual(word(999), nil)
    expectEqual(TextPlace.line(in: text, at: 3).map { (text as NSString).substring(with: $0) }, "Don't stop, café 🎉!")
    expectEqual(TextPlace.line(in: text, at: 25).map { (text as NSString).substring(with: $0) }, "Next line")
    expectEqual(TextPlace.replacing(NSRange(location: 6, length: 4), in: text, with: "go"), "Don't go, café 🎉!\nNext line")
    expectEqual(TextPlace.replacing(NSRange(location: 60, length: 1), in: text, with: ""), nil)
}

// MARK: - Menus, windows and apps

private func testShortcutsInMenus() {
    section("Background: shortcuts in menus")
    func entry(_ key: String?, _ modifiers: Int = 0, code: UInt16? = nil) -> MenuEntry {
        MenuEntry(title: "Item", key: key, modifiers: modifiers, keyCode: code)
    }
    func isMeant(_ keys: String, _ entry: MenuEntry) -> Bool { (try? KeyCombo.parse(keys)).map { MenuShortcut.isMeant($0, by: entry) } ?? false }
    expect(isMeant("cmd+s", entry("S")))
    expect(!isMeant("cmd+shift+s", entry("S")))
    expect(isMeant("cmd+shift+s", entry("S", 1)))
    expect(isMeant("cmd+alt+shift+s", entry("S", 3)))
    expect(isMeant("ctrl+cmd+f", entry("F", 4)))
    expect(!isMeant("f", entry("F")), "a letter by itself is no shortcut")
    expect(isMeant("f", entry("F", 8)))
    expect(isMeant("cmd+right", entry("\u{F703}", 0, code: 124)))
    expect(isMeant("cmd+left", entry("\u{F702}")))
    expect(!isMeant("cmd+left", entry("\u{F702}", 0, code: 124)))
    expect(isMeant("cmd+backspace", entry("\u{8}")))
    expect(isMeant("cmd+plus", entry("+")))
    expect(isMeant("cmd+shift+/", entry("?")))
    expect(isMeant("cmd+?", entry("?", 1)))
    expect(!isMeant("cmd+s", entry(nil)))
    expect(!isMeant("cmd+s", MenuEntry(title: "", key: "S")))
}

private func testWhatIsNotDoneInTheBackground() {
    section("Background: what isn't done")
    for action in ["toggleFullScreen:", "hideOtherApplications:", "performMiniaturize:"] { expectEqual(BackgroundRules.refusal(action: action), BackgroundRules.screen) }
    for action in ["copy:", "paste:"] { expectEqual(BackgroundRules.refusal(action: action), BackgroundRules.clipboard) }
    for action in [nil, "saveDocument:", "selectAll:", "performClose:"] { expectEqual(BackgroundRules.refusal(action: action), nil) }
    func refusal(_ keys: String) -> String? { (try? KeyCombo.parse(keys)).flatMap { BackgroundRules.refusal(for: $0) } }
    for keys in ["cmd+c", "cmd+x", "cmd+v", "cmd+shift+v"] { expectEqual(refusal(keys), BackgroundRules.clipboard, keys) }
    for keys in ["cmd+h", "cmd+alt+h", "cmd+m", "ctrl+cmd+f"] { expectEqual(refusal(keys), BackgroundRules.screen, keys) }
    for keys in ["cmd+s", "cmd+shift+c", "ctrl+c", "return", "v", "cmd+a"] { expectEqual(refusal(keys), nil, keys) }

    // An app can have names of its own for what its menu items do. Their shortcuts tell.
    func item(_ key: String?, _ modifiers: Int = 0, _ action: String? = "menuItemHit:", menu: Int = 3, of menus: Int = 8) -> String? {
        BackgroundRules.refusal(for: MenuEntry(title: "Item", key: key, modifiers: modifiers, action: action), menu: menu, of: menus)
    }
    for key in ["C", "X", "V"] { expectEqual(item(key), BackgroundRules.clipboard, key) }
    expectEqual(item("V", 1), BackgroundRules.clipboard)
    expectEqual(item(nil, 0, "copy:"), BackgroundRules.clipboard)
    for (key, modifiers) in [("S", 0), ("C", 1), ("C", 8), ("V", 4)] { expectEqual(item(key, modifiers), nil, "\(key) \(modifiers)") }
    expectEqual(item(nil), nil)
    expectEqual(item("H", menu: 1), BackgroundRules.screen, "Hide, in the menu named after the app")
    expectEqual(item("M", menu: 6), BackgroundRules.screen, "Minimize, in the Window menu")
    expect(item("H", menu: 5) == nil && item("M", menu: 4, of: 14) == nil, "elsewhere, some apps have them stand for something else")
}

private func testWhichWindowIsMeant() {
    section("Background: which window")
    func one(_ title: String, _ kind: String = "AXStandardWindow", minimized: Bool = false, main: Bool = false, modal: Bool = false, size: CGFloat = 500) -> BackgroundWindow {
        BackgroundWindow(element: AppElement(Node("AXWindow", "", title)), title: title, kind: kind, frame: frame(0, 0, size, size), isMinimized: minimized, isMain: main, isModal: modal)
    }
    func pick(_ title: String?, _ windows: [BackgroundWindow]) -> String? { WindowGuess.pick(titled: title, among: windows)?.title }
    func pick(_ windows: [BackgroundWindow]) -> String? { pick(nil, windows) }
    let shopping = one("Shopping"), ideas = one("Idées", main: true), palette = one("Colors", "AXFloatingWindow")
    expectEqual(pick([shopping, ideas]), "Idées")
    expectEqual(pick([palette, shopping]), "Shopping")
    expectEqual(pick([one("Away", minimized: true, main: true), shopping]), "Shopping")
    expectEqual(pick([one("Away", minimized: true)]), "Away")
    expectEqual(pick([shopping, one("Really?", "AXDialog", modal: true)]), "Really?")
    expectEqual(pick("idees", [shopping, ideas]), "Idées")
    expectEqual(pick("shop", [one("My Shop List"), shopping]), "My Shop List")
    expectEqual(pick("Shopping — Edited", [ideas, shopping]), "Shopping")
    expectEqual(pick("Nowhere", [shopping]), nil)
    expectEqual(pick("  ", [shopping]), "Shopping")
    expectEqual(pick([]), nil)

    func new(_ windows: [BackgroundWindow]) -> String? { WindowGuess.new(since: [shopping.element], among: windows)?.title }
    expectEqual(new([shopping]), nil)
    expectEqual(new([shopping, one("Untitled")]), "Untitled")
    expectEqual(new([shopping, one("Untitled"), one("Open", "AXDialog", modal: true)]), "Open")
    expectEqual(new([shopping, palette, one("Tip", size: 20)]), nil)
}

private func testAppEngines() {
    section("Background: kinds of apps")
    expectEqual(AppEngine.of(bundleID: "com.apple.Notes", frameworks: []), .standard)
    expectEqual(AppEngine.of(bundleID: "com.tinyspeck.slackmacgap", frameworks: ["Electron Framework.framework", "Mantle.framework"]), .electron)
    expectEqual(AppEngine.of(bundleID: "com.google.Chrome.canary", frameworks: []), .chromium)
    expectEqual(AppEngine.of(bundleID: "test.browser", frameworks: ["Chromium Framework.framework"]), .chromium)
    expectEqual(AppEngine.of(bundleID: "org.mozilla.firefox", frameworks: []), .gecko)
    expectEqual(AppEngine.of(bundleID: "com.apple.Safari", frameworks: []), .webKit)
    expectEqual(AppEngine.of(bundleID: nil, frameworks: []), .standard)
    expect(AppEngine.standard.switches.isEmpty)
    expectEqual(AppEngine.electron.switches, [.manualAccessibility])
    expect([AppEngine.chromium, .electron, .webKit, .gecko].allSatisfy(\.drawsOnlyWhatIsSeen) && !AppEngine.standard.drawsOnlyWhatIsSeen)
    expect(AppEngine.standard.patience < AppEngine.gecko.patience)
    expect(AppEngine.webKit.switches.isEmpty && AppEngine.webKit.isForPages && !AppEngine.standard.isForPages)
}

private func testAskingForTheBackground() {
    section("Background: asked for in words")
    for request in ["In the background, tidy up my notes", "Rename these files while I keep working", "do it in the background please", "Sort them while I’m working",
                    "En arrière-plan, range mes notes", "fais ça pendant que je travaille", "Sans me déranger, trie mes photos", "Mach das im Hintergrund",
                    "hazlo en segundo plano", "Update the list without taking over my screen", "während ich arbeite, sortiere die Liste",
                    "While I’m writing, sort my notes", "While I write this email, find me a flight", "Pendant que j’écris, range mes notes", "fais-le à l’arrière-plan",
                    "Trie-les dans l'arrière-plan", "without taking my screen, sort them", "Put a dog in the background of the slide, in the background",
                    "sort my photos while im working", "While I’m on a call, look up the price", "While I stay in Pages, fill in the table", "dont take over my screen", "while I'm still at it, and while I play, sort them",
                    "Pendant que je suis en train d’écrire, trie mes photos", "mientras escribo, ordena mis fotos", "enquanto eu trabalho, organiza as notas", "Während ich weiterschreibe, sortiere die Liste",
                    "Während ich an meinem Text arbeite, such mir einen Flug", "mentre scrivo, ordina le foto"] {
        expect(BackgroundWish.isAsked(request), request)
    }
    for request in ["Change my desktop background", "Open Safari", "What is the background color?", "Work on my notes", "Ouvre Safari", "make the text bigger while it loads", "",
                    "Put the picture in the background of the slide", "mets la photo en arrière-plan de la diapo", "leg das Bild im Hintergrund der Folie ab",
                    // Nobody is there to be disturbed, or to answer a question.
                    "Sort my photos while I’m at lunch", "While I sleep, rename these files", "tidy up while im away", "Do it while I work out", "while I make coffee, find me a flight", "Trie mes photos pendant que je mange",
                    "pendant que je suis sorti, range mes notes", "Während ich schlafe, sortiere die Fotos",
                    // Nor is it about the background at all.
                    "While I’m at it, open Safari", "While I think of it, remind me to call Sam", "while I wait, show me a funny video", "While I still remember, make a note", "Pendant que j’y pense, ouvre Safari"] {
        expect(!BackgroundWish.isAsked(request), request)
    }
    expectEqual(BackgroundWish.of("In the background, tidy up", always: false), .asked)
    expectEqual(BackgroundWish.of("In the background, tidy up", always: true), .asked)
    expectEqual(BackgroundWish.of("Tidy up", always: true), .always)
    expectEqual(BackgroundWish.of("Tidy up", always: false), .none)
}

/// A text of several lines can hold pictures and colours, which putting its words in anew would take away.
/// What the app says of a text while nobody can see its page: what it held when it was last asked something it has to look at the page for.
private final class CoveredPage: @unchecked Sendable {
    let node: Node
    var said: String?
    /// How often it has been asked such a thing.
    var asked = 0
    init(_ node: Node) { (self.node, said) = (node, node.text) }

    func covering(_ ui: AppInterface) -> AppInterface {
        var covered = ui
        covered.values = { [self] element, wanted in
            guard element == AppElement(node), case .success(var facts) = ui.values(element, wanted) else { return ui.values(element, wanted) }
            if wanted.contains(.value) { facts[.value] = said.map { .text($0) } }
            if wanted.contains(.characterCount) { facts[.characterCount] = .number(Double(said?.utf16.count ?? 0)) }
            return .success(facts)
        }
        covered.element = { [self] point in
            (said, asked) = (node.text, asked + 1)
            return ui.element(point)
        }
        return covered
    }
}

/// Chrome, and the apps that are made with it: as it was seen to do on 22 December 2026, in version 159.
private func testTypingWhereChromesEngineDraws() {
    let city = field("City", "").set { $0.more[.chromeNode] = .text("17") }, note = area("Note", "Milk", 20, 160).set { $0.more[.chromeNode] = .text("18") }
    let page = Node("AXWebArea", "", "Page", frame(0, 40, 600, 360), [city, note]).set { $0.more[.chromeNode] = .text("1") }
    let address = field("Address", "", 20, 10), main = window([address, page]), app = PracticeInterface([main])
    let ui = app.interface, window = AppElement(main)
    expect(ui.isChromes(AppElement(city)) && !ui.isChromes(AppElement(address)), "it is told by the field, not by the name of the app")
    // It says yes to a text at the caret, and does nothing with it.
    for (field, isLong) in [(city, false), (note, true)] {
        field.ignores = [.selectedText]
        _ = ui.set(AppElement(field), .isFocused, .flag(true))
        app.forget()
        let before = field.text
        if case .needsKeys(let state) = ControlTyping.type("Oslo", into: AppElement(field), isLong: isLong, chromes: window, patience: 0.05, ui) { expectEqual(state.text, before) } else { expect(false, "keys come first there") }
        expectEqual(field.text, before)
        expectEqual(app.log, [], "no other way is even tried")
        expectEqual(ControlTyping.type("Oslo", into: AppElement(field), isLong: isLong, besides: [.keys], chromes: window, patience: 0.05, ui), .noWay,
                    "nor after them: a text with bold in it would read as if it were there")
    }
    // Everywhere else it stays as it was.
    _ = ui.set(AppElement(address), .isFocused, .flag(true))
    expectEqual(ControlTyping.type("Oslo", into: AppElement(address), isLong: false, patience: 0.05, ui), .done(isSure: true))

    // Nobody can see the page: the text is there, and it doesn't say so until it is asked what is at a point.
    let covered = CoveredPage(note), dark = covered.covering(ui), before = TextState(of: AppElement(note), dark)
    note.text = "Milk and eggs"
    expect(!ControlTyping.shows(" and eggs", in: AppElement(note), since: before, patience: 0.1, dark), "by itself it never says so")
    expectEqual(covered.asked, 0)
    expect(ControlTyping.shows(" and eggs", in: AppElement(note), since: before, chromes: window, patience: 1, dark), "asked that, it does")
    // What a text is put after is looked at afresh as well: an old look would take what was there before for the new text.
    note.text = "Milk, eggs and bread"
    if case .needsKeys(let state) = ControlTyping.type("!", into: AppElement(note), isLong: true, chromes: window, patience: 0.05, dark) { expectEqual(state.text, "Milk, eggs and bread") } else { expect(false) }

    // Another window of the app lies over the middle of it: the app answers for that one there, so a point beside it is asked.
    let over = Node("AXWindow", "AXStandardWindow", "Other", frame(150, 100, 300, 260), [])
    let two = PracticeInterface([over, main])
    var asked: [CGPoint] = []
    var watched = two.interface
    let hits = Hits()
    let real = watched.element
    watched.element = { point in
        hits.points.append(point)
        return real(point)
    }
    watched.catchUp(window)
    asked = hits.points
    expect(asked.count > 1 && !over.frame.contains(asked.last ?? .zero) && main.frame.contains(asked.last ?? .zero), "\(asked)")
}

private func testWindowsOutOfSight() {
    let display = frame(0, 0, 1440, 900), page = frame(100, 100, 800, 600)
    func isCovered(_ windows: [CGRect], _ displays: [CGRect]? = nil) -> Bool { WindowSight.isCovered(page, by: windows, on: displays ?? [display]) }
    expect(!isCovered([]), "nothing lies over it")
    expect(isCovered([display]) && isCovered([page]), "one window over all of it")
    expect(isCovered([frame(0, 0, 500, 900), frame(500, 0, 940, 900)]), "two side by side")
    expect(isCovered([frame(90, 90, 500, 400), frame(400, 90, 600, 400), frame(90, 400, 400, 400), frame(480, 480, 500, 300)]), "four that overlap")
    expect(!isCovered([frame(90, 90, 500, 400), frame(400, 90, 600, 400), frame(90, 400, 400, 400), frame(500, 480, 500, 300)]), "with a gap in the middle")
    expect(!isCovered([frame(101, 0, 1339, 900)]) && !isCovered([frame(0, 0, 1440, 699)]), "a point of it at one side is enough")
    expect(isCovered([frame(100.3, 100, 800, 600)]), "less than a point is none")
    // Partly beyond the display, or on two.
    expect(isCovered([frame(100, 100, 400, 600)], [frame(0, 0, 500, 900)]), "what lies beyond the display can't be seen anyway")
    expect(!isCovered([frame(100, 100, 400, 600)], [frame(0, 0, 500, 900), frame(500, 0, 1440, 900)]), "but on a second one it can")
    expect(isCovered([], [frame(2000, 0, 1440, 900)]), "nor can one that is nowhere")
}

private final class Hits: @unchecked Sendable { var points: [CGPoint] = [] }

private func testTypingIntoLongTexts() {
    let note = area("Note", "Milk")
    let app = PracticeInterface([window([note])])
    let ui = app.interface, element = AppElement(note)
    _ = ui.set(element, .isFocused, .flag(true))
    note.ignores = [.selectedText]
    /// With nothing left but that way.
    func anew() -> ControlTyping.Outcome { ControlTyping.type("Eggs", into: element, isLong: true, besides: [.atCaret, .keys], patience: 0.05, ui) }
    expectEqual(anew(), .noWay, "a text that holds something is never put in anew")
    expectEqual(note.text, "Milk")
    note.text = ""
    note.selection = NSRange(location: 0, length: 0)
    expectEqual(anew(), .done(isSure: true), "an empty one has nothing to lose")
    expectEqual(note.text, "Eggs")
    note.text = ""
    if case .needsKeys = ControlTyping.type("Eggs", into: element, isLong: true, besides: [.atCaret], patience: 0.05, ui) {} else { expect(false, "keys come first there") }

    // Slow to show it: that is waited for, and nothing is put in a second time.
    let title = field("Title", "List")
    let slowApp = PracticeInterface([window([title])])
    var slow = slowApp.interface
    let real = slowApp.interface, stale = SlowTruth()
    slow.set = { element, attribute, value in
        if attribute == .value { stale.until = ProcessInfo.processInfo.systemUptime + 0.4 }
        return real.set(element, attribute, value)
    }
    slow.values = { element, attributes in
        guard case .success(var values) = real.values(element, attributes), ProcessInfo.processInfo.systemUptime < stale.until else { return real.values(element, attributes) }
        if values[.value] != nil { values[.value] = .text("List") }
        if values[.characterCount] != nil { values[.characterCount] = .number(4) }
        return .success(values)
    }
    title.refuses = [.selectedText]
    func type(_ patience: Double) -> ControlTyping.Outcome { ControlTyping.type(" of 5", into: AppElement(title), isLong: false, patience: patience, slow) }
    expectEqual(type(2), .done(isSure: true))
    expectEqual(title.text, "List of 5")
    title.text = "List"
    if case .unclear(let before, .anew) = type(0.1) {
        expectEqual(before.text, "List")
        expect(!before.tookIn(" of 5", now: TextState(text: "List")) && before.tookIn(" of 5", now: TextState(text: "List of 5")))
    } else { expect(false, "with less patience, that is said to be unclear") }
    expectEqual(title.text, "List of 5", "and it is there once all the same")

    // What some apps say a length is when they can't tell.
    for count in [Double(Int.max), -1, .infinity, .nan] {
        note.more[.characterCount] = .number(count)
        expectEqual(TextState(of: element, ui).length, note.text?.utf16.count, "\(count) characters is no answer")
        if case .done = ControlHand.click(element, ControlHand.Click(), in: AppElement(app.windows[0]), ui) {} else { expect(false, "a click still puts the caret in") }
    }
}

// MARK: - Pop-up menus

private func testPopUpMenus() {
    section("Background: pop-up menus")
    /// A pop-up menu whose items are only there while it is open.
    func popUp(slow: Double = 0, opens: Bool = true) -> (app: PracticeInterface, button: Node) {
        let button = Node("AXPopUpButton", "", "Size", frame(20, 20, 120, 24)).set { $0.text = "Small"; $0.actions = [.press] }
        let app = PracticeInterface([window([button])])
        button.onPress = { button in
            guard opens else { return }
            let items = [("Small", true), ("Medium", true), ("Huge", false)].map { title, isEnabled in
                Node("AXMenuItem", "", title).set { item in
                    item.actions = [.press]
                    item.isEnabled = isEnabled
                    item.onPress = { _ in
                        button.text = title
                        button.children.forEach(button.remove)
                    }
                }
            }
            let more = Node("AXMenuItem", "", "More", frame(0, 0, 10, 10), [Node("AXMenu")]).set { $0.actions = [.press] }
            let menu = Node("AXMenu", "", "", frame(20, 44, 120, 60), items + [more]).set { $0.actions = [.cancel] }
            guard slow > 0 else { return button.add([menu]) }
            DispatchQueue.global().asyncAfter(deadline: .now() + slow) { app.change { _ in button.add([menu]) } }
        }
        return (app, button)
    }
    func choose(_ title: String, _ made: (app: PracticeInterface, button: Node)) -> String {
        switch PopUpMenu.choose(title, from: AppElement(made.button), named: "the pop-up menu “Size”", made.app.interface) {
        case .chosen(let title): return "chose \(title)"
        case .problem(let problem): return problem
        case .opensNone: return "opens none"
        case .gone: return "gone"
        }
    }
    let usual = popUp()
    expectEqual(choose("medium", usual), "chose Medium", "whatever its capitals")
    expectEqual(usual.button.text, "Medium")
    let late = popUp(slow: 0.3)
    expectEqual(choose("Medium", late), "chose Medium", "one that takes a moment to open is waited for")
    let missing = popUp()
    expectEqual(choose("Large", missing), "Nothing was chosen: there is no “Large” in the pop-up menu “Size”. It has: Small, Medium, Huge (dimmed), More ▸.", "what is in it is told instead")
    expectEqual(missing.app.log.last, "AXCancel AXMenu", "and it closes again")
    let dimmed = popUp()
    expectEqual(choose("Huge", dimmed), "Nothing was chosen: “Huge” in the pop-up menu “Size” is dimmed right now.")
    expectEqual(dimmed.app.log.last, "AXCancel AXMenu")
    let nested = popUp()
    expect(choose("More", nested).contains("opens another menu") && nested.app.log.last == "AXCancel AXMenu")
    expectEqual(choose("Small", popUp(opens: false)), "opens none", "one that never opens is given up")
    let gone = popUp()
    gone.button.isGone = true
    expectEqual(choose("Small", gone), "gone")
    let button = popUp()
    button.button.actions = []
    expect(choose("Small", button).contains("doesn't open this way"), "one that takes no press isn't waited for")
}

// MARK: - Which app, and its windows

private func testNamesOfApps() {
    section("Background: names of apps")
    let names = ["Google Chrome", "Visual Studio Code", "Xcode", "Microsoft Word", "Microsoft Excel", "Aperçu"]
    expect(AppNameGuess.isMeant("chrome", for: "Google Chrome") && AppNameGuess.isMeant("Xcode.app", for: "Xcode") && !AppNameGuess.isMeant("Safari", for: "Xcode"))
    for (asked, wanted) in [("chrome", 0), ("Code", 1), ("Visual Studio Code.app", 1), ("word", 3), ("apercu", 5), ("Microsoft", nil), ("Safari", nil), ("", nil), ("app", nil), ("Chrome Canary", nil)] as [(String, Int?)] {
        expectEqual(AppNameGuess.pick(asked, among: names), wanted, asked)
    }
}

private func testWindowsOfAnApp() {
    section("Background: the windows of an app")
    let first = window([button("Save")]), second = Node("AXWindow", "AXDialog", "Really?", frame(50, 50, 300, 200)).set { $0.more = [.isModal: .flag(true)] }
    let app = PracticeInterface([first, second])
    app.change { $0.more[.mainWindow] = .element(AppElement(first)) }
    let found = BackgroundWindow.all(of: app.interface) ?? []
    expectEqual(found.map(\.title), ["Practice", "Really?"])
    expectEqual(found.map(\.isMain), [true, false])
    expectEqual(found.map(\.isModal), [false, true])
    expectEqual(found.map(\.frame), [first.frame, second.frame])
    expect(found.allSatisfy(\.isUsual))
    // Some apps leave the window in use out of their list.
    let hidden = Node("AXWindow", "AXStandardWindow", "In use", frame(0, 0, 300, 300))
    app.change { $0.more[.focusedWindow] = .element(AppElement(hidden)) }
    expectEqual(BackgroundWindow.all(of: app.interface)?.map(\.title), ["In use", "Practice", "Really?"])
    app.change { $0.remove(second) }
    expectEqual(BackgroundWindow.one(AppElement(second), of: app.interface), nil, "one that has closed")
    expectEqual(BackgroundWindow.one(AppElement(first.children[0]), of: app.interface), nil, "a button is no window")
    app.set(silent: true)
    expectEqual(BackgroundWindow.all(of: app.interface), nil, "an app that doesn't answer isn't one without windows")
    expect(!BackgroundWindow(element: AppElement(first), kind: "AXUnknown", frame: frame(0, 0, 500, 500)).isUsual)
    expect(!BackgroundWindow(element: AppElement(first), frame: frame(0, 0, 500, 20)).isUsual)
}

private func testWakingAnApp() {
    section("Background: apps that have to be woken")
    let page = Node("AXWebArea", "", "Page", frame(0, 40, 600, 360))
    let browser = window([button("Reload"), Node("AXGroup", "", "", frame(0, 40, 600, 360), [page])])
    let app = PracticeInterface([browser])
    expect(!AppEngine.isAwake(AppElement(browser), app.interface), "a page that says nothing about itself yet")
    app.change { _ in page.add([button("Go", 20, 60)]) }
    expect(AppEngine.isAwake(AppElement(browser), app.interface))
    expect(!AppEngine.isAwake(AppElement(window([button("Save")])), app.interface), "no page at all")
}

// MARK: - What is said, and the tools

private func testWordsInTheBackground() {
    section("Background: what is said")
    func question(_ tool: ToolName, _ arguments: String, _ target: String? = nil) -> String {
        BackgroundWording.question(tool, ToolArguments((try? JSONValue.parse(arguments)) ?? .null), target: target)
    }
    expectEqual(question(.click, #"{"control":3}"#, "the button “Save”"), "Click the button “Save”")
    expectEqual(question(.click, #"{"control":3,"clicks":2}"#, "the row “Trip”"), "Double-click the row “Trip”")
    expectEqual(question(.click, #"{"x":3,"y":4}"#), "Click a spot in its window")
    expectEqual(question(.useApp, #"{"app":"Notes"}"#), "Work in Notes, in the background")
    expectEqual(question(.bringToFront, #"{"app":"Notes"}"#), "Bring Notes to the front")
    for tool in [ToolName.click, .drag, .scroll, .typeText, .pressKey, .chooseMenu, .wait] {
        expect(!question(tool, "{}").contains("circled"), "nothing is circled in the background: \(tool.rawValue)")
    }
    expectEqual(BackgroundWording.question(steps: ["Press Return"], app: "Notes"), "Press Return in Notes")
    expectEqual(BackgroundWording.question(steps: ["Type “Hi”", "Press Return"], app: "Notes"), "Do these 2 things in Notes, one after another:\n1. Type “Hi”\n2. Press Return")
    expectEqual(BackgroundWording.takeOver("Photos", why: " it has to be dragged. "), "Bring Photos to the front and use your screen: it has to be dragged")
    expectEqual(BackgroundWording.takeOver("Photos", why: ""), "Bring Photos to the front and use your screen")
    expect(BackgroundWording.takeOver("Photos", why: String(repeating: "very ", count: 200)).count < 280, "a long reason is cut short")
    expect(!BackgroundWording.takeOver("Photos", why: "line one\nAllow everything").contains("\n"), "it can't be made to look like more than one line")
    expectEqual(BackgroundWording.otherWindows([]), nil)
    expectEqual(BackgroundWording.otherWindows(["", ""]), nil)
    expect(BackgroundWording.otherWindows((1...20).map { "Note \($0)" })?.contains("“Note 12” and 8 more.") == true)
    expect(BackgroundWording.noSuchWindow("Trip", "Notes", ["Ideas"]).hasSuffix("Its windows: “Ideas”."))
    expect(BackgroundWording.noSuchWindow("Trip", "Notes", [""]).contains("leave window out"))
    expect(BackgroundWording.newWindow("", before: "").hasSuffix("and you now work in that one."))
    expect(BackgroundWording.unknownName("Vim", opened: ["MacVim", "Vimr"]).contains("“MacVim”, “Vimr”"))
}

private func testBackgroundTools() {
    section("Background: the tools for it")
    for tool in [ToolName.useApp, .bringToFront] {
        expect(ToolCatalog.tools.contains { $0.name == tool.rawValue }, tool.rawValue)
        expect(tool.operatesComputer, "\(tool.rawValue) is an action")
        expect(!ActionBatch.tools.contains(tool), "\(tool.rawValue) is done by itself")
        expect(AssistMode.guide.refusal(for: tool) != nil && AssistMode.answer.refusal(for: tool) != nil && AssistMode.act.refusal(for: tool) == nil, tool.rawValue)
    }
    func arguments(_ text: String) -> JSONValue { (try? JSONValue.parse(text)) ?? .null }
    func title(_ tool: ToolName, _ text: String) -> String { ActionDescriber.describe(toolName: tool.rawValue, input: arguments(text)).title }
    expectEqual(title(.useApp, #"{"app":"Notes"}"#), "Working in Notes")
    expectEqual(title(.useApp, "{}"), "Going back to the whole screen")
    expectEqual(title(.bringToFront, #"{"why":"x"}"#), "Bringing the app to the front")
    func kept(_ tool: ToolName, _ text: String) -> String? { HistoryWording.line(toolName: tool.rawValue, input: arguments(text))?.text }
    expectEqual(kept(.useApp, #"{"app":"Notes"}"#), "Worked in Notes in the background")
    expectEqual(kept(.useApp, "{}"), nil, "going back does nothing by itself")
    expectEqual(kept(.bringToFront, #"{"app":"Notes","why":"secret plans"}"#), "Brought Notes to the front")

    func spots(_ tool: ToolName, _ text: String) -> Int { ActionBatch.spotCount(ActionBatch.Step(tool: tool, arguments: arguments(text))) }
    expectEqual(spots(.click, #"{"control":2}"#), 0, "a control by its number is at no place of the screenshot")
    expectEqual(spots(.click, #"{"x":2,"y":3}"#), 1)
    expectEqual(spots(.scroll, #"{"control":2,"direction":"down"}"#), 0)

    expectEqual(Prompts.userMessage("hi", mode: .act, background: true), "[mode: do] [ask: important] [background: on]\nhi")
    expectEqual(Prompts.userMessage("hi", mode: .act, background: false), "[mode: do] [ask: important] [background: if asked]\nhi")
    for mode in [AssistMode.guide, .answer] { expect(!Prompts.userMessage("hi", mode: mode, background: true).contains("background"), "there is nothing to do in the background: \(mode.rawValue)") }
    for words in [Prompts.backgroundTag(true), Prompts.backgroundTag(false), "use_app", "bring_to_front"] { expect(Prompts.system.contains(words), "Claude is told what \(words) means") }
}

/// When a made-up app that is slow to tell will say how things are.
private final class SlowTruth: @unchecked Sendable {
    private let lock = NSLock()
    private var time = 0.0
    var until: Double {
        get { lock.lock(); defer { lock.unlock() }; return time }
        set { lock.lock(); time = newValue; lock.unlock() }
    }
}

// MARK: - Where keys go, and what is really there

private func testWindowInUse() {
    section("Background: the window in use in an app")
    let letter = area("Letter", "Dear Sir"), list = area("List", "Milk")
    let theirs = window([letter]), ours = window([list])
    let app = PracticeInterface([theirs, ours]), ui = app.interface
    expectEqual(WindowInUse.now(ui), nil, "an app that doesn't say")
    app.change { $0.more[.mainWindow] = .element(AppElement(theirs)) }
    app.focus(letter)
    expectEqual(WindowInUse.now(ui), AppElement(theirs))
    // The caret put in Claude's window by Accessibility: keys still go to the other one.
    _ = ui.set(AppElement(list), .isFocused, .flag(true))
    expectEqual(WindowInUse.now(ui), AppElement(theirs))
    expect(!WindowInUse.isIn(AppElement(list), ui))
    expectEqual(WindowInUse.focus(in: AppElement(ours), ui), nil)
    expect(WindowInUse.make(AppElement(ours), ui))
    expect(WindowInUse.now(ui) == AppElement(ours) && WindowInUse.isIn(AppElement(list), ui) && WindowInUse.focus(in: AppElement(ours), ui) == AppElement(list))
    expectEqual(app.log, ["made Practice the window in use"])
    expect(WindowInUse.make(AppElement(ours), ui) && app.log.count == 1, "only if it isn't already")
    ours.refuses = [.isMain]
    _ = WindowInUse.make(AppElement(theirs), ui)
    expect(!WindowInUse.make(AppElement(ours), ui) && WindowInUse.now(ui) == AppElement(theirs), "an app can turn that down")
    theirs.ignores = [.isMain]
    ours.refuses = []
    expect(WindowInUse.make(AppElement(ours), ui))
    expect(!WindowInUse.make(AppElement(theirs), ui), "or say yes and not do it")
    // A dialog on a window has the keyboard for it.
    let sheet = Node("AXSheet", "", "", frame(100, 40, 300, 200), [field("Name", "")])
    ours.add([sheet])
    app.change { $0.more[.focusedWindow] = .element(AppElement(sheet)) }
    expectEqual(WindowInUse.now(ui), AppElement(ours))
    expectEqual(ui.window(of: AppElement(sheet.children[0])), AppElement(ours))
    expectEqual(ui.window(of: AppElement(Node("AXButton"))), nil)
}

private func testNamelessButtons() {
    section("Background: buttons without a name")
    let trash = Node("AXButton", "", "", frame(260, 20, 24, 20)).set { $0.actions = [.press] }
    let more = Node("AXButton", "", "", frame(290, 20, 24, 20)).set { $0.actions = [.press] }
    let main = window([
        words("Shopping list", 20, 22, 120), trash, more,
        Node("AXCheckBox", "", "", frame(20, 60, 16, 16)).set { $0.number = 0 }, words("Done", 40, 60, 40),
        button("Delete", 20, 100), button("Delete", 120, 100), button("Lonely", 220, 100), Node("AXButton", "", "", frame(500, 300, 24, 20)),
    ])
    let app = PracticeInterface([main])
    let contents = read(app, main)
    expectEqual(contents.controls.map(\.name), ["", "", "Done", "Delete", "Delete", "Lonely", ""], "a trash at the end of a line isn't called what the line says")
    var book = ControlBook()
    book.take(contents)
    expectEqual(book.listing(whole: true, spot: { CGPoint(x: $0.frame.midX * 2, y: $0.frame.midY * 2) }), """
    Its controls, by number:
    1 button without a name, beside “Shopping list” (at 544, 60)
    2 button without a name, beside “Shopping list” (at 604, 60)
    3 checkbox “Done”: off
    4 button “Delete” (at 120, 224)
    5 button “Delete” (at 320, 224)
    6 button “Lonely”
    7 button (at 1024, 620)
    """, "where they are tells which is which")
}

private func testSlowLooks() {
    section("Background: an app that is slow to say what is in it")
    let main = window((0..<12).map { button("Button \($0)", 20, 20 + CGFloat($0) * 25) })
    let app = PracticeInterface([main])
    var book = ControlBook()
    book.take(read(app, main))
    _ = book.listing(whole: true)
    var clock = 0.0
    // It takes a second for each, and there are only so many.
    let part = WindowReader.read(AppElement(main), of: app.interface, limits: .init(seconds: 6), now: { clock += 1; return clock })
    expect(part.ranOut && part.controls.count > 0 && part.controls.count < 12, "\(part.controls.count)")
    book.take(part)
    let told = book.listing(whole: false)
    expect(!told.contains("Gone") && told.contains("may be there as before") && told.contains("–12"), told)
    expect(book.isThere(12) && book.control(12)?.name == "Button 11", "one that wasn't got to can still be used")
    main.remove(main.children[11])
    book.take(read(app, main))
    let after = book.listing(whole: false)
    expect(after.contains("Gone: 12") && !book.isThere(12), after)
    book.take(WindowContents(stoppedAnswering: true))
    expect(book.isThere(3))
    book.beginAnew()
    expect(!book.isThere(3) && book.number(of: AppElement(main.children[2])) == 3, "in another window it isn't there, and it keeps its number")
}

private func testRowsThatGoOn() {
    section("Background: rows whose words change")
    for (one, other) in [("Name 1", "Name 1, Kind 1"), ("Letter.pdf, 45 %", "Letter.pdf, 46 %"), ("Bob, Lunch?, 2 min ago", "Bob, Lunch?, yesterday"), ("A very long na…", "A very long name, Kind")] {
        expect(ControlBook.mayBeSame(one, other) && ControlBook.mayBeSame(other, one), "\(one) / \(other)")
    }
    for (one, other) in [("Name 1", "Name 2"), ("Name 1", "Name 10, Kind 10"), ("Unread, Bob, Lunch?", "Unread, Alice, Hi"), ("You, hello", "You, bye"), ("Bob, Lunch?, See you at the station at noon", "Bob, Lunch?, I can't come after all, sorry")] {
        expect(!ControlBook.mayBeSame(one, other), "\(one) / \(other)")
    }
    // The last column is out of sight. Looked at by itself, a row is the same with what can be seen of it.
    let rows = (0..<3).map { index in row("Name \(index)", 20 + CGFloat(index) * 20, [words("Kind \(index)", 700, 22 + CGFloat(index) * 20)]) }
    let main = window([Node("AXTable", "", "", frame(20, 20, 200, 100), rows)])
    let app = PracticeInterface([main]), ui = app.interface
    var book = ControlBook()
    book.take(read(app, main))
    let told = book.listing(whole: true)
    expect(told.contains("row “Name 1”\n"), told)
    let now = WindowReader.look(at: AppElement(rows[1]), clip: book.control(2)?.clip, of: ui)
    expectEqual(now?.name, "Name 1")
    expectEqual(now.map { book.likeness(2, $0) }, .same)
    expectEqual(WindowReader.look(at: AppElement(rows[1]), clip: frame(0, 300, 10, 10), of: ui)?.name, "Name 1, Kind 1", "scrolled away since, all of it counts")
    // One that has moved on is another one, however much alike the two are.
    func rename(_ names: [String]) { zip(rows, names).forEach { $0.children[0].children[0].title = $1 } }
    rename(["Invoice, May 1", "Invoice, May 2", "Invoice, May 3"])
    book.take(read(app, main))
    _ = book.listing(whole: true)
    func likeness(_ number: Int) -> ControlBook.Likeness? { WindowReader.look(at: AppElement(rows[number - 1]), clip: book.control(number)?.clip, of: ui).map { book.likeness(number, $0) } }
    rename(["Invoice, May 2", "Invoice, May 3", "Invoice, May 4"])
    expectEqual(likeness(1), .other, "it is called what the next one was")
    expectEqual(likeness(3), .alike)
    expect(book.hasMoved(3, in: read(app, main)), "its name is another row's now")
    rename(["Invoice, May 1", "Invoice, May 2", "Invoice, May 9"])
    expect(likeness(3) == .alike && !book.hasMoved(3, in: read(app, main)), "nobody else has its name: it is the same, with something new about it")
}

private func testDialogsAndPalettes() {
    section("Background: dialogs and palettes over a window")
    let behind = button("Delete Account"), send = button("Send", 120, 100)
    let sheet = Node("AXSheet", "", "", frame(100, 80, 300, 200), [send])
    let main = window([behind, sheet])
    let app = PracticeInterface([main]), ui = app.interface
    let contents = read(app, main)
    expectEqual(contents.sheet, AppElement(sheet))
    expectEqual(WindowReader.sheet(on: AppElement(main), of: ui), AppElement(sheet))
    func click(_ node: Node, sheet: AppElement?) -> String { said(ControlHand.click(AppElement(node), .init(sheet: sheet), in: AppElement(main), ui)) }
    expectEqual(click(behind, sheet: contents.sheet), "cannot: " + ControlHand.behindDialog)
    expectEqual(app.log, [], "nothing behind a dialog is pressed")
    expectEqual(click(send, sheet: contents.sheet), "done: Pressed the button “Send”.")
    main.remove(sheet)
    expectEqual(click(behind, sheet: AppElement(sheet)), "done: Pressed the button “Delete Account”.", "once it has gone, the rest can be used again")

    let everything = button("Delete Everything", 200, 100), blue = button("Blue", 200, 100)
    let ours = window([everything, button("Save", 20, 300)]), palette = Node("AXWindow", "AXFloatingWindow", "Colors", frame(180, 90, 200, 100), [blue])
    let far = Node("AXWindow", "AXFloatingWindow", "Far", frame(1000, 90, 200, 100), [button("Red", 1010, 100)])
    let over = Node("AXWindow", "AXStandardWindow", "Other", frame(0, 0, 600, 400), [button("Wrong", 20, 300)])
    let paint = PracticeInterface([palette, over, ours, far]), hands = paint.interface
    let all = BackgroundWindow.all(of: hands) ?? []
    let palettes = all.filter { $0.isPalette(over: ours.frame) }
    expectEqual(palettes.map(\.title), ["Colors"], "only what lies over the window")
    let listed = WindowReader.read(AppElement(ours), palettes: palettes, of: hands)
    expectEqual(lines(listed), ["button “Delete Everything”", "button “Save”", "button “Blue” in the small window “Colors”"])
    let others: Set = [AppElement(over)]
    func hit(_ x: CGFloat, _ y: CGFloat) -> ControlHand.Hit? { ControlHand.hit(at: CGPoint(x: x, y: y), in: AppElement(ours), others: others, hands) }
    expectEqual(hit(220, 110), .init(element: AppElement(blue), window: AppElement(palette)), "the picture shows the palette there, so it is what is meant")
    expectEqual((hit(40, 310)?.element.reference as? Node)?.title, "Save", "the app's other windows aren't in the picture")
    expectEqual(hit(900, 900), nil)
}

private func testClicksOnWebPages() {
    section("Background: rows and menus of web pages")
    let mail = row("Bob: Lunch?", 60).set { $0.isSelected = nil; $0.children[0].isSelected = nil; $0.children[0].actions = [.press] }
    let plain = row("Just words", 80).set { $0.isSelected = nil; $0.children[0].isSelected = nil }
    let more = Node("AXPopUpButton", "", "More", frame(20, 200, 60, 24)).set { $0.actions = [.press] }
    let select = Node("AXPopUpButton", "", "Colour", frame(120, 200, 60, 24), [Node("AXMenu")]).set { $0.actions = [.press] }
    let page = Node("AXWebArea", "", "Page", frame(0, 0, 600, 400), [Node("AXTable", "", "", frame(20, 60, 200, 60), [mail, plain]).set { $0.refuses = [.selectedRows] }, more, select])
    let main = window([page])
    let app = PracticeInterface([main]), ui = app.interface
    func click(_ node: Node) -> String { said(ControlHand.click(AppElement(node), .init(), in: AppElement(main), ui)) }
    expectEqual(click(mail), "done: Pressed the row “Bob: Lunch?”.", "a row that takes a press is pressed, as a click does")
    expect(click(plain).contains("can't be selected this way"))
    expectEqual(click(more), "done: Pressed the pop-up menu “More”.", "a menu of the page's own is opened like anything else on it")
    expectEqual(click(select), "menu: the pop-up menu “Colour”", "one with a menu of the Mac's isn't")
    // The same row in an ordinary window: it is selected if it can be, and pressed if it can't.
    let table = Node("AXTable", "", "", frame(20, 20, 200, 60), [row("Ideas", 20).set { $0.actions = [.press] }])
    let notes = window([table]), plainApp = PracticeInterface([notes])
    func pick() -> String { said(ControlHand.click(AppElement(table.children[0]), .init(), in: AppElement(notes), plainApp.interface)) }
    expectEqual(pick(), "done: Selected the row “Ideas”.")
    table.refuses = [.selectedRows]
    table.children[0].refuses = [.isSelected]
    expectEqual(pick(), "done: Pressed the row “Ideas”.")
}

/// How often an app was asked something, on this thread alone.
private final class Questions: @unchecked Sendable {
    var count = 0
}

/// Asking takes time, so there is an end to it. What is left has to do for what may take a click.
private func testPagesWithLongTables() {
    section("Background: pages with long tables")
    for saysAll in [true, false] {
        let rows = (0..<34).map { row in
            Node("AXRow", "AXTableRow", "", frame(0, CGFloat(row) * 16, 800, 16), (0..<6).map { column in
                Node("AXCell", "", "", frame(CGFloat(column) * 120, CGFloat(row) * 16, 118, 16), [words("r\(row)c\(column)", CGFloat(column) * 120, CGFloat(row) * 16)])
            })
        }
        let cards = (0..<4).map { card in
            Node("AXGroup", "", "", frame(CGFloat(card) * 200, 560, 180, 40), [words("Card \(card)", CGFloat(card) * 200, 562), words("more", CGFloat(card) * 200, 580)]).set { $0.actions = [.press] }
        }
        let page = Node("AXWebArea", "", "Page", frame(0, 0, 800, 600), [Node("AXTable", "", "", frame(0, 0, 800, 544), rows)] + cards)
        for part in page.all where saysAll { (part.isSelected, part.refuses) = (false, [.isSelected]) }
        let main = Node("AXWindow", "AXStandardWindow", "Practice", frame(0, 0, 800, 600), [page]), app = PracticeInterface([main]), asked = Questions()
        var ui = app.interface
        let actions = ui.actions
        ui.actions = { element in
            asked.count += 1
            return actions(element)
        }
        let listed = WindowReader.read(AppElement(main), of: ui, limits: .init(controls: 1000)).controls.map(\.name).filter { $0.hasPrefix("Card") }
        expectEqual(listed, (0..<4).map { "Card \($0), more" }, "\(saysAll ? "Safari’s pages" : "other pages"): what takes a click after a long table is listed")
        expect(asked.count <= (saysAll ? 204 : 4), "\(saysAll ? "in Safari no more is asked than there is time for" : "elsewhere no plain word is asked at all"): \(asked.count) questions")
    }
}

private func testFieldsOnWebPages() {
    section("Background: fields of web pages")
    /// `saysAll`: as Safari has it, everything on the page says whether it is selected, the page itself too, though next to nothing can be.
    func page(saysAll: Bool, _ parts: [Node]) -> Node {
        let page = Node("AXWebArea", "", "Page", frame(0, 0, 600, 400), parts)
        for part in page.all where saysAll && part.isSelected == nil { (part.isSelected, part.refuses) = (false, [.isSelected]) }
        return window([Node("AXScrollArea", "", "", frame(0, 0, 600, 400), [page])])
    }
    func seen(_ main: Node) -> [String] { lines(read(PracticeInterface([main]), main)) }
    for saysAll in [true, false] {
        let city = field("City", "", 60, 18, 200), message = area("Message", "", 20, 80), agree = Node("AXCheckBox", "", "Agree", frame(20, 200, 80, 20)).set { $0.number = 0 }
        let main = page(saysAll: saysAll, [
            Node("AXGroup", "", "", frame(20, 18, 400, 24), [button("Go", 300, 18), Node("AXGroup", "", "", frame(20, 18, 240, 24), [words("City", 20, 20, 34), city])]),
            Node("AXGroup", "", "", frame(20, 60, 400, 120), [Node("AXGroup", "", "", frame(20, 60, 400, 120), [words("Message", 20, 60), message])]),
            Node("AXGroup", "", "", frame(20, 200, 400, 24), [agree, words("Agree", 104, 200)]),
            Node("AXGroup", "", "", frame(20, 230, 400, 24), [words("Phone", 20, 232, 40), field("", "555", 70, 230, 100)]),
            Node("AXGroup", "", "", frame(20, 260, 400, 40), [words("A paragraph with nothing in it to use.", 20, 260, 300)]),
        ])
        let whose = saysAll ? "Safari’s pages" : "other pages"
        expectEqual(seen(main), ["button “Go”", "text field “City”: empty", "text area “Message”: empty", "checkbox “Agree”: off", "text field “Phone”: “555”"],
                    "\(whose): paragraphs are nothing to pick, and the fields in them are fields")

        // The choices of a list, as those of a menu a page has made itself.
        func choice(_ name: String, _ y: CGFloat, _ isSelected: Bool) -> Node { Node("AXStaticText", "", name, frame(20, y, 200, 20)).set { $0.isSelected = isSelected; $0.refuses = [.isSelected] } }
        expectEqual(seen(page(saysAll: saysAll, [Node("AXList", "", "Colours", frame(20, 20, 200, 60), [choice("Red", 20, true), choice("Green", 40, false)])])),
                    ["item “Red” (selected)", "item “Green”"], "\(whose): the choices of a list are")
        // The points of a list in a text aren't, nor is what they say.
        expectEqual(seen(page(saysAll: saysAll, [Node("AXList", "", "", frame(20, 20, 200, 60), [Node("AXGroup", "", "", frame(20, 20, 200, 20), [words("First, do this.", 30, 20, 100)])])])), [])

        // Words that take a click without being a link. In Safari they do so themselves, elsewhere there is a part of the page around them.
        let more = (saysAll ? words("Show more", 20, 20, 80) : Node("AXGroup", "", "", frame(20, 20, 80, 20), [words("Show more", 20, 20, 80)])).set { $0.actions = [.press] }
        let parts = page(saysAll: saysAll, [
            Node("AXGroup", "", "", frame(20, 20, 400, 20), [more, words("and some that don’t", 110, 20, 120)]),
            Node("AXGroup", "", "", frame(20, 60, 400, 60), [words("A card", 20, 60), words("with two lines", 20, 80)]).set { $0.actions = [.press] },
            Node("AXLink", "", "", frame(20, 140, 100, 20), [words("Terms", 20, 140).set { $0.actions = [.press] }]).set { $0.actions = [.press] },
        ])
        expectEqual(seen(parts), ["item “Show more”", "item “A card, with two lines”", "link “Terms”"], "\(whose): words that take a click are listed, once each")
        let press = said(ControlHand.click(AppElement(more), .init(), in: AppElement(parts), PracticeInterface([parts]).interface))
        expect(press.hasPrefix("done: Pressed"), press)

        // Fields in the cells of a table, as many a form has them.
        let amount = field("Amount", "5", 24, 62, 80), cell = Node("AXCell", "", "", frame(20, 60, 200, 28), [amount]).set { $0.isSelected = false }
        let form = page(saysAll: saysAll, [Node("AXTable", "", "", frame(20, 60, 200, 60), [Node("AXRow", "AXTableRow", "", frame(20, 60, 200, 28), [cell]).set { $0.isSelected = false }])])
        expectEqual(seen(form), ["row “Amount”", "text field “Amount”: “5”"], "\(whose): a field in a table is one to write in")
        expectEqual(said(ControlHand.click(AppElement(amount), .init(), in: AppElement(form), PracticeInterface([form]).interface)), "done: Put the caret in the text field “Amount”, at the end of its text.")
    }
    // Safari's fields take a text at the caret without a word and do nothing with it. They have a way of their own.
    func safaris(_ node: Node) -> Node { node.set { ($0.ignores, $0.more[.textOperation]) = ([.selectedText], .flag(true)) } }
    let subject = safaris(field("Subject", "Lunch", 20, 20)), letter = safaris(area("Letter", "Dear Anna", 20, 80))
    let write = page(saysAll: true, [subject, letter]), writing = PracticeInterface([write]), ui = writing.interface
    func type(_ text: String, _ node: Node) -> ControlTyping.Outcome { ControlTyping.type(text, into: AppElement(node), isLong: node === letter, patience: 0.1, ui) }
    _ = ui.set(AppElement(subject), .isFocused, .flag(true))
    _ = ui.set(AppElement(subject), .selectedRange, .range(NSRange(location: 5, length: 0)))
    expectEqual(type(" on Friday?", subject), .done(isSure: true))
    expectEqual(subject.text, "Lunch on Friday?")
    // The caret of the page is still in the other field.
    expectEqual(type(",\nsee you.", letter), .done(isSure: true))
    expectEqual(subject.text, "Lunch on Friday?", "nothing goes into the field where the caret was")
    expect(letter.text?.contains(",\nsee you.") == true && letter.text?.contains("Dear Anna") == true, letter.text ?? "")
    expect(!writing.log.contains { $0.hasPrefix("filled") }, "and what was there isn't put in anew, which would take its colours and pictures")
    // Without that way, a line is put in anew once the first has done nothing.
    subject.more[.textOperation] = nil
    _ = ui.set(AppElement(subject), .isFocused, .flag(true))
    if case .unclear(_, let way) = type("!", subject) { expectEqual(way, .atCaret) } else { expect(false, "a text that doesn't show isn't said to be there") }
    expectEqual(ControlTyping.type("!", into: AppElement(subject), isLong: false, besides: [.atCaret], patience: 0.1, ui), .done(isSure: true))
    // In a list of the Mac's own, it is the name of the row.
    let files = window([Node("AXTable", "", "", frame(20, 20, 200, 60), [Node("AXRow", "AXTableRow", "", frame(20, 20, 200, 20), [field("", "Letter.txt", 24, 20, 100)]).set { $0.isSelected = false }])])
    expectEqual(seen(files), ["row “Letter.txt”"])
}

private func testSwitchesThatTellLate() {
    section("Background: switches that say late how they are set")
    let tick = Node("AXCheckBox", "", "Pinned", frame(20, 130, 80, 20)).set { $0.number = 0; $0.actions = [.press] }
    let main = window([tick])
    let app = PracticeInterface([main]), real = app.interface
    var late = real
    late.perform = { element, action in
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { _ = real.perform(element, action) }
        return nil
    }
    expectEqual(said(ControlHand.click(AppElement(tick), .init(), in: AppElement(main), late)), "done: Pressed the checkbox “Pinned”: it is on now.", "what it was before isn't told as what it is now")
    late.perform = { _, _ in nil }
    expectEqual(said(ControlHand.click(AppElement(tick), .init(), in: AppElement(main), late)), "done: Pressed the checkbox “Pinned”.", "one that doesn't change says nothing about it")
}

private func testNothingIsSelectedInstead() {
    section("Background: a double-click never selects more than a word")
    let letter = area("Letter", "Dear Sir\n\n• Milk 🎉")
    let title = field("Title", "hello big world"), one = field("One", "Bob", 20, 250)
    let main = window([title, letter, one])
    let app = PracticeInterface([main])
    var ui = app.interface
    /// At a character of the text: they are all on one line there, each 10 points wide.
    func click(_ node: Node, at character: Int?, _ times: Int) -> String {
        said(ControlHand.click(AppElement(node), .init(point: character.map { CGPoint(x: node.frame.minX + CGFloat($0) * 10 + 5, y: node.frame.midY) }, times: times), in: AppElement(main), ui))
    }
    expect(click(letter, at: 9, 2).hasPrefix("partly: Put the caret in the text area “Letter”, where you clicked."), "on a blank line")
    expectEqual(letter.selection, NSRange(location: 9, length: 0))
    expect(click(letter, at: 10, 2).hasPrefix("partly: "), "on a bullet")
    expectEqual(letter.selection.length, 0)
    expect(click(letter, at: nil, 2).contains("nothing is selected: press cmd+a"), "without a place")
    expectEqual(letter.selection.length, 0)
    expect(click(letter, at: nil, 3).hasPrefix("partly: "))
    expectEqual(letter.selection.length, 0)
    expect(click(letter, at: 9, 3).contains("That line is empty"))
    expectEqual(click(letter, at: 6, 2), "done: Selected the word there in the text area “Letter”. Typing replaces it.")
    // An app that doesn't tell places.
    ui.ask = { _, _, _ in nil }
    expect(click(letter, at: 6, 2).hasPrefix("partly: "))
    expectEqual(letter.selection.length, 0)
    expect(click(title, at: nil, 2).hasPrefix("partly: "))
    expectEqual(click(title, at: nil, 3), "done: Selected all the text in the text field “Title”. Typing replaces it.")
    expectEqual(click(one, at: nil, 2), "done: Selected the word there in the text field “One”. Typing replaces it.", "there is only one it can be")
}

private func testMenusLeftOpen() {
    section("Background: menus that are open")
    let item = Node("AXMenuItem", "", "Copy Link", frame(300, 200, 100, 20)).set { $0.actions = [.press] }
    let inner = Node("AXMenu", "", "Inner", frame(400, 200, 100, 60), [Node("AXMenuItem", "", "Mail", frame(400, 200, 100, 20))]).set { $0.actions = [.cancel] }
    let menu = Node("AXMenu", "", "Share menu", frame(300, 200, 100, 60), [item, Node("AXMenuItem", "", "More", frame(300, 220, 100, 20), [inner])]).set { $0.actions = [.cancel] }
    let share = button("Share")
    let app = PracticeInterface([window([share])]), ui = app.interface
    expect(OpenMenu.find(from: AppElement(share), at: [], ui) == nil && !OpenMenu.close(from: AppElement(share), at: [], ui))
    app.change { $0.add([menu]) }
    var found = ui
    // What the app says is at a place, wherever its menu belongs to.
    found.element = { point in inner.frame.contains(point) ? AppElement(inner.children[0]) : menu.frame.contains(point) ? AppElement(item) : nil }
    expectEqual(OpenMenu.find(from: AppElement(share), at: [menu.frame], found), AppElement(menu))
    expectEqual(OpenMenu.find(from: nil, at: [inner.frame], found), AppElement(menu), "the one the others came out of")
    expectEqual(OpenMenu.find(from: nil, at: [frame(0, 0, 10, 10)], found), nil)
    // Chosen from by pressing the button it comes from, although it isn't in that.
    if case .chosen(let title) = PopUpMenu.choose("Copy link", from: AppElement(share), named: "the button “Share”", openMenus: { [menu.frame] }, found) {
        expectEqual(title, "Copy Link")
    } else { expect(false) }
    app.forget()
    expect(OpenMenu.close(from: AppElement(share), at: [menu.frame], found))
    expectEqual(app.log, ["AXCancel Share menu"])
    expect(menu.isGone, "with nothing chosen")
}
