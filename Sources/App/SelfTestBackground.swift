import AppKit
import Combine
import SwiftUI

// Working in the background: Claude in one app's window while the user goes on in another. All in safe mode: the apps,
// their windows and menus are made up, nothing real comes to the front, and keys "sent" to an app are only written down.

private typealias Node = PracticeInterface.Node
private typealias Reply = BackgroundReply

extension SelfTest {
    func testBackground() async {
        guard SafeMode.isOn else {
            skip("working in the background", "looked at in safe mode only")
            return
        }
        await testBackgroundByItself()
        await testBackgroundOnRealControls()
        await testBackgroundPill()
        await testBackgroundInTheApp()
    }

    /// The router by itself, with a Mac that is made up. Nothing here shows a window.
    func testBackgroundByItself() async {
        for (part, _) in backgroundParts { await testBackgroundPart(part) }
        testNoNamesInTheLog()
    }

    private var backgroundParts: [(name: String, test: (BackgroundRig) async -> Void)] {
        [("use_app", testUsingAnApp), ("windows", testWhichAppAndWindow), ("clicks", testClicksInTheBackground), ("places", testNumbersAndPlaces),
         ("typing", testTypingInTheBackground), ("keys", testKeysInTheBackground), ("menus", testScrollingAndMenus), ("coming", testWindowsComeAndGo),
         ("front", testUsersAppStaysInFront), ("lending", testScreenIsGivenBack), ("beside", testUserInTheSameApp), ("asked here", testAskedInFront), ("hands", testUsersHands), ("lastkey", testLastKey), ("seen", testSeenAndLent), ("next", testNextRequest),
         ("text", testWhereTextGoes), ("once", testTextIsPutInOnce), ("dialogs", testDialogsAndSmallWindows), ("open menus", testMenusAreClosed),
         ("allowed", testWhatIsAllowedIsDone), ("numbers", testNumbersStay), ("screen", testTakingOverTheScreen), ("rules", testRulesInTheBackground),
         ("lists", testListsInTheBackground), ("stop", testStoppedInTheBackground), ("pages", testPagesInTheBackground)]
    }

    /// One part of it.
    func testBackgroundPart(_ name: String) async {
        guard let screen = practicePicture(), let part = backgroundParts.first(where: { $0.name == name }) else { return }
        let lookupBefore = AppLookup.override
        let rig = BackgroundRig(screen)
        await part.test(rig)
        rig.router.endTurn()
        AppLookup.override = lookupBefore
    }

    // MARK: use_app

    private func testUsingAnApp(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        check("use_app gives a picture of the window and a list of its controls",
              !list.isError && list.hasPicture && list.text.contains("You now work in “Shopping”, a window of Notes, in the background")
                  && list.text.contains("button “New Note”") && list.text.contains("text field “Title”: “List”"), otherwise: list.text)
        check("with what they hold, but never what is in a password field",
              list.text.contains("password field “Password”\n") && !list.text.contains("sesame") && rig.app.askedForPassword == 0, otherwise: list.text)
        check("dimmed controls and the window's own buttons aren't listed", !list.text.contains("Dimmed") && !list.text.contains("AXCloseButton"))
        check("the app's other windows are named", list.text.contains("Its other windows: “Ideas”"), otherwise: list.text)
        check("nothing came to the front, and the pointer and the keyboard were left alone", rig.leftUserAlone && rig.givenFront.isEmpty && rig.opened.isEmpty)
        check("the user is told where Claude works", rig.workedIn == ["Notes"], otherwise: rig.workedIn.joined(separator: ", "))
        check("no app is asked anything on the main thread", rig.app.askedOnMain == 0, otherwise: "\(rig.app.askedOnMain) questions")
        let images = rig.router.imagesReturned
        let again = await rig.call("screenshot")
        check("a screenshot then shows that window, with its whole list", again.hasPicture && again.text.contains("The window now") && again.text.contains("button “New Note”")
                && rig.router.imagesReturned == images + 1, otherwise: again.text)
        let same = await rig.call("wait", ["seconds": 0.2])
        check("after that, only what is different is told", same.text.contains(ControlBook.asBefore), otherwise: same.text)
        rig.router.resetImageCount()
        let all = await rig.call("wait", ["seconds": 0.2])
        check("once Claude Code has shortened the conversation, all of it is told again", all.text.contains("button “New Note”"), otherwise: all.text)

        let back = await rig.call("use_app")
        check("use_app without an app goes back to the whole screen", back.hasPicture && back.text.hasPrefix(BackgroundWording.backToScreen) && !rig.router.background.isOn
                && rig.workedIn == ["Notes", "-"] && back.text.contains("\(rig.screen.width)×\(rig.screen.height)"), otherwise: back.text)

        // Nothing to see all the same.
        _ = await rig.enter()
        rig.picturesFail = true
        let blind = await rig.call("screenshot")
        check("without a picture, there still is the list", !blind.isError && !blind.hasPicture && blind.text.contains("There is no picture of the window")
                && blind.text.contains("button “New Note”"), otherwise: blind.text)
        _ = await rig.enter()
        rig.app.set(silent: true)
        let silent = await rig.call("screenshot")
        check("an app that doesn't answer is said to, and holds nothing up", silent.text.contains("isn't answering"), otherwise: silent.text)
        rig.app.set()
        rig.hidden = [BackgroundRig.notes.processID]
        let hidden = await rig.call("screenshot")
        check("a hidden app is said to be", hidden.text.contains("is hidden right now"), otherwise: hidden.text)
    }

    private func testWhichAppAndWindow(_ rig: BackgroundRig) async {
        rig.fresh()
        let other = await rig.call("use_app", ["app": "notes.app", "window": "idea"])
        check("a window is picked by a part of its title", other.text.contains("You now work in “Ideas”") && other.text.contains("button “Other Window”"), otherwise: other.text)
        let nowhere = await rig.call("use_app", ["app": "Notes", "window": "Nowhere"])
        check("one that isn't there is answered with those that are", nowhere.isError && nowhere.text.contains("“Shopping”, “Ideas”"), otherwise: nowhere.text)

        rig.fresh()
        rig.installed = [("Sketchpad", MenuApp(processID: 990_010, name: "Sketchpad", bundleID: "test.sketch"), 0.3)]
        rig.interfaces[990_010] = PracticeInterface([BackgroundRig.window("Drawing", [BackgroundRig.button("Pen", 200, 200)])])
        let opened = await rig.call("use_app", ["app": "Sketchpad"])
        check("an app that isn't open is opened, without coming to the front", !opened.isError && rig.opened == ["Sketchpad"] && opened.text.contains("button “Pen”")
                && rig.leftUserAlone, otherwise: opened.text)
        let missing = await rig.call("use_app", ["app": "Nothing Like It"])
        check("one that isn't on this Mac is said not to be", missing.isError && missing.text.contains("No application named “Nothing Like It”"), otherwise: missing.text)

        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        rig.interfaces[BackgroundRig.browser.processID] = PracticeInterface([BackgroundRig.window("Start", [])])
        check("“Browser” is enough for Big Browser", await rig.call("use_app", ["app": "Browser"]).text.contains("a window of Big Browser"))

        // Not for an app the user keeps to themselves, by either name.
        rig.fresh()
        rig.running.append(BackgroundRig.vault)
        rig.offLimits = ["test.wingsuit.vault"]
        let vault = await rig.call("use_app", ["app": "vault"])
        check("an off-limits app isn't used", vault.isError && vault.text == OffLimits.refusal("Vault") && !rig.router.background.isOn, otherwise: vault.text)
        rig.offLimits = []
        rig.interfaces[BackgroundRig.vault.processID] = PracticeInterface([BackgroundRig.window("Secrets", [BackgroundRig.button("Show", 200, 200)])])
        _ = await rig.call("use_app", ["app": "Vault"])
        rig.offLimits = ["test.wingsuit.vault"]
        let late = await rig.call("click", ["control": 1])
        check("nor is one put off limits meanwhile", late.isError && late.text.contains("off limits") && rig.interfaces[BackgroundRig.vault.processID]?.log.isEmpty == true, otherwise: late.text)

        // Nor where commands are run: the user couldn't see them.
        rig.fresh()
        let terminal = MenuApp(processID: 990_011, name: "Terminal", bundleID: "com.apple.Terminal")
        rig.installed = [(name: "Terminal", app: terminal, after: 0)]
        let closed = await rig.call("use_app", ["app": "terminal"])
        check("a terminal isn't opened for that", closed.isError && closed.text == BackgroundWording.runsCommands("terminal") && rig.opened.isEmpty, otherwise: "\(closed.text) \(rig.opened)")
        rig.running.append(terminal)
        rig.interfaces[terminal.processID] = PracticeInterface([BackgroundRig.window("zsh", [BackgroundRig.button("Run", 200, 200)])])
        let open = await rig.call("use_app", ["app": "Terminal"])
        check("nor used when it is open", open.isError && open.text == BackgroundWording.runsCommands("Terminal") && !rig.router.background.isOn, otherwise: open.text)
        let typed = await rig.call("type_text", ["text": "ls"])
        check("and nothing gets there afterwards", typed.isError && rig.interfaces[terminal.processID]?.log.isEmpty == true, otherwise: typed.text)

        rig.fresh()
        check("Wingsuit doesn't work in itself, and isn't opened once more", await rig.call("use_app", ["app": "Wingsuit"]).text == BackgroundWording.itself && rig.opened.isEmpty)
        rig.running.append(MenuApp(processID: getpid(), name: "Flying Fox", bundleID: Bundle.main.bundleIdentifier))
        check("whatever it is called", await rig.call("use_app", ["app": "Flying Fox"]).text == BackgroundWording.itself)

        rig.fresh()
        rig.app.change { $0.children.forEach($0.remove) }
        let made = await rig.call("use_app", ["app": "Notes"])
        check("an app without a window is had to open one, as a click in the Dock would", rig.opened == ["Notes"] && made.text.contains("“Untitled”"), otherwise: made.text)
        rig.fresh()
        rig.app.change { $0.children.forEach { $0.more = [.isMinimized: .flag(true)] } }
        let minimized = await rig.call("use_app", ["app": "Notes"])
        check("a minimized window has no picture, but its controls", !minimized.hasPicture && minimized.text.contains("minimized in the Dock") && minimized.text.contains("button “New Note”")
                && rig.pictures == 0, otherwise: minimized.text)
        rig.fresh()
        rig.app.change { $0.children.forEach($0.remove) }
        rig.router.spaces.isOnlyElsewhere = { _ in true }
        let elsewhere = await rig.call("use_app", ["app": "Notes"])
        check("windows that are only in another Space are said to be", elsewhere.isError && elsewhere.text.contains("another Space") && !rig.router.background.isOn, otherwise: elsewhere.text)

        rig.fresh()
        rig.router.sendKeysOnly(to: SelectionSource(appName: "Pages", processID: 990_002, bundleID: nil))
        check("typing over a selection stays where the selection is", await rig.call("use_app", ["app": "Notes"]).text == BackgroundWording.rewriting)
    }

    // MARK: Clicking

