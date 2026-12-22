import AppKit

// The moment in which the user goes to the app that Claude works in. That app has their keyboard before macOS says so, and hands Claude's
// next key to their window. Tried on the made-up Mac (SelfTestBackgroundRig.swift), with macOS as late as it is at worst: with a click from
// a program, as over Screen Sharing, it tells only once the button has come up again. A part of the group “background”.

private typealias Node = PracticeInterface.Node

private extension BackgroundRig {
    var windowInUse: String { (app.app.more[.mainWindow]?.element?.reference as? Node)?.title ?? "-" }
    var keysDown: Int { posted.filter { $0.event.type == .keyDown }.count }

    /// Notes has the user's keys from now on, in the window “Ideas”, and says so itself if it is asked.
    func takesUsersKeys() {
        app.change { app in
            app.more[.isInFront] = .flag(true)
            app.more[.mainWindow] = app.children.first { $0.title == "Ideas" }.map { .element(AppElement($0)) }
        }
    }

    /// The user presses the button on “Ideas”, for so many seconds. macOS counts that at once, and Wingsuit hears of it a moment later, or never.
    /// What it gives is over once the button is up again and macOS has said who is in front.
    @discardableResult
    func userPresses(for seconds: Double, isHeard: Bool) -> Task<Void, Never> {
        let at = UsersMoves.now
        moves.count.click = { UsersMoves.now - at }
        moves.count.release = { UsersMoves.now < at + seconds ? .infinity : UsersMoves.now - at - seconds }
        moves.count.holdsButton = { UsersMoves.now < at + seconds }
        takesUsersKeys()
        return Task { @MainActor in
            await snooze(0.003)
            if isHeard { self.moves.note(click: true, forward: true, ago: 0.003) }
            await snooze(seconds - 0.003)
            self.comesForward(Self.notes)
            if isHeard { self.moves.note(release: true, forward: true) }
        }
    }
}

extension SelfTest {
    func testLastKey(_ rig: BackgroundRig) async {
        await testUserPresses(rig)
        await testOtherWaysThere(rig)
        await testUserWorksInFront(rig)
        testWhatCountsAsASign(rig)
        await testFieldsOfASilentApp(rig)
        rig.comesForward(BackgroundRig.pages)
    }

    /// Claude is at work in “Shopping”, with its caret in the note. Gives how much of what it does went to the user's window.
    private func beginsAnew(_ rig: BackgroundRig) async -> () -> Int {
        let list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        let astray = Locked(0)
        rig.onPosted = { event in
            if event.type == .keyDown, rig.windowInUse == "Ideas" { astray.withValue { $0 += 1 } }
        }
        let chooses = rig.menus.onChoose
        rig.menus.onChoose = { title in
            chooses(title)
            if rig.windowInUse == "Ideas" { astray.withValue { $0 += 1 } }
        }
        return { astray.withValue { $0 } }
    }

    /// Does something once so many keys have gone out, and a moment more has passed. To be waited for, or it would go on in the next test.
    private func after(_ keys: Int, _ seconds: Double, _ rig: BackgroundRig, _ then: @escaping @MainActor () -> Task<Void, Never>) -> Task<Void, Never> {
        Task { @MainActor in
            _ = await self.waitUntil(3) { rig.keysDown >= keys }
            await snooze(seconds)
            await then().value
        }
    }

    private func testUserPresses(_ rig: BackgroundRig) async {
        var reached: [Int] = [], told = 0
        for (index, (seconds, isHeard)) in [(0.06, true), (0.3, true), (0.06, false), (0.3, false), (0.06, true), (0.3, true), (0.06, false), (0.3, false)].enumerated() {
            let astray = await beginsAnew(rig)
            let user = after(4, 0.007 * Double(index), rig) { rig.userPresses(for: seconds, isHeard: isHeard) }
            let said = await rig.call("press_key", ["keys": "backspace", "repeat": 40])
            await user.value
            reached.append(astray())
            if said.text.contains("of 40 times: \(BackgroundWording.userCameMidway)"), rig.windowInUse == "Ideas" { told += 1 }
        }
        check("the user clicks into another window of the app Claude works in: not one more of its keys goes out, whenever that is, and however long they hold the button",
              reached.allSatisfy { $0 == 0 }, otherwise: "\(reached)")
        check("and Claude hears each time how far it got", told == reached.count, otherwise: "\(told) of \(reached.count)")

        // With the button still down, macOS says nothing. What Claude does next would put its window over theirs.
        var astray = await beginsAnew(rig)
        var user = rig.userPresses(for: 1.2, isHeard: true)
        await snooze(0.1)
        let next = await rig.call("press_key", ["keys": "backspace", "repeat": 3])
        let menu = await rig.call("choose_menu", ["path": ["View", "Bigger"]])
        check("while they hold the button there, Claude begins nothing in that app, and their window stays the one in use",
              astray() == 0 && rig.keysDown == 0 && rig.menus.chosen.isEmpty && rig.windowInUse == "Ideas" && next.isError && menu.isError, otherwise: "\(rig.keysDown) keys, \(rig.windowInUse): \(next.text)")
        await user.value

        astray = await beginsAnew(rig)
        user = Task { @MainActor in
            _ = await self.waitUntil(3) { rig.menus.chosen.count >= 3 }
            await rig.userPresses(for: 0.3, isHeard: true).value
        }
        let shortcut = await rig.call("press_key", ["keys": "cmd+plus", "repeat": 20])
        check("nor does a shortcut choose anything more from the menus", astray() == 0 && shortcut.text.contains("of 20 times: \(BackgroundWording.userCameMidway)"), otherwise: "\(astray()), \(rig.menus.chosen.count): \(shortcut.text)")
        await user.value

        astray = await beginsAnew(rig)
        let field = rig.node("Note"), counts = rig.onPosted
        field.refuses = [.selectedText, .value]
        rig.onPosted = { event in
            if event.type == .keyDown { rig.app.change { _ in field.text = "Milk\nEggs" + rig.sentText() } }
            counts(event)
        }
        user = after(30, 0.002, rig) { rig.userPresses(for: 0.3, isHeard: true) }
        let text = await rig.call("type_text", ["text": .string(String(repeating: "abcde ", count: 30))])
        check("nor does a text go on that is sent as keys", astray() == 0 && text.text.contains("of 180 characters: \(BackgroundWording.userCameMidway)"), otherwise: "\(astray()): \(text.text)")
        await user.value
    }

