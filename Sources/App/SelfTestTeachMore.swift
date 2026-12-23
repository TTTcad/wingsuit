import AppKit

// “Teach Wingsuit…” as tasks really go: files thrown away with a key, typos put right with the mouse, menus that are gone
// before anything can be asked about them, names picked from a list; and how the requests that come of it run.

extension SelfTest {
    // MARK: Doing a task

    func testTasksAsPeopleDoThem(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func lines() -> [String] { teaching.watcher.notes.steps.map(TeachWording.line) }
        func texts() -> [String] { teaching.watcher.notes.texts.map { $0.text ?? "–" } }
        /// Begins afresh, lets `body` do something, and gives the steps once there are `count` and nothing more is on its way.
        func notes(_ count: Int, _ body: () async -> Void) async -> [String] {
            teaching.cancel()
            state.startTeaching()
            await body()
            _ = await waitUntil(2) { lines().count >= count && !teaching.watcher.isTyping }
            await snooze(0.15)
            return lines()
        }
        func noted(_ name: String, _ found: [String], _ wanted: [String], texts wantedTexts: [String] = []) {
            check(name, found == wanted && texts() == wantedTexts, otherwise: found.joined(separator: " | ") + (texts().isEmpty ? "" : "; texts: \(texts())"))
        }

        // Keys where nothing can be typed: none of them is lost.
        var found = await notes(2) {
            mac.focus(.find)
            await mac.type("rep", shows: false)
            mac.focus(.find, chosen: "Qx Report.pdf")
            await snooze(0.4)
            mac.press(.backspace, held: [.command])
        }
        noted("a file found by its name and thrown away with ⌘⌫", found, ["Found “Qx Report.pdf” in Qx Mail", "Pressed ⌘⌫ in Qx Mail"])
        found = await notes(2) {
            mac.focus(.find)
            await mac.type(" ", shows: false)
            await snooze(0.4)
            await mac.type(" ", shows: false)
            await snooze(0.4)
            mac.press(.backspace, held: [.command])
        }
        noted("Quick Look, then ⌘⌫", found, ["Pressed Space 2 times in Qx Mail", "Pressed ⌘⌫ in Qx Mail"])
        found = await notes(2) {
            mac.focus(.keys)
            await mac.type(" ", shows: false)
            mac.press(.backspace)    // before the app has even answered
        }
        noted("Space to read on, then Delete", found, ["Pressed Space in Qx Mail", "Pressed Delete in Qx Mail"])
        found = await notes(2) {
            mac.focus(.find, chosen: "Qx Documents")
            await mac.type("docu", shows: false)
            await snooze(0.3)
            mac.does(.key(code: 31, held: [.command], characters: "o"))
        }
        noted("a folder found by its name and opened is no text to ask for", found, ["Found “Qx Documents” in Qx Mail", "Pressed ⌘O in Qx Mail"])
        found = await notes(3) {
            mac.focus("Search", id: 3)
            await mac.type("mail")
            await snooze(0.2)
            mac.press(.down)
            mac.press(.down)
            mac.press(.returnKey)
        }
        noted("the third suggestion for a search, chosen with ↓", found, ["Typed in “Search”", "Pressed Down Arrow 2 times in Qx Mail", "Pressed Return in Qx Mail"], texts: ["mail"])

        // A typo put right with the mouse, a word typed over, and a letter taken away: one text all along.
        let subject = mac.put(.textField, "Subject", field: 6)
        found = await notes(2) {
            mac.focus("Subject", id: 6)
            await mac.type("Helo big team")
            await snooze(0.2)
            mac.click(subject)
            mac.hold("Helo big team", caret: 3)
            await mac.type("l")
            await snooze(0.2)
            mac.click(subject, times: 2)
            mac.hold("Hello  team", caret: 6)
            mac.press(.backspace)
            mac.hold("Hello team", caret: 5)
            await snooze(0.2)
            mac.click(mac.put(.button, "Send"))
        }
        noted("a text put right with the mouse is one text, as it is in the end", found, ["Typed in “Subject”", "Clicked “Send” in Qx Mail"], texts: ["Hello team"])
        found = await notes(4) {
            mac.focus("Body", id: 7, lines: true)
            await mac.type("See this")
            await snooze(0.2)
            mac.click(mac.put(.button, "Attach"))
            await mac.type(" and reply")
            await snooze(0.2)
            mac.press(.tab)
        }
        noted("something done in between makes two of them", found, ["Typed in “Body”", "Clicked “Attach” in Qx Mail", "Typed in “Body”", "Pressed Tab in Qx Mail"],
              texts: ["See this", " and reply"])
        // Delete after a click in another place is a key of its own again.
        found = await notes(4) {
            mac.focus("Search", id: 8)
            await mac.type("rep")
            await snooze(0.2)
            mac.click(mac.put(.item, "Qx Report.pdf"))
            mac.focus(.find)
            mac.press(.backspace, held: [.command])
        }
        noted("Delete after a click elsewhere throws the file away, not a letter", found, ["Typed in “Search”", "Clicked “Qx Report.pdf” in Qx Mail", "Pressed ⌘⌫ in Qx Mail"], texts: ["rep"])

        // macOS finishes a word, and it is sent at once.
        found = await notes(2) {
            mac.focus("Message", id: 9, lines: true)
            await mac.type("See you tomor")
            mac.hold("See you tomorrow ")
            mac.does(.key(code: NamedKey.space.keyCode, held: [], characters: " "))
            await snooze(0.2)
            mac.press(.returnKey)
            mac.hold("")
            await snooze(0.4)
        }
        noted("a word that macOS finished is the whole word", found, ["Typed in “Message”", "Pressed Return in Qx Mail"], texts: ["See you tomorrow "])

        // Return only takes the word an input method offers.
        mac.composes = .returnSettles
        found = await notes(2) {
            mac.focus("Message", id: 10, lines: true)
            for (key, shown) in [("n", "n"), ("i", "に"), ("h", "にh"), ("o", "にほ"), ("n", "にほn"), (" ", "日本")] {
                mac.hold(shown)
                mac.does(.key(code: key == " " ? NamedKey.space.keyCode : 0, held: [], characters: key))
                await snooze(0.05)
            }
            await snooze(0.2)
            mac.press(.returnKey)
            await snooze(0.3)
            mac.click(mac.put(.button, "Bold"))
        }
        noted("Return that only takes a word is no step", found, ["Typed in “Message”", "Clicked “Bold” in Qx Mail"], texts: ["日本"])
        found = await notes(2) {
            mac.focus("Search", id: 11)
            mac.does(.key(code: 0, held: [], characters: "n"))
            await snooze(0.2)
            mac.hold("日本")
            mac.does(.key(code: NamedKey.space.keyCode, held: [], characters: " "))
            await snooze(0.2)
            mac.press(.returnKey)
            await snooze(0.2)
            mac.press(.returnKey)
        }
        noted("also in a field of one line, where the next one is", found, ["Typed in “Search”", "Pressed Return in Qx Mail"], texts: ["日本"])
        mac.composes = .no

        // An app slow to answer, and Done right after the last word.
        teaching.cancel()
        state.startTeaching()
        mac.fieldDelay = 0.35
        mac.focus("Body", id: 12, lines: true)
        await mac.type("The meeting is at ten", pace: 0.05)
        teaching.finishWatching()
        _ = await waitUntil(3) { teaching.stage == .reviewing(why: nil) }
        mac.fieldDelay = 0.005
        check("a text finished just before Done is kept, also from an app slow to answer", teaching.notes.texts.map(\.text) == ["The meeting is at ten"],
              otherwise: "\(teaching.stage): \(teaching.notes.texts.map { $0.text ?? "–" })")
        // One that isn't wanted can be left out.
        teaching.leaveOut(text: 1)
        teaching.write()
        check("a text can be left out, and with nothing left there is nothing to write up", teaching.notes.texts.isEmpty && teaching.stepCount == 0
              && teaching.stage == .reviewing(why: nil), otherwise: "\(teaching.stage), \(teaching.stepCount)")

        await testWhatGoesAwayAtOnce(harness, mac)
        await testPasswordsThatShow(harness, mac)
        await testPasswordsTypedAhead(harness, mac)
        await testEscForTheTask(harness, mac)
        mac.field = .nothing
        teaching.cancel()
    }

