import AppKit
import SwiftUI

extension SelfTest {
    /// Memory like Claude's, and apps that are off limits.
    func testMemory() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let lookupBefore = AppLookup.override
        state.memory.forgetEverything()
        state.memory.setOn(true)

        await testRememberAndForget(harness)
        await testMemorySwitch(harness)
        await testMemoryInSettings(harness)
        testMemoryFiles()
        await testOffLimits(harness)
        testOffLimitsList(harness)
        testNothingPrivateInTheLog()

        // Leave things as they were found, for any group that comes after this one.
        AppLookup.override = lookupBefore
        state.memory.forgetEverything()
        state.memory.setOn(true)
        for bundleID in state.offLimits.bundleIDs { state.offLimits.remove(bundleID) }
        state.startNewConversation()
    }

    /// Words no log may ever hold.
    private static let secretWords = "Quokka-Ziggurat-7731"

    private func lines(of memory: MemoryStore) -> String {
        memory.items.map { ConversationNotes.line(MemoryNote($0)) }.joined(separator: "\n")
    }

    // MARK: Claude's tools

    private func testRememberAndForget(_ harness: TestHarness) async {
        let state = harness.state
        state.startNewConversation()

        var done = await turn(harness, "Remember that I use Chrome", [
            ["say": "I'll remember that you use Chrome."],
            ["tool": "remember", "args": ["text": "Uses Chrome as their main browser, \(Self.secretWords)"], "echo": true],
        ])
        let first = harness.received.last ?? ""
        check("a new conversation with nothing remembered carries nothing about memory",
              done && first.hasPrefix("[mode: do] [ask: important] [background: if asked] [time: ") && !first.contains("[memory") && !first.contains("[off-limits"),
              otherwise: String(first.prefix(200)))
        check("Claude saves a memory with its remember tool, and is told its id",
              state.memory.items.map(\.text) == ["Uses Chrome as their main browser, \(Self.secretWords)"]
                  && state.memory.items.first?.source == .claude && harness.lastAssistantText == "RESULT Saved to memory as m1.",
              otherwise: harness.summary())
        check("the chat says “Saved to memory” quietly, without a row for the tool",
              harness.kinds.contains(.memory("Saved to memory"))
                  && !harness.kinds.contains { if case .action(let title, _, _) = $0 { return title.contains("memory") } else { return false } },
              otherwise: harness.summary())
        let onDisk = (try? Data(contentsOf: AppPaths.memoryFile)).flatMap { try? MemoryBook.decoded(from: $0, now: Date()).book }
        let permissions = (try? FileManager.default.attributesOfItem(atPath: AppPaths.memoryFile.path))?[.posixPermissions] as? Int
        check("it is kept in memory.json, which only the user can read", onDisk?.items.map(\.id) == ["m1"] && permissions == 0o600,
              otherwise: "\(String(describing: onDisk?.items.map(\.id))), \(String(describing: permissions))")

        done = await turn(harness, "Which browser do I use?", [["say": "Chrome."]])
        let second = harness.received.last ?? ""
        check("what Claude saved itself isn't told back with the next request: it had the tool's reply",
              done && !second.contains("[memory") && second.contains("\nWhich browser do I use?"), otherwise: String(second.prefix(300)))
        done = await turn(harness, "Thanks", [["say": "You're welcome."]])
        check("and the one after it says nothing more, as nothing changed", done && !(harness.received.last ?? "").contains("[memory"),
              otherwise: String((harness.received.last ?? "").prefix(200)))

        // What the user adds in Settings, then changed by Claude at the user's request.
        state.memory.add("I like short replies")
        done = await turn(harness, "Make that short and plain replies", [
            ["tool": "remember", "args": ["text": "Likes short, plain replies", "id": "m2"], "echo": true],
        ])
        let third = harness.received.last ?? ""
        check("what the user adds in Settings reaches Claude with the next request, marked as theirs, and only that, before the user's words",
              third.contains("\n[memory added or changed]\n- m2 [added by the user]: I like short replies\n[/memory]\nMake that short and plain replies"),
              otherwise: String(third.prefix(300)))
        check("Claude changes a memory by its id, and it stays the user's",
              done && state.memory.items.last?.text == "Likes short, plain replies" && state.memory.items.last?.source == .user
                  && harness.lastAssistantText == "RESULT Updated m2 in memory." && harness.kinds.suffix(3).contains(.memory("Memory updated")),
              otherwise: harness.summary())

        let rowsBefore = state.items.count
        done = await turn(harness, "Remember I like short replies", [
            ["tool": "remember", "args": ["text": "likes  short, plain replies."], "echo": true],
        ])
        let newRows = state.items.suffix(max(state.items.count - rowsBefore, 0)).map(\.kind)
        check("something already remembered is not saved twice", done && state.memory.items.count == 2
              && (harness.lastAssistantText ?? "").contains("already remembered as m2")
              && !newRows.contains { if case .memory = $0 { return true } else { return false } },
              otherwise: harness.summary())

        done = await turn(harness, "Forget which browser I use", [["tool": "forget", "args": ["id": "m1"], "echo": true]])
        check("Claude forgets with its forget tool", done && state.memory.items.map(\.id) == ["m2"]
              && harness.lastAssistantText == "RESULT Forgot m1." && harness.kinds.suffix(3).contains(.memory("Removed from memory")),
              otherwise: harness.summary())
        done = await turn(harness, "Forget something else", [["tool": "forget", "args": ["id": "m99"], "echo": true]])
        check("an id that does not exist is explained, and nothing changes",
              done && (harness.lastAssistantText ?? "").contains("There is no memory with the id “m99”") && state.memory.items.count == 1,
              otherwise: harness.lastAssistantText ?? "")
        check("nor what it changed or forgot", !(harness.received.last ?? "").contains("[memory"),
              otherwise: String((harness.received.last ?? "").prefix(300)))

        // A request that fails may have ended before Claude had the tool's reply.
        done = await turn(harness, "Remember my keyboard", [
            ["tool": "remember", "args": ["text": "Types on a Dvorak keyboard"], "echo": true],
            ["error": "Something nobody has seen before"],
        ])
        let unheard = state.memory.items.last
        done = await turn(harness, "Did that work?", [["say": "Yes."]]) && done
        check("after a request that failed, Claude hears what it saved in it after all",
              done && unheard?.text == "Types on a Dvorak keyboard"
                  && (harness.received.last ?? "").contains("\n- \(unheard?.id ?? "?") [saved by you]: Types on a Dvorak keyboard\n"),
              otherwise: String((harness.received.last ?? "").prefix(300)))

        // Not acting on the computer: allowed in every mode, never asked about.
        done = await turn(harness, "Remember my editor", [
            ["tool": "remember", "args": ["text": "Writes in BBEdit"], "echo": true],
        ], mode: .guide)
        check("memory works in “Show me how” too", done && state.memory.items.contains { $0.text == "Writes in BBEdit" },
              otherwise: harness.summary())
        state.setAskLevel(.everyAction)
        done = await turn(harness, "Remember my city", [
            ["tool": "remember", "args": ["text": "Lives in Montreal"], "echo": true],
        ], timeout: 5)
        check("and with “Before every action” the user is never asked about it",
              done && state.approval == nil && state.memory.items.contains { $0.text == "Lives in Montreal" }, otherwise: harness.summary())
        if state.approval != nil { state.resolveApproval(.cancelled) }
        _ = await waitUntil(5) { state.phase == .idle }
        state.setAskLevel(.standard)

        // A new conversation, and one Claude Code has summarised, hear everything again.
        state.startNewConversation()
        done = await turn(harness, "Hello again", [["say": "Hi."]])
        let fresh = harness.received.last ?? ""
        check("a new conversation starts with everything remembered",
              done && fresh.contains("\n[memory]\n\(lines(of: state.memory))\n[/memory]\nHello again\n") && !fresh.contains("[memory updated]"),
              otherwise: String(fresh.prefix(400)))
        done = await turn(harness, "A long task", [["tidying": true], ["tidying": false], ["say": "Done."]])
        done = await turn(harness, "And now?", [["say": "Here."]]) && done
        check("after Claude Code summarises a long conversation, the next request carries everything again",
              done && (harness.received.last ?? "").contains("\n[memory]\n\(lines(of: state.memory))\n[/memory]\n"),
              otherwise: String((harness.received.last ?? "").prefix(300)))
    }

    private func testMemorySwitch(_ harness: TestHarness) async {
        let state = harness.state
        let count = state.memory.items.count
        state.memory.setOn(false)
        var done = await turn(harness, "Remember my plan", [
            ["tool": "remember", "args": ["text": "Plans a surprise party"], "echo": true],
        ])
        let sent = harness.received.last ?? ""
        check("switched off, Claude hears so, and nothing remembered goes along",
              done && sent.contains("\n[memory: off]\n") && !sent.contains("\n- m"), otherwise: String(sent.prefix(300)))
        check("its remember tool saves nothing",
              (harness.lastAssistantText ?? "").contains("switched off") && state.memory.items.count == count
                  && !harness.kinds.suffix(3).contains(.memory("Saved to memory")),
              otherwise: harness.summary())
        done = await turn(harness, "Forget it all", [["tool": "forget", "args": ["id": "m2"], "echo": true]])
        check("nor does its forget tool change anything", done && (harness.lastAssistantText ?? "").contains("switched off")
              && state.memory.items.count == count, otherwise: harness.summary())
        check("and the request after that says nothing more about it", !(harness.received.last ?? "").contains("[memory"))

        state.startNewConversation()
        done = await turn(harness, "Hi", [["say": "Hello."]])
        let fresh = harness.received.last ?? ""
        check("a new conversation only hears that memory is off", done && fresh.contains("\n[memory: off]\n") && !fresh.contains("[memory]"),
              otherwise: String(fresh.prefix(300)))
        check("the switch is kept", !AppState(defaults: harness.defaults).memory.isOn && harness.defaults.bool(forKey: MemoryStore.isOnKey) == false)

        state.memory.setOn(true)
        done = await turn(harness, "Back on", [["say": "OK."]])
        check("switched back on, the list comes back with the next request",
              done && (harness.received.last ?? "").contains("\n[memory updated]\n\(lines(of: state.memory))\n[/memory]\n"),
              otherwise: String((harness.received.last ?? "").prefix(300)))
    }

    // MARK: Settings

    private func testMemoryInSettings(_ harness: TestHarness) async {
        let state = harness.state
        // What Claude saved becomes the user's once they rewrite it, so it is never let go to make room.
        if let claudes = state.memory.items.first(where: { $0.source == .claude }) {
            let rewritten = "Uses Dvorak at home and QWERTY at work"
            let edited = state.memory.edit(id: claudes.id, text: rewritten) == nil
            let done = await turn(harness, "Anything new?", [["say": "No."]])
            check("a memory Claude saved is the user's once they change it in Settings, and Claude hears so",
                  edited && done && state.memory.items.first { $0.id == claudes.id }?.source == .user
                      && (harness.received.last ?? "").contains("\n- \(claudes.id) [added by the user]: \(rewritten)\n"),
                  otherwise: String((harness.received.last ?? "").prefix(300)))
        } else {
            check("there is something Claude saved to change in Settings", false, otherwise: lines(of: state.memory))
        }

        let before = state.memory.items.count
        check("adding in Settings keeps it on one line, as the user's",
              state.memory.add("  Prefers   metric\nunits ") == nil && state.memory.items.last?.text == "Prefers metric units"
                  && state.memory.items.last?.source == .user)
        check("nothing empty is added, and the reason is given", state.memory.add("  \n ") != nil && state.memory.items.count == before + 1)
        let id = state.memory.items.last?.id ?? ""
        check("a memory is changed where it is", state.memory.edit(id: id, text: "Prefers metric units and Celsius") == nil
              && state.memory.items.last?.text == "Prefers metric units and Celsius" && state.memory.items.last?.id == id)
        check("too long is refused, with a reason", state.memory.edit(id: id, text: String(repeating: "a", count: 301)) != nil
              && state.memory.items.last?.text == "Prefers metric units and Celsius")
        if let oldest = state.memory.items.first { state.memory.delete(id: oldest.id) }
        let reread = AppState(defaults: harness.defaults)
        check("every change made in Settings is kept", !state.memory.items.isEmpty && reread.memory.items == state.memory.items
              && reread.memory.isOn == state.memory.isOn, otherwise: "\(reread.memory.items.count) read back")

        // Forget Everything asks first.
        var asked: Int?
        var actions = SettingsActions()
        actions.confirmForgetEverything = { count, answer in
            asked = count
            answer(false)
        }
        let kept = state.memory.items
        MemorySettingsSection.forgetEverything(state.memory, actions)
        check("Forget Everything asks first, and saying no keeps everything", asked == kept.count && state.memory.items == kept)
        actions.confirmForgetEverything = { _, answer in answer(true) }
        MemorySettingsSection.forgetEverything(state.memory, actions)
        check("saying yes deletes everything, for good", state.memory.items.isEmpty && AppState(defaults: harness.defaults).memory.items.isEmpty)
        for item in kept { state.memory.add(item.text) }

        // The line in the chat opens Settings at Memory.
        var opened = 0
        let openSettings = state.openSettings
        state.openSettings = { opened += 1 }
        state.openMemorySettings()
        state.openSettings = openSettings
        check("the “Saved to memory” line opens Settings", opened == 1 && state.memory.wantsToBeShown)
        // A short window, as on a small screen, so Memory is well out of sight at the top.
        let opening = settingsWindow(state, height: 400)
        var shown = await waitUntil(2) { !state.memory.wantsToBeShown }
        await snooze(0.4)
        check("and Settings goes to Memory once it is open", shown && memoryIsInSight(opening),
              otherwise: settingsScroll(opening))
        opening.close()
        // Settings left at another tab.
        state.settingsTabs.show(.general)
        let open = settingsWindow(state, height: 400)
        await snooze(0.6)
        let elsewhere = !memoryIsInSight(open)
        state.memory.wantsToBeShown = true
        shown = await waitUntil(2) { !state.memory.wantsToBeShown }
        await snooze(0.4)
        check("as it does when Settings was open already, at another tab",
              elsewhere && shown && state.settingsTabs.current == .memory && memoryIsInSight(open),
              otherwise: "elsewhere: \(elsewhere), then \(settingsScroll(open))")
        open.close()

        await testManyMemories(harness)
    }

    /// Many memories: the newest eight, then a search, which goes once the list is short again.
    private func testManyMemories(_ harness: TestHarness) async {
        let state = harness.state
        let kept = state.memory.items
        state.memory.forgetEverything()
        for number in 1...8 { state.memory.add("Fact \(number) for the list") }
        let eight = settingsWindow(state, height: SettingsWindowController.size.height)
        state.memory.wantsToBeShown = true
        _ = await waitUntil(2) { !state.memory.wantsToBeShown }
        await snooze(0.6)
        let heightOfEight = documentHeight(eight)
        check("eight memories are listed without a search field", searchField(in: eight) == nil && heightOfEight > 0,
              otherwise: settingsScroll(eight))

        state.memory.add("Fact 9 for the list")
        await snooze(0.6)
        let heightOfNine = documentHeight(eight)
        let field = searchField(in: eight)
        check("with a ninth comes a search field, and the list still shows eight, with “Show All”",
              field != nil && heightOfNine > heightOfEight, otherwise: "\(heightOfEight) → \(heightOfNine)")
        for number in 10...12 { state.memory.add("Fact \(number) for the list") }
        await snooze(0.6)
        check("however many there are", abs(documentHeight(eight) - heightOfNine) < 1,
              otherwise: "\(heightOfNine) → \(documentHeight(eight))")

        // "Fact 1" matches Fact 1, 10, 11 and 12.
        if let field {
            field.stringValue = "Fact 1"
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        await snooze(0.6)
        let searched = documentHeight(eight)
        check("a search shows only what matches", field != nil && searched < heightOfNine - 1,
              otherwise: "\(heightOfNine) → \(searched)")

        // Deleting down to eight takes the field away, and what was typed in it with it.
        for number in 9...12 {
            if let item = state.memory.items.first(where: { $0.text == "Fact \(number) for the list" }) { state.memory.delete(id: item.id) }
        }
        await snooze(0.6)
        let afterDeleting = documentHeight(eight)
        check("with eight left, the search field goes, and its search no longer hides anything",
              searchField(in: eight) == nil && abs(afterDeleting - heightOfEight) < 1,
              otherwise: "\(heightOfEight) expected, \(afterDeleting) with the field \(searchField(in: eight) == nil ? "gone" : "still there")")
        state.memory.add("Fact 13 for the list")
        await snooze(0.6)
        check("and when it comes back, it is empty", searchField(in: eight)?.stringValue == "" && abs(documentHeight(eight) - heightOfNine) < 1,
              otherwise: "“\(searchField(in: eight)?.stringValue ?? "no field")”, \(documentHeight(eight)) for \(heightOfNine)")
        eight.close()

        state.memory.forgetEverything()
        for item in kept { state.memory.add(item.text) }
    }

    // MARK: Looking at Settings

    /// A Settings window nobody sees, as it opens: at the top, unless Memory is wanted.
    private func settingsWindow(_ state: AppState, height: CGFloat) -> SettingsWindow {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowController.size),
                                    styleMask: SettingsWindowController.styleMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = SettingsWindowController.hostingView(
            SettingsView(app: state, recorder: ShortcutRecorder(app: state), actions: SettingsActions()))
        window.setContentSize(NSSize(width: SettingsWindowController.size.width,
                                     height: min(height, SettingsWindowController.size.height)))
        window.layoutIfNeeded()
        return window
    }

    private func subviews<Kind: NSView>(_ kind: Kind.Type, of view: NSView?) -> [Kind] {
        guard let view else { return [] }
        return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { subviews(kind, of: $0) }
    }

    /// The form's own scroll view: the one with the most in it.
    private func formScroller(_ window: NSWindow) -> NSScrollView? {
        subviews(NSScrollView.self, of: window.contentView).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    private func documentHeight(_ window: NSWindow) -> CGFloat {
        window.contentView?.layoutSubtreeIfNeeded()
        return formScroller(window)?.documentView?.frame.height ?? 0
    }

    private func field(_ prompt: String, in window: NSWindow) -> NSTextField? {
        subviews(NSTextField.self, of: window.contentView).first { $0.placeholderString == prompt }
    }

    private func searchField(in window: NSWindow) -> NSTextField? {
        field("Search what Claude remembers", in: window)
    }

    /// Whether Memory is at the top of what shows: the field to add to it in sight, near the top.
    private func memoryIsInSight(_ window: NSWindow) -> Bool {
        guard let scroller = formScroller(window), let document = scroller.documentView,
              let add = field("Something Claude should always know, like “I use Chrome”", in: window) else { return false }
        let frame = add.convert(add.bounds, to: document)
        let visible = scroller.documentVisibleRect
        let fromTop = document.isFlipped ? frame.minY - visible.minY : visible.maxY - frame.maxY
        return visible.contains(CGPoint(x: frame.midX, y: frame.midY)) && fromTop < 160
    }

    private func settingsScroll(_ window: NSWindow) -> String {
        guard let scroller = formScroller(window) else { return "no scroll view" }
        let add = field("Something Claude should always know, like “I use Chrome”", in: window)
        let frame = add.flatMap { field in scroller.documentView.map { field.convert(field.bounds, to: $0) } }
        return "showing \(scroller.documentVisibleRect) of \(scroller.documentView?.frame.size ?? .zero), the field to add at \(String(describing: frame))"
    }

    // MARK: The file

    private func testMemoryFiles() {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("memory-files", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("memory.json")
        let suiteName = defaultsSuite + "-memory-files"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("memory files can be tried on their own settings", false)
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }
        func copies() -> [String] {
            ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("memory-unreadable-") }.sorted()
        }

        let garbage = "{ this is not memory \(Self.secretWords)"
        try? Data(garbage.utf8).write(to: file)
        let store = MemoryStore(file: file, defaults: suite)
        check("an unreadable memory.json is set aside, and memory starts empty",
              store.items.isEmpty && copies().count == 1 && !manager.fileExists(atPath: file.path), otherwise: copies().joined(separator: ", "))
        let kept = copies().first.flatMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
        check("the copy is the file exactly as it was", kept == garbage)
        store.add("Works from home on Fridays")
        check("what is saved afterwards is read back", MemoryStore(file: file, defaults: suite).items.map(\.text) == ["Works from home on Fridays"])

        let partly = #"{"nextNumber": 3, "items": [{"id": "m1", "text": "Good", "source": "user", "created": "2027-01-15T08:00:00Z", "updated": "2027-01-15T08:00:00Z"}, 42]}"#
        try? Data(partly.utf8).write(to: file)
        let repaired = MemoryStore(file: file, defaults: suite)
        check("one bad entry costs only itself, and a copy of the file is kept, next to the first",
              repaired.items.map(\.text) == ["Good"] && repaired.items.first?.source == .user && copies().count == 2,
              otherwise: copies().joined(separator: ", "))
        check("the file is put right", MemoryStore(file: file, defaults: suite).items.map(\.text) == ["Good"] && copies().count == 2)
    }

    // MARK: Off-limits apps

    private func testOffLimits(_ harness: TestHarness) async {
        guard let picture = practicePicture() else {
            check("a practice picture can be drawn for the off-limits checks", false)
            return
        }
        let state = harness.state
        let bounds = Displays.bounds(CGMainDisplayID())
        let vault = AppIdentity(bundleID: "test.wingsuit.zyxvault", name: "Zyx Vault")
        let notes = AppIdentity(bundleID: "com.apple.Notes", name: "Notes")
        let vaultFrame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width / 2, height: bounds.height)
        var front = notes
        var pointLooks = 0
        var vaultComesAfter = Int.max    // looks at a point before the vault's window is there anyway
        var frontLooks = 0
        var vaultInFrontAfter = Int.max
        // What Claude's clicks and keys would have done, and what comes of them.
        var events: [CGEventType] = []
        var buttonIsDown = false
        var letGoAt: CGPoint?
        var vaultOnceDown: CGRect?           // a window of the vault there once the button is down
        var keysTo: AppIdentity?             // an app whose window has the keyboard, though it isn't in front
        var keysToVaultAfter = Int.max       // keys pressed before a window of the vault takes the keyboard
        var vaultComesForwardOn: CGEventType?
        var icons: [AppIcon] = []
        AppLookup.override = AppLookup(
            appAtPoint: { point in
                pointLooks += 1
                if pointLooks > vaultComesAfter { return vault }
                if buttonIsDown, vaultOnceDown?.contains(point) == true { return vault }
                return vaultFrame.contains(point) ? vault : notes
            },
            frontmostApp: {
                frontLooks += 1
                if let event = vaultComesForwardOn, events.contains(event) { return vault }
                return frontLooks > vaultInFrontAfter ? vault : front
            },
            keyboardApp: { events.filter { $0 == .keyDown }.count >= keysToVaultAfter ? vault : keysTo },
            menuBarIcons: { list in icons.filter { OffLimits.contains(list, $0.app.bundleID) } },
            namesOf: { $0 == vault.bundleID ? ["Zyx Vault Test"] : [] },
            appForURL: { $0.host == "vault.example" ? vault : nil },
            isInstalled: { _ in false },
            name: { $0 == vault.bundleID ? vault.name : nil },
            icon: { _ in nil },
            runningApps: { [vault, notes] },
            anyRunning: { _ in true },
            chooseApp: { done in done(nil) })
        state.offLimits.add(vault)

        let formerPicture = state.router.capturer.pictureForTesting
        let formerRecorder = state.router.input.recorder
        state.router.capturer.pictureForTesting = picture
        state.router.input.recorder = { event in
            events.append(event.type)
            if event.type == .leftMouseDown { buttonIsDown = true }
            if event.type == .leftMouseUp {
                buttonIsDown = false
                letGoAt = event.location
            }
        }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.capturer.windowsForTesting = []
            state.router.input.recorder = formerRecorder
        }
        let refusal = "RESULT " + OffLimits.refusal(vault.name)
        let keysRefusal = "RESULT " + OffLimits.keysRefusal(vault.name)
        let middle = picture.height / 2
        let inVault: JSONValue = ["x": .int(picture.width / 10), "y": .int(middle)]
        let beside: JSONValue = ["x": .int(picture.width * 9 / 10), "y": .int(middle)]
        // Where a spot in the practice picture is on the screen.
        let mapping = ScreenMapping(imageWidth: picture.width, imageHeight: picture.height,
                                    displayX: Double(bounds.minX), displayY: Double(bounds.minY),
                                    displayWidth: Double(bounds.width), displayHeight: Double(bounds.height))
        func onScreen(_ x: Int, _ y: Int) -> CGPoint {
            let point = mapping.screenPoint(imageX: Double(x), imageY: Double(y))
            return CGPoint(x: point.x, y: point.y)
        }
        func spot(atScreen point: CGPoint) -> JSONValue {
            let place = mapping.imagePoint(screenX: Double(point.x), screenY: Double(point.y))
            return ["x": .int(Int(place.x.rounded())), "y": .int(Int(place.y.rounded()))]
        }
        func near(_ point: CGPoint?, _ wanted: CGPoint) -> Bool {
            guard let point else { return false }
            return abs(point.x - wanted.x) < 1.5 && abs(point.y - wanted.y) < 1.5
        }
        func clicks() -> Int { events.filter { $0 == .leftMouseDown }.count }
        func keys() -> Int { events.filter { $0 == .keyDown }.count }

        var done = await turn(harness, "Click in the vault", [["tool": "screenshot"], ["tool": "click", "args": inVault, "echo": true]])
        check("Claude is told which apps are off limits", (harness.received.last ?? "").contains("\n[off-limits apps: Zyx Vault]\n"),
              otherwise: String((harness.received.last ?? "").prefix(200)))
        check("a click on an off-limits app's window is refused, and Claude is told why",
              done && harness.lastAssistantText == refusal && clicks() == 0, otherwise: harness.lastAssistantText ?? "")
        events = []
        done = await turn(harness, "Click beside it", [["tool": "screenshot"], ["tool": "click", "args": beside, "echo": true]])
        check("a click anywhere else is made as usual", done && clicks() == 1 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Clicked."),
              otherwise: harness.lastAssistantText ?? "")
        check("and the request after that says nothing more about the list", !(harness.received.last ?? "").contains("[off-limits"))

        // The window under the point can change between the look before and the click itself.
        events = []
        pointLooks = 0
        vaultComesAfter = 1
        done = await turn(harness, "Click beside it again", [["tool": "screenshot"], ["tool": "click", "args": beside, "echo": true]])
        vaultComesAfter = .max
        check("a window of the app that comes under the point on the way there is noticed, and nothing is clicked",
              done && harness.lastAssistantText == refusal && clicks() == 0 && pointLooks > 1,
              otherwise: "\(harness.lastAssistantText ?? ""), \(pointLooks) looks")

        let others: [(String, JSONValue)] = [
            ("scroll", ["x": inVault["x"] ?? 0, "y": inVault["y"] ?? 0, "direction": "down"]),
            ("drag", ["from_x": beside["x"] ?? 0, "from_y": beside["y"] ?? 0, "to_x": inVault["x"] ?? 0, "to_y": inVault["y"] ?? 0]),
            ("move_mouse", inVault),
        ]
        var refused: [String] = []
        for (tool, arguments) in others {
            events = []
            let finished = await turn(harness, "Do it", [["tool": "screenshot"], ["tool": .string(tool), "args": arguments, "echo": true]])
            if finished, harness.lastAssistantText == refusal, events.isEmpty { refused.append(tool) }
        }
        check("so are scrolling, dragging into it and moving the pointer there", refused.count == others.count,
              otherwise: refused.joined(separator: ", "))
        done = await turn(harness, "Show me where", [
            ["tool": "screenshot"],
            ["tool": "highlight", "args": ["items": [["x": inVault["x"] ?? 0, "y": inVault["y"] ?? 0, "label": "Here"]]], "echo": true],
        ], mode: .guide)
        check("and circling something in it", done && harness.lastAssistantText == refusal && !state.hasHighlights,
              otherwise: harness.lastAssistantText ?? "")

        // A drag that moves a window uncovers whatever was behind where it began.
        let start = onScreen(picture.width * 9 / 10, middle)
        let end = onScreen(picture.width * 7 / 10, middle)
        let moveWindow: JSONValue = ["from_x": .int(picture.width * 9 / 10), "from_y": .int(middle),
                                     "to_x": .int(picture.width * 7 / 10), "to_y": .int(middle)]
        events = []
        letGoAt = nil
        vaultOnceDown = CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)
        done = await turn(harness, "Move this window", [["tool": "screenshot"], ["tool": "drag", "args": moveWindow, "echo": true]])
        check("a drag goes on to its end when the app comes out from under where it began, as moving a window does",
              done && (harness.lastAssistantText ?? "").hasPrefix("RESULT Dragged.") && near(letGoAt, end),
              otherwise: "\(harness.lastAssistantText ?? ""), let go at \(String(describing: letGoAt)), for \(end)")
        events = []
        letGoAt = nil
        vaultOnceDown = CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)
        done = await turn(harness, "Move it once more", [["tool": "screenshot"], ["tool": "drag", "args": moveWindow, "echo": true]])
        vaultOnceDown = nil
        check("but stops if the app comes under where it ends, and lets go back where it began, so nothing is dropped",
              done && harness.lastAssistantText == "RESULT " + ToolRouter.dragTakenBack + OffLimits.refusal(vault.name)
                  && clicks() == 1 && near(letGoAt, start),
              otherwise: "\(harness.lastAssistantText ?? ""), let go at \(String(describing: letGoAt)), for \(start)")

        // Keys go to the app in front.
        events = []
        front = vault
        done = await turn(harness, "Type my password", [["tool": "type_text", "args": ["text": "hunter2"], "echo": true]])
        check("typing is refused while an off-limits app is in front",
              done && harness.lastAssistantText == keysRefusal && keys() == 0, otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Press Return", [["tool": "press_key", "args": ["keys": "cmd+v"], "echo": true]])
        check("and so are keys and shortcuts", done && harness.lastAssistantText == keysRefusal && keys() == 0,
              otherwise: harness.lastAssistantText ?? "")
        front = notes
        frontLooks = 0
        vaultInFrontAfter = 4
        done = await turn(harness, "Type a note", [["tool": "type_text", "args": ["text": "abcdefghijklmnop"], "echo": true]])
        vaultInFrontAfter = .max
        var typed = keys()
        check("typing stops as soon as the app comes to the front", done && (harness.lastAssistantText ?? "").contains("Typing stopped after")
              && typed > 0 && typed < 16, otherwise: "\(typed) keys: \(harness.lastAssistantText ?? "")")

        // A window of it can have the keyboard while another app is in front, such as a quick-access panel.
        events = []
        keysTo = vault
        done = await turn(harness, "Type in the panel", [["tool": "type_text", "args": ["text": "hunter2"], "echo": true]])
        check("typing is refused while a window of an off-limits app has the keyboard, though another app is in front",
              done && harness.lastAssistantText == keysRefusal && keys() == 0, otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Press Return there", [["tool": "press_key", "args": ["keys": "return"], "echo": true]])
        check("and so are keys", done && harness.lastAssistantText == keysRefusal && keys() == 0, otherwise: harness.lastAssistantText ?? "")
        keysTo = nil
        events = []
        keysToVaultAfter = 4
        done = await turn(harness, "Type a long note", [["tool": "type_text", "args": ["text": "abcdefghijklmnopqrstuvwxyz"], "echo": true]])
        keysToVaultAfter = .max
        typed = keys()
        check("typing stops once one of its windows takes the keyboard on the way",
              done && (harness.lastAssistantText ?? "").contains("Typing stopped after") && typed >= 4 && typed < 26,
              otherwise: "\(typed) keys: \(harness.lastAssistantText ?? "")")

        // An action can bring it forward without touching its windows: its icon in the Dock, a shortcut.
        events = []
        vaultComesForwardOn = .leftMouseUp
        done = await turn(harness, "Click the icon", [["tool": "screenshot"], ["tool": "click", "args": beside, "echo": true]])
        check("a click that brings an off-limits app forward is followed by a warning to Claude",
              done && clicks() == 1 && (harness.lastAssistantText ?? "").hasPrefix("RESULT " + OffLimits.cameForward(vault.name))
                  && (harness.lastAssistantText ?? "").contains("Clicked."),
              otherwise: harness.lastAssistantText ?? "")
        events = []
        vaultComesForwardOn = .keyUp
        done = await turn(harness, "Switch apps", [["tool": "press_key", "args": ["keys": "cmd+tab"], "echo": true]])
        check("and so is a shortcut that does", done && (harness.lastAssistantText ?? "").hasPrefix("RESULT " + OffLimits.cameForward(vault.name)),
              otherwise: harness.lastAssistantText ?? "")
        vaultComesForwardOn = nil
        events = []
        front = vault
        done = await turn(harness, "Click beside it once more", [["tool": "screenshot"], ["tool": "click", "args": beside, "echo": true]])
        front = notes
        check("but not a click while it was in front already, which it didn't bring forward",
              done && clicks() == 1 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Clicked."), otherwise: harness.lastAssistantText ?? "")

        // Its icon in the menu bar may not be a window of its own. It straddles two squares of the
        // practice picture, so painting it over in the colour to its left shows.
        let square = bounds.width / 20
        let icon = CGRect(x: bounds.minX + square * 13.5, y: bounds.minY, width: square, height: 22)
        icons = [AppIcon(app: vault, frame: icon)]
        let shot = try? await state.router.capturer.capture()
        func color(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            guard let shot else { return [] }
            let place = shot.mapping.imagePoint(screenX: Double(x), screenY: Double(y))
            return shot.color(atImageX: Int(place.x), imageY: Int(place.y)).map { [$0.red, $0.green, $0.blue] } ?? []
        }
        let painted = color(icon.minX + square * 0.75, icon.midY)
        let toItsLeft = color(icon.minX - square * 0.25, icon.midY)
        let underIt = color(icon.minX + square * 0.75, icon.maxY + 20)
        check("an off-limits app's icon in the menu bar is painted over in every picture",
              !painted.isEmpty && zip(painted, toItsLeft).allSatisfy { abs($0 - $1) <= 2 } && painted != underIt,
              otherwise: "\(painted), left of it \(toItsLeft), under it \(underIt)")
        events = []
        done = await turn(harness, "Click its icon", [["tool": "screenshot"], ["tool": "click", "args": spot(atScreen: CGPoint(x: icon.midX, y: icon.midY)), "echo": true]])
        check("and is not clicked", done && harness.lastAssistantText == refusal && clicks() == 0, otherwise: harness.lastAssistantText ?? "")
        icons = []

        // Opening it.
        done = await turn(harness, "Open the vault", [["tool": "open_app", "args": ["name": "zyx vault test.app"], "echo": true]])
        check("an off-limits app is not opened", done && harness.lastAssistantText == refusal, otherwise: harness.lastAssistantText ?? "")
        let byOtherNames = ["/Applications/Zyx Vault Test.app", "test.wingsuit.zyxvault", "Zyx Vault Test 2"].map {
            (try? state.router.offLimitsRefusal(.openApp, ToolArguments(["name": .string($0)]), points: [])) ?? nil
        }
        let notesRefusal = (try? state.router.offLimitsRefusal(.openApp, ToolArguments(["name": "Notes"]), points: [])) ?? nil
        check("whether named by its place in Applications, its bundle identifier or with a version number",
              byOtherNames.allSatisfy { $0 == OffLimits.refusal(vault.name) } && notesRefusal == nil,
              otherwise: byOtherNames.map { $0 ?? "nil" }.joined(separator: " | "))
        let urlRefusal = try? state.router.offLimitsRefusal(.openURL, ToolArguments(["url": "https://vault.example/login"]), points: [])
        let urlRefused = urlRefusal == OffLimits.refusal(vault.name)
        let otherURL = (try? state.router.offLimitsRefusal(.openURL, ToolArguments(["url": "example.com"]), points: [])) == .some(nil)
        check("nor a web address that would open in it", urlRefused && otherURL)

        // With "Before every action", nothing is asked about that would be refused.
        state.setAskLevel(.everyAction)
        events = []
        done = await turn(harness, "Click it", [["tool": "screenshot"], ["tool": "click", "args": inVault, "echo": true]], timeout: 5)
        check("with “Before every action”, the user isn't asked about what would be refused",
              done && state.approval == nil && harness.lastAssistantText == refusal && clicks() == 0, otherwise: harness.summary())
        if state.approval != nil { state.resolveApproval(.cancelled) }
        _ = await waitUntil(5) { state.phase == .idle }
        state.setAskLevel(.standard)

        // Every picture leaves it out, and the screen capture is told so by process.
        let me = ProcessInfo.processInfo.processIdentifier
        let ownNumber = UInt32(exactly: harness.panel.windowNumber) ?? 0
        state.router.capturer.windowsForTesting = [
            WindowFacts(windowID: 9001, bundleID: vault.bundleID, appName: vault.name, processID: 4242, frame: vaultFrame, layer: 0),
            WindowFacts(windowID: 9002, bundleID: notes.bundleID, appName: notes.name, processID: 4343,
                        frame: CGRect(x: bounds.midX, y: bounds.minY, width: bounds.width / 2, height: bounds.height), layer: 0),
            WindowFacts(windowID: ownNumber, bundleID: Bundle.main.bundleIdentifier, appName: "Wingsuit",
                        processID: me, frame: bounds, layer: 3),
            WindowFacts(windowID: 9003, bundleID: Bundle.main.bundleIdentifier, appName: "Wingsuit",
                        processID: me, frame: CGRect(x: bounds.midX, y: bounds.midY, width: 300, height: 200), layer: 0),
        ]
        done = await turn(harness, "What’s on my screen?", [["tool": "screenshot", "echo": true]])
        let exclusions = state.router.capturer.lastExclusions
        let filter = state.router.capturer.lastFilter
        check("a picture leaves the off-limits app out whole, and Wingsuit's own windows as before",
              done && exclusions?.apps == [vault.bundleID] && exclusions?.ownWindows == [ownNumber],
              otherwise: String(describing: exclusions))
        check("the screen capture leaves out the app's process and Wingsuit's, every window of it, Settings and History too",
              filter == CaptureExclusions.Filter(excludedApps: [4242, me]),
              otherwise: String(describing: filter))
        check("and its caption tells Claude that the app's windows are hidden",
              (harness.lastAssistantText ?? "").contains(OffLimits.caption(hiddenApps: [vault.name]) ?? "?"),
              otherwise: harness.lastAssistantText ?? "")
        let watched = try? await state.stepWatcher.capture(CGMainDisplayID())
        check("so do the pictures taken while watching for a step to be done",
              watched?.hiddenApps == [vault.name] && state.router.capturer.lastExclusions?.apps == [vault.bundleID])

        // Taken off the list, it is like any other app again.
        state.offLimits.remove(vault.bundleID)
        events = []
        done = await turn(harness, "Click in it now", [["tool": "screenshot", "echo": true], ["tool": "click", "args": inVault]])
        check("an app taken off the list is shown and clicked like any other, and Claude hears of it",
              done && clicks() == 1 && (harness.received.last ?? "").contains("\n[off-limits apps: none]\n")
                  && state.router.capturer.lastExclusions?.apps == [] && !(harness.lastAssistantText ?? "").contains("hidden for privacy")
                  && state.router.capturer.lastFilter?.excludedApps == [me],
              otherwise: harness.summary())
    }

    private func testOffLimitsList(_ harness: TestHarness) {
        let suiteName = defaultsSuite + "-off-limits"
        UserDefaults().removePersistentDomain(forName: suiteName)
        guard let suite = UserDefaults(suiteName: suiteName), var lookup = AppLookup.override else {
            check("the off-limits list can be tried on its own settings", false)
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }
        var installed: Set<String> = ["com.1password.1password", "com.apple.keychainaccess"]
        lookup.isInstalled = { installed.contains($0) }
        AppLookup.override = lookup

        let first = OffLimitsApps(defaults: suite)
        check("at first, the password managers on the Mac are off limits",
              first.bundleIDs == ["com.1password.1password", "com.apple.keychainaccess"], otherwise: first.bundleIDs.joined(separator: ", "))
        check("with their names", first.names == ["1Password", "Keychain Access"], otherwise: first.names.joined(separator: ", "))
        first.remove("com.1password.1password")
        installed.insert("com.bitwarden.desktop")
        let second = OffLimitsApps(defaults: suite)
        check("one the user takes off stays off, and one installed since is added",
              second.bundleIDs == ["com.apple.keychainaccess", "com.bitwarden.desktop"], otherwise: second.bundleIDs.joined(separator: ", "))

        second.startWatchingRunningApps()
        check("the menu offers the open apps that aren't off limits yet", second.running.map(\.name) == ["Zyx Vault", "Notes"],
              otherwise: second.running.map(\.name).joined(separator: ", "))
        if let notes = second.running.last { second.add(notes) }
        check("an app is added from it", second.bundleIDs.last == "com.apple.Notes" && second.running.map(\.name) == ["Zyx Vault"])
        lookup.chooseApp = { done in done(AppIdentity(bundleID: "org.example.chosen", name: "Chosen")) }
        AppLookup.override = lookup
        second.choose()
        check("“Choose…” adds the app picked", second.bundleIDs.last == "org.example.chosen")
        second.add(AppIdentity(bundleID: Bundle.main.bundleIdentifier ?? "local.wingsuit.app", name: "Wingsuit"))
        second.add(AppIdentity(bundleID: "COM.APPLE.NOTES", name: "Notes"))
        check("Wingsuit itself can't be put off limits, nor an app twice",
              second.bundleIDs == ["com.apple.keychainaccess", "com.bitwarden.desktop", "com.apple.Notes", "org.example.chosen"],
              otherwise: second.bundleIDs.joined(separator: ", "))
        second.stopWatchingRunningApps()
        check("the list is kept", OffLimitsApps(defaults: suite).bundleIDs == second.bundleIDs)

        harness.state.offLimits.add(AppIdentity(bundleID: "test.wingsuit.zyxvault", name: "Zyx Vault"))
        // On the tab where they are.
        let tabBefore = harness.state.settingsTabs.current
        harness.state.settingsTabs.show(.privacy)
        let hosting = NSHostingView(rootView: SettingsView(app: harness.state, recorder: ShortcutRecorder(app: harness.state),
                                                           actions: SettingsActions()))
        hosting.frame = NSRect(origin: .zero, size: SettingsWindowController.size)
        hosting.layoutSubtreeIfNeeded()
        check("Settings with off-limits apps in it can be laid out", hosting.fittingSize.width > 0)
        harness.state.settingsTabs.show(tabBefore)
        harness.state.offLimits.stopWatchingRunningApps()
    }

    private func testNothingPrivateInTheLog() {
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        if Log.isDebug {
            info("the log never holds what is remembered", "not looked at: debug logging is on")
            return
        }
        check("the log never holds what is remembered", log.contains("Memory: Claude added an item") && !log.contains(Self.secretWords)
              && !log.contains("Likes short, plain replies") && !log.contains("Zyx Vault"),
              otherwise: "\(log.count) characters")
    }
}