    private func testClicksInTheBackground(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let pressed = await rig.click(list, "button “New Note”")
        check("a button is pressed by its number", !pressed.isError && pressed.hasPicture && pressed.text.hasPrefix("Pressed the button “New Note”.") && rig.app.log == ["AXPress New Note"],
              otherwise: pressed.text)
        let ticked = await rig.call("click", .object(rig.spot(440, 110)))
        check("or by where it is in the picture, and what changed is told", ticked.text.contains("Pressed the checkbox “Pinned”: it is on now.") && ticked.text.contains("Its controls are as before, except:")
                && ticked.text.contains("checkbox “Pinned”: on"), otherwise: ticked.text)
        check("all of it without the pointer, and with nothing brought forward", rig.leftUserAlone && rig.posted.isEmpty)
        check("the chat says what Claude is doing", rig.said.last == "Clicking" && rig.said.first == "Working in Notes", otherwise: rig.said.joined(separator: ", "))
        rig.said = []
        _ = await rig.click(list, "row “Ideas”", ["label": "Opening the ideas"])
        check("in Claude's own words when it gives them", rig.said == ["Opening the ideas"], otherwise: rig.said.joined(separator: ", "))
        check("a row is selected", rig.app.log.last == "selected AXRow" && rig.node("Ideas").parent?.parent?.isSelected == true)

        rig.app.forget()
        for (what, arguments, wanted) in [
            ("a right-click", ["control": .int(list.number("row “Trip”")), "button": "right"], BackgroundWording.rightClick),
            ("a click with ⌃ held, which is one too", ["control": .int(list.number("row “Trip”")), "modifiers": ["ctrl"]], BackgroundWording.rightClick),
            ("a middle click", ["control": 1, "button": "middle"], BackgroundWording.noPointer),
            ("a long press", ["control": 1, "hold_seconds": 1], BackgroundWording.noHolding),
            ("a click where the pointer is", ["in_place": true], BackgroundWording.noPointer),
            ("a click nowhere", [:], BackgroundWording.needsPlace),
            ("a number that isn't there", ["control": 99], BackgroundWording.unknownControl(99)),
        ] as [(String, [String: JSONValue], String)] {
            let refused = await rig.call("click", .object(arguments))
            check("\(what) isn't guessed at", refused.isError && refused.text == wanted, otherwise: refused.text)
        }
        let nothing = await rig.call("click", .object(rig.spot(700, 600)))
        check("where there is nothing to click, that is said, and what is left", nothing.isError && nothing.text.contains("nothing at that spot") && nothing.text.contains("bring_to_front"), otherwise: nothing.text)
        let dimmed = await rig.call("click", .object(rig.spot(340, 110)))
        check("so is that a button is dimmed", dimmed.isError && dimmed.text.contains("“Dimmed” is dimmed right now"), otherwise: dimmed.text)
        let password = await rig.click(list, "password field")
        check("a password is the user's part", password.isError && password.text.contains("for the user to type"), otherwise: password.text)
        let popUp = await rig.click(list, "pop-up menu “Folder”")
        check("a pop-up menu isn't opened by a click, but chosen from", popUp.isError && popUp.text.contains("choose_menu instead: control \(list.number("pop-up menu “Folder”"))"), otherwise: popUp.text)
        check("nothing at all was done for these", rig.app.log.isEmpty, otherwise: rig.app.log.joined(separator: ", "))
        let slider = await rig.call("click", .object(rig.spot(110 + 135, 450)))
        check("a slider is set to where it is clicked", slider.text.contains("Set the slider “Size” to 7.50") && rig.node("Size").number.map { abs($0 - 7.5) < 0.05 } == true, otherwise: slider.text)

        for (tool, arguments, wanted) in [
            ("move_mouse", .object(rig.spot(200, 200)), BackgroundWording.noPointer),
            ("open_app", ["name": "Pages"], BackgroundWording.opensInFront),
            ("highlight", ["items": [["x": 10, "y": 10, "label": "Here"]]], BackgroundWording.noCircles),
            ("screenshot", ["display": 1], BackgroundWording.noOtherDisplay),
        ] as [(String, JSONValue, String)] {
            let refused = await rig.call(tool, arguments)
            check("\(tool) isn't done in the background, and why is said", refused.isError && refused.text == wanted, otherwise: refused.text)
        }
        let dragged = await rig.call("drag", .object(rig.spot(120, 412, ("from_x", "from_y")).merging(rig.spot(700, 300, ("to_x", "to_y"))) { $1 }))
        check("nor is dragging", dragged.isError && dragged.text.contains("Dragging needs the pointer"), otherwise: dragged.text)
        let selected = await rig.call("drag", .object(rig.spot(112, 412, ("from_x", "from_y")).merging(rig.spot(112 + 20, 412, ("to_x", "to_y"))) { $1 }))
        check("but across a text, it selects", selected.text.contains("Selected 2 characters in the text field “Title”") && rig.node("Title").selection == NSRange(location: 0, length: 2), otherwise: selected.text)
        check("still without the pointer", rig.leftUserAlone)
    }

    private func testNumbersAndPlaces(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let ideas = list.number("row “Ideas”")
        rig.node("Ideas").title = "Something else"
        let changed = await rig.call("click", ["control": .int(ideas)], useID: "changed")
        check("a number that has come to stand for something else isn't used", changed.text.contains("\(ideas) stands for something else by now, the row “Something else”") && rig.app.log.isEmpty
                && changed.text.contains("row “Something else”"), otherwise: changed.text)
        check("and is taken down as not done", rig.router.didEndEarly("changed"))
        // The user moves the window, and then makes it smaller.
        let spot = rig.spot(245, 110)
        rig.app.change { app in app.children[0].all.forEach { $0.frame.origin.x += 300 } }
        let moved = await rig.call("click", .object(spot))
        check("a place in the picture goes along when the user moves the window", moved.text.contains("Pressed the button “New Note”"), otherwise: moved.text)
        rig.app.forget()
        rig.app.change { $0.children[0].frame.size.width = 700 }
        let resized = await rig.call("click", .object(rig.spot(245 + 300, 110)))
        check("but not when they change its size: then there is a new picture first", resized.text.hasPrefix(BackgroundWording.changedSize) && resized.hasPicture && rig.app.log.isEmpty, otherwise: resized.text)
        let outside = await rig.call("click", ["x": 5000, "y": 10])
        check("a place outside the picture is refused", outside.isError && outside.text.contains("outside the latest picture of the window"), otherwise: outside.text)

        rig.fresh()
        let without = await rig.call("click", ["control": 3])
        check("a number means nothing on the whole screen", without.isError && without.text == BackgroundWording.noControls, otherwise: without.text)
        let inList = await rig.call("do_actions", ["actions": [["action": "click", "control": 3]]])
        check("nor in a list there", inList.isError && inList.text.contains(BackgroundWording.noControls), otherwise: inList.text)
    }

    // MARK: Typing and keys

