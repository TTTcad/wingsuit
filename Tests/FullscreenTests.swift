import CoreGraphics
import Foundation

// Unit tests for the words beside Claude's cursor, for apps in full screen, for picking from menus by
// title, and for keys and buttons that are held.

func runFullscreenTests() {
    testLabels()
    testStandardLabels()
    testLabelPlaces()
    testLabelsInTheHistory()
    testKeysThatAreHeld()
    testClicksAndDragsThatAreHeld()
    testMouseMovedByAnAmount()
    testPlacesInAnApp()
    testWaysOfThePointer()
    testWhoseMovementItIs()
    testMenuPaths()
    testMenuTitles()
    testWhatClaudeHearsAboutMenus()
    testAppsInFullScreen()
    testEdgesOfTheScreen()
    testPointerAfterwards()
    testSlidesBetweenSpaces()
    testEmptyPictures()
    testWhatClaudeIsOffered()
}

private func arguments(_ text: String) -> ToolArguments { ToolArguments((try? JSONValue.parse(text)) ?? .null) }
private func value(_ text: String) -> JSONValue { (try? JSONValue.parse(text)) ?? .null }

/// What reading arguments complains of, or nothing.
private func complaint(_ body: () throws -> Void) -> String {
    do { try body() } catch { return "\(error)" }
    return ""
}

// MARK: Labels