    /// With Tap to click, a press is over before anything can be asked about it.
    private func testWhatGoesAwayAtOnce(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        func lines() -> [String] { teaching.watcher.notes.steps.map(TeachWording.line) }
        func begin() {
            teaching.cancel()
            state.startTeaching()
        }
        /// The pointer comes to rest on something, and is looked at.
        func rest(on point: CGPoint) async {
            mac.does(.move(to: point))
            await snooze(0.25)
        }

        // A dialog's button, with a file behind it: the dialog is gone as soon as the finger is up again.
        begin()
        let button = mac.put(.button, "Replace", window: 8)
        await rest(on: button)
        check("a spot the pointer only rests on is no step", lines().isEmpty && teaching.stepCount == 0)
        mac.does(.press(at: CGPoint(x: button.x + 2, y: button.y + 1), button: .left, times: 1, held: []))
        mac.goneWindows = [8]
        mac.change(button, to: .item, "Qx Report.pdf", window: 1)
        mac.does(.release(at: button, button: .left))
        _ = await waitUntil(1) { lines().count == 1 }
        check("a dialog’s button is known by its name, though a file is there a moment later", lines() == ["Clicked “Replace” in Qx Mail"], otherwise: lines().joined(separator: " | "))
        // Clicked before the pointer had rested there: rather no name than a wrong one.
        begin()
        let quick = mac.put(.button, "Replace", window: 9, delay: 0.05)
        mac.does(.press(at: quick, button: .left, times: 1, held: []))
        mac.goneWindows = [9]
        mac.change(quick, to: .item, "Qx Report.pdf", window: 1)
        mac.does(.release(at: quick, button: .left))
        _ = await waitUntil(1) { lines().count == 1 }
        await snooze(0.1)
        check("without that, nothing is made up, and the picture stays", lines() == ["Clicked in Qx Mail"] && teaching.watcher.pictureCount == 1,
              otherwise: "\(lines().joined(separator: " | ")), \(teaching.watcher.pictureCount) pictures")
        mac.goneWindows = []

        // Suggestions and panels open as menus do, and have their own names in them.
        begin()
        let offer = mac.put(.item, "Sam Example", window: 14, isInMenu: true)
        await rest(on: offer)
        mac.does(.press(at: offer, button: .left, times: 1, held: []))
        mac.change(offer, to: .item, "Qx Report.pdf", window: 1)
        mac.does(.release(at: offer, button: .left))
        let wifi = mac.put(.toggle, "Wi-Fi", window: 15, isInMenu: true, delay: 0.05)
        mac.click(wifi)
        _ = await waitUntil(1) { lines().count == 2 }
        check("what opens like a menu and isn’t one has its names all the same", lines() == ["Clicked “Sam Example” in Qx Mail", "Clicked “Wi-Fi” in Qx Mail"],
              otherwise: lines().joined(separator: " | "))
        // Scrolled there, and clicked without moving the pointer again.
        begin()
        let below = mac.put(.button, "Delete", window: 16)
        for _ in 0..<6 {
            mac.does(.scroll(at: below, dx: 0, dy: -9))
            await snooze(0.02)
        }
        await snooze(0.25)
        mac.does(.press(at: below, button: .left, times: 1, held: []))
        mac.goneWindows = [16]
        mac.change(below, to: .item, "Qx Report.pdf", window: 1)
        mac.does(.release(at: below, button: .left))
        _ = await waitUntil(1) { lines().count == 2 }
        check("what comes under the pointer by scrolling is looked at, too", lines() == ["Scrolled in Qx Mail", "Clicked “Delete” in Qx Mail"], otherwise: lines().joined(separator: " | "))
        mac.goneWindows = []

        // Play becomes Pause as it is clicked, in the same window.
        begin()
        let play = mac.put(.button, "Play")
        await rest(on: play)
        mac.does(.press(at: play, button: .left, times: 1, held: []))
        mac.change(play, to: .button, "Pause")
        mac.does(.release(at: play, button: .left))
        _ = await waitUntil(1) { lines().count == 1 }
        await snooze(0.6)    // the pointer stays, and what is there now is looked at
        mac.click(play)
        _ = await waitUntil(1) { lines().count == 2 }
        check("a button that changes its name goes by the one it had", lines() == ["Clicked “Play” in Qx Mail", "Clicked “Pause” in Qx Mail"], otherwise: lines().joined(separator: " | "))

        // An item of a menu, which closes at once.
        begin()
        mac.click(mac.put(.menuBarItem, "File"))
        _ = await waitUntil(1) { lines().count == 1 }
        let item = mac.put(.menuItem, "Export…", menus: ["File"], window: 11)
        await rest(on: item)
        mac.does(.press(at: item, button: .left, times: 1, held: []))
        mac.change(item, to: .item, "Qx Report.pdf")
        mac.does(.release(at: item, button: .left))
        await snooze(0.2)
        check("a menu item too", lines() == ["Chose File › Export… in Qx Mail"], otherwise: lines().joined(separator: " | "))
        // And if it went by unseen: a pop-up menu shows which it was, and any other doesn't give a wrong name.
        for popUp in [true, false] {
            begin()
            let menu = popUp ? mac.put(.popUpMenu, "Size", state: .value("Small")) : mac.put(.menuBarItem, "File")
            await rest(on: menu)
            mac.click(menu)
            _ = await waitUntil(1) { lines().count == 1 }
            let item = mac.put(.menuItem, "Large", window: 12, delay: 0.05)
            mac.does(.press(at: item, button: .left, times: 1, held: []))
            mac.change(item, to: .item, "Qx Report.pdf")
            if popUp { mac.change(menu, to: .popUpMenu, "Size", state: .value("Large")) }
            mac.does(.release(at: item, button: .left))
            _ = await waitUntil(2) { lines() == (popUp ? ["Chose Large in Qx Mail"] : ["Chose from a menu in Qx Mail"]) }
            check(popUp ? "a pop-up menu’s item that went by unseen is what the menu shows then" : "for another menu, only that something was chosen",
                  lines() == (popUp ? ["Chose Large in Qx Mail"] : ["Chose from a menu in Qx Mail"]), otherwise: lines().joined(separator: " | "))
        }
        // The press opens a menu right over what it was for.
        begin()
        let size = mac.put(.popUpMenu, "Size", delay: 0.05)
        mac.does(.press(at: size, button: .left, times: 1, held: []))
        mac.change(size, to: .menuItem, "Small", isInMenu: true, menuOf: TaughtControl(kind: .popUpMenu, name: "Size"))
        mac.does(.release(at: size, button: .left))
        _ = await waitUntil(1) { lines().count == 1 }
        await snooze(0.1)
        check("a pop-up menu that opens over itself is what was clicked, not the item there", lines() == ["Clicked “Size” in Qx Mail"], otherwise: lines().joined(separator: " | "))

        // Control-click, held down until the pointer is on an item.
        begin()
        let (file, rename) = (mac.put(.item, "Report"), mac.put(.menuItem, "Rename", window: 13))
        mac.does(.press(at: file, button: .right, times: 1, held: []))
        await snooze(0.1)
        mac.does(.drag(at: rename))
        await snooze(0.1)
        mac.does(.release(at: rename, button: .left))    // it is the left button that comes up
        _ = await waitUntil(1) { lines().count == 2 }
        check("a menu opened with Control-click and held", lines() == ["Right-clicked “Report” in Qx Mail", "Chose Rename in Qx Mail"], otherwise: lines().joined(separator: " | "))

        // What a switch or a slider is set to, once it has settled.
        func told() -> [String] { Prompts.teachMessage(teaching.watcher.notes, language: "en").components(separatedBy: "\n").filter { $0.first?.isNumber == true } }
        for (before, after, slow) in [(ControlState.on, ControlState.off, false), (.off, .on, true)] {
            begin()
            let wifi = mac.put(.toggle, "Wi-Fi", state: before)
            await rest(on: wifi)
            mac.click(wifi)
            if slow { await snooze(0.45) }
            mac.change(wifi, to: .toggle, "Wi-Fi", state: after)
            let wanted = "1. clicked the switch “Wi-Fi”, which turned it \(after == .on ? "on" : "off")"
            check("a switch is noted with how it is then\(slow ? ", also one that takes a moment" : "")", await waitUntil(2) { told() == [wanted] }, otherwise: told().joined(separator: " | "))
        }
        begin()
        let asks = mac.put(.checkbox, "Erase", state: .off)
        await rest(on: asks)
        mac.click(asks)
        await snooze(1.3)
        check("one that stays as it was says nothing", told() == ["1. clicked the checkbox “Erase”"], otherwise: told().joined(separator: " | "))
        begin()
        let (volume, end) = (mac.put(.slider, "Volume", state: .value("80%")), mac.put(nil))
        mac.does(.press(at: volume, button: .left, times: 1, held: []))
        mac.does(.drag(at: end))
        await snooze(0.4)
        mac.change(volume, to: .slider, "Volume", state: .value("40%"))
        mac.does(.release(at: end, button: .left))
        check("a slider is noted with where it was left", await waitUntil(2) { told() == ["1. dragged the slider “Volume” to 40%"] }, otherwise: told().joined(separator: " | "))
        // Done right after the click: the answer is waited for.
        begin()
        let last = mac.put(.checkbox, "Remember", state: .off)
        await rest(on: last)
        mac.click(last)
        mac.change(last, to: .checkbox, "Remember", state: .on)
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        teaching.finishWatching()
        _ = await waitUntil(3) { !teaching.isWatching }
        check("also when Done is clicked right after it", teaching.notes.steps.first?.result == .on, otherwise: "\(teaching.stage), \(String(describing: teaching.notes.steps.first?.result))")
        teaching.cancel()
        // While the user types, or a password field is active, nothing is looked at ahead.
        begin()
        let asked = mac.timesAsked
        mac.isSecure = true
        await rest(on: play)
        mac.isSecure = false
        check("nothing is looked at while a password field is active", mac.timesAsked == asked, otherwise: "\(mac.timesAsked - asked) times")
        teaching.cancel()
    }