    private func testTypingInTheBackground(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let nowhere = await rig.call("type_text", ["text": "Hello"])
        check("without a field that has the keyboard, nothing is typed", nowhere.isError && nowhere.text == BackgroundWording.noFocus, otherwise: nowhere.text)
        let clicked = await rig.click(list, "text field “Title”")
        check("a click puts the caret at the end of a field", clicked.text.contains("Put the caret in the text field “Title”, at the end of its text."), otherwise: clicked.text)
        let marked = await rig.call("screenshot")
        check("and the list says where text goes", marked.text.contains("text field “Title”: “List” (text goes here)"), otherwise: marked.text)
        let typed = await rig.call("type_text", ["text": " of things"])
        check("the text goes in there", !typed.isError && typed.text.hasPrefix("Typed the text into the text field “Title”.") && rig.node("Title").text == "List of things", otherwise: typed.text)
        let entered = await rig.call("type_text", ["text": "!", "press_enter": true])
        check("Return is pressed the field's own way", entered.text.hasPrefix("Typed the text into the text field “Title” and pressed Return.") && rig.app.log.last == "AXConfirm Title", otherwise: entered.text)
        _ = await rig.click(list, "text field “Title”", ["clicks": 3])
        _ = await rig.call("type_text", ["text": "New"])
        check("three clicks select all of it, and typing replaces it", rig.node("Title").text == "New", otherwise: rig.node("Title").text ?? "-")
        check("no keys had to be sent", rig.posted.isEmpty && rig.leftUserAlone)
        for (text, wanted) in [("one\ntwo", ControlTyping.linesMessage), ("a\tb", ControlTyping.tabMessage)] {
            let refused = await rig.call("type_text", ["text": .string(text)])
            check("what a field of one line can't take is said", refused.isError && refused.text == wanted, otherwise: refused.text)
        }
        _ = await rig.click(list, "text area “Note”")
        _ = await rig.call("type_text", ["text": "\nBread"])
        check("a line break goes into a longer text as one", rig.node("Note").text == "Milk\nEggs\nBread", otherwise: rig.node("Note").text ?? "-")
        rig.app.change { app in app.more[.focusedElement] = app.find("Password").map { .element(AppElement($0)) } }
        rig.router.background.place?.typing = nil
        let secret = await rig.call("type_text", ["text": "sesame"])
        check("nothing is ever typed into a password field", secret.isError && secret.text == ControlTyping.passwordMessage && rig.posted.isEmpty, otherwise: secret.text)

        // A field that only takes keys: they go to that app alone.
        rig.app.change { $0.more[.focusedElement] = nil }
        _ = await rig.click(list, "text field “Title”")
        let title = rig.node("Title")
        title.refuses = [.selectedText, .value]
        rig.onPosted = { event in
            guard event.type == .keyDown else { return }
            rig.app.change { _ in title.text = rig.sentText() }
        }
        let keyed = await rig.call("type_text", ["text": "héy 🎉"])
        check("a field that takes nothing but keys gets them, sent to that app alone", keyed.text.hasPrefix("Typed the text into the text field “Title”.") && rig.sentText() == "héy 🎉"
                && rig.posted.allSatisfy { $0.app == BackgroundRig.notes.processID } && rig.events == 0, otherwise: "\(keyed.text) sent \(rig.sentText())")
        check("marked as Wingsuit's own, with nothing held", rig.posted.allSatisfy { $0.event.getIntegerValueField(.eventSourceUserData) == InputController.syntheticEventMarker && $0.event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]).isEmpty })
        rig.onPosted = { _ in }
        rig.posted = []
        let ignored = await rig.call("type_text", ["text": "zzz"], useID: "ignored")
        check("keys that nothing shows of are said to be unclear, with a new look", ignored.text.contains("it may be there or not") && !ignored.text.contains("Nothing was typed") && ignored.hasPicture
                && rig.router.didEndEarly("ignored") && rig.sentText() == "zzz", otherwise: ignored.text)
        rig.posted = []
        let none = await rig.call("type_text", ["text": "zzz"])
        check("a field that has taken nothing at all is said to, with what is left", none.isError && none.text.contains("Nothing was typed") && none.text.contains("bring_to_front") && rig.posted.isEmpty, otherwise: none.text)
        // A longer text can hold more than its words: it is never put in anew.
        let note = rig.node("Note")
        note.refuses = [.selectedText]
        let words = note.text
        _ = await rig.click(list, "text area “Note”")
        rig.app.forget()
        for _ in 0..<2 { _ = await rig.call("type_text", ["text": "zzz"]) }
        check("a longer text that takes nothing keeps all it holds", note.text == words && rig.app.log.isEmpty, otherwise: "\(note.text ?? "-") \(rig.app.log)")
    }

    private func testKeysInTheBackground(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let bigger = await rig.call("press_key", ["keys": "cmd+plus", "repeat": 2])
        check("a shortcut presses its menu item", bigger.text.contains("which is View › Bigger") && rig.menus.chosen == ["Bigger", "Bigger"], otherwise: bigger.text)
        let export = await rig.call("press_key", ["keys": "cmd+shift+e"])
        check("also one further down", export.text.contains("File › Export › PDF…"), otherwise: export.text)
        rig.menus.forget()
        let save = await rig.call("press_key", ["keys": "cmd+s"])
        check("a dimmed one is said to be", save.isError && save.text.contains("File › Save, which is dimmed right now"), otherwise: save.text)
        for (keys, why) in [("cmd+c", BackgroundRules.clipboard), ("cmd+v", BackgroundRules.clipboard), ("cmd+h", BackgroundRules.screen), ("cmd+alt+h", BackgroundRules.screen),
                            ("ctrl+cmd+f", BackgroundRules.screen), ("cmd+m", BackgroundRules.screen), ("cmd+tab", "macOS's own shortcuts"), ("cmd+space", "macOS's own shortcuts")] {
            let refused = await rig.call("press_key", ["keys": .string(keys)])
            check("\(keys) is left alone: it is about more than that window", refused.isError && refused.text.contains(why), otherwise: refused.text)
        }
        let held = await rig.call("press_key", ["keys": "w", "hold_seconds": 1])
        check("nothing is held down", held.isError && held.text == BackgroundWording.noHolding, otherwise: held.text)
        check("nothing was done for these", rig.menus.chosen.isEmpty && rig.posted.isEmpty && rig.app.log.isEmpty)

        _ = await rig.click(list, "text field “Title”")
        let all = await rig.call("press_key", ["keys": "cmd+a"])
        check("⌘A selects the text of a field, though its menu item is dimmed", all.text.contains("Selected all the text") && rig.node("Title").selection == NSRange(location: 0, length: 4), otherwise: all.text)
        let enter = await rig.call("press_key", ["keys": "return"])
        check("Return enters what is in it", enter.text.hasPrefix("Pressed Return.") && rig.app.log.last == "AXConfirm Title" && rig.posted.isEmpty, otherwise: enter.text)
        let shared = await rig.click(list, "button “Share”")
        check("a dialog over the window is all there is to use then", shared.text.contains("button “Send Now”") && shared.text.contains("only what is in the dialog can be used") && !shared.text.contains("New Note"), otherwise: shared.text)
        let escaped = await rig.call("press_key", ["keys": "escape"])
        check("Esc presses its Cancel button", escaped.text.contains("Pressed Esc, which stands for “Cancel”") && escaped.text.contains("button “New Note”"), otherwise: escaped.text)

        let down = await rig.call("press_key", ["keys": "down", "repeat": 2])
        check("any other key goes to that app alone", rig.sentKeys() == "+125 -125 +125 -125" && rig.posted.allSatisfy { $0.app == BackgroundRig.notes.processID } && rig.leftUserAlone, otherwise: rig.sentKeys())
        check("and when nothing comes of it, that is said", down.text.contains("Sent ↓ 2 times to the app.") && down.text.contains(BackgroundWording.unchanged), otherwise: down.text)
        rig.onPosted = { _ in rig.app.change { _ in rig.node("Pinned").number = 1 } }
        let works = await rig.call("press_key", ["keys": "space"])
        check("not when something did", !works.text.contains(BackgroundWording.unchanged) && works.text.contains("checkbox “Pinned”: on"), otherwise: works.text)
    }

    private func testScrollingAndMenus(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let scrolled = await rig.click(list, "nothing")    // none is called that
        check("a control that isn't there is refused", scrolled.isError)
        let down = await rig.call("scroll", ["control": .int(list.number("text area “Note”")), "direction": "down", "amount": 4])
        check("scrolling moves the scroll bar of what is there", down.text.hasPrefix("Scrolled down.") && rig.posted.isEmpty && rig.app.log.last == "set AXScrollBar to 0.200", otherwise: "\(down.text) \(rig.app.log)")
        let wheel = await rig.call("scroll", .object(rig.spot(200, 200).merging(["direction": "up", "amount": 3]) { $1 }))
        let turns = rig.posted.filter { $0.event.type == .scrollWheel }
        check("without one, the wheel turns for that app alone, over that place", turns.count == 3 && turns.allSatisfy { $0.app == BackgroundRig.notes.processID && abs($0.event.location.x - 200) < 2 && abs($0.event.location.y - 200) < 2 }
                && wheel.text.contains(BackgroundWording.unchanged) && rig.leftUserAlone, otherwise: wheel.text)

        let chosen = await rig.call("choose_menu", ["path": ["View", "bigger"]])
        check("an item is chosen from the app's own menus", chosen.text.hasPrefix("Chose View › Bigger.") && rig.menus.chosen == ["Bigger"], otherwise: chosen.text)
        rig.menus.forget()
        for (path, wanted) in [(["Apple", "Sleep"], BackgroundRules.appleMenu), (["Edit", "Copy"], BackgroundRules.clipboard), (["View", "Enter Full Screen"], BackgroundRules.screen),
                               (["Notes", "Hide Others"], BackgroundRules.screen), (["File", "Save"], "bring_to_front would tell"), (["File", "Nothing"], "It has: New Note")] {
            let refused = await rig.call("choose_menu", ["path": .array(path.map { .string($0) })])
            check("\(path.joined(separator: " › ")) isn't chosen, and why is said", refused.isError && refused.text.contains(wanted), otherwise: refused.text)
        }
        check("nothing was chosen for these", rig.menus.chosen.isEmpty)
        check("another app's menus aren't meant", await rig.call("choose_menu", ["path": ["File", "New"], "app": "Pages"]).text.contains("Call use_app for the other app first"))

        let folder = list.number("pop-up menu “Folder”")
        let picked = await rig.call("choose_menu", ["control": .int(folder), "path": ["work"]])
        check("a pop-up menu is chosen from by its number", picked.text.contains("Chose “Work” in the pop-up menu “Folder”.") && picked.text.contains("pop-up menu “Folder”: Work"), otherwise: picked.text)
        let absent = await rig.call("choose_menu", ["control": .int(folder), "path": ["Play"]])
        check("what isn't in it is answered with what is, and it closes again", absent.isError && absent.text.contains("It has: All, Work, Trash (dimmed)") && rig.app.log.last == "AXCancel AXMenu", otherwise: absent.text)
        rig.app.change { _ in rig.node("Folder").children.forEach { rig.node("Folder").remove($0) } }
        let button = await rig.call("choose_menu", ["control": .int(list.number("button “New Note”")), "path": ["Work"]])
        check("only from one", button.isError && button.text.contains("not a pop-up menu"), otherwise: button.text)
        rig.moves.count.key = { 0 }    // they never stop
        let busy = await rig.call("choose_menu", ["control": .int(folder), "path": ["All"]])
        check("while the user is typing, no menu opens to take their keys", busy.text.contains("the user is typing right now") && rig.node("Folder").text == "Work", otherwise: busy.text)
    }

    // MARK: Windows, and who is in front

    private func testWindowsComeAndGo(_ rig: BackgroundRig) async {
        var list = await rig.enter()
        let new = await rig.call("press_key", ["keys": "cmd+n"])
        check("a window that Claude's action brings up is the one it goes on in", new.text.contains("A new window came up, “Untitled”, and you now work in that one") && new.text.contains("text area “Body”")
                && new.text.contains("use_app with window “Shopping”"), otherwise: new.text)
        let number = new.number("text area “Body”")
        check("whose controls have numbers of their own", number > list.number("button “Share”"), otherwise: "\(number)")
        let back = await rig.call("use_app", ["app": "Notes", "window": "Shopping"])
        check("back in the first, everything has the number it had", back.number("button “New Note”") == list.number("button “New Note”"), otherwise: back.text)

        list = await rig.enter()
        rig.front = BackgroundRig.notes
        rig.app.change { $0.add([BackgroundRig.window("Theirs", [])]) }
        let theirs = await rig.call("wait", ["seconds": 0.2])
        check("one the user opens while they are in that app is theirs", !theirs.text.contains("Theirs") && rig.router.background.place?.window?.title == "Shopping", otherwise: theirs.text)

        list = await rig.enter()
        let closed = await rig.click(list, "button “Close Me”")
        check("once the window has closed, Claude goes on in another", closed.text.contains("That window has closed. You now work in “Ideas”") && closed.text.contains("button “Other Window”"), otherwise: closed.text)
        rig.app.change { $0.children.forEach($0.remove) }
        let none = await rig.call("screenshot")
        check("or is told that there is none left", none.text.contains("the app has no other one") && !none.isError, otherwise: none.text)
        let made = await rig.call("choose_menu", ["path": ["File", "New Note"]])
        check("and can have the app make one", made.text.contains("“Untitled”") && made.hasPicture, otherwise: made.text)

        // Some apps keep the window they have closed.
        _ = await rig.enter()
        rig.app.change { app in app.putAway(app.children[0]); app.more[.mainWindow] = nil }
        let putAway = await rig.call("wait", ["seconds": 0.2])
        check("a window that an app only puts away counts as closed, too", putAway.text.contains("That window has closed. You now work in “Ideas”"), otherwise: putAway.text)
        // The user goes to another Space: the app doesn't tell of the window here any more, but of one there.
        _ = await rig.enter()
        rig.router.spaces.sinceChange = { 0 }
        rig.app.change { app in
            app.putAway(app.children[0])
            app.more[.mainWindow] = nil
            app.add([BackgroundRig.window("Elsewhere", [BackgroundRig.button("Not This", 300, 200)])])
        }
        let away = await rig.call("press_key", ["keys": "cmd+plus"])
        rig.router.spaces.sinceChange = { .infinity }
        let stays = await rig.call("wait", ["seconds": 0.2])
        check("when the user goes to another Space, Claude goes on in the window it was in", !away.text.contains("closed") && !away.text.contains("Elsewhere") && away.hasPicture
                && !stays.text.contains("closed") && !stays.text.contains("Elsewhere") && rig.router.background.place?.window?.title == "Shopping", otherwise: "\(away.text) \(stays.text)")
        _ = await rig.enter()
        rig.app.set(silent: true)
        let hangs = await rig.call("wait", ["seconds": 0.2])
        rig.app.set()
        check("nor has a window closed only because its app doesn't answer", !hangs.text.contains("closed") && rig.router.background.place?.window?.title == "Shopping", otherwise: hangs.text)

        list = await rig.enter()
        let quits = await rig.click(list, "button “Quits”")
        check("an app that quits because of it is said to have, and Claude no longer works there", !quits.isError && quits.text == "Pressed the button “Quits”. Notes has quit, so you no longer work there."
                && !rig.router.background.isOn && rig.workedIn.last == "-", otherwise: quits.text)
        _ = await rig.enter()
        rig.running.removeAll { $0 == BackgroundRig.notes }
        let left = await rig.call("press_key", ["keys": "cmd+plus"])
        check("in one that has gone by itself, nothing can be done any more", left.isError && left.text.contains("Notes isn't running any more") && !rig.router.background.isOn, otherwise: left.text)
    }

    // MARK: Taking over the screen

    private func testTakingOverTheScreen(_ rig: BackgroundRig) async {
        _ = await rig.enter()
        _ = await rig.call("use_app")
        for (tool, arguments) in [("click", ["x": 100, "y": 100]), ("type_text", ["text": "x"]), ("open_app", ["name": "Pages"]), ("do_actions", ["actions": [["action": "press_key", "keys": "a"]]])] as [(String, JSONValue)] {
            let refused = await rig.call(tool, arguments)
            check("after beginning in the background, \(tool) doesn't just take over the screen", refused.isError && refused.text == BackgroundWording.takesScreen && rig.leftUserAlone && rig.tookScreen == 0, otherwise: refused.text)
        }
        check("but Claude may look", await rig.call("screenshot").hasPicture)

        // Not even where it could not begin.
        rig.fresh()
        rig.app.change { $0.children.forEach($0.remove) }
        rig.router.spaces.isOnlyElsewhere = { _ in true }
        let elsewhere = await rig.call("use_app", ["app": "Notes"])
        let anyway = await rig.call("open_app", ["name": "Notes"])
        check("nor does it when the background didn’t work out", elsewhere.isError && anyway.isError && anyway.text == BackgroundWording.takesScreen && rig.tookScreen == 0, otherwise: anyway.text)
        rig.answer = { _ in .denied }
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "it is in another Space"])
        check("then the user is asked, too", rig.questions == ["Bring Notes to the front and use your screen: it is in another Space"] && rig.front == BackgroundRig.pages, otherwise: rig.questions.joined(separator: " | "))

        _ = await rig.enter()
        rig.answer = { _ in .denied }
        let denied = await rig.call("bring_to_front", ["why": "the photo has to be dragged into the album."], useID: "front")
        check("bring_to_front asks the user first, and says why", rig.questions == ["Bring Notes to the front and use your screen: the photo has to be dragged into the album"], otherwise: rig.questions.joined(separator: " | "))
        check("a no leaves everything as it was", !denied.isError && denied.text == BackgroundWording.screenRefused && rig.router.background.isOn && rig.leftUserAlone, otherwise: denied.text)
        check("and the history doesn't say that anything came to the front", rig.router.didEndEarly("front"))
        check("Claude can go on in the background", await rig.call("press_key", ["keys": "cmd+plus"]).text.contains("View › Bigger"))
        let asksAgain = await rig.call("bring_to_front", ["why": "really"])
        check("without asking the user once more", asksAgain.text == BackgroundWording.screenRefused && rig.questions.count == 1)

        _ = await rig.enter()
        rig.answer = { _ in .noAnswer }
        let silence = await rig.call("bring_to_front", ["why": "it must"])
        let after = await rig.call("press_key", ["keys": "cmd+plus"])
        check("without an answer, nothing more is done", silence.text == BackgroundWording.screenNoAnswer && after.isError && after.text == ToolRouter.refusedMessage, otherwise: after.text)

        _ = await rig.enter()
        rig.events = 0
        let allowed = await rig.call("bring_to_front", ["why": "it must"])
        check("with a yes, the app comes to the front and Claude has the whole screen", !allowed.isError && allowed.hasPicture && allowed.text.hasPrefix(BackgroundWording.hasScreen("Notes")) && rig.front == BackgroundRig.notes
                && !rig.router.background.isOn && rig.workedIn == ["Notes", "-"] && rig.tookScreen == 1, otherwise: allowed.text)
        let typed = await rig.call("press_key", ["keys": "a"])
        check("from then on it works the ordinary way", !typed.isError && rig.events > 0, otherwise: typed.text)
        _ = await rig.call("use_app", ["app": "Notes"])
        let once = await rig.call("bring_to_front", ["why": "again"])
        check("and isn't asked about again during that request", !once.isError && rig.questions.count == 1, otherwise: once.text)

        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "x", "user_agreed": true])
        check("nor when the user has said so themselves", rig.questions.isEmpty && rig.front == BackgroundRig.notes)
        _ = await rig.enter(ask: .never)
        _ = await rig.call("bring_to_front", ["why": "x"])
        check("nor with “Never” chosen", rig.questions.isEmpty && rig.front == BackgroundRig.notes)
        // Asked before every action: whatever Claude has understood, and also once it has the screen.
        _ = await rig.enter(ask: .everyAction)
        rig.questions = []
        _ = await rig.call("bring_to_front", ["why": "x", "user_agreed": true])
        check("with “Before every action”, the user is asked all the same", rig.questions == ["Bring Notes to the front and use your screen: x"], otherwise: rig.questions.joined(separator: " | "))
        rig.fresh(ask: .everyAction)
        rig.answer = { _ in .denied }
        let every = await rig.call("bring_to_front", ["app": "Notes", "why": "x"])
        check("also when Claude hasn't begun in the background", rig.questions == ["Bring Notes to the front"] && every.text.hasPrefix("DENIED") && rig.front == BackgroundRig.pages, otherwise: "\(rig.questions) \(every.text)")
        rig.fresh()
        let plain = await rig.call("bring_to_front", ["app": "Notes", "why": "x"])
        check("without having begun in the background, it simply comes forward", !plain.isError && rig.questions.isEmpty && rig.front == BackgroundRig.notes, otherwise: plain.text)
        rig.fresh()
        rig.running.append(BackgroundRig.vault)
        rig.offLimits = ["test.wingsuit.vault"]
        check("an off-limits app isn't brought forward", await rig.call("bring_to_front", ["app": "Vault", "why": "x"]).text == OffLimits.refusal("Vault") && rig.front == BackgroundRig.pages)
        check("nor is one that isn't open", await rig.call("bring_to_front", ["app": "Chess", "why": "x"]).isError)
    }

    // MARK: Rules

    private func testRulesInTheBackground(_ rig: BackgroundRig) async {
        for mode in [AssistMode.guide, .answer] {
            let refused = await rig.enter(mode: mode)
            check("use_app isn't for “\(mode.title)”", refused.isError && refused.text == mode.refusal(for: .useApp) && !rig.router.background.isOn, otherwise: refused.text)
        }
        // Before every action.
        let list = await rig.enter(ask: .everyAction)
        check("with “Before every action”, the user is asked about working there", rig.questions == ["Work in Notes, in the background"], otherwise: rig.questions.joined(separator: " | "))
        rig.questions = []
        _ = await rig.click(list, "button “New Note”")
        _ = await rig.call("click", .object(rig.spot(440, 110)))
        _ = await rig.call("press_key", ["keys": "cmd+plus"])
        check("and about each action, by what it works on rather than by a circle", rig.questions == ["Click the button “New Note” in Notes", "Click the checkbox “Pinned” in Notes", "Press Command-+ in Notes"] && !rig.overlay.hasHighlights,
              otherwise: rig.questions.joined(separator: " | "))
        _ = await rig.click(list, "text field “Title”")
        rig.questions = []
        _ = await rig.call("do_actions", ["actions": [["action": "type_text", "text": "Hi", "press_enter": true], ["action": "scroll", "control": .int(list.number("text area “Note”")), "direction": "down"], ["action": "wait"]]])
        check("a list is asked about once", rig.questions == ["Do these 3 things in Notes, one after another:\n1. Type “Hi”, then press Return\n2. Scroll down\n3. Wait a second"], otherwise: rig.questions.joined(separator: " | "))
        rig.app.forget()
        rig.answer = { _ in .denied }
        let denied = await rig.click(list, "button “New Note”")
        let next = await rig.click(list, "button “New Note”")
        check("a no is a no", denied.text.hasPrefix("DENIED") && rig.app.log.isEmpty && next.text == ToolRouter.refusedMessage, otherwise: denied.text)

        let other = await rig.enter(ask: .everyAction)
        rig.answer = { _ in
            rig.node("Trip").title = "Taxes"
            return .allowed
        }
        let changed = await rig.click(other, "row “Trip”")
        check("what changed while the user decided isn't used", changed.text.hasPrefix(BackgroundWording.changedWhileDeciding) && rig.app.log.isEmpty, otherwise: changed.text)

        // Claude's own question, in the background.
        _ = await rig.enter()
        let approved = await rig.call("request_approval", ["action": "Delete the note"])
        check("after a yes to Claude's own question, it sees the window it works in", approved.text.hasPrefix("APPROVED") && approved.text.contains("The window now"), otherwise: approved.text)

        _ = await rig.enter()
        var last = Reply(.failure(""))
        // One that can't be done counts as well, and takes no time.
        for _ in 0..<ToolRouter.maximumActionsPerRequest { last = await rig.call("click", ["control": 99]) }
        check("actions in the background count like any other", last.text.contains("the limit of \(ToolRouter.maximumActionsPerRequest) actions"), otherwise: last.text)

        rig.router.endTurn()
        let over = await rig.call("click", ["control": 1])
        check("nothing is left of it once the request is over", !rig.router.background.isOn && !rig.router.background.hasBegun && rig.workedIn.last == "-" && over.isError)
        rig.router.beginTurn(mode: .act)
        check("the next request begins with the whole screen", await rig.call("screenshot").text.contains("\(rig.screen.width)×\(rig.screen.height)"))
    }

    private func testListsInTheBackground(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        let title = JSONValue.int(list.number("text field “Title”")), pinned = JSONValue.int(list.number("checkbox “Pinned”"))
        let done = await rig.call("do_actions", ["actions": [["action": "click", "control": title, "clicks": 3], ["action": "type_text", "text": "Food", "press_enter": true], ["action": "click", "control": pinned]]], useID: "list")
        check("a list is done in the window, with one picture at the end", done.hasPicture && done.text.hasPrefix("Did all 3 actions:") && rig.node("Title").text == "Food" && rig.node("Pinned").number == 1 && rig.leftUserAlone
                && rig.router.listProgress["list"] == .init(done: 3, failedAt: nil), otherwise: done.text)
        rig.app.forget()
        let wrong = await rig.call("do_actions", ["actions": [["action": "click", "control": pinned], ["action": "move_mouse", "x": 10, "y": 10]]])
        check("if anything in it can't be done this way, nothing is", wrong.isError && wrong.text.hasPrefix("Nothing was done. Action 2 (move_mouse):") && rig.app.log.isEmpty, otherwise: wrong.text)
        let stops = await rig.call("do_actions", ["actions": [["action": "click", "control": pinned], ["action": "press_key", "keys": "cmd+s"], ["action": "click", "control": pinned]]], useID: "stops")
        check("it ends at the first that doesn't work, and says how far it got", stops.text.hasPrefix("Did 1 of 3: 1. Pressed the checkbox “Pinned”: it is off now. Then: Not done:") && rig.app.log == ["AXPress Pinned"] && rig.router.didEndEarly("stops"), otherwise: stops.text)
        let away = await rig.call("do_actions", ["actions": [["action": "press_key", "keys": "cmd+n"], ["action": "click", "control": pinned]]])
        check("what was planned for one window isn't done in another", away.text.contains("The rest was not done: it was meant for the window before") && rig.app.log == ["AXPress Pinned"], otherwise: away.text)
        let waits = await rig.call("do_actions", ["actions": [["action": "wait", "seconds": 0.2]]])
        check("a list of nothing but waits waits", !waits.isError && waits.text.hasPrefix("Waited."), otherwise: waits.text)
        // Something comes up in the window while Claude waits for it.
        for comes in [true, false] {
            _ = await rig.enter()
            let mapping = rig.router.background.place?.mapping
            let began = Date()
            let coming = Task { @MainActor in
                await snooze(0.7)
                if comes { rig.node("Search").text = "Bread" }
            }
            let waited = await rig.call("wait", ["seconds": comes ? 8 : 2])
            let took = Date().timeIntervalSince(began)
            await coming.value
            check(comes ? "a wait ends soon after the window has changed" : "and lasts when it doesn’t",
                  waited.hasPicture && rig.leftUserAlone && rig.router.background.place?.mapping == mapping
                      && waited.text.hasPrefix(comes ? "Waited " : "Waited the whole 2 seconds: next to nothing in the window has changed.")
                      && (comes ? waited.text.contains(": the window has changed and come to rest.") && took >= 0.7 + WaitWatch.stillFor && took < 4.5 : took >= 1.95),
                  otherwise: String(format: "%.2f s; ", took) + waited.text)
        }
        // The user's own clicks and keys meanwhile are their own business.
        let anew = JSONValue.int(await rig.enter().number("text field “Title”"))
        rig.router.keyboardFocus = { KeyboardFocus(app: 990_002, clicks: UInt32.random(in: 0..<1_000_000)) }
        let undisturbed = await rig.call("do_actions", ["actions": [["action": "click", "control": anew], ["action": "type_text", "text": "a"], ["action": "type_text", "text": "b"]]])
        check("the user's own clicks elsewhere don't end it", undisturbed.text.hasPrefix("Did all 3 actions") && rig.node("Title").text == "Listab", otherwise: undisturbed.text)
        rig.router.keyboardFocus = { KeyboardFocus.current(clicks: 0) }
    }

    private func testStoppedInTheBackground(_ rig: BackgroundRig) async {
        // Stop while keys are on their way.
        let list = await rig.enter()
        _ = await rig.click(list, "text field “Title”")
        let title = rig.node("Title")
        title.refuses = [.selectedText, .value]
        var sent = 0
        rig.onPosted = { _ in
            sent += 1
            if sent == 6 { rig.router.cancelTurn() }
        }
        let stopped = await rig.call("type_text", ["text": "A longer text that is cut short"])
        check("Stop ends keys on their way at once", stopped.isError && stopped.text.contains("Typing stopped after 3 of 31 characters") && stopped.text.contains(ToolRouter.stoppedMessage) && sent <= 6, otherwise: "\(stopped.text) \(sent)")
        check("and nothing follows", await rig.call("click", ["control": 1]).text == ToolRouter.stoppedMessage)

        for step in 1...6 {
            _ = await rig.enter()
            rig.app.forget()
            var questions = 0
            rig.router.absence = {
                questions += 1
                return questions > step ? .locked : nil
            }
            let result = await rig.call("click", ["control": 1])
            check("once the Mac is locked, a click ends without a picture (\(step))", result.isError && !result.hasPicture && result.text.contains("stopped"), otherwise: result.text)
        }
        rig.router.absence = { rig.isLocked ? .locked : nil }

        // An app that takes its time to answer: nothing happens in it once Stop is pressed.
        let slowList = await rig.enter()
        rig.app.forget()
        rig.app.set(pause: 0.15)
        let clicking = Task { await rig.click(slowList, "button “New Note”") }
        await snooze(0.3)
        rig.router.cancelTurn()
        let stoppedAt = Date()
        let halted = await clicking.value
        let took = Date().timeIntervalSince(stoppedAt)
        await snooze(1.5)
        check("Stop keeps a click from landing in an app that is slow to answer", halted.isError && took < 1 && !rig.app.log.contains("AXPress New Note"), otherwise: "\(took) s, \(rig.app.log)")
        rig.app.set()

        // Opening an app that takes long, and a slow one.
        rig.fresh()
        rig.installed = [("Slow", MenuApp(processID: 990_011, name: "Slow", bundleID: nil), 60)]
        let opening = Task { await rig.call("use_app", ["app": "Slow"]) }
        await snooze(0.4)
        rig.router.cancelTurn()
        let began = Date()
        let gaveUp = await opening.value
        check("Stop doesn't wait for an app to open", gaveUp.isError && Date().timeIntervalSince(began) < 1.5, otherwise: gaveUp.text)
        _ = await rig.enter()
        rig.app.set(pause: 0.4)
        let slow = Task { await rig.call("screenshot") }
        await snooze(0.3)
        rig.router.endTurn()
        rig.router.beginTurn(mode: .act)
        let late = await slow.value
        check("what an earlier request was still looking at doesn't count for the next", late.isError && !rig.router.background.isOn, otherwise: late.text)
        rig.app.set()

        rig.fresh()
        rig.answer = { _ in
            rig.router.cancelTurn()
            return .cancelled
        }
        _ = await rig.call("use_app", ["app": "Notes"])
        let question = await rig.call("bring_to_front", ["why": "x"])
        check("Stop during the question about the screen leaves everything as it was", question.isError && rig.front == BackgroundRig.pages && rig.tookScreen == 0, otherwise: question.text)
    }

    // MARK: Web browsers

    /// A page that Chrome's engine draws, behind the user's window: it takes no text but keys, and says nothing new by itself.
    private func testTextsInChrome(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let area = CGRect(x: 100, y: 120, width: 800, height: 500)
        func node(_ role: String, _ title: String, _ y: CGFloat, _ height: CGFloat, _ subrole: String = "") -> Node {
            Node(role, subrole, title, CGRect(x: 120, y: y, width: 400, height: height)).set { ($0.text, $0.ignores, $0.more[.chromeNode]) = ("", [.selectedText], .text(title)) }
        }
        let fields = [node("AXTextField", "City", 140, 24), node("AXTextArea", "Message", 200, 60), node("AXTextArea", "Letter", 300, 60), node("AXTextField", "Search", 400, 24, "AXSearchField")]
        let page = Node("AXWebArea", "", "Page", area, fields).set { $0.more[.chromeNode] = .text("page") }
        let chrome = PracticeInterface([BackgroundRig.window("Page", [BackgroundRig.button("Reload", 120, 90), Node("AXScrollArea", "", "", area, [page])])])
        rig.interfaces[BackgroundRig.browser.processID] = chrome
        /// What it says each of them holds, which is up to date only once it has been asked what is at a point.
        let says = Locked<[String: String]>([:]), isSilent = Locked(false)
        func texts() -> [String: String] { Dictionary(uniqueKeysWithValues: fields.map { ($0.title, $0.text ?? "") }) }
        let real = rig.router.backgroundHooks.interface
        rig.router.backgroundHooks.interface = { app in
            var ui = real(app)
            guard app.processID == BackgroundRig.browser.processID else { return ui }
            let (values, element) = (ui.values, ui.element)
            ui.values = { which, asked in
                guard case .success(var facts) = values(which, asked), asked.contains(.value) || asked.contains(.characterCount),
                      let name = fields.first(where: { AppElement($0) == which })?.title else { return values(which, asked) }
                let text = says.withValue { $0[name] } ?? ""
                if asked.contains(.value) { facts[.value] = .text(text) }
                if asked.contains(.characterCount) { facts[.characterCount] = .number(Double(text.utf16.count)) }
                return .success(facts)
            }
            ui.element = { point in
                if !isSilent.withValue({ $0 }) { says.withValue { $0 = Dictionary(uniqueKeysWithValues: fields.map { ($0.title, $0.text ?? "") }) } }
                return element(point)
            }
            return ui
        }
        defer { rig.router.backgroundHooks.interface = real }
        // Keys go to the field with the caret.
        rig.onPosted = { event in
            guard event.type == .keyDown else { return }
            var length = 0, letters = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &letters)
            let text = String(utf16CodeUnits: letters, count: length)
            let ui = chrome.interface
            guard let field = fields.first(where: { ui.value(AppElement($0), .isFocused)?.flag == true }), event.getIntegerValueField(.keyboardEventKeycode) != 36 || field.role == "AXTextArea" else { return }
            chrome.change { _ in
                field.text = (field.text ?? "") + (text == "\r" ? "\n" : text)
                field.selection = NSRange(location: (field.text ?? "").utf16.count, length: 0)
            }
        }
        let list = await rig.call("use_app", ["app": "Big Browser"])
        var heard: [String] = []
        for (name, kind, text) in [("City", "text field", "Oslo"), ("Message", "text area", "Hello,\nline two."), ("Letter", "text area", " and Bob"), ("Search", "search field", "tern")] {
            _ = await rig.click(list, "\(kind) “\(name)”")
            let typed = await rig.call("type_text", ["text": .string(text)])
            if texts()[name] != text || !typed.text.hasPrefix("Typed the text into the \(kind) “\(name)”.") { heard.append("\(name): “\(texts()[name] ?? "")”, \(typed.text)") }
        }
        check("in whatever Chrome's engine draws, each text arrives at the first try, and Claude hears that it did, also on a page nobody can see", heard.isEmpty, otherwise: heard.joined(separator: " | "))

        // It never says so, and Claude tries again: by then it does.
        _ = await rig.click(list, "text field “City”")
        isSilent.withValue { $0 = true }
        let first = await rig.call("type_text", ["text": " Lofoten"])
        isSilent.withValue { $0 = false }
        let second = await rig.call("type_text", ["text": " Lofoten"])
        check("a text that didn't show at first isn't typed a second time once it is there", first.text.contains("may be there or not") && second.text.contains("after all") && texts()["City"] == "Oslo Lofoten",
              otherwise: "“\(texts()["City"] ?? "")”; \(first.text) | \(second.text)")
        let third = await rig.call("type_text", ["text": " Lofoten"])
        check("asked for once more after that, it is", third.text.hasPrefix("Typed the text into") && texts()["City"] == "Oslo Lofoten Lofoten", otherwise: "“\(texts()["City"] ?? "")”; \(third.text)")

        // What keys do there is on the list as well.
        _ = await rig.click(list, "text field “City”")
        rig.onPosted = { event in
            if event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 51 { chrome.change { _ in fields[0].text = String((fields[0].text ?? "").dropLast()) } }
        }
        let deleted = await rig.call("press_key", ["keys": "backspace", "repeat": 8])
        check("what a key changes on a page nobody can see is on the list that follows", deleted.text.contains("text field “City”: “Oslo Lofoten”"), otherwise: deleted.text)
        rig.router.endTurn()
    }

    /// Nothing of Chrome's window can be seen, and it hasn't told of its page before.
    private func testPagesOutOfSight(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let area = CGRect(x: 100, y: 120, width: 800, height: 500), scroller = Node("AXScrollArea", "", "", area)
        let chrome = PracticeInterface([BackgroundRig.window("Page", [BackgroundRig.button("Reload", 120, 90), scroller])])
        chrome.change { $0.more = [.enhancedInterface: .flag(false), .manualAccessibility: .flag(false)] }
        rig.interfaces[BackgroundRig.browser.processID] = chrome
        rig.outOfSight.withValue { $0 = true }
        let why = BackgroundWording.pageIsDark("Big Browser")
        var began = Date()
        let dark = await rig.call("use_app", ["app": "Big Browser"])
        let took = Date().timeIntervalSince(began)
        check("a page in Chrome that nobody can see and that hasn't been told of: Claude hears why it is missing, without waiting for it", dark.text.contains(why) && dark.text.contains("button “Reload”") && took < 2,
              otherwise: "\(took) s; \(dark.text)")
        let again = await rig.call("screenshot")
        check("and isn't told again at each look", !again.text.contains(why), otherwise: again.text)
        // The user lets it show for a moment.
        chrome.change { _ in scroller.add([Node("AXWebArea", "", "Page", area, [BackgroundRig.button("Go", 120, 200)])]) }
        let told = await rig.call("screenshot")
        check("once it has been seen, the page is on the list, also while it is covered again", told.text.contains("button “Go”") && !told.text.contains(why), otherwise: told.text)
        began = Date()
        let back = await rig.call("use_app", ["app": "Big Browser"])
        check("and use_app goes on with it", back.text.contains("button “Go”") && !back.text.contains(why) && Date().timeIntervalSince(began) < 2, otherwise: back.text)
        // It goes on to another page, which nobody has seen.
        chrome.change { _ in scroller.children.first.map(scroller.remove) }
        let next = await rig.call("screenshot")
        check("a page that follows and stays dark is told of as well", next.text.contains(why), otherwise: next.text)
        rig.router.endTurn()
        _ = await waitUntil(3) { rig.router.background.switches.isEmpty }
    }

    private func testPagesInTheBackground(_ rig: BackgroundRig) async {
        func makeBrowser(wakesAfter: Int = 3) -> PracticeInterface {
            // It says what is on the page only once it has been told to, and takes a moment.
            let page = Node("AXWebArea", "", "Page", CGRect(x: 100, y: 120, width: 800, height: 500))
            let browser = PracticeInterface([BackgroundRig.window("Start Page", [BackgroundRig.button("Reload", 120, 90), Node("AXScrollArea", "", "", CGRect(x: 100, y: 120, width: 800, height: 500), [page])])])
            browser.change { $0.more = [.enhancedInterface: .flag(false), .manualAccessibility: .flag(false)] }
            Task { @MainActor in
                _ = await self.waitUntil(3) { browser.log.contains("AXEnhancedUserInterface on") }
                await snooze(0.3)
                browser.change { _ in page.add([Node("AXTextArea", "", "Message", CGRect(x: 120, y: 200, width: 400, height: 60)).set { $0.text = "" }]) }
            }
            return browser
        }
        rig.fresh()
        rig.router.background.switches.staysOnFor = 0.4
        rig.running.append(BackgroundRig.browser)
        let browser = makeBrowser()
        rig.interfaces[BackgroundRig.browser.processID] = browser
        let first = await rig.call("use_app", ["app": "Big Browser"])
        check("a web browser is told to say what is on its pages, and waited for", browser.log.prefix(2) == ["AXEnhancedUserInterface on", "AXManualAccessibility on"] && first.text.contains("text area “Message”"), otherwise: "\(browser.log) \(first.text)")
        check("its picture can be an old one, which is said", first.text.contains(BackgroundWording.drawsOnlyWhatIsSeen))
        // Keys come before putting all of a text in anew.
        _ = await rig.click(first, "text area “Message”")
        browser.change { $0.find("Message")?.refuses = [.selectedText] }
        rig.onPosted = { event in if event.type == .keyDown { browser.change { $0.find("Message")?.text = rig.sentText() } } }
        let typed = await rig.call("type_text", ["text": "Hello", "press_enter": true])
        check("a text on a page gets keys, and Return, which sends it there", typed.text.hasPrefix("Typed the text into the text area “Message” and sent Return to the app.") && rig.sentKeys().hasSuffix("+36 -36") && !browser.log.contains { $0.hasPrefix("filled") }, otherwise: "\(typed.text) \(rig.sentKeys())")
        rig.router.endTurn()
        check("it stays switched on for a while, in case another request follows", !rig.router.background.switches.isEmpty)
        let isOff = await waitUntil(2) { browser.log.contains("AXManualAccessibility off") && browser.log.contains("AXEnhancedUserInterface off") }
        check("and is switched off again then", isOff && rig.router.background.switches.isEmpty, otherwise: browser.log.joined(separator: ", "))
        await testTextsInChrome(rig)
        await testPagesOutOfSight(rig)
        // For somebody who uses VoiceOver it is on anyway, and stays that way.
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let theirs = PracticeInterface([BackgroundRig.window("Start Page", [Node("AXWebArea", "", "", CGRect(x: 100, y: 120, width: 800, height: 500), [BackgroundRig.button("Go", 120, 200)])])])
        theirs.change { $0.more = [.enhancedInterface: .flag(true), .manualAccessibility: .flag(true)] }
        rig.interfaces[BackgroundRig.browser.processID] = theirs
        _ = await rig.call("use_app", ["app": "Big Browser"])
        check("what was on already isn't touched", theirs.log.isEmpty && rig.router.background.switches.isEmpty, otherwise: theirs.log.joined(separator: ", "))
        // Stopped while it still wakes up.
        rig.router.background.switches.staysOnFor = 0.2
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let sleeper = PracticeInterface([BackgroundRig.window("Start Page", [Node("AXWebArea", "", "", CGRect(x: 100, y: 120, width: 800, height: 500))])])
        sleeper.change { $0.more = [.enhancedInterface: .flag(false), .manualAccessibility: .flag(false)] }
        rig.interfaces[BackgroundRig.browser.processID] = sleeper
        let waking = Task { await rig.call("use_app", ["app": "Big Browser"]) }
        _ = await waitUntil(2) { sleeper.log.contains("AXManualAccessibility on") }
        rig.router.cancelTurn()
        _ = await waking.value
        rig.router.endTurn()
        check("Stop in the middle of that leaves nothing on for good", await waitUntil(2) { sleeper.log.contains("AXManualAccessibility off") && sleeper.log.contains("AXEnhancedUserInterface off") },
              otherwise: sleeper.log.joined(separator: ", "))
        rig.router.background.switches.staysOnFor = 150

        _ = await rig.enter()
        rig.running.append(BackgroundRig.browser)
        rig.interfaces[BackgroundRig.browser.processID] = theirs
        var openings: [ToolRouter.Opening] = []
        rig.router.openingRecorder = { openings.append($0) }
        let page = await rig.call("open_url", ["url": "example.com/recipes?q=private"])
        check("a web page opens in the browser without bringing it forward, and Claude goes on there", page.text.hasPrefix("Opened example.com.") && page.text.contains("a window of Big Browser") && page.text.contains("button “Go”")
                && rig.pagesOpened.map(\.absoluteString) == ["https://example.com/recipes?q=private"] && rig.leftUserAlone && rig.workedIn.last == "Big Browser", otherwise: page.text)
        rig.router.openingRecorder = nil
        rig.offLimits = [BackgroundRig.browser.bundleID ?? ""]
        _ = await rig.call("use_app", ["app": "Notes"])
        let refused = await rig.call("open_url", ["url": "example.com"])
        check("not in a browser that is off limits", refused.isError && refused.text.contains("off limits") && rig.pagesOpened.count == 1, otherwise: refused.text)
    }

    /// The log says how things went, and nothing of what was in them.
    private func testNoNamesInTheLog() {
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let words = ["Shopping", "Notes", "New Note", "Ideas", "sesame", "Pinned", "recipes", "Big Browser", "Vault", "Milk", "Folder"]
        let found = words.filter { log.contains($0) }
        check("the log names no app, window or control, and nothing that was typed", log.contains("in the background") && found.isEmpty, otherwise: found.joined(separator: ", "))
    }

    // MARK: - Real controls

    /// The real thing behind it all, on real controls: AppKit's and SwiftUI's, in windows of the test's own that are
    /// see-through and never have the keyboard. An app may ask Accessibility about itself without any permission.
    func testBackgroundOnRealControls() async {
        let target = RealControls()
        let (appKit, swiftUI) = (target.makeAppKitWindow(), target.makeSwiftUIWindow())
        defer { [appKit, swiftUI].forEach { $0.orderOut(nil) } }
        let screen = practicePicture()!
        let lookupBefore = AppLookup.override
        let rig = BackgroundRig(screen)
        defer {
            rig.router.endTurn()
            AppLookup.override = lookupBefore
        }
        rig.fresh()
        let real = MenuApp(processID: 990_020, name: "Real Controls", bundleID: "test.real")
        rig.running.append(real)
        rig.router.backgroundHooks.interface = { _ in AppInterface.live(getpid()) }
        rig.router.backgroundHooks.picture = { _, window, _, _ in
            guard let found = [appKit, swiftUI].first(where: { $0.title == window.title }), let picture = target.picture(of: found) else { throw CaptureError.failed("no picture") }
            return WindowPicture(image: picture, area: window.frame, window: window.frame)
        }
        [appKit, swiftUI].forEach { $0.orderFrontRegardless() }
        await snooze(0.5)
        // SwiftUI only begins to say what is in its windows once it has been asked.
        _ = await rig.call("use_app", ["app": "Real Controls", "window": "Real SwiftUI"])
        await snooze(0.6)

        let began = Date()
        let list = await rig.call("use_app", ["app": "Real Controls", "window": "Real AppKit"])
        info("reading a window of real controls", String(format: "%.0f ms in all, with its picture", Date().timeIntervalSince(began) * 1000))
        check("real controls are read, with their names and what they hold",
              ["button “Save”", "checkbox “Tick”: off", "text field “Your name”: “hello world”", "pop-up menu “Size”: Small", "slider (at ", "): 3, from 0 to 10", "password field", "row “Name 0, Kind 0”", "tab “Second”"].allSatisfy(list.text.contains)
                  && !list.text.contains("Dimmed") && !list.text.contains("secret"), otherwise: list.text)
        _ = await rig.click(list, "button “Save”")
        _ = await rig.click(list, "checkbox “Tick”")
        _ = await rig.click(list, "tab “Second”")
        check("a real button, checkbox and tab are worked", target.log.contains("Save") && target.tick.state == .on && target.tabs.selectedTabViewItem?.label == "Second", otherwise: target.log.joined(separator: ", "))
        _ = await rig.click(list, "text field “Your name”")
        _ = await rig.call("type_text", ["text": ", and all", "press_enter": true])
        check("text goes into a real field at its end, and Return enters it", target.field.stringValue == "hello world, and all" && target.log.contains("field entered"), otherwise: target.field.stringValue)
        _ = await rig.click(list, "text area")
        _ = await rig.call("type_text", ["text": "\nLast 🎉"])
        check("and into a real text, which can be undone", target.text.string.hasSuffix("Line 80\nLast 🎉") && target.text.undoManager?.canUndo == true, otherwise: String(target.text.string.suffix(20)))
        let scrolled = await rig.call("scroll", ["control": .int(list.number("text area")), "direction": "down", "amount": 30])
        check("a real text scrolls", target.textScroll.contentView.bounds.minY > 300, otherwise: "\(target.textScroll.contentView.bounds.minY) \(scrolled.text)")
        _ = await rig.click(list, "row “Name 1, Kind 1”")
        _ = await rig.click(list, "row “Name 3, Kind 3”", ["modifiers": ["cmd"]])
        check("rows of a real table are selected, and added to the selection", target.table.selectedRowIndexes == IndexSet([1, 3]), otherwise: "\(target.table.selectedRowIndexes.map { $0 })")
        let frame = target.slider.convert(target.slider.bounds, to: nil), window = appKit.frame
        let place = Displays.appKitRect(fromGlobal: CGRect(x: window.minX + frame.minX + frame.width * 0.8, y: window.minY + frame.midY, width: 0, height: 0)).origin
        _ = await rig.call("click", .object(rig.spot(place.x, place.y)))
        check("a real slider goes where it is clicked in the picture", abs(target.slider.doubleValue - 8) < 0.7, otherwise: "\(target.slider.doubleValue)")
        let password = await rig.click(list, "password field")
        check("a real password field is left alone", password.isError && target.password.stringValue == "secret")
        let dialog = await rig.click(list, "button “Dialog…”")
        check("a real dialog over the window is all there is to use then", dialog.text.contains("button “Send Now”") && dialog.text.contains("only what is in the dialog can be used") && !dialog.text.contains("button “Save”"),
              otherwise: dialog.text)
        let escaped = await rig.call("press_key", ["keys": "escape"])
        check("and Esc closes it", target.log.last == "Cancel" && appKit.attachedSheet == nil && escaped.text.contains("button “Save”"), otherwise: "\(target.log) \(escaped.text)")
        check("none of this gave Wingsuit's window the keyboard, or brought anything forward", !appKit.isKeyWindow && !swiftUI.isKeyWindow && rig.leftUserAlone && rig.posted.isEmpty)

        let swift = await rig.call("use_app", ["app": "Real Controls", "window": "Real SwiftUI"])
        check("SwiftUI's are read as well", ["button “Press here”", "switch “A switch”: off", "text field “Name”: “hi”", "slider “Level”", "pop-up menu “Pick”: One", "row “Item 1”"].allSatisfy(swift.text.contains), otherwise: swift.text)
        _ = await rig.click(swift, "button “Press here”")
        _ = await rig.click(swift, "switch “A switch”")
        _ = await rig.click(swift, "text field “Name”", ["clicks": 3])
        _ = await rig.call("type_text", ["text": "Zoë"])
        _ = await rig.click(swift, "row “Item 1”")
        check("and worked", target.model.log == ["pressed"] && target.model.isOn && target.model.text == "Zoë" && target.model.chosen == 1,
              otherwise: "\(target.model.log) \(target.model.isOn) \(target.model.text) \(String(describing: target.model.chosen))")
    }

    // MARK: - The pill

    private func testBackgroundPill() async {
        check("the pill is as wide as it is, and in the middle of the menu bar",
              BackgroundPillPlacement.frame(size: CGSize(width: 130, height: 21), screen: CGRect(x: 0, y: 0, width: 1440, height: 900), menuBarHeight: 24, notchHeight: 0) == CGRect(x: 655, y: 878, width: 130, height: 21))
        let belowNotch = BackgroundPillPlacement.frame(size: CGSize(width: 130, height: 21), screen: CGRect(x: 0, y: 0, width: 1512, height: 982), menuBarHeight: 37, notchHeight: 37)
        check("or just below the notch", belowNotch.maxY <= 982 - 37 && belowNotch.maxY > 982 - 45, otherwise: "\(belowNotch)")
        check("it never gets taller than the menu bar", BackgroundPillPlacement.scale(chosen: 1.15, menuBarHeight: 24, notchHeight: 0) * BackgroundPillPlacement.height <= 22.01
                && BackgroundPillPlacement.scale(chosen: 1.15, menuBarHeight: 37, notchHeight: 37) == 1.15)
        let pill = BackgroundPillController()
        pill.screensForTesting = ([.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), menuBarHeight: 24, notchHeight: 0), .init(frame: CGRect(x: 1440, y: 0, width: 1000, height: 800), menuBarHeight: 24, notchHeight: 0)], true)
        var pointer = CGPoint(x: 50, y: 50)
        pill.pointer = { pointer }
        pill.show("Notes")
        check("it shows on every screen with a menu bar, lets clicks through and never takes the keyboard", pill.isShowing && pill.frames.count == 2 && pill.windowForTesting?.ignoresMouseEvents == true && pill.windowForTesting?.canBecomeKey == false)
        check("every window of it is left out of Claude's pictures, as all of Wingsuit's are", pill.windowForTesting.map { NSApp.windows.contains($0) } == true)
        let narrow = pill.frames[0].width
        pill.show("Visual Studio Code")
        check("it is as wide as the name needs", pill.frames[0].width > narrow + 20 && abs(pill.frames[0].midX - 720) <= 1, otherwise: "\(pill.frames[0])")
        pointer = CGPoint(x: 720, y: 880)
        check("it makes way as the pointer comes near", await waitUntil(1) { pill.model.isInTheWay })
        pointer = CGPoint(x: 720, y: 500)
        check("and is there again once that has gone", await waitUntil(1) { !pill.model.isInTheWay })
        pill.giveWay(for: 0.4)
        let isAside = pill.model.isAside
        check("it leaves its place to something else for a moment", await waitUntil(2) { !pill.model.isAside } && isAside && pill.isShowing)
        // A film fills the first screen. There it says so for a moment only; on the other one it stays.
        pill.showsOverAppsFor = 0.5
        pill.isFilled = { $0.minX == 0 }
        pill.show("Notes")
        let atFirst = pill.shades
        let goes = await waitUntil(3) { pill.shades == [0, 1] }
        check("over an app in full screen it shows for a moment only, and on the other screen all along", atFirst == [1, 1] && goes, otherwise: "\(atFirst) \(pill.shades)")
        pill.isFilled = { _ in false }
        check("out of full screen it is there again", await waitUntil(3) { pill.shades == [1, 1] }, otherwise: "\(pill.shades)")
        // Below a notch, or with a menu bar that hides itself, it would lie over what is at the top of the window in front.
        pill.screensForTesting = ([.init(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), menuBarHeight: 37, notchHeight: 37), .init(frame: CGRect(x: 1512, y: 0, width: 1000, height: 800), menuBarHeight: 0, notchHeight: 0)], true)
        pill.show("Working in Notes")
        let overWindow = pill.shades
        let leaves = await waitUntil(3) { pill.shades == [0, 0] }
        pill.show(BackgroundWording.needsScreen)
        check("where there is no menu bar to be in, it shows for a moment only, and again when it says something else", overWindow == [1, 1] && leaves && pill.shades == [1, 1], otherwise: "\(overWindow) \(pill.shades)")
        pill.show(nil)
        check("it goes", await waitUntil(1) { pill.windowForTesting?.isVisible == false } && !pill.isShowing)
        pill.show("Notes")
        pill.show(nil)
        pill.show("Notes")
        await snooze(0.5)
        check("shown again while it is fading, it stays", pill.isShowing)
        pill.show(nil)
        await snooze(0.35)
    }

    // MARK: - In the app

    /// The whole app with a stand-in for Claude Code: what the user sees, what Claude is told, Esc, Stop and the history.
    private func testBackgroundInTheApp() async {
        guard let harness = await sharedHarness(), let screen = practicePicture() else { return check("the whole app, with a stand-in for Claude Code", false).nothing }
        let state = harness.state, router = state.router
        let rig = BackgroundRig(screen)
        rig.fresh()
        let before = (router.menuHooks, router.backgroundHooks, AppLookup.override, router.capturer.pictureForTesting, router.input.recorder)
        router.menuHooks = rig.router.menuHooks
        router.backgroundHooks = rig.router.backgroundHooks
        router.capturer.pictureForTesting = screen
        router.input.recorder = { _ in rig.events += 1 }
        state.mode = .act
        state.showPanel(focus: false)
        defer {
            (router.menuHooks, router.backgroundHooks) = (before.0, before.1)
            AppLookup.override = before.2
            router.capturer.pictureForTesting = before.3
            router.input.recorder = before.4
            state.setWorksInBackground(false)
        }
        func send(_ words: String, _ steps: JSONValue) -> Bool { state.send(TestHarness.request(words, steps), mode: .act) }
        func isDone() async -> Bool { await waitUntil(10) { state.phase == .idle } }

        check("the switch is off at first", !state.worksInBackground)
        _ = send("Hello", [["say": "Hi."]])
        check("an ordinary request glows from the start, and Esc stops it from anywhere", state.overlay.model.showsControlGlow && !state.leavesScreenToUser)
        _ = await isDone()
        check("Claude is told with each request which it is", harness.received.last?.hasPrefix("[mode: do] [ask: important] [background: if asked] [time:") == true, otherwise: String(harness.received.last?.prefix(100) ?? ""))

        _ = send("In the background, pin my shopping list", [["tool": "use_app", "args": ["app": "Notes"]], ["sleep": 0.6], ["tool": "click", "args": ["control": 2, "label": "Pinning the list"], "echo": true], ["sleep": 1.0], ["say": "Pinned."]])
        check("one for the background doesn't", !state.overlay.model.showsControlGlow && state.leavesScreenToUser)
        check("the chat and the pill say where Claude works", await waitUntil(4) { state.backgroundApp == "Notes" && state.backgroundPill.isShowing })
        check("nothing glows, and Claude's cursor stays away", !state.overlay.model.showsControlGlow && !state.overlay.cursor.isOnScreen)
        let menu = NSMenu()
        let maker = MenuController(app: state)
        maker.fillMainMenu(menu)
        let titles = withExtendedLifetime(maker) { menu.items.prefix(3).map(\.title) }
        check("the menu bar menu says so too, with Stop right below", titles.prefix(2) == ["Working in Notes, in the background", "Stop Claude"], otherwise: titles.joined(separator: " | "))
        let icon = MenuController.Activity.working, place = BackgroundWording.tip("Notes")
        check("and so does its icon, also to VoiceOver", icon.words(inBackground: place) == "Wingsuit: Claude is working in Notes, in the background" && icon.words(inBackground: nil) == "Wingsuit: Claude is working"
                && icon.tip(shortcutWorks: true, inBackground: place) == "Wingsuit: Claude is working in Notes, in the background. Use the shortcut to tell it more."
                && icon.tip(shortcutWorks: false, inBackground: place) == icon.words(inBackground: place)
                && MenuController.Activity.resting.tip(shortcutWorks: true, inBackground: place) == "Wingsuit")
        state.escapePressedElsewhere()
        check("Esc in the app the user is in is meant for that app", state.phase == .working)
        check("the request goes on, and ends as any other", await isDone() && harness.lastAssistantText == "Pinned." && rig.node("Pinned").number == 1, otherwise: harness.summary())
        check("then nothing says that Claude works there any more", state.backgroundApp == nil && !state.leavesScreenToUser && !state.backgroundPill.isShowing && !router.background.isOn)
        let entry = state.history.entries.first
        check("the history says what was done, and where", entry?.actions.map(\.text) == ["Worked in Notes in the background", "Clicked: Pinning the list"], otherwise: entry?.actions.map(\.text).joined(separator: " | ") ?? "none")

        // Always, by the switch in Settings.
        state.setWorksInBackground(true)
        check("the switch is kept", harness.defaults.bool(forKey: "worksInBackground"))
        _ = send("Open Safari", [["tool": "press_key", "args": ["keys": "a"], "echo": true], ["tool": "open_app", "args": ["name": "Safari"]], ["sleep": 0.5], ["say": "Done."]])
        check("with the switch on, the glow waits until Claude has the screen, and the pill says it works", !state.overlay.model.showsControlGlow && state.leavesScreenToUser && state.backgroundPill.words == "Working in the background" && state.backgroundPill.isShowing)
        check("which comes once it opens what the user wants to see", await waitUntil(4) { state.overlay.model.showsControlGlow && !state.leavesScreenToUser })
        check("and nothing else was done on the screen before that", rig.events == 0 && harness.summary().contains("RESULT Not done: "), otherwise: harness.summary())
        state.escapePressedElsewhere()
        check("from then on, Esc stops it again", state.phase != .working)
        _ = await isDone()
        check("Claude is told that the user always wants it", harness.received.last?.contains("[background: on]") == true)
        // What goes over a selection is typed in front, whatever the switch says.
        state.selectionReader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.selectionReader.accessibilityForTesting = { .text("The quick brown fox") }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        let heard = harness.received.count
        // The stand-in is done with it within a few milliseconds. So the glow is followed, rather than looked for every now and then.
        var glows = false, isLeft = false
        let watch = [state.overlay.model.$showsControlGlow.dropFirst().sink { glows = glows || $0 }, state.$leavesScreenToUser.dropFirst().sink { isLeft = isLeft || $0 }]
        state.runQuickAction(.rewrite)
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > heard }
        watch.forEach { $0.cancel() }
        check("a Rewrite is never for the background", glows && !isLeft && harness.received.count > heard && harness.received.last?.contains("[background: if asked]") == true,
              otherwise: "glows: \(glows), left to the user: \(isLeft), \(harness.received.last?.prefix(100) ?? "")")
        state.selectionReader.accessibilityForTesting = nil
        state.selectionReader.frontAppForTesting = nil
        state.tray.clear()
        state.setWorksInBackground(false)

        // The user has closed the chat to have room, and works on.
        let panel = state.panel
        rig.fresh()
        _ = send("In the background, pin it", [["tool": "use_app", "args": ["app": "Notes"]], ["sleep": 0.6], ["say": "Pinned."]])
        state.hidePanel()
        _ = await isDone()
        await snooze(0.1)
        check("a chat they have closed doesn't come back over their work, and the menu bar icon tells of the reply", panel?.isVisible == false && state.replyWaiting && harness.lastAssistantText == "Pinned.")
        state.showPanel(focus: false)
        rig.fresh()
        _ = send("In the background, tidy up", [["tool": "use_app", "args": ["app": "Notes"]], ["tool": "request_approval", "args": ["action": "Delete the note"]], ["sleep": 0.6], ["say": "Tidied up."]])
        state.hidePanel()
        let asks = await waitUntil(5) { state.approval != nil && panel?.isVisible == true }
        _ = await waitUntil(2) { state.approvalCanBeAllowed }
        state.answerApproval(true, event: nil)
        let goes = panel?.isVisible == false
        _ = await isDone()
        check("Claude's question brings it up, and it goes again once that is answered", asks && goes && panel?.isVisible == false, otherwise: "\(asks) \(goes)")
        // With the shortcut pressed twice, it comes with the keyboard: Esc stops Claude from there. (Pressed once, Wingsuit listens.
        // And where the tests leave the keyboard alone, the chat may only have it.)
        rig.fresh()
        _ = send("In the background, wait", [["tool": "use_app", "args": ["app": "Notes"]], ["tool": "wait", "args": ["seconds": 8]], ["say": "Waited."]])
        _ = await waitUntil(4) { state.backgroundApp == "Notes" }
        let mayHaveKeyboard = panel?.window.allowsKeyStatus
        for _ in 0..<2 {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        check("while Claude works in the background, the shortcut opens the chat with the keyboard", mayHaveKeyboard == false && panel?.isVisible == true && panel?.window.allowsKeyStatus == true && state.typesWhileWorking
              && state.voiceState == .off, otherwise: "\(mayHaveKeyboard.map { "\($0)" } ?? "no chat"), shows \(panel?.isVisible == true), may have it \(panel?.window.allowsKeyStatus == true), typing \(state.typesWhileWorking), \(state.voiceState)")
        // The self-test never takes the keyboard: this is what macOS says when a window gets it.
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: panel?.window)
        check("where Esc stops Claude, and the chat says so", state.chatHasKeyboard && state.escapeStopsClaude)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: panel?.window)
        state.escapePressedElsewhere()
        check("and nowhere else", !state.escapeStopsClaude && state.phase == .working)
        state.stop()
        _ = await isDone()

        // Never asked, the user is told before Claude takes the screen.
        state.setAskLevel(.never)
        rig.fresh()
        _ = send("While I work, sort my notes", [["tool": "use_app", "args": ["app": "Notes"]], ["tool": "bring_to_front", "args": ["why": "the notes have to be dragged"]], ["sleep": 0.5], ["say": "Sorted."]])
        let told = await waitUntil(5) { state.needsScreen && state.backgroundPill.words == BackgroundWording.needsScreen }
        let glowed = state.overlay.model.showsControlGlow
        check("without a question, the pill says that Claude needs the screen before it takes it", told && !glowed && rig.front == BackgroundRig.pages && state.approval == nil)
        check("and then it has it, but not the chat's keyboard", await waitUntil(5) { state.overlay.model.showsControlGlow && !state.needsScreen && !state.backgroundPill.isShowing && rig.front == BackgroundRig.notes } && panel?.window.allowsKeyStatus == false)
        _ = await isDone()
        state.setAskLevel(.important)

        // The question about the screen.
        rig.fresh()
        _ = send("While I keep working, sort my notes", [["tool": "use_app", "args": ["app": "Notes"]], ["tool": "bring_to_front", "args": ["why": "the notes have to be dragged"]], ["sleep": 0.5], ["say": "Sorted."]])
        check("Claude's question for the screen comes up in the chat", await waitUntil(5) { state.approval?.action == "Bring Notes to the front and use your screen: the notes have to be dragged" }, otherwise: state.approval?.action ?? "none")
        state.escapePressedElsewhere()
        check("and Esc elsewhere doesn't answer it", state.approval != nil && state.phase == .working)
        _ = await waitUntil(2) { state.approvalCanBeAllowed }
        state.answerApproval(true, event: nil)
        check("with a yes, Claude has the screen: it glows, and the pill goes", await waitUntil(4) { state.overlay.model.showsControlGlow && state.backgroundApp == nil && !state.leavesScreenToUser && rig.front == BackgroundRig.notes })
        _ = await isDone()

        // Stop.
        rig.fresh()
        _ = send("In the background, wait", [["tool": "use_app", "args": ["app": "Notes"]], ["tool": "wait", "args": ["seconds": 8]], ["say": "Waited."]])
        _ = await waitUntil(4) { state.backgroundApp == "Notes" }
        state.stop()
        check("Stop ends it, and the pill goes with it", await waitUntil(3) { state.phase == .idle && state.backgroundApp == nil && !state.backgroundPill.isShowing })
        check("nothing for the whole Mac was sent all along", rig.events == 0, otherwise: "\(rig.events)")
    }
}