    /// ⌘Tab, the Dock, and a swipe to another Space: the app is there a moment after it.
    private func testOtherWaysThere(_ rig: BackgroundRig) async {
        /// It has the user's keys after so many seconds. macOS says so a moment later.
        func comes(after seconds: Double) -> Task<Void, Never> {
            Task { @MainActor in
                await snooze(seconds)
                rig.takesUsersKeys()
                await snooze(0.07)
                rig.comesForward(BackgroundRig.notes)
            }
        }
        let ways: [(name: String, does: @MainActor () -> Task<Void, Never>)] = [
            ("⌘Tab", {
                let at = UsersMoves.now
                rig.moves.count.holdsShortcutKey = { UsersMoves.now < at + 0.15 }
                rig.moves.note(forward: true)
                return comes(after: 0.15 + 0.08)
            }),
            ("a click in the Dock", {
                let at = UsersMoves.now
                rig.moves.count.click = { UsersMoves.now - at }
                rig.moves.count.release = { UsersMoves.now < at + 0.08 ? .infinity : UsersMoves.now - at - 0.08 }
                rig.moves.note(click: true, forward: true)
                return comes(after: 0.08 + 0.15)
            }),
            ("a swipe", {
                Task { @MainActor in
                    let at = UsersMoves.now
                    while UsersMoves.now < at + 2 {
                        rig.sinceSwipe = max(UsersMoves.now - at - 0.2, 0)
                        await snooze(0.005)
                    }
                    rig.sinceSwipe = .infinity
                }
                return comes(after: 0.2 + 0.6)
            }),
        ]
        for way in ways {
            let astray = await beginsAnew(rig)
            let user = after(4, 0.02, rig, way.does)
            let said = await rig.call("press_key", ["keys": "backspace", "repeat": 50])
            await user.value
            check("\(way.name) takes the user to the app Claude works in: none of its keys goes to their window", astray() == 0 && said.text.contains("of 50 times: \(BackgroundWording.userCameMidway)"),
                  otherwise: "\(astray()) keys: \(said.text)")
            _ = await waitUntil(3) { rig.sinceSwipe == .infinity }
        }
    }

    /// Whatever the user does in front, Claude's keys get through, and hardly later.
    private func testUserWorksInFront(_ rig: BackgroundRig) async {
        /// Forty keys while the user does something every so often: how many went out, and how long Claude waited in all.
        func press(_ times: Int, every seconds: Double, _ does: @escaping @MainActor () -> Void) async -> (sent: Int, waited: Double) {
            _ = await beginsAnew(rig)
            let waited = rig.keeper.waited, isOver = Locked(false)
            Task { @MainActor in
                while !isOver.withValue({ $0 }) {
                    does()
                    await snooze(seconds)
                }
            }
            await snooze(0.05)
            _ = await rig.call("press_key", ["keys": "backspace", "repeat": .int(times)])
            isOver.withValue { $0 = true }
            return (rig.keysDown, rig.keeper.waited - waited)
        }
        /// A click by macOS's own count, which Wingsuit hears of a moment later.
        func click(stays: Bool) {
            let at = UsersMoves.now
            rig.moves.count.click = { UsersMoves.now - at }
            Task { @MainActor in
                await snooze(0.003)
                rig.moves.note(click: true, forward: true, stays: stays)
            }
        }
        let typing = await press(40, every: 0.06) { rig.moves.note(key: true) }
        check("while the user types in their own app, Claude's keys never wait", typing.sent == 40 && typing.waited < 0.01, otherwise: "\(typing)")
        let clicking = await press(40, every: 0.25) { click(stays: true) }
        check("nor with clicks in the window of another app", clicking.sent == 40 && clicking.waited < 0.15, otherwise: "\(clicking)")
        let somewhere = await press(20, every: 1) { click(stays: false) }
        check("a click that may lead anywhere is waited for once", somewhere.sent == 20 && somewhere.waited > 0.2 && somewhere.waited < 1.2, otherwise: "\(somewhere)")
        var isDown = false
        let shortcuts = await press(6, every: 0.1) {
            isDown.toggle()
            let holds = isDown
            rig.moves.count.holdsShortcutKey = { holds }
        }
        check("and with one shortcut after another, they still get through", shortcuts.sent == 6 && shortcuts.waited < 6 * (FrontKeeper.longestWait + 0.2), otherwise: "\(shortcuts)")
    }