    /// “Show password” makes a password field an ordinary one.
    private func testPasswordsThatShow(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        let login = StandInMac.place(StandInMac.web, window: "Sign in", page: "https://example.com/login")
        let home = StandInMac.place(StandInMac.web, window: "Home", page: "https://example.com/home")
        func shows(_ picture: Int) -> Bool { teaching.watcher.picturesForClaude(teaching.watcher.notes).contains { $0.step == picture } }

        state.startTeaching()
        mac.front = StandInMac.web
        mac.click(mac.put(nil, in: login))
        mac.focus("Email", id: 20, in: login)
        await mac.type("sam@example.com")
        mac.press(.tab)
        mac.focus("Password", id: 21, in: login)
        await mac.type("hunter2")
        await snooze(0.3)
        check("the bar says that Wingsuit looks away from a password that is shown", teaching.lookingAway == .password && !teaching.watcher.isTyping)
        // Tab went to the password, so it isn't noted either.
        for (place, count) in [(login, 3), (home, 4)] {
            mac.click(mac.put(nil, in: place))
            _ = await waitUntil(2) { teaching.watcher.notes.steps.count == count }
            await snooze(0.2)
        }
        let notes = teaching.watcher.notes
        check("a password typed where it shows isn’t noted at all", notes.texts.map(\.text) == ["sam@example.com"] && notes.steps.count == 4,
              otherwise: "\(notes.texts.map { $0.text ?? "–" }), \(notes.steps.map(TeachWording.line))")
        let presses = notes.steps.filter { if case .click = $0.action { return true } else { return false } }.map(\.id)
        check("nor does a picture go to Claude that could show it, until another page is there", presses.count == 3 && shows(presses[0]) && !shows(presses[1]) && shows(presses[2]),
              otherwise: "\(presses.map(shows))")
        // “Show password” itself: it is noted, and the password can be seen from then on.
        teaching.cancel()
        state.startTeaching()
        mac.click(mac.put(.button, "Show password", in: login))
        mac.click(mac.put(nil, in: login))
        _ = await waitUntil(1) { teaching.stepCount == 2 }
        await snooze(0.2)
        check("once a password is shown, neither", teaching.stepCount == 2 && teaching.watcher.picturesForClaude(teaching.watcher.notes).isEmpty)
        mac.front = StandInMac.mail
        teaching.cancel()
    }