private func testLabels() {
    section("The words beside Claude's cursor")
    func cleaned(_ text: String) -> String? { ActionLabel.cleaned(text) }
    expectEqual(cleaned("Opening Settings"), "Opening Settings")
    expectEqual(cleaned("  opening   settings… "), "Opening settings", "no dots at the end: the status line adds its own")
    expectEqual(cleaned("Opening Settings..."), "Opening Settings")
    expectEqual(cleaned("Saving."), "Saving")
    expectEqual(cleaned("Is this right?"), "Is this right?")
    expectEqual(cleaned("“Opening Settings”"), "Opening Settings", "nor quotes around all of it")
    expectEqual(cleaned("\"Opening Settings\""), "Opening Settings")
    expectEqual(cleaned("« Ouvrir les réglages »"), "Ouvrir les réglages")
    expectEqual(cleaned("Choosing “Save As…”"), "Choosing “Save As…”", "but those inside stay")
    expectEqual(cleaned("Opening\nSettings\tnow"), "Opening Settings now", "on one line")
    expectEqual(cleaned("Opening\u{0007}\u{001B}[31m Settings"), "Opening [31m Settings", "no control characters")
    expectEqual(cleaned("Opening \u{202E}sgnitteS\u{202C}"), "Opening sgnitteS", "nothing that turns the text around")
    expectEqual(cleaned("Zero\u{200B}width"), "Zerowidth")
    expectEqual(cleaned("Family 👨‍👩‍👧 album"), "Family 👨‍👩‍👧 album", "an emoji made of several stays one")
    for nothing in ["", "   ", "…", "\"\"", "\u{0000}", "—", "🎉"] { expectEqual(cleaned(nothing), nil, "nothing to show: \(nothing.debugDescription)") }
    // A capital letter first, unless the word has its own.
    expectEqual(cleaned("öffne die Einstellungen"), "Öffne die Einstellungen")
    expectEqual(cleaned("iPhone einrichten"), "iPhone einrichten")
    expectEqual(cleaned("设置"), "设置")
    // Not too long, and never half a word.
    let long = cleaned("Opening the settings of the printer in the office on the third floor") ?? ""
    expect(long.count <= ActionLabel.longest + 1 && long.hasSuffix("…") && long.hasPrefix("Opening the settings"), long)
    expect((cleaned(String(repeating: "a", count: 500)) ?? "").count <= ActionLabel.longest + 1)

    expectEqual(ActionLabel.given(in: arguments(#"{"label":"Opening Settings"}"#)), "Opening Settings")
    expectEqual(ActionLabel.given(in: arguments(#"{"label":null}"#)), nil)
    expectEqual(ActionLabel.given(in: arguments(#"{"label":{"a":1}}"#)), nil, "a label that makes no sense is left out; the action is done all the same")
    expectEqual(ActionLabel.given(in: arguments("{}")), nil)
}

private func testStandardLabels() {
    section("The words when Claude gives none")
    func label(_ tool: ToolName, _ text: String = "{}") -> String { ActionLabel.words(tool, arguments(text)) }
    expectEqual(label(.click), "Clicking")
    expectEqual(label(.click, #"{"clicks":2}"#), "Double-clicking")
    expectEqual(label(.click, #"{"button":"RIGHT"}"#), "Right-clicking")
    expectEqual(label(.click, #"{"hold_seconds":2}"#), "Holding the button")
    expectEqual(label(.drag), "Dragging")
    expectEqual(label(.scroll, #"{"direction":"down"}"#), "Scrolling")
    expectEqual(label(.typeText, #"{"text":"my secret plan"}"#), "Typing…", "never what is typed")
    expectEqual(label(.pressKey, #"{"keys":"cmd+s"}"#), "Pressing ⌘S")
    expectEqual(label(.pressKey, #"{"keys":"return"}"#), "Pressing Return", "a key by itself by its name")
    expectEqual(label(.pressKey, #"{"keys":"w","hold_seconds":2,"hold_keys":["space"]}"#), "Holding Space and W")
    expectEqual(label(.pressKey, #"{"keys":"nonsense+q"}"#), "Pressing a key")
    expectEqual(label(.moveMouse, #"{"x":1,"y":2}"#), "Pointing")
    expectEqual(label(.moveMouse, #"{"by_x":100}"#), "Moving the mouse")
    expectEqual(label(.chooseMenu, #"{"path":["File","Export As…"]}"#), "Choosing Export As…")
    expectEqual(label(.openApp, #"{"name":"Safari"}"#), "Opening Safari")
    expectEqual(label(.openURL, #"{"url":"https://www.apple.com/mac"}"#), "Opening www.apple.com")
    expectEqual(label(.doActions, #"{"actions":[{"action":"scroll","label":"Looking for the recipe"},{"action":"click"}]}"#), "Looking for the recipe",
                "a list begins with its first action")
    for tool in ToolName.allCases where tool.operatesComputer {
        expect(!label(tool).isEmpty && label(tool).count <= ActionLabel.longest + 1, "\(tool.rawValue): \(label(tool))")
        expectEqual(label(tool, #"{"label":"opening settings"}"#), "Opening settings", "Claude's own words come first: \(tool.rawValue)")
    }

    // The status line in the chat says the same.
    func status(_ tool: String, _ text: String) -> String { ActionLabel.status(toolName: "mcp__wingsuit__\(tool)", input: value(text)) }
    expectEqual(status("click", #"{"x":1,"y":2,"label":"Opening Settings"}"#), "Opening Settings…")
    expectEqual(status("click", #"{"x":1,"y":2}"#), "Clicking…")
    expectEqual(status("type_text", #"{"text":"hello"}"#), "Typing…", "not two of them")
    expectEqual(status("choose_menu", #"{"path":["File","Export As…"]}"#), "Choosing Export As…")
    expectEqual(status("screenshot", "{}"), "Looking at your screen…")
    expectEqual(status("wait", "{}"), "Waiting a moment…", "as it always was")
    expectEqual(status("something_else", "{}"), "Working…")

    // The steps in the chat use Claude's words too, but show what is typed as it is.
    func title(_ tool: String, _ text: String) -> String { ActionDescriber.describe(toolName: tool, input: value(text)).title }
    expectEqual(title("click", #"{"x":1,"y":2,"label":"Opening Settings"}"#), "Opening Settings")
    expectEqual(title("press_key", #"{"keys":"cmd+s","label":"Saving"}"#), "Saving")
    expectEqual(title("type_text", #"{"text":"banana bread","label":"Typing the search"}"#), "Typing “banana bread”")
    expectEqual(title("choose_menu", #"{"path":["File","Export As…"]}"#), "Choosing File › Export As…")
    expectEqual(title("move_mouse", #"{"by_x":10}"#), "Moving the mouse")
    expectEqual(title("click", #"{"hold_seconds":1}"#), "Holding the mouse button")
    expectEqual(title("do_actions", #"{"actions":[{"action":"click","label":"Opening the menu"},{"action":"click","label":"Choosing Export"},{"action":"press_key","keys":"return"}]}"#),
                "Opening the menu, choosing Export and pressing Return")
    expectEqual(title("do_actions", #"{"actions":[{"action":"wait"},{"action":"click","label":"URL kopieren"}]}"#), "Waiting a moment and URL kopieren",
                "a word that is all capitals stays so")
}

private func testLabelPlaces() {
    section("Where the label goes")
    let display = CGSize(width: 1440, height: 900), size = CGSize(width: 140, height: 26)
    let whole = CGRect(origin: .zero, size: display)
    func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect { LabelPlace.frame(tip: CGPoint(x: x, y: y), size: size, display: display) }
    let usual = frame(500, 400)
    expect(usual.minX > 500 && usual.minY > 400 && usual.minX < 530 && usual.minY < 430, "right below the arrow, to its right: \(usual)")
    // The arrow is about 11 points wide and 17 high, from its tip.
    let arrow = CGRect(x: 500, y: 400, width: 11, height: 17)
    expect(!usual.intersects(arrow), "clear of the arrow")
    let right = frame(1400, 400)
    expect(right.maxX <= 1400 && right.minY > 400, "on the left near the right edge: \(right)")
    let bottom = frame(500, 890)
    expect(bottom.maxY <= 890 && bottom.minX > 500, "above near the bottom: \(bottom)")
    let corner = frame(1439, 899)
    expect(corner.maxX < 1439 && corner.maxY < 899, "above and to the left in the corner: \(corner)")
    for x in stride(from: CGFloat(0), through: 1440, by: 40) {
        for y in stride(from: CGFloat(0), through: 900, by: 30) { expect(whole.contains(frame(x, y)), "whole, on the display: \(x), \(y)") }
    }
    let huge = LabelPlace.frame(tip: CGPoint(x: 100, y: 100), size: CGSize(width: 2000, height: 26), display: display)
    expectEqual(huge.minX, LabelPlace.margin, "wider than the display, it begins at its edge")
}

private func testLabelsInTheHistory() {
    section("The history: Claude's words, never what it typed")
    func lines(_ actions: [(String, String)]) -> [String] {
        var draft = HistoryDraft(text: "x", mode: "act", date: Date(timeIntervalSince1970: 0))
        for (index, action) in actions.enumerated() {
            draft.actionStarted(id: "\(index)", toolName: "mcp__wingsuit__\(action.0)", input: value(action.1))
            draft.actionEnded(id: "\(index)", state: .done)
        }
        return draft.finish(outcome: .done, reply: "", model: "").actions.map(\.text)
    }
    func click(_ label: String) -> (String, String) { ("click", #"{"x":1,"y":2,"label":"\#(label)"}"#) }
    func typing(_ text: String) -> (String, String) { ("type_text", #"{"text":"\#(text)"}"#) }
    expectEqual(lines([click("Opening Settings"), ("press_key", #"{"keys":"cmd+s","label":"Saving the note"}"#), ("scroll", #"{"direction":"down"}"#)]),
                ["Clicked: Opening Settings", "Pressed ⌘S: Saving the note", "Scrolled down"])
    expectEqual(lines([("type_text", #"{"text":"banana bread","label":"Typing banana bread"}"#)]), ["Typed text (12 characters)"], "never with typing")
    // Once something is typed, none of Claude's words are kept, whichever comes first: they can say it in many ways.
    expectEqual(lines([click("Searching for banana bread"), typing("banana bread recipe"), click("Opening the result")]), ["Clicked", "Typed text (19 characters)", "Clicked"])
    for (typed, label) in [("HIV test results", "Looking up HIV"), ("HIV test results", "Checking the health result"), ("Lunch with Ana and Tom", "Inviting Ana and Tom"), ("$1,200.00", "Entering 1200"),
                           ("divorces lawyers near me", "Finding a divorce lawyer"), ("给妈妈买生日礼物", "搜索生日礼物"), ("乳がんの治療法", "乳がんについて検索")] {
        let kept = lines([click(label), typing(typed), ("press_key", #"{"keys":"return","label":"\#(label)"}"#)])
        expectEqual(kept, ["Clicked", "Typed text (\(typed.count) characters)", "Pressed Return"], "typed “\(typed)”, said “\(label)”")
    }
    expectEqual(lines([("do_actions", #"{"actions":[{"action":"click","x":1,"y":2,"label":"Finding Dana"},{"action":"type_text","text":"dana"},{"action":"click","x":1,"y":2,"label":"Opening the result"}]}"#)]),
                ["Clicked", "Typed text (4 characters)", "Clicked"], "in a list too")
    let circle = ("highlight", #"{"items":[{"x":1,"y":2,"label":"Your HIV result"},{"x":3,"y":4,"label":"The date"}]}"#)
    expectEqual(lines([circle]), ["Circled “Your HIV result” and 1 more"])
    expectEqual(lines([circle, typing("HIV test results"), circle]), ["Showed you where to click", "Typed text (16 characters)", "Showed you where to click"], "nor what it writes beside a circle")
    expectEqual(lines([click("Opening Settings"), ("type_text", #"{"text":""}"#), click("Opening Sound")]), ["Clicked: Opening Settings", "Tried to type nothing", "Clicked: Opening Sound"], "nothing typed gives nothing away")

    // A menu item says what it is by itself, unless its title has a word of what was typed.
    expectEqual(lines([("choose_menu", #"{"path":["File","Export As…"],"label":"Exporting it"}"#), ("choose_menu", #"{"path":["File","Save"],"app":"Pages"}"#)]),
                ["Chose File › Export As…", "Chose File › Save in Pages"])
    let save = ("choose_menu", #"{"path":["File","Save"]}"#), document = ("choose_menu", #"{"path":["Window","Divorce lawyer"],"app":"Pages"}"#)
    expectEqual(lines([save, document, typing("divorces lawyers near me"), save, document]),
                ["Chose File › Save", "Chose something from a menu in Pages", "Typed text (24 characters)", "Chose File › Save", "Chose something from a menu in Pages"])
    func shares(_ title: String, _ typed: String) -> Bool { ActionLabel.sharesWords(title, with: ["something else", typed]) }
    expect(shares("Crème Brûlée", "creme for the cake") && shares("Report 4417", "4417") && shares("Bananas", "banana bread"), "in any case, with or without accents, whatever its ending")
    expect(shares("搜索生日礼物", "给妈妈买生日礼物") && shares("バナナブレッド", "バナナのレシピ") && shares("생일 선물", "엄마 생일선물"), "where words aren't set apart by spaces")
    expect(!shares("Export As PDF…", "banana bread") && !shares("设置", "给妈妈买生日礼物") && !shares("", "banana") && !ActionLabel.sharesWords("Save", with: []))

    expectEqual(lines([("click", #"{"x":1,"y":2,"hold_seconds":2}"#), ("press_key", #"{"keys":"w","hold_seconds":1.5}"#), ("press_key", #"{"keys":"space","hold_keys":["w"]}"#),
                       ("drag", #"{"button":"right"}"#), ("move_mouse", #"{"by_x":100}"#)]),
                ["Clicked and held for 2 seconds", "Held W for 1.5 seconds", "Pressed Space while holding W", "Dragged with the right button", "Moved the mouse"])
}

// MARK: Held keys and buttons

private func testKeysThatAreHeld() {
    section("Keys that are held")
    func keys(_ text: String) -> KeyPresses? { try? KeyPresses(arguments(text)) }
    func problem(_ text: String) -> String { complaint { _ = try KeyPresses(arguments(text)) } }
    let plain = keys(#"{"keys":"cmd+shift+z","repeat":3}"#)
    expect(plain?.combo == KeyCombo(modifiers: [.command, .shift], key: .character("z")) && plain?.times == 3 && plain?.isPlain == true && plain?.isShortcut == true)
    expectEqual(keys(#"{"keys":"tab","repeat":99}"#)?.times, 50)
    let walking = keys(#"{"keys":"w","hold_seconds":2}"#)
    expect(walking?.seconds == 2 && walking?.held.isEmpty == true && walking?.isPlain == false && walking?.isShortcut == false)
    let running = keys(#"{"keys":"space","hold_keys":["w","shift"],"hold_seconds":1}"#)
    expectEqual(running?.held, [.key(.character("w")), .modifier(.shift)], "a modifier can be held by itself")
    expectEqual(running?.label, "Holding W, Shift and Space")
    expectEqual(keys(#"{"keys":"space","hold_keys":"[\"w\"]"}"#)?.held, [.key(.character("w"))], "a list sent as text")
    expectEqual(keys(#"{"keys":"w","hold_keys":["shift+a"],"hold_seconds":1}"#)?.held, [.modifier(.shift), .key(.character("a"))])
    expectEqual(keys(#"{"keys":"W","hold_seconds":1}"#)?.combo, KeyCombo(modifiers: [], key: .character("w")), "held, a capital is only a way to write the key")
    expectEqual(keys(#"{"keys":"W"}"#)?.combo, KeyCombo(modifiers: [.shift], key: .character("w")), "pressed once, it is the capital letter")
    expectEqual(keys(#"{"keys":"w","hold_keys":["w"],"hold_seconds":1}"#)?.held, [], "the same key isn't held twice")
    expectEqual(keys(#"{"keys":"shift+tab","hold_keys":["shift"]}"#)?.held, [], "nor the same modifier")
    expect(keys(#"{"keys":"tab","hold_keys":["cmd"],"repeat":2}"#)?.isShortcut == true, "with Command held, another app may come to the front")
    expect(keys(#"{"keys":"w","hold_keys":["ctrl"],"hold_seconds":2}"#)?.isShortcut == false, "but Control is held to crouch")
    let shift = keys(#"{"keys":"shift","hold_seconds":2}"#)
    expect(shift?.combo == nil && shift?.held == [.modifier(.shift)] && shift?.seconds == 2 && shift?.times == 1, "a modifier alone is held")
    let onlyHeld = keys(#"{"hold_keys":["a","w"]}"#)
    expect(onlyHeld?.combo == nil && onlyHeld?.seconds == 1, "without a time, keys that are only held get a second")
    expectEqual(keys(#"{"keys":"w","hold_seconds":0.01}"#)?.seconds, nil, "too short to be more than a press")
    expectEqual(keys(#"{"keys":"w","hold_seconds":60}"#)?.seconds, 10, "ten seconds at most")

    expect(problem("{}").contains("\"keys\""), problem("{}"))
    expect(problem(#"{"keys":"shift"}"#).contains("only modifier keys"), problem(#"{"keys":"shift"}"#))
    expect(problem(#"{"keys":"w","hold_keys":["nokey"]}"#).contains("Unknown key"), problem(#"{"keys":"w","hold_keys":["nokey"]}"#))
    expect(problem(#"{"keys":"w","hold_keys":[3]}"#).contains("names of keys"))
    expect(problem(#"{"keys":"w","hold_keys":["a","s","d","e","f","g"]}"#).contains("5 keys"))
    expect(problem(#"{"keys":"w","hold_seconds":4,"repeat":4}"#).contains("16 seconds"), problem(#"{"keys":"w","hold_seconds":4,"repeat":4}"#))

    func question(_ text: String) -> String { ActionDescriber.approvalQuestion(toolName: "press_key", input: value(text)) }
    expectEqual(question(#"{"keys":"w","hold_seconds":2}"#), "Hold down W for 2 seconds")
    expectEqual(question(#"{"keys":"space","hold_keys":["w"],"hold_seconds":1}"#), "Hold down W and Space for 1 second")
    expectEqual(question(#"{"keys":"space","hold_keys":["w"],"repeat":3}"#), "Press Space 3 times while holding down W")
    expectEqual(question(#"{"keys":"e","hold_seconds":0.5,"repeat":2}"#), "Hold down E for 0.5 seconds, 2 times")
    expectEqual(question(#"{"keys":"cmd+return"}"#), "Press Command-Return", "as before")

    // What a key does to the keys that come after it, by itself or with others held.
    func moves(_ text: String) -> Bool { ActionBatch.movesKeyboard(ActionBatch.Step(tool: .pressKey, arguments: value(text))) }
    for text in [#"{"keys":"cmd+tab"}"#, #"{"keys":"tab","hold_keys":["cmd"]}"#, #"{"hold_keys":["cmd","tab"]}"#, #"{"keys":"ctrl+a"}"#, #"{"keys":"return"}"#, #"{"keys":"escape","hold_seconds":1}"#,
                 #"{"keys":"w","hold_keys":["return"]}"#, #"{"keys":"nonsense+q"}"#, "{}"] { expect(moves(text), "another app or window may come to the front: \(text)") }
    for text in [#"{"keys":"tab"}"#, #"{"keys":"down","repeat":5}"#, #"{"keys":"space","hold_keys":["w","shift"]}"#, #"{"hold_keys":["w"]}"#, #"{"keys":"w","hold_keys":["ctrl"]}"#] {
        expect(!moves(text), "nothing else comes to the front: \(text)")
    }
    expectEqual(keys(#"{"keys":"tab","hold_keys":["cmd"]}"#)?.label, "Pressing ⌘⇥", "a modifier that is held is part of what is pressed")
    expectEqual(keys(#"{"keys":"tab","hold_keys":["cmd","shift"]}"#)?.title, "Pressing Shift-Command-Tab")
    expectEqual(keys(#"{"keys":"space","hold_keys":["w","shift"]}"#)?.label, "Pressing ⇧Space while holding W")
    expectEqual(keys(#"{"keys":"space","hold_keys":["w"]}"#)?.title, "Pressing Space while holding W")

    // Long enough for a game that draws 30 pictures a second, short enough not to be noticed.
    expect(HandTiming.press >= 0.045 && HandTiming.press <= 0.06 && HandTiming.betweenPresses >= 1.0 / 30)
    // Several in a row anywhere else take as long as they always did: 54 ms each.
    expect(abs(HandTiming.quickPress + HandTiming.betweenQuickPresses - 0.054) < 0.0001)
    expectEqual(HandTiming.words(1), "1 second")
    expectEqual(HandTiming.words(2), "2 seconds")
    expectEqual(HandTiming.words(0.25), "0.3 seconds")
}

private func testClicksAndDragsThatAreHeld() {
    section("Clicks and drags that are held")
    let long = ClickHow(arguments(#"{"x":1,"y":2,"hold_seconds":3}"#))
    expect(long.seconds == 3 && !long.inPlace)
    expect(ClickHow(arguments(#"{"in_place":true}"#)).inPlace && ClickHow(arguments("{}")) == ClickHow(arguments(#"{"in_place":false,"hold_seconds":0}"#)))
    expect(complaint { _ = try ClickHow(checking: arguments(#"{"hold_seconds":"long"}"#)) }.contains("must be a number"))
    for mixed in [#"{"x":700,"y":400,"in_place":true}"#, #"{"x":0,"in_place":true}"#, #"{"y":"4","in_place":"yes"}"#] {
        expect(complaint { _ = try ClickHow(checking: arguments(mixed)) }.contains("not both"), "at a spot or in place, not both: \(mixed)")
    }
    for fine in [#"{"x":700,"y":400,"in_place":false}"#, #"{"x":null,"y":null,"in_place":true}"#] { expectEqual(complaint { _ = try ClickHow(checking: arguments(fine)) }, "", fine) }

    func question(_ tool: String, _ text: String) -> String { ActionDescriber.approvalQuestion(toolName: tool, input: value(text)) }
    expectEqual(question("click", #"{"x":1,"y":2,"hold_seconds":3}"#), "Click the circled spot and hold for 3 seconds")
    expectEqual(question("click", #"{"in_place":true,"button":"right"}"#), "Right-click without moving the mouse", "it may not be where the pointer is, on the chat to allow it")
    expectEqual(question("drag", #"{"from_x":1,"from_y":2,"to_x":90,"to_y":80,"button":"right","seconds":2}"#), "Drag with the right button from circle 1 to circle 2")
    expectEqual(question("drag", #"{"from_x":1,"from_y":2,"to_x":90,"to_y":80,"button":"left"}"#), "Drag from circle 1 to circle 2")
    expectEqual(question("move_mouse", #"{"by_x":300,"by_y":-40}"#), "Move the mouse 300 to the right and 40 up")
    expectEqual(question("choose_menu", #"{"path":["File","Export As…"],"app":"Pages"}"#), "Choose File › Export As… in Pages")
    expectEqual(question("choose_menu", #"{"path":["File","Export As…"]}"#), "Choose File › Export As…")

    // Only what is at a spot of the screenshot is circled.
    func step(_ tool: ToolName, _ text: String) -> ActionBatch.Step { ActionBatch.Step(tool: tool, arguments: value(text)) }
    expectEqual([step(.click, #"{"x":1,"y":2}"#), step(.click, #"{"in_place":true}"#), step(.moveMouse, #"{"x":1,"y":2}"#), step(.moveMouse, #"{"by_x":5}"#),
                 step(.drag, "{}"), step(.chooseMenu, #"{"path":["File"]}"#)].map(ActionBatch.spotCount), [1, 0, 1, 0, 2, 0])
    expectEqual(question("do_actions", #"{"actions":[{"action":"move_mouse","by_x":-200},{"action":"click","in_place":true},{"action":"click","x":5,"y":6},{"action":"choose_menu","path":["File","Save"]}]}"#),
                "Do these 4 things, one after another:\n1. Move the mouse 200 to the left\n2. Click without moving the mouse\n3. Click the circled spot\n4. Choose File › Save")
}

private func testMouseMovedByAnAmount() {
    section("A mouse moved by an amount")
    func amount(_ text: String) -> MouseMove? { (try? MouseMove.amount(arguments(text))) ?? nil }
    func problem(_ text: String) -> String { complaint { _ = try MouseMove.amount(arguments(text)) } }
    expect(amount(#"{"x":1,"y":2}"#) == nil && problem(#"{"x":1,"y":2}"#).isEmpty, "to a place, as always")
    expect(amount(#"{"by_x":300}"#)?.right == 300 && amount(#"{"by_x":300}"#)?.down == 0)
    expect(amount(#"{"by_y":"-20"}"#)?.down == -20)
    expect(problem(#"{"x":1,"y":2,"by_x":5}"#).contains("not both"))
    expect(problem(#"{"by_x":0,"by_y":0}"#).contains("nothing would move"))
    expect(problem(#"{"by_x":9000}"#).contains("3000"))
    expectEqual(amount(#"{"by_x":-5,"by_y":7}"#)?.words, "5 to the left and 7 down")

    for (dx, dy) in [(300.0, -41.0), (1, 0), (0, -7), (-2999.6, 1234.5), (12, 12), (13, 0)] {
        let steps = MouseSteps.split(dx: dx, dy: dy)
        expect(steps.reduce(0) { $0 + $1.dx } == Int(dx.rounded()) && steps.reduce(0) { $0 + $1.dy } == Int(dy.rounded()), "the small moves add up: \(dx), \(dy)")
        expect(!steps.isEmpty && steps.count <= MouseSteps.most, "\(steps.count) of them")
        let longest = steps.map { max(abs($0.dx), abs($0.dy)) }.max() ?? 0
        expect(longest <= max(13, Int(max(abs(dx), abs(dy))) / MouseSteps.most + 2), "each a small one: \(longest)")
    }
    expect(MouseSteps.split(dx: 0.2, dy: -0.3).isEmpty && MouseSteps.split(dx: .nan, dy: 1).isEmpty)
    expect(Double(MouseSteps.most) * MouseSteps.pause < 1.5, "however far, it doesn't take long")

    // Where the pointer goes along: never to an edge, where the menu bar or the Dock would come out.
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var place = CGPoint(x: 700, y: 450)
    for step in MouseSteps.split(dx: 3000, dy: -3000) { place = MouseSteps.place(from: place, by: step, on: display) }
    expect(place.x < 1440 - 60 && place.x > 1300 && place.y > 60 && place.y < 100, "it stops well before the corner: \(place)")
    let atEdge = MouseSteps.place(from: CGPoint(x: 2, y: 450), by: MouseSteps.Step(dx: -9, dy: 0), on: display)
    expectEqual(atEdge.x, 2, "at an edge already, it goes no further out")
    expectEqual(MouseSteps.place(from: CGPoint(x: 2, y: 450), by: MouseSteps.Step(dx: 9, dy: 3), on: display), CGPoint(x: 11, y: 453), "but back in")
    // A game in a window: outside of it, the pointer would be over another app.
    let window = CGRect(x: 40, y: 60, width: 420, height: 320)
    place = CGPoint(x: window.midX, y: window.midY)
    for step in MouseSteps.split(dx: 900, dy: 700) { place = MouseSteps.place(from: place, by: step, on: window) }
    expect(window.insetBy(dx: 40, dy: 40).contains(place), "it stays well inside the window: \(place)")

    // What an event says of its way.
    expectEqual(MouseSteps.moved(from: CGPoint(x: 10.4, y: 20), to: CGPoint(x: 35.6, y: 12)), MouseSteps.Step(dx: 26, dy: -8))
    var points: [CGPoint] = (0...12).map { CGPoint(x: 100 + CGFloat($0) * 33.4, y: 50 + CGFloat($0) * 0.4) }
    let sum = zip(points, points.dropFirst()).map { MouseSteps.moved(from: $0, to: $1) }.reduce((0, 0)) { ($0.0 + $1.dx, $0.1 + $1.dy) }
    points = [points[0], points[12]]
    expect(sum.0 == 401 && sum.1 == 5, "nothing is lost to rounding along a drag: \(sum)")
}

private func testPlacesInAnApp() {
    section("Places in an app, for what has none of its own")
    let window = CGRect(x: 40, y: 60, width: 420, height: 320), palette = CGRect(x: 700, y: 100, width: 160, height: 200)
    let spots = PlacesInApp.spots(in: [window])
    expectEqual(spots.first, CGPoint(x: window.midX, y: window.midY), "the middle first")
    expect(spots.count == 25 && spots.allSatisfy(window.insetBy(dx: 20, dy: 20).contains) && Set(spots.map { "\($0)" }).count == 25, "then others, none near an edge")
    let distances = spots.map { hypot(($0.x - window.midX) / window.width, ($0.y - window.midY) / window.height) }
    expect(zip(distances, distances.dropFirst()).allSatisfy { $0 <= $1 + 0.0001 }, "further and further out")
    expectEqual(PlacesInApp.spots(in: [palette, window]).first, CGPoint(x: window.midX, y: window.midY), "a palette in front is not the window")
    expectEqual(PlacesInApp.spots(in: [palette, window]).count, 50, "but better than nothing")
    let second = CGRect(x: 500, y: 60, width: 400, height: 300)
    expectEqual(PlacesInApp.spots(in: [second, window]).first, CGPoint(x: second.midX, y: second.midY), "of two windows, the one in front")
    expect(PlacesInApp.spots(in: []).isEmpty && PlacesInApp.spots(in: [CGRect(x: 0, y: 0, width: 30, height: 900), .null]).isEmpty, "none in what is no window to do anything in")
}

/// A pointer that is moved by an amount: each small movement sets out from where the one before took it, though
/// the pointer may be some of them behind, or somebody may move it.
private func testWaysOfThePointer() {
    section("Where a movement by an amount goes on from")
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), home = CGPoint(x: 611.3, y: 450)
    /// Where `amount` to the right ends, with the pointer so many movements behind, and `meddle` moving it before each.
    func end(_ amount: Double, behind: Int, isTheirs: Bool = false, meddle: (Int, CGPoint) -> CGPoint = { _, now in now }) -> (last: CGPoint, places: [CGPoint]) {
        var way = [home]
        for (index, step) in MouseSteps.split(dx: amount, dy: 0).enumerated() {
            let now = meddle(index, way[max(way.count - 1 - behind, 0)])
            way.append(MouseSteps.place(from: MouseSteps.start(seenAt: now, way: way, isTheirs: isTheirs), by: step, on: screen))
        }
        return (way.last ?? home, way)
    }
    for behind in 0...4 {
        expect(abs(end(150, behind: behind).last.x - home.x - 150) < 0.01, "\(behind) movements behind, nothing is lost: \(end(150, behind: behind).last)")
    }
    // The user's own hand moves it on by 30 along the way: that comes on top.
    let pushed = end(120, behind: 0) { index, now in index == 4 ? CGPoint(x: now.x + 30, y: now.y) : now }
    expect(abs(pushed.last.x - home.x - 150) < 0.01, "\(pushed.last)")
    // A game puts it back in the middle for every picture: every movement is as long as it is meant to be.
    let game = end(300, behind: 0, isTheirs: true) { _, _ in home }
    expect(game.places.allSatisfy { $0.x - home.x <= MouseSteps.usualLength + 1 }, "\(game.places.map(\.x).max() ?? 0)")
}

private func testWhoseMovementItIs() {
    section("Whose hand moved the mouse")
    // Their hand has moved it a long way before: only what comes after counts.
    var hand = HandMoves()
    for _ in 0..<40 { hand.moved(by: CGVector(dx: 9, dy: -4)) }
    let before = hand
    expect(!hand.hasMoved(since: before) && !hand.hasTaken(since: before))
    hand.moved(by: .zero)
    expect(!hand.hasMoved(since: before), "macOS has events of its own that say nothing has moved")
    // A button that is held is let go for a hand that takes the mouse, not for one that only lies on it.
    for step in 0..<200 { hand.moved(by: CGVector(dx: step % 2 == 0 ? 1 : -1, dy: step % 3 == 0 ? 1 : -0.5)) }
    expect(hand.hasMoved(since: before) && !hand.hasTaken(since: before), "a hand that trembles stays where it is")
    var taking = hand
    var moves = 0
    while !taking.hasTaken(since: before), moves < 100 {
        taking.moved(by: CGVector(dx: -4, dy: 3))
        moves += 1
    }
    expect(moves <= 7, "a hand that takes the mouse is noticed after \(moves) movements")

    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let home = CGPoint(x: 700.4, y: 450.2), spot = CGPoint(x: 900, y: 300)
    // A game puts the pointer back in the middle for every picture it draws: that is no movement of the user's.
    var loan = PointerLoan(home: home, time: 0)
    var now = home
    for step in 1...12 {
        loan.willPut(at: CGPoint(x: 900 + CGFloat(step) * 20, y: 300), from: now, time: Double(step) * 0.01)
        now = CGPoint(x: 720, y: 450)
    }
    expectEqual(loan.returnPlace(from: now, time: 0.2, displays: [screen], userMoved: false), home, "the pointer goes home, wherever the app has put it meanwhile")
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    expectEqual(loan.returnPlace(from: CGPoint(x: 910, y: 300), time: 0.05, displays: [screen], userMoved: true), CGPoint(x: home.x + 10, y: home.y), "the user's own movement counts, as ever")
}

// MARK: Menus

private func testMenuPaths() {
    section("The way to a menu item")
    func path(_ text: String) -> [String]? { (try? MenuPath(arguments(text)))?.titles }
    expectEqual(path(#"{"path":["File","Export As…"]}"#), ["File", "Export As…"])
    expectEqual(path(#"{"path":[" File ","","Export To","PDF…"]}"#), ["File", "Export To", "PDF…"])
    expectEqual(path(#"{"path":"[\"File\",\"Save\"]"}"#), ["File", "Save"], "a list sent as text")
    expectEqual(path(#"{"path":"File > Export To › PDF…"}"#), ["File", "Export To", "PDF…"], "or written the way people write it")
    expectEqual(path(#"{"path":"File"}"#), ["File"])
    for wrong in ["{}", #"{"path":[]}"#, #"{"path":""}"#, #"{"path":[1,2]}"#, #"{"path":{"a":1}}"#, #"{"path":["  "]}"#] {
        expect(complaint { _ = try MenuPath(arguments(wrong)) }.contains("[\"File\", \"Export As…\"]"), "\(wrong) is explained: \(complaint { _ = try MenuPath(arguments(wrong)) })")
    }
    expect(complaint { _ = try MenuPath(arguments(#"{"path":["1","2","3","4","5","6","7","8","9"]}"#)) }.contains("at most 8"))
    expectEqual(MenuPath(titles: ["File", "Export As…"]).shown, "File › Export As…")
    // The app Claude names, if it names one: models sometimes fill in what they could leave out.
    func app(_ text: String) -> String? { (try? MenuPath.namedApp(arguments(text))) ?? nil }
    expect(app(#"{"app":" Pages "}"#) == "Pages" && app("{}") == nil && app(#"{"app":null}"#) == nil && app(#"{"app":""}"#) == nil && app(#"{"app":" \n "}"#) == nil)
    expect(complaint { _ = try MenuPath.namedApp(arguments(#"{"app":{"a":1}}"#)) }.contains("must be text"))
    expect((try? MenuPath(arguments(#"{"path":["File","New"]}"#)))?.isExact == false && (try? MenuPath(arguments(#"{"path":["File","New"],"\#(MenuPath.exactArgument)":true}"#)))?.isExact == true)
    expect(MenuPath(titles: ["Open Recent", String(repeating: "x", count: 200)]).shown.count < 70)
}

private func testMenuTitles() {
    section("Finding a title in a menu")
    func item(_ title: String, enabled: Bool = true, key: String? = nil, alternate: Bool = false, submenu: Bool = false, checked: Bool = false) -> MenuEntry {
        MenuEntry(title: title, isEnabled: enabled, isChecked: checked, hasSubmenu: submenu, key: key, isAlternate: alternate)
    }
    let file = [item("New", key: "N"), item("Open…", key: "O"), item("Open Recent", submenu: true), item(""), item("Close", key: "W"), item("Close All", key: "W", alternate: true),
                item("Save…", key: "S"), item("Duplicate", key: "S"), item("Save As…", key: "S", alternate: true), item("Rename…"), item("Export As PDF…"), item("Édition spéciale"),
                item("Page Setup…", key: "P"), item("Print…", key: "P")]
    func found(_ wanted: String, in menu: [MenuEntry], isAppMenu: Bool = false) -> String? { MenuTitles.find(wanted, in: menu, isAppMenu: isAppMenu).map { menu[$0].title } }
    expectEqual(found("New", in: file), "New")
    expectEqual(found("open...", in: file), "Open…", "three dots are the one character, in any case")
    expectEqual(found("Open", in: file), "Open…", "or left out")
    expectEqual(found("OPEN RECENT", in: file), "Open Recent")
    expectEqual(found("edition speciale", in: file), "Édition spéciale", "without its accents")
    expectEqual(found("Export as PDF", in: file), "Export As PDF…")
    expectEqual(found("Save", in: file), "Save…")
    expectEqual(found("Exprt", in: file), nil, "a guess is never taken for something else")
    expectEqual(found("Export", in: file), nil, "nor is half a title")
    expectEqual(found("", in: file), nil)
    expectEqual(found("…", in: file), nil)
    expectEqual(found("Close All", in: file), "Close All", "an item that shows only with Option held, by its exact title")
    expectEqual(found("Save As...", in: file), "Save As…")

    // What asks first is chosen rather than its twin that doesn't.
    let apple = [item("About This Mac"), item("System Settings…, 1 update"), item("App Store…, 12 updates"), item(""), item("Sleep"), item("Restart…"), item("Restart", alternate: true),
                 item("Shut Down…"), item("Shut Down", alternate: true), item("Log Out Dana…", key: "Q"), item("Log Out Dana", key: "Q", alternate: true)]
    for (wanted, title) in [("Shut Down", "Shut Down…"), ("shut down...", "Shut Down…"), ("Restart", "Restart…"), ("Log Out Dana", "Log Out Dana…")] {
        expectEqual(found(wanted, in: apple), title, "\(wanted): the one that asks before it does it")
    }
    expectEqual(found("System Settings…", in: apple), "System Settings…, 1 update", "the count macOS adds is no part of the title")
    expectEqual(found("system settings", in: apple), "System Settings…, 1 update")
    expectEqual(found("App Store", in: apple), "App Store…, 12 updates")
    // How macOS tells such twins: by their modifier keys (Shift 1, Option 2, Control 4, no Command 8).
    expect(MenuEntry.isAlternate(key: "W", modifiers: 2, after: ("W", 0)), "Close All, after Close")
    expect(MenuEntry.isAlternate(key: "S", modifiers: 3, after: ("S", 1)), "Save As…, after Duplicate")
    expect(MenuEntry.isAlternate(key: nil, modifiers: 10, after: (nil, 0)), "Restart, after Restart…")
    expect(!MenuEntry.isAlternate(key: "P", modifiers: 0, after: ("P", 1)), "Print…, after Page Setup…")
    expect(!MenuEntry.isAlternate(key: "S", modifiers: 1, after: ("S", 0)), "Save As… with Shift, after Save, is an item of its own")
    expect(!MenuEntry.isAlternate(key: nil, modifiers: 0, after: ("W", 0)) && !MenuEntry.isAlternate(key: nil, modifiers: 8, after: nil) && !MenuEntry.isAlternate(key: "H", modifiers: 2, after: ("H", 2)))

    // An arrow or a function key has a character of its own, though it prints as nothing; if an app leaves that out, the
    // number of the key does. Without either, “Step Out…” (⇧F7) would pass for an item nobody sees.
    expectEqual(MenuEntry.key("S", virtualKey: nil), "S")
    expectEqual(MenuEntry.key("\u{F70B}", virtualKey: 100), "\u{F70B}")
    expect(MenuEntry.key("", virtualKey: 100) == MenuEntry.key(nil, virtualKey: 100) && MenuEntry.key("", virtualKey: 100) != nil && MenuEntry.key("", virtualKey: nil) == nil && MenuEntry.key(nil, virtualKey: nil) == nil)
    for character in ["\u{F70B}", ""] {
        var above: (key: String?, modifiers: Int)?
        let debug = [("Remove Breakpoint", 8, 100), ("Remove All Breakpoints…", 9, 100), ("Remove All Breakpoints", 11, 100), ("Step Over", 8, 97), ("Step Out…", 9, 98)].map { title, modifiers, number -> MenuEntry in
            let key = MenuEntry.key(character.isEmpty ? "" : character + "\(number)", virtualKey: number)
            defer { above = (key, modifiers) }
            return MenuEntry(title: title, key: key, isAlternate: MenuEntry.isAlternate(key: key, modifiers: modifiers, after: above))
        }
        expectEqual(debug.map(\.isAlternate), [false, false, true, false, false], "only the twin with Option is hidden")
        expectEqual(found("Remove All Breakpoints", in: debug), "Remove All Breakpoints…", "the one that asks first")
        expectEqual(found("Step Out", in: debug), "Step Out…")
    }
    let bothHidden = [item("Remove All…", alternate: true), item("Remove All", alternate: true)]
    expectEqual(found("Remove All", in: bothHidden), "Remove All…", "of two that are hidden too")

    // What tells two items apart may be nothing but a sign: then Claude gets the list rather than the other one.
    let languages = [item("C"), item("C++"), item("Java"), item("Objective-C")]
    for (wanted, title) in [("C#", nil), ("Objective-C++", nil), ("c++", "C++"), ("Objective C", "Objective-C")] as [(String, String?)] { expectEqual(found(wanted, in: languages), title, wanted) }
    let amounts = [item("-10%"), item("10"), item("12"), item("15"), item("Speed +"), item("Speed -"), item("Move ←"), item("Move →")]
    for wanted in ["+10%", "10%", "1.5", "1/2", "1,5", "Speed", "Move", "Move ↑"] { expectEqual(found(wanted, in: amounts), nil, wanted) }
    let written = [item("E-mail Link"), item("Show “Report” (Draft)"), item("Sort (A → Z)"), item("Sort A → Z"), item("Zoom In")]
    expectEqual(found("Email Link", in: written), "E-mail Link", "a hyphen inside a word is easily left out")
    expectEqual(found("Show Report [draft]", in: written), "Show “Report” (Draft)", "and so are quotes and brackets")
    expectEqual(found("ZoomIn", in: written), "Zoom In")
    expectEqual(found("Sort “A → Z”", in: written), nil, "but not if it could be two")
    let commas = [item("Close, Don’t Save"), item("Delete, and Empty Trash"), item("Paris, France")]
    for wanted in ["Close", "Delete", "Paris"] { expectEqual(found(wanted, in: commas), nil, "only a count is no part of the title: \(wanted)") }

    // The very item the user allowed, and no other that is like it.
    func exactly(_ wanted: String, in menu: [MenuEntry]) -> String? { MenuTitles.find(wanted, in: menu, isExact: true).map { menu[$0].title } }
    let undo = [item("Undo Move to Trash", key: "Z"), item("Save…", key: "S")]
    expect(exactly("Undo Typing", in: undo) == nil && exactly("Undo", in: undo) == nil && exactly("Save", in: undo) == nil && exactly("save…", in: undo) == nil)
    expectEqual(exactly("Save…", in: undo), "Save…")
    expectEqual(exactly("Shut Down", in: apple), "Shut Down", "one that shows only with Option too, if that is what was allowed")
    expectEqual(MenuTitles.findMenu("Visual Studio Code", in: [item("Apple"), item("Code")], app: "Visual Studio Code", isExact: true), nil)

    // Items that have something after their name.
    let app = [item("About Visual Studio Code"), item("Settings…", key: ","), item("Hide Visual Studio Code", key: "H"), item("Hide Others", key: "H", alternate: true),
               item("Quit Visual Studio Code", key: "Q"), item("Quit and Keep Windows", key: "Q", alternate: true)]
    expectEqual(found("Quit", in: app, isAppMenu: true), "Quit Visual Studio Code")
    expectEqual(found("hide", in: app, isAppMenu: true), "Hide Visual Studio Code")
    expectEqual(found("About", in: app, isAppMenu: true), "About Visual Studio Code")
    expectEqual(found("Hide Others", in: app, isAppMenu: true), "Hide Others")
    expectEqual(found("Quit", in: app), nil, "only in the app's own menu")
    expectEqual(found("Quitter", in: [item("À propos de Plans"), item("Masquer Plans", key: "H"), item("Quitter Plans", key: "Q")], isAppMenu: true), "Quitter Plans", "in any language")
    let edit = [item("Annuler Saisie", key: "Z"), item("Rétablir", enabled: false, key: "Z"), item("Couper", key: "X"), item("Coller et adapter le style", key: "V")]
    expectEqual(found("Annuler", in: edit), "Annuler Saisie", "Undo says what it undoes, in any language")
    expectEqual(found("Coller", in: edit), nil, "but Paste is not Paste and Match Style")
    let quotes = [item("Show “Report”"), item("Don’t Save"), item("Zoom\u{00A0}In")]
    expectEqual(found("Show \"Report\"", in: quotes), "Show “Report”")
    expectEqual(found("don't save", in: quotes), "Don’t Save")
    expectEqual(found("Zoom In", in: quotes), "Zoom\u{00A0}In")
    let twins = [item("Untitled", enabled: false), item("Untitled")]
    expectEqual(MenuTitles.find("Untitled", in: twins), 1, "of two the same, the one that can be chosen")
    expectEqual(MenuTitles.find("untitled", in: [item("UNTITLED"), item("untitled")]), 1, "the very same title first")

    // The menu bar.
    let bar = [item("Apple"), item("Code"), item("File"), item("Edit"), item("Go")]
    func menu(_ wanted: String, app: String = "Visual Studio Code") -> Int? { MenuTitles.findMenu(wanted, in: bar, app: app) }
    expectEqual(menu("File"), 2)
    expectEqual(menu("Apple"), 0)
    expectEqual(menu("\u{F8FF}"), 0)
    expectEqual(menu("Apple menu"), 0)
    expectEqual(menu("Code"), 1)
    expectEqual(menu("Visual Studio Code"), 1, "the app's own menu, by the app's name")
    expectEqual(menu("Window"), nil)
}

private func testWhatClaudeHearsAboutMenus() {
    section("What Claude hears about menus")
    let entries = [MenuEntry(title: "New"), MenuEntry(title: ""), MenuEntry(title: "Open Recent", hasSubmenu: true), MenuEntry(title: "Save", isEnabled: false),
                   MenuEntry(title: "Show Toolbar", isChecked: true), MenuEntry(title: "Shut Down", isAlternate: true)]
    expectEqual(MenuTitles.listed(entries), "New, Open Recent ▸, Save (dimmed), Show Toolbar ✓; perhaps only with Option held: Shut Down",
                "as the user would see it, and apart from that what may only show with a key held")
    let missing = MenuTitles.notThere("Exprt", under: ["File"], in: entries)
    expect(missing.hasPrefix("Nothing was chosen: there is no “Exprt” in File. It has: New, ") && missing.contains("Give the path again"), missing)
    let noMenu = MenuTitles.notThere("Fiel", under: [], in: [MenuEntry(title: "Apple", hasSubmenu: true), MenuEntry(title: "File", hasSubmenu: true)])
    expectEqual(noMenu, "Nothing was chosen: there is no menu “Fiel”. The menus are: Apple, File.")
    expect(MenuTitles.notThere("PDF", under: ["File", "Export"], in: []).contains("File › Export is empty right now"))
    expect(MenuTitles.isMenu(["File", "Open Recent"], entries).hasPrefix("Nothing was chosen: File › Open Recent is a menu, not an item. It has: New"))
    expect(MenuTitles.dimmed(["File", "Save"]).contains("File › Save is dimmed right now"))
    expect(MenuTitles.isNoMenu(["File", "New"]).contains("File › New is an item"))
    expect(MenuTitles.keepsChanging(["File", "Open With", "Preview"]).contains("something else than File › Open With › Preview") && MenuTitles.tooSlow("Pages").contains("Pages takes too long"))
    let many = MenuTitles.listed((1...500).map { MenuEntry(title: "A rather long title number \($0)") })
    expect(many.count < MenuTitles.longestList + 40 && many.contains(" more"), "a long menu is cut short: \(many.suffix(40))")
}

// MARK: Full screen

private func testAppsInFullScreen() {
    section("Apps in full screen")
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func window(_ process: Int32, _ frame: CGRect, layer: Int = 0, onScreen: Bool = true) -> WindowFacts {
        WindowFacts(windowID: 1, bundleID: nil, appName: "", processID: process, frame: frame, layer: layer, isOnScreen: onScreen)
    }
    // As this Mac lists them: in full screen the menu bar's window waits above the top of the display.
    let bar = window(1, CGRect(x: 0, y: 0, width: 1440, height: 30), layer: 24)
    let hiddenBar = window(1, CGRect(x: 0, y: -62, width: 1440, height: 30), layer: 24)
    let filling = window(500, display)
    func look(_ windows: [WindowFacts], front: Int32? = 500, display: CGRect = display, hasMenuBar: Bool = true) -> FullScreen {
        FullScreen.look(windows, front: front, display: display, hasMenuBar: hasMenuBar)
    }
    expectEqual(look([filling, hiddenBar]), .barsHidden)
    expectEqual(look([filling]), .barsHidden, "the menu bar isn't listed at all")
    expectEqual(look([bar, filling]), .no, "the menu bar shows: it has slid out, or this is no full screen")
    expectEqual(look([bar, window(500, CGRect(x: 0, y: 30, width: 1440, height: 870))]), .no, "a window made as large as it goes")
    expectEqual(look([window(500, CGRect(x: 100, y: 100, width: 600, height: 400)), hiddenBar]), .no)
    expectEqual(look([window(700, display), hiddenBar]), .no, "another app's window")
    expectEqual(look([filling, hiddenBar], front: nil), .no)
    expectEqual(look([window(500, display, onScreen: false), hiddenBar]), .no, "in full screen in another Space")
    // Two apps side by side, and a display with a notch, below which the window begins.
    expectEqual(look([window(500, CGRect(x: 0, y: 0, width: 716, height: 900)), window(700, CGRect(x: 724, y: 0, width: 716, height: 900)), hiddenBar]), .barsHidden)
    let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)
    expectEqual(look([window(500, CGRect(x: 0, y: 37, width: 1512, height: 945)), window(1, CGRect(x: 0, y: -74, width: 1512, height: 37), layer: 24)], display: notched), .barsHidden)
    // A game's window on top of the menu bar, which is still there underneath.
    expectEqual(look([window(500, display, layer: 25), bar]), .barsCovered)
    expectEqual(look([window(700, display, layer: 1000), bar, window(500, CGRect(x: 0, y: 30, width: 1440, height: 870))]), .no, "a layer another app draws over everything")
    // A second display, with a menu bar of its own or without.
    let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    expectEqual(look([window(500, second), bar], display: second), .barsHidden)
    expectEqual(look([window(500, second), bar], display: second, hasMenuBar: false), .no, "a display that never has a menu bar")
    expectEqual(look([window(500, second), window(1, CGRect(x: 1440, y: 0, width: 1920, height: 30), layer: 24)], display: second), .no)
    expect(FullScreen.menuBarIsOut([bar], display: display) && !FullScreen.menuBarIsOut([hiddenBar], display: display))
    expect(!FullScreen.menuBarIsOut([window(1, CGRect(x: 0, y: -14, width: 1440, height: 30), layer: 24)], display: display), "half way out isn't out")

    // What Claude hears.
    let note = FullScreen.barsHidden.note(app: "Pages") ?? ""
    expect(note.hasPrefix("Pages is in full screen") && note.contains("choose_menu") && note.contains("open_app") && note.contains("do_actions"), note)
    let covered = FullScreen.barsCovered.note(app: "Blocks") ?? ""
    expect(covered.contains("covers the whole screen") && covered.contains("choose_menu") && !covered.contains("slides out"), covered)
    expectEqual(FullScreen.no.note(app: "Pages"), nil)
    // Where Claude only shows or tells the user how, it hears nothing of what it can't use.
    let told = FullScreen.barsHidden.note(app: "Pages", mayOperate: false) ?? "", toldOfGame = FullScreen.barsCovered.note(app: "Blocks", mayOperate: false) ?? ""
    expect(told.contains("until the user moves the pointer") && !told.contains("_"), told)
    expect(toldOfGame.contains("covers the whole screen") && !toldOfGame.contains("_"), toldOfGame)

    // The chat stays in sight over such a game.
    func level(_ windows: [WindowFacts]) -> Int { FullScreen.chatLevel(over: windows, front: 500, display: display, usual: 3, highest: 999) }
    expectEqual(level([filling, hiddenBar]), 3, "in full screen as macOS does it, the chat's own level will do")
    expectEqual(level([window(500, display, layer: 25), bar]), 26)
    expectEqual(level([window(500, display, layer: 3)]), 4)
    expectEqual(level([window(500, display, layer: 2_147_483_628)]), 999, "never above Wingsuit's circles")
    expectEqual(level([window(700, display, layer: 500)]), 3, "only for the app in front")
    expectEqual(level([window(500, CGRect(x: 0, y: 0, width: 1440, height: 30), layer: 25)]), 3, "and only for a window that fills the display")
}

private func testPointerAfterwards() {
    section("The pointer, once it has been given back")
    /// What is done with each look, for as long as it goes on. `shows`: whether it shows at each of them; after the last, as then.
    func steps(_ shows: Bool...) -> [PointerAfterwards.Step] {
        var afterwards = PointerAfterwards(), steps: [PointerAfterwards.Step] = []
        for look in 0..<50 {
            let step = afterwards.next(shows: look < shows.count ? shows[look] : shows.last ?? false)
            steps.append(step)
            guard case .look = step else { break }
        }
        return steps
    }
    func seconds(_ steps: [PointerAfterwards.Step]) -> Double { steps.reduce(0) { if case .look(let after) = $1 { return $0 + after } else { return $0 } } }
    expectEqual(steps(true), [.connect], "it shows: the mouse moves it")
    expectEqual(steps(false, false, true).last, .connect, "also if macOS takes a moment to say so")
    let hidden = steps(false)
    expectEqual(hidden.last, .hideUntilMoved, "hidden because somebody has typed: the next move of the mouse is to bring it back")
    expectEqual(hidden.filter { $0 == .hideUntilMoved }.count, 1, "that is said once")
    expect(seconds(hidden) > 0.03 && seconds(hidden) < 0.1, "not before macOS has had time to tell, and before a hand gets to the mouse: \(seconds(hidden)) s")
    expect(!steps(false, true).contains(.hideUntilMoved) && !steps(true).contains(.hideUntilMoved), "never when it shows")
}

private func testEdgesOfTheScreen() {
    section("The edges of the screen")
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func edge(_ x: CGFloat, _ y: CGFloat) -> ScreenEdge? { ScreenEdge.at(CGPoint(x: x, y: y), of: display) }
    expect(edge(700, 0) == .top && edge(700, 2.5) == .top && edge(700, 899) == .bottom && edge(700, 896.5) == .bottom)
    expect(edge(0, 450) == .left && edge(1439, 450) == .right && edge(0, 0) == .top)
    expect(edge(700, 12) == nil && edge(700, 450) == nil && edge(700, 880) == nil && edge(-300, 450) == nil)
    expectEqual(ScreenEdge.top.place(near: CGPoint(x: 700, y: 2.5), of: display), CGPoint(x: 700, y: 0), "the very edge: nearly there doesn't bring anything out")
    expectEqual(ScreenEdge.bottom.place(near: CGPoint(x: 700, y: 897), of: display), CGPoint(x: 700, y: 899))
    let second = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
    expectEqual(ScreenEdge.right.place(near: CGPoint(x: 3358, y: 100), of: second), CGPoint(x: 3359, y: 100))
    expectEqual(ScreenEdge.top.place(near: .zero, of: display), CGPoint(x: 12, y: 0), "not right in a corner, which can do something of its own")
    expectEqual(ScreenEdge.bottom.place(near: CGPoint(x: 1439, y: 899), of: display), CGPoint(x: 1428, y: 899))
    expectEqual(ScreenEdge.left.place(near: CGPoint(x: 1440, y: 879), of: second), CGPoint(x: 1440, y: 868))
    expect(ScreenEdge.top.push.dy < 0 && ScreenEdge.bottom.push.dy > 0 && ScreenEdge.left.push.dx < 0 && ScreenEdge.right.push.dx > 0)
    expect(SettleRule.edge.minimum > SettleRule.hover.minimum && SettleRule.edge.maximum <= 2, "longer than for a tip, but not for long")
}

private func testSlidesBetweenSpaces() {
    section("The slide from one Space to another")
    var watch = SlideWatch()
    expect(!watch.isSliding(false, at: 100))
    expect(watch.isSliding(true, at: 100.1) && watch.isSliding(true, at: 100.8) && !watch.isSliding(false, at: 100.9))
    expect(watch.isSliding(true, at: 101) && !watch.isSliding(false, at: 101.6), "one right after the other")
    // macOS says yes for ever: that is waited for once, and then not again until it has said no.
    var time = 200.0
    while watch.isSliding(true, at: time), time < 300 { time += 0.03 }
    expect(abs(time - 200 - SlideWatch.longest) < 0.05, "given up after \(time - 200) s")
    expect(!watch.isSliding(true, at: time + 0.1) && !watch.isSliding(true, at: time + 60), "and no picture waits for it any more")
    expect(!watch.isSliding(false, at: time + 61) && watch.isSliding(true, at: time + 62), "until it has said no")
    // Not asked for a while, a yes is a new slide.
    var later = SlideWatch()
    expect(later.isSliding(true, at: 10) && later.isSliding(true, at: 60) && later.isSliding(true, at: 60.5))
}

private func testEmptyPictures() {
    section("Pictures with nothing on them")
    let count = 144_000
    let black = [UInt8](repeating: 0, count: count)
    expectEqual(EmptyPicture.look(black), .black)
    var pointer = black
    for index in 0..<36 { pointer[index * 31] = 240 }
    expectEqual(EmptyPicture.look(pointer), .black, "but for the pointer")
    var prompt = black
    for index in 0..<70 { prompt[index * 3] = 200 }
    expectEqual(EmptyPicture.look(prompt), nil, "a line of text on a black window is something")
    var noisy = black
    for index in stride(from: 0, to: count, by: 3) { noisy[index] = 6 }
    expectEqual(EmptyPicture.look(noisy), .black)
    expectEqual(EmptyPicture.look([UInt8](repeating: 200, count: count)), .plain)
    var terminal = [UInt8](repeating: 12, count: count)
    for index in 0..<1500 { terminal[index * 90] = 190 }
    expectEqual(EmptyPicture.look(terminal), nil, "a dark window with a little text is not empty")
    var menuBar = black
    for index in 0..<480 { menuBar[index] = 230 }
    expectEqual(EmptyPicture.look(menuBar), nil, "nor is one with even a line of something")
    expectEqual(EmptyPicture.look([]), nil)
    expect(EmptyPicture.black.note.contains("is all black, or very nearly") && EmptyPicture.black.note.contains("don't guess"), EmptyPicture.black.note)
    expect(EmptyPicture.plain.note.contains("is all one color, or very nearly"), EmptyPicture.plain.note)
}

private func testWhatClaudeIsOffered() {
    section("The tools for all this")
    func tool(_ name: ToolName) -> MCPTool? { ToolCatalog.tools.first { $0.name == name.rawValue } }
    func properties(_ name: ToolName) -> Set<String> { Set((tool(name)?.inputSchema["properties"]?.objectValue ?? [:]).keys) }
    // Claude names its clicks and drags. The words for everything else, such as “Pressing ⌘Z”, are worked out here, and working
    // with files has nothing to do with its cursor.
    for name in ToolName.allCases where name.usesScreen && name != .doActions {
        expectEqual(properties(name).contains(ActionLabel.argument), [.click, .drag].contains(name), "\(name.rawValue): whether Claude is to give a label")
        expect(!(tool(name)?.inputSchema["required"]?.arrayValue ?? []).contains(.string(ActionLabel.argument)), "it does without")
    }
    expectEqual(ActionLabel.words(.pressKey, ToolArguments(["keys": "cmd+z", "label": "Taking it back"])), "Taking it back", "one that Claude gives all the same is shown")
    expect(properties(.click).isSuperset(of: ["hold_seconds", "in_place"]) && properties(.drag).isSuperset(of: ["button", "seconds"])
           && properties(.pressKey).isSuperset(of: ["hold_seconds", "hold_keys"]) && properties(.moveMouse).isSuperset(of: ["by_x", "by_y"]))
    expectEqual(tool(.chooseMenu)?.inputSchema["required"], ["path"])
    expect(ToolName.chooseMenu.operatesComputer, "choosing from a menu is an action, as a click is")
    expect(ActionBatch.sendsKeys(ActionBatch.Step(tool: .chooseMenu, arguments: value(#"{"path":["File","Save"]}"#))), "it goes to the app in front, as keys do")
    expect(!ActionBatch.sendsKeys(ActionBatch.Step(tool: .chooseMenu, arguments: value(#"{"path":["File","Save"],"app":"Pages"}"#))), "unless Claude names one")
    for blank in [#""""#, #"" ""#, "null"] {
        expect(ActionBatch.sendsKeys(ActionBatch.Step(tool: .chooseMenu, arguments: value(#"{"path":["File","Save"],"app":\#(blank)}"#))), "an app without a name is none: \(blank)")
    }
    let menu = ActionBatch.Step(tool: .chooseMenu, arguments: value(#"{"path":["File","Save"]}"#)), typing = ActionBatch.Step(tool: .typeText, arguments: value(#"{"text":"hi"}"#))
    expect(ActionBatch.movesKeyboard(menu), "it can open a window or a dialog")
    expectEqual(ActionBatch.settleRule(after: typing, before: menu), .between, "what was typed must have arrived before a menu item is chosen")
    expectEqual(ActionBatch.settleRule(after: menu, before: typing), .between)
    let edge = ActionBatch.Step(tool: .moveMouse, arguments: value(#"{"x":5,"y":0}"#)), turn = ActionBatch.Step(tool: .moveMouse, arguments: value(#"{"by_x":90}"#))
    let shot = ActionBatch.Step(tool: .click, arguments: value(#"{"in_place":true}"#))
    expectEqual(ActionBatch.settleRule(after: edge, before: shot, pointed: .edge), .edge, "at the edge, the menu bar gets longer to come out than a tip does")
    expectEqual(ActionBatch.settleRule(after: edge, before: menu), .hover)
    expectEqual(ActionBatch.settleRule(after: turn, before: shot, pointed: .light), nil, "in a game, turning and clicking go one right after the other")
    expectEqual(ActionBatch.settleRule(after: turn, before: menu), .between)
    expect(Prompts.system.contains("Give each click and each drag a label") && Prompts.system.contains("choose_menu") && Prompts.system.contains("hold_keys") && Prompts.system.contains("in_place"))
    for name in ["choose_menu", "move_mouse"] { expect(ToolName(rawValue: name) != nil, "the prompt names \(name), which must exist") }
}