    /// An app that is slow to answer, as a page in Safari that nobody sees while the Mac is busy.
    private func testFieldsOfASilentApp(_ rig: BackgroundRig) async {
        let isMute = Locked(false), interface = rig.router.backgroundHooks.interface, two = "Bread\nand butter"
        rig.router.backgroundHooks.interface = { app in
            var ui = interface(app)
            let values = ui.values
            // It doesn't get round to saying what something is, but does what it is told.
            ui.values = { element, asked in isMute.withValue { $0 } && asked.contains(.label) ? .failure(.noAnswer) : values(element, asked) }
            return ui
        }
        defer { rig.router.backgroundHooks.interface = interface }
        var list = await rig.enter()
        isMute.withValue { $0 = true }
        _ = await rig.click(list, "text area “Note”")
        let lines = await rig.call("type_text", ["text": .string(two)])
        isMute.withValue { $0 = false }
        check("an app doesn't say in time what kind of field it is: Claude's list does, and two lines go into a longer text", rig.node("Note").text?.contains(two) == true && !lines.isError, otherwise: lines.text)

        // Not even the list says so: it may be for a password.
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        let before = rig.node("Note").text
        rig.router.background.place?.typing?.isKindOpen = true
        rig.router.background.place?.typing?.kind = .textField
        isMute.withValue { $0 = true }
        let open = await rig.call("type_text", ["text": .string(two)])
        check("if nothing says so, nothing is typed, and Claude hears that the app didn't answer", open.isError && open.text.contains(BackgroundWording.silentField("Notes")) && rig.node("Note").text == before, otherwise: open.text)
        isMute.withValue { $0 = false }
        _ = await rig.call("type_text", ["text": .string(two)])
        check("once it does, the text goes in", rig.node("Note").text?.contains(two) == true, otherwise: rig.node("Note").text ?? "-")

        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        rig.app.set(silent: true)
        let silent = await rig.call("type_text", ["text": .string(two)])
        rig.app.set()
        check("an app that says nothing at all: Claude hears just that, and nothing about lines", silent.isError && silent.text.contains("didn't answer in time") && !silent.text.contains("line")
                && rig.node("Note").text == before, otherwise: silent.text)
    }

    private func testWhatCountsAsASign(_ rig: BackgroundRig) {
        rig.moves.forget()
        check("nothing done, no sign", rig.moves.lastSign() == -.infinity && !rig.moves.isPressing)
        rig.moves.note(click: true, forward: true, stays: true)
        check("a click in another app's window is none", rig.moves.lastSign() == -.infinity)
        rig.moves.note(click: true, forward: true, isOurs: true, ago: 0.5)
        check("nor is one in the chat", rig.moves.lastSign() == -.infinity)
        rig.moves.count.click = { 0 }
        check("until it is heard where it was, a click may lead anywhere", rig.moves.lastSign() > UsersMoves.now - 0.1)
        rig.moves.forget()
        rig.moves.note(key: true)
        check("a letter is none", rig.moves.lastSign() == -.infinity)
        rig.moves.note(key: true, shortcut: true)
        check("a shortcut is one", rig.moves.lastSign() > UsersMoves.now - 0.1)
        rig.moves.answered()
        check("and nothing is, from before the user allowed something", rig.moves.lastSign() == -.infinity)
        rig.moves.forget()

        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ type: NSEvent.EventType = .keyDown) -> Bool {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                             isARepeat: false, keyCode: code).map(UsersMoves.isShortcut) ?? false
        }
        let f3 = String(UnicodeScalar(NSF3FunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        check("⌘S, ⌃→, F3 and ⌘ itself can take the user somewhere else", key("s", 1, .command) && key(right, 124, [.control, .function, .numericPad]) && key(f3, 99, .function) && key("", 55, .command, .flagsChanged))
        check("letters, those with ⌥, Return, ⇧ and the arrows belong to writing", !key("a", 0) && !key("é", 14, .option) && !key("\r", 36) && !key("", 56, .shift, .flagsChanged) && !key(right, 124, [.function, .numericPad]))
    }
}