    /// Esc closes lists and dialogs, too.
    private func testEscForTheTask(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        // As AppState's own monitor and the watcher's both hear it.
        func escape() {
            _ = teaching.escapePressed()
            mac.press(.escape)
        }
        escape()
        let asked = teaching.escapeCancels
        mac.click(mac.put(.button, "Next field"))
        check("going on with the task takes back the first Esc", asked && !teaching.escapeCancels)
        escape()
        check("so that the next one is a first one again", teaching.isWatching && teaching.escapeCancels, otherwise: "\(teaching.stage)")
        mac.does(.key(code: 0, held: [], characters: "a"))
        check("a key does, too", !teaching.escapeCancels)
        // Its wait doesn't end the one of the next.
        teaching.escapeWait = 0.5
        escape()
        mac.click(mac.put(.button, "Another"))
        await snooze(0.35)
        escape()
        await snooze(0.25)
        check("each has the whole time", teaching.escapeCancels)
        teaching.escapeWait = 3
        teaching.cancel()

        // Held down, the key comes again and again.
        await teach(harness, mac)
        _ = await waitUntil(10) { teaching.stage == .written }
        if let window = teaching.panel?.window {
            func esc(isRepeat: Bool) -> NSEvent? {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                 context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: isRepeat, keyCode: NamedKey.escape.keyCode)
            }
            let first = esc(isRepeat: false).map { state.handleKeyInTeaching($0, in: window) }
            let again = (0..<4).compactMap { _ in esc(isRepeat: true).map { state.handleKeyInTeaching($0, in: window) } }
            check("held down a little long, Esc is pressed once", first == true && again == [true, true, true, true] && teaching.stage == .written && teaching.escapeCancels,
                  otherwise: "\(teaching.stage)")
            teaching.problem = "Something"
            let second = esc(isRepeat: false).map { state.handleKeyInTeaching($0, in: window) }
            check("and pressed again, it cancels", second == true && !teaching.isActive)
        }
        // Quitting leaves no time for anything later.
        state.startTeaching()
        teaching.stopNow()
        check("when Wingsuit quits, apps that were asked to describe their controls are told at once", mac.endedAtOnce && !mac.isWatched)
        teaching.cancel()
    }

    // MARK: Running what came of it

    func testTaughtRequestsAsTheyRun(_ harness: TestHarness, _ mac: StandInMac) async {
        let state = harness.state
        let teaching = state.teaching
        teaching.cancel()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        state.savedRequests.setItemsForPreview([])
        state.history.clear()
        let formerMode = state.mode
        defer { state.mode = formerMode }

        /// Saves a request that asks something first, and runs it with the chat closed.
        func ask(_ name: String, mode: String) async -> Bool {
            let text = TestHarness.request("Send the note. Ask me for the name first, and wait. (\(name))", [["say": "What name should I use?"]])
            guard case .added(let saved) = state.savedRequests.add(name: name, text: text, mode: mode) else { return false }
            state.hidePanel()
            let before = harness.received.count
            guard state.runSavedRequest(saved) else { return false }
            return await waitUntil(12) { state.phase == .idle && harness.received.count > before }
        }
        // “Ask me each time”, with another mode chosen in the chat.
        for (chosen, requests, tag) in [(AssistMode.guide, "act", "do"), (.answer, "act", "do"), (.act, "guide", "show")] {
            state.mode = chosen
            let asked = await ask("Qx \(chosen.rawValue) \(requests)", mode: requests)
            check("a question from Claude opens the chat, without taking the keyboard", asked && harness.panel.isVisible && !harness.panel.isKey && !state.replyWaiting)
            check("and the mode switch shows the mode of the request that asks", state.chatMode.rawValue == requests && state.mode == chosen, otherwise: "\(state.chatMode)")
            state.editDraft("S")
            state.editDraft("")    // typed and cleared again
            var before = harness.received.count
            state.draft = TestHarness.request("Sam", [["tool": "wait", "args": ["seconds": 0], "echo": true], ["say": "Sent."]])
            state.submitDraft()
            _ = await waitUntil(12) { state.phase == .idle && harness.received.count > before }
            check("the answer goes in that mode, that one time", harness.received.last?.hasPrefix("[mode: \(tag)]") == true && state.chatMode == chosen && state.mode == chosen,
                  otherwise: "\(harness.received.last?.prefix(40) ?? "nothing"); then \(state.chatMode)")
            before = harness.received.count
            state.draft = TestHarness.request("Something else", [["say": "Done."]])
            state.submitDraft()
            _ = await waitUntil(12) { state.phase == .idle && harness.received.count > before }
            check("and the next one in the mode chosen", harness.received.last?.hasPrefix("[mode: \(tag)]") == false, otherwise: "\(harness.received.last?.prefix(40) ?? "nothing")")
        }
        // Picking a mode is the user's word, and a new conversation has nothing to answer.
        state.mode = .guide
        _ = await ask("Qx picked", mode: "act")
        let shown = state.chatMode
        state.mode = .guide
        check("a mode picked by the user is the one it goes in", shown == .act && state.chatMode == .guide)
        _ = await ask("Qx new", mode: "act")
        state.startNewConversation()
        check("a new conversation has the mode chosen", state.chatMode == .guide, otherwise: "\(state.chatMode)")
        _ = await waitUntil(5) { state.items.isEmpty }
        // The words of a request made again wait in their own mode, also if that is the one chosen.
        _ = await ask("Qx waiting", mode: "act")
        state.draft = ""
        check("words put in the text field for something else keep theirs", state.putInTextField("Something", mode: .guide) && state.chatMode == .guide, otherwise: "\(state.chatMode)")
        state.draft = ""
        state.editDraft("")
        state.mode = .act
        // A reply that asks nothing leaves the chat closed, as before.
        state.savedRequests.setItemsForPreview([])
        if case .added(let quiet) = state.savedRequests.add(name: "Qx quiet", text: TestHarness.request("Tidy up", [["say": "It’s tidy. Anything else?"]]), mode: "act") {
            state.hidePanel()
            let before = harness.received.count
            state.runSavedRequest(quiet)
            _ = await waitUntil(12) { state.phase == .idle && harness.received.count > before }
            check("a reply that asks for nothing leaves the chat closed", !harness.panel.isVisible && state.replyWaiting)
        }
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }

        // Taught twice, under one name, as the first one wasn't right.
        state.savedRequests.setItemsForPreview([])
        var ids: [UUID] = []
        for version in ["Old", "New"] {
            if case .added(let saved) = state.savedRequests.add(name: "Qx weekly report", text: TestHarness.request("\(version) version", [["say": "Done."]]), mode: "act") {
                ids.append(saved.id)
                state.history.add(.taught(saved.name, id: saved.id, mode: saved.mode))
            }
        }
        func again(_ index: Int) async -> String {
            guard state.history.entries.indices.contains(index) else { return "no entry" }
            let before = harness.received.count
            guard state.doAgain(state.history.entries[index]) else { return "not done" }
            _ = await waitUntil(12) { state.phase == .idle && harness.received.count > before }
            return harness.received.last ?? "nothing"
        }
        let newest = await again(0)
        check("Do Again runs the one it came from, not another of the same name", newest.contains("New version"), otherwise: "\(newest.prefix(60))")
        if ids.count == 2 {
            state.savedRequests.update(id: ids[0], name: "Qx renamed", text: TestHarness.request("Old version", [["say": "Done."]]), mode: "act")
            let entry = state.history.entries.firstIndex { $0.savedID == ids[0] } ?? 9
            let renamed = await again(entry)
            check("also once it has another name", renamed.contains("Old version"), otherwise: "\(renamed.prefix(60))")
            state.savedRequests.remove(id: ids[1])
            state.setHint(nil)
            let gone = await again(state.history.entries.firstIndex { $0.savedID == ids[1] } ?? 9)
            check("and says so once it is gone", gone == "not done" && state.hint?.text == RedoWording.savedIsGone, otherwise: "\(gone.prefix(60)); \(state.hint?.text ?? "no hint")")
        }

        // Nothing else begins while the user shows a task, however it is asked for.
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        state.hidePanel()
        state.draft = ""
        state.startTeaching()
        mac.click(mac.put(.button, "Qx New"))
        _ = await waitUntil(1) { teaching.stepCount == 1 }
        let (before, calls) = (harness.received.count, teaching.calls)
        let open = SavedRequest(name: "Open Safari", text: "Open Safari", mode: "act")
        let sent = [state.send("Open Safari", mode: .act), state.sendWithChatClosed("Open Safari", mode: .act), state.runSavedRequest(open),
                    state.doAgain(HistoryEntry(date: Date(), text: "Open Safari", mode: "act"))]
        await snooze(0.3)
        check("nothing simple either: it would be done in the middle of the task", !sent.contains(true) && harness.received.count == before && state.items.isEmpty
              && state.phase == .idle, otherwise: "\(sent), \(harness.summary())")
        check("the bar lights up, and the keyboard stays where it is", teaching.calls == calls + 4 && !harness.panel.isVisible && state.draft.isEmpty && teaching.isWatching,
              otherwise: "\(teaching.calls - calls) calls, chat \(harness.panel.isVisible)")
        teaching.cancel()
        state.savedRequests.setItemsForPreview([])
        state.history.clear()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
    }

    /// Such a request has many lines, and can be changed in Settings all the same.
    func testEditingATaughtRequest() async {
        let text = "Send the report.\n" + (1...20).map { "\($0). Do the next thing." }.joined(separator: "\n")
        let draft = SavedRequestDraft(purpose: .edit, name: "Qx report", text: text, mode: .act)
        let (alert, form, _) = HistoryDialogs.makeSavedRequestAlert(draft)
        alert.layout()
        guard let view = form.textView, let scroll = view.enclosingScrollView else { return _ = check("the dialog has a field for the request", false) }
        check("all of a long request is there to change, with a scroller", form.result(from: draft).text == text && view.frame.height > scroll.contentSize.height
              && scroll.hasVerticalScroller && scroll.verticalScroller?.isHidden == false, otherwise: "\(view.frame.height) in \(scroll.contentSize.height)")
        let short = HistoryDialogs.makeSavedRequestAlert(SavedRequestDraft(purpose: .add, name: "", text: "", mode: .act)).1
        check("a new one has less room, and the same field", short.view.fittingSize.height < form.view.fittingSize.height && short.textView?.string == "",
              otherwise: "\(short.view.fittingSize.height), \(form.view.fittingSize.height)")
        let reading = HistoryDialogs.makeSavedRequestAlert(SavedRequestDraft(purpose: .save, name: "", text: text, mode: .act)).1
        check("while it is only saved, it is there to read", reading.textView == nil && reading.result(from: draft).text == text)

        guard !SafeMode.leavesKeyboardAlone else { return skip("keys in that dialog", "this part of the test leaves the keyboard alone") }
        // Return is a new line there, Tab goes on, and Esc is Cancel. ⌘Return saves.
        let dialog = alert.window
        /// `rounds`: how long it may take. What ends the dialog does so at once, and what doesn't has to show that.
        func press(_ key: NamedKey, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], rounds: Int = 12, in session: NSApplication.ModalSession) async -> NSApplication.ModalResponse {
            // The keyboard comes to a dialog a moment after it shows.
            for _ in 0..<100 where !dialog.isKeyWindow {
                let early = NSApp.runModalSession(session)
                guard early == .continue else { return early }
                await snooze(0.02)
            }
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: dialog.windowNumber,
                                            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key.keyCode) {
                NSApp.postEvent(event, atStart: false)
            }
            var answer = NSApplication.ModalResponse.continue
            for _ in 0..<rounds where answer == .continue {
                answer = NSApp.runModalSession(session)
                await snooze(0.02)
            }
            return answer
        }
        var session = NSApp.beginModalSession(for: dialog)
        dialog.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let afterReturn = await press(.returnKey, "\r", in: session)
        let (isNewLine, hadKeyboard) = (view.string == "\n" + text, dialog.firstResponder === view)
        let afterTab = await press(.tab, "\t", in: session)
        check("Return makes a new line in it, and Tab goes on to the next field", afterReturn == .continue && isNewLine && hadKeyboard && afterTab == .continue
              && dialog.firstResponder !== view && !view.string.contains("\t"), otherwise: "\(isNewLine), \(hadKeyboard), \(String(describing: dialog.firstResponder))")
        dialog.makeFirstResponder(view)
        let afterEsc = await press(.escape, "\u{1b}", rounds: 100, in: session)
        NSApp.endModalSession(session)
        check("Esc is Cancel", afterEsc == .alertSecondButtonReturn, otherwise: "\(afterEsc.rawValue)")
        session = NSApp.beginModalSession(for: dialog)
        dialog.makeFirstResponder(view)
        let afterSave = await press(.returnKey, "\r", .command, rounds: 100, in: session)
        let hadKeyboardThen = dialog.isKeyWindow
        NSApp.endModalSession(session)
        dialog.orderOut(nil)
        check("⌘Return is Save", afterSave == .alertFirstButtonReturn, otherwise: "\(afterSave.rawValue), has the keyboard: \(hadKeyboardThen)")
    }

    /// Some apps describe their controls only for as long as something asks for it. These are made up.
    func testWakingApps() async {
        /// What was asked of which app, and told to it.
        final class Told: @unchecked Sendable {
            private let lock = NSLock()
            private var lines: [String] = []
            var all: [String] { lock.withLock { lines } }
            func add(_ line: String) -> Int { lock.withLock { lines.append(line); return lines.filter { $0 == line }.count } }
        }
        let told = Told()
        var apps = WokenApps.Apps()
        apps.isCodeEditor = { $0.lastPathComponent == "Editor" }
        // 2 is only just opening.
        apps.askForRole = { told.add("role \($0)") > ($0 == 2 ? 2 : 0) }
        apps.describesOnlyWhenAsked = { $0.lastPathComponent == "Chat" }
        apps.wake = { pid in told.add("wake \(pid)") > 0 && pid != 4 }    // 4 is awake already
        apps.letSleep = { pid in
            Thread.sleep(forTimeInterval: pid == 5 ? 30 : 0.15)
            _ = told.add("sleep \(pid)")
        }
        func bundle(_ name: String) -> URL { URL(fileURLWithPath: "/Applications/\(name)") }
        func times(_ line: String) -> Int { told.all.filter { $0 == line }.count }
        let woken = WokenApps(apps, pause: 0.05)
        for (pid, name) in [(1, "Browser"), (2, "Chat"), (3, "Editor"), (4, "Chat"), (6, "Chat")] as [(pid_t, String)] { woken.wake(pid, bundle(name)) }
        woken.wake(6, bundle("Chat"))    // in front once more
        _ = await waitUntil(3) { ["role 1", "wake 2", "wake 4", "wake 6"].allSatisfy { times($0) == 1 } }
        check("every app is asked what it is, and one that is only just opening again until it answers", times("role 1") == 1 && times("role 2") == 3 && times("role 6") == 1,
              otherwise: told.all.joined(separator: ", "))
        check("only those that need it are woken, and a code editor isn’t asked at all", times("wake 1") == 0 && times("wake 2") == 1 && times("wake 6") == 1
              && !told.all.contains { $0.hasSuffix(" 3") }, otherwise: told.all.joined(separator: ", "))
        await snooze(0.05)
        var began = Date()
        woken.letAllSleep(atOnce: true)
        check("as Wingsuit quits, those it woke have been told before it is gone, and no other", times("sleep 2") == 1 && times("sleep 6") == 1 && times("sleep 4") == 0
              && -began.timeIntervalSinceNow < 0.5, otherwise: "\(told.all.filter { $0.hasPrefix("sleep") }), \(-began.timeIntervalSinceNow) s")
        woken.wake(7, bundle("Chat"))
        await snooze(0.1)
        check("nothing is asked once it is over", times("role 7") == 0)
        // One that hangs doesn't keep Wingsuit from quitting.
        let another = WokenApps(apps, pause: 0.05)
        another.wake(5, bundle("Chat"))
        _ = await waitUntil(2) { times("wake 5") == 1 }
        await snooze(0.05)
        began = Date()
        another.letAllSleep(atOnce: true)
        check("one that hangs is waited for a moment at most", (0.4...1.2).contains(-began.timeIntervalSinceNow), otherwise: "\(-began.timeIntervalSinceNow) s")
    }

    // MARK: Real lists, pages and half-made words

    /// More of what is asked through Accessibility, in a window of the test's own.
    func testReadingListsAndPages() async {
        let window = NSPanel(contentRect: NSRect(x: 200, y: 200, width: 360, height: 420), styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Qx Files"
        window.isReleasedWhenClosed = false
        window.level = .floating
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 420))
        window.contentView = content
        let list = QxFiles()
        let outline = NSOutlineView(frame: NSRect(x: 0, y: 0, width: 330, height: 130))
        // All of it in sight: what is clipped at the edge isn't found by a click there either.
        for (name, width) in [("name", 150.0), ("date", 120.0)] {
            let column = NSTableColumn(identifier: .init(name))
            column.width = width
            outline.addTableColumn(column)
            if name == "name" { outline.outlineTableColumn = column }
        }
        outline.dataSource = list
        outline.delegate = list
        let scroll = NSScrollView(frame: NSRect(x: 10, y: 270, width: 340, height: 140))
        scroll.documentView = outline
        let box = NSButton(checkboxWithTitle: "Qx Wi-Fi", target: nil, action: nil)
        box.frame = NSRect(x: 20, y: 230, width: 140, height: 22)
        let slider = NSSlider(value: 0.4, minValue: 0, maxValue: 1, target: nil, action: nil)
        slider.setAccessibilityLabel("Qx Volume")
        slider.frame = NSRect(x: 20, y: 200, width: 200, height: 22)
        let steps = NSStepper(frame: NSRect(x: 240, y: 200, width: 20, height: 26))
        (steps.minValue, steps.maxValue, steps.doubleValue) = (1, 99, 3)
        steps.setAccessibilityLabel("Qx Copies")
        let size = NSPopUpButton(frame: NSRect(x: 180, y: 228, width: 120, height: 26))
        size.addItems(withTitles: ["Small", "Large"])
        size.setAccessibilityLabel("Qx Size")
        let words = NSTextView(frame: NSRect(x: 20, y: 130, width: 300, height: 50))
        words.string = "abc"
        [scroll, box, slider, steps, size, words].forEach(content.addSubview)
        outline.reloadData()
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        await snooze(0.4)

        func at(_ view: NSView, x: CGFloat, y: CGFloat? = nil) -> SeenControl? {
            let spot = window.convertPoint(toScreen: view.convert(NSPoint(x: x, y: y ?? view.bounds.midY), to: nil))
            guard case .thing(let seen) = ControlReader(offLimits: [], asksItself: true).control(at: Displays.globalPoint(fromAppKit: spot), in: getpid()) else { return nil }
            return seen
        }
        /// What there is at a spot, from the innermost out, for when a check fails.
        func roles(at view: NSView, x: CGFloat) -> String {
            let spot = Displays.globalPoint(fromAppKit: window.convertPoint(toScreen: view.convert(NSPoint(x: x, y: view.bounds.midY), to: nil)))
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(getpid()), Float(spot.x), Float(spot.y), &element) == .success else { return "nothing" }
            var roles: [String] = []
            while let current = element, roles.count < 9 {
                var answer: CFTypeRef?
                AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &answer)
                roles.append(answer as? String ?? "?")
                answer = nil
                AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &answer)
                element = answer.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }    // checked
            }
            return roles.joined(separator: " < ")
        }
        guard at(box, x: 40)?.control != nil else { return skip("real lists", "macOS didn’t let the test ask its own window") }
        func cell(_ column: Int, row: Int = 1) -> NSTableCellView? { outline.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView }
        let file = TaughtControl(kind: .item, name: "Qx Report 1.pdf")
        if let name = cell(0)?.textField, let date = cell(1)?.textField {
            let onName = at(name, x: 30)
            check("a file clicked by its name in a real list is known by it", onName?.control == file && onName?.isNameInList == true && onName?.field == nil,
                  otherwise: "\(String(describing: onName?.control))")
            check("and so it is by its date, or beside it", at(date, x: 30)?.control == file && cell(1).flatMap { at($0, x: $0.bounds.width - 3) }?.control == file,
                  otherwise: "\(String(describing: at(date, x: 30)?.control)), \(String(describing: cell(1).flatMap { at($0, x: $0.bounds.width - 3) }?.control)), "
                      + "there: \(cell(1).map { roles(at: $0, x: $0.bounds.width - 3) } ?? "no cell")")
        }
        // Seen in something that opens like a menu, or through where one was.
        func isIn(_ menu: NSRect, _ view: NSView, x: CGFloat) -> Bool {
            let onScreen = window.convertToScreen(menu)
            // The two ways to count from the top or the bottom are each other's mirror image.
            let frame = Displays.appKitRect(fromGlobal: onScreen)
            let spot = Displays.globalPoint(fromAppKit: window.convertPoint(toScreen: view.convert(NSPoint(x: x, y: view.bounds.midY), to: nil)))
            guard case .thing(let seen) = ControlReader(offLimits: [], asksItself: true).control(at: spot, in: getpid(), menu: frame) else { return false }
            return seen.isInMenu
        }
        if let name = cell(0)?.textField {
            let list = scroll.convert(scroll.bounds, to: nil)
            check("a list that fills the window it is in is taken for what is in there, and one behind a menu isn’t",
                  isIn(list, name, x: 30) && isIn(NSRect(origin: .zero, size: window.frame.size), name, x: 30)
                  && !isIn(NSRect(x: list.minX + 20, y: list.minY - 120, width: 150, height: 240), name, x: 30))
        }
        // How controls stand.
        box.state = .on
        let on = at(box, x: 40)?.state
        box.state = .off
        check("a real checkbox says whether it is on", on == .on && at(box, x: 40)?.state == .off, otherwise: "\(String(describing: on)), \(String(describing: at(box, x: 40)?.state))")
        size.selectItem(at: 1)
        let states = [at(slider, x: 120)?.state, at(steps, x: 10, y: 20)?.state, at(size, x: 40)?.state]
        check("a slider, a stepper and a pop-up menu what they are set to", states == [.value("40%"), .value("3 on a scale from 1 to 99"), .value("Large")], otherwise: "\(states)")

        guard !SafeMode.leavesKeyboardAlone else { return skip("real lists with the keyboard", "this part of the test leaves the keyboard alone") }
        let asked = AskedFields()
        func field(again: Int? = nil) -> TaughtField? {
            if case .thing(let field) = ControlReader(offLimits: [], asksItself: true).field(again: again, front: getpid(), among: asked) { return field }
            return nil
        }
        window.makeKey()
        window.makeFirstResponder(outline)
        outline.selectRowIndexes([2], byExtendingSelection: false)
        await snooze(0.1)
        let found = field()
        check("a real list with the keyboard says that letters find something in it, and what is chosen", found?.isText == false && found?.letters == .find
              && found?.chosen == TaughtControl(kind: .item, name: "Qx Report 2.pdf") && found?.value == nil, otherwise: "\(String(describing: found))")
        // A name being changed is one that is typed in.
        outline.editColumn(0, row: 2, with: nil, select: true)
        if let name = cell(0, row: 2)?.textField, name.currentEditor() != nil {
            let editing = at(name, x: 30), typed = field()
            check("a name that is being changed isn’t read for one, and is the field that is typed in", editing?.control?.kind == .textField && editing?.control?.name.contains("Report") == false
                  && typed?.isText == true && editing?.field == typed?.id, otherwise: "\(String(describing: editing)); \(String(describing: typed?.id))")
        }
        // The field clicked in and the one with the keyboard are told to be one.
        window.makeFirstResponder(words)
        words.setSelectedRange(NSRange(location: 2, length: 0))
        let inText = at(words, x: 20, y: 10), typed = field()
        check("a click in a text field is known to be in the one that is typed in", inText?.field != nil && inText?.field == typed?.id && typed?.caret == 2,
              otherwise: "\(String(describing: inText?.field)), \(String(describing: typed))")
        // Half-made, as by an input method.
        let settled = typed?.isComposing
        words.setSelectedRange(NSRange(location: 3, length: 0))
        words.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let composing = field()?.isComposing
        words.unmarkText()
        check("a real text says whether an input method is in the middle of something", settled == false && composing == true && field()?.isComposing == false,
              otherwise: "\(String(describing: settled)), \(String(describing: composing))")
        window.makeFirstResponder(nil)
        testReadingPages(in: window, field: field, at: at)
    }

    /// A page that is written in as a whole, as the body of a message is in Mail. WebKit's old view shows it in this very process.
    private func testReadingPages(in window: NSWindow, field: (Int?) -> TaughtField?, at: (NSView, CGFloat, CGFloat?) -> SeenControl?) {
        guard Bundle(path: "/System/Library/Frameworks/WebKit.framework")?.load() == true, let kind = NSClassFromString("WebView") as? NSView.Type else {
            return skip("real pages", "there is no WebKit view to ask")
        }
        let view = kind.init(frame: NSRect(x: 10, y: 10, width: 340, height: 110))
        window.contentView?.addSubview(view)
        defer { view.removeFromSuperview() }
        guard let frame = view.value(forKey: "mainFrame") as? NSObject else { return skip("real pages", "the page has no frame") }
        /// Shows a page and puts the caret in its first line, after `count` letters.
        func show(_ body: String, writable: Bool, caret count: Int) -> NSView? {
            _ = frame.perform(NSSelectorFromString("loadHTMLString:baseURL:"), with: "<html><body><p>\(body)</p></body></html>", with: nil)
            let end = Date().addingTimeInterval(3)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) } while view.value(forKey: "isLoading") as? Bool == true && Date() < end
            view.setValue(writable, forKey: "editable")
            guard let page = (frame.value(forKey: "frameView") as? NSObject)?.value(forKey: "documentView") as? NSView else { return nil }
            window.makeFirstResponder(page)
            _ = view.perform(NSSelectorFromString("stringByEvaluatingJavaScriptFromString:"), with: "getSelection().collapse(document.body.firstChild.firstChild, \(count))")
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            return page
        }
        guard let page = show("Dear Anna", writable: true, caret: 4), let read = field(nil) else { return skip("real pages", "the page couldn’t be asked") }
        check("a real page that is written in as a whole is a text of several lines, with a caret", read.isText && read.holdsLines && read.value == "Dear Anna" && read.beforeCaret == "Dear"
              && read.caret == 4, otherwise: "\(read)")
        let clicked = at(page, 40, page.isFlipped ? 25 : page.bounds.height - 25)
        check("a click in it is one in that text, and what the user wrote there is no name", clicked?.field == read.id && clicked?.control?.kind == .textField
              && clicked?.control?.name.contains("Anna") == false, otherwise: "\(String(describing: clicked))")
        _ = show("Dear Anna", writable: false, caret: 4)
        let shown = field(nil)
        check("a page to read is no text field", shown?.isText == false && shown?.value == nil && shown?.beforeCaret == nil, otherwise: "\(String(describing: shown))")
        window.makeFirstResponder(nil)
    }
}

/// A list of files, whose names can be changed.
@MainActor
private final class QxFiles: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? 4 : 0 }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { "Qx Report \(index).pdf" as NSString }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let isName = column?.identifier.rawValue == "name"
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: isName ? 150 : 120, height: 20))
        let text = isName ? NSTextField(string: item as? String ?? "") : NSTextField(labelWithString: "Today at 14:02")
        text.isBordered = false
        text.drawsBackground = false
        text.frame = NSRect(x: 2, y: 1, width: isName ? 130 : 95, height: 18)
        cell.addSubview(text)
        cell.textField = text
        return cell
    }
}