private extension Bool {
    /// For a check after which there is nothing more to do.
    var nothing: Void { () }
}

// MARK: - Windows with real controls

/// Two windows of ordinary controls that note what becomes of them: one of AppKit's, one of SwiftUI's. The self-test
/// makes them see-through, in its own process; the trial shows them in a second one.
@MainActor
final class RealControls: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    final class Model: ObservableObject {
        @Published var text = "hi"
        @Published var isOn = false
        @Published var level = 0.3
        @Published var pick = 1
        @Published var chosen: Int?
        var log: [String] = []
    }

    struct Sample: View {
        @ObservedObject var model: Model
        var body: some View {
            Form {
                Button("Press here") { model.log.append("pressed") }
                Toggle("A switch", isOn: $model.isOn).toggleStyle(.switch)
                TextField("Name", text: $model.text)
                Slider(value: $model.level) { Text("Level") }
                Picker("Pick", selection: $model.pick) {
                    Text("One").tag(1)
                    Text("Two").tag(2)
                }
                List(selection: $model.chosen) { ForEach(0..<20, id: \.self) { Text("Item \($0)") } }.frame(height: 90)
            }
            .padding()
        }
    }

    let model = Model()
    private(set) var log: [String] = []
    let tick = NSButton(checkboxWithTitle: "Tick", target: nil, action: nil)
    let field = NSTextField(string: "hello world")
    let password = NSSecureTextField(string: "secret")
    let size = NSPopUpButton(frame: .zero, pullsDown: false)
    let slider = NSSlider(value: 3, minValue: 0, maxValue: 10, target: nil, action: nil)
    let tabs = NSTabView(frame: NSRect(x: 20, y: 20, width: 280, height: 110))
    let table = NSTableView()
    let textScroll = NSTextView.scrollableTextView()
    var text: NSTextView { textScroll.documentView as! NSTextView }    // it was made with one
    /// For everybody to see, rather than see-through.
    private let isShown: Bool

    init(isShown: Bool = false) {
        self.isShown = isShown
    }

    /// How everything stands.
    var state: [String: JSONValue] {
        ["log": .array(log.map { .string($0) }), "tick": .bool(tick.state == .on), "field": .string(field.stringValue),
         "password": .string(password.stringValue), "size": .string(size.titleOfSelectedItem ?? ""), "slider": .double(slider.doubleValue),
         "tab": .string(tabs.selectedTabViewItem?.label ?? ""), "rows": .array(table.selectedRowIndexes.map { .int($0) }),
         "text": .string(String(text.string.suffix(40))), "scrolled": .double(textScroll.contentView.bounds.minY),
         "dialog": .bool(field.window?.attachedSheet != nil), "swift log": .array(model.log.map { .string($0) }), "swift switch": .bool(model.isOn),
         "swift name": .string(model.text), "swift row": .int(model.chosen ?? -1), "swift pick": .int(model.pick)]
    }

    @objc private func acted(_ sender: NSControl) {
        let title = (sender as? NSButton)?.title ?? (sender === field ? "field entered" : "other")
        log.append(title)
        if title == "Dialog…" { showDialog() }
        // As some apps do of their own accord.
        if title == "Come Forward" { NSApp.activate(ignoringOtherApps: true) }
    }

    /// A dialog of its own over the window, with a default button and Cancel.
    private func showDialog() {
        guard let window = field.window else { return }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let sheet = self.window("", content, styleMask: [.titled])
        for (title, x, key) in [("Cancel", 100.0, "\u{1B}"), ("Send Now", 190.0, "\r")] {
            let button = NSButton(title: title, target: self, action: #selector(closeDialog(_:)))
            button.frame = NSRect(x: x, y: 15, width: 95, height: 30)
            button.keyEquivalent = key
            content.addSubview(button)
        }
        window.beginSheet(sheet)
    }

    @objc private func closeDialog(_ sender: NSButton) {
        log.append(sender.title)
        if let window = field.window, let sheet = window.attachedSheet {
            window.endSheet(sheet)
            sheet.orderOut(nil)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { 30 }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? { NSTextField(labelWithString: "\(column?.title ?? "") \(row)") }

    private func window(_ title: String, _ content: NSView, styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable]) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: content.frame.width, height: content.frame.height), styleMask: styleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if !isShown {
            // No window anybody could see, click or type in.
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        window.animationBehavior = .none
        window.title = title
        window.contentView = content
        return window
    }

    func makeAppKitWindow() -> NSWindow {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            view.frame = NSRect(x: x, y: y, width: width, height: height)
            if let control = view as? NSControl, !(view is NSTableView) {
                control.target = self
                control.action = #selector(acted(_:))
            }
            content.addSubview(view)
        }
        let dimmed = NSButton(title: "Dimmed", target: nil, action: nil)
        dimmed.isEnabled = false
        field.placeholderString = "Your name"
        size.addItems(withTitles: ["Small", "Medium"])
        text.string = (1...80).map { "Line \($0)" }.joined(separator: "\n")
        text.allowsUndo = true
        for title in ["Name", "Kind"] {
            let column = NSTableColumn(identifier: .init(title))
            column.title = title
            column.width = 110
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        for title in ["First", "Second"] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = NSView()
            tabs.addTabViewItem(item)
        }
        put(NSButton(title: "Save", target: nil, action: nil), 20, 440, 90, 30)
        put(tick, 130, 445, 80, 20)
        put(dimmed, 220, 440, 90, 30)
        put(NSButton(title: "Dialog…", target: nil, action: nil), 320, 440, 90, 30)
        put(NSButton(title: "Come Forward", target: nil, action: nil), 420, 440, 130, 30)
        put(field, 20, 400, 200, 24)
        put(password, 240, 400, 200, 24)
        put(NSTextField(labelWithString: "Size:"), 20, 365, 40, 18)
        put(size, 65, 360, 120, 26)
        put(slider, 240, 360, 200, 24)
        put(textScroll, 20, 200, 280, 140)
        put(tableScroll, 320, 200, 300, 140)
        put(tabs, 20, 60, 280, 120)
        return window("Real AppKit", content)
    }

    func makeSwiftUIWindow() -> NSWindow {
        let content = NSHostingView(rootView: Sample(model: model))
        content.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        return window("Real SwiftUI", content)
    }

    /// What is in one of them, drawn straight into a picture.
    func picture(of window: NSWindow) -> CGImage? {
        guard let view = window.contentView?.superview ?? window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture.cgImage
    }
}
