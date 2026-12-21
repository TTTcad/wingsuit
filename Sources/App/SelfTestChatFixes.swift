import AppKit

// The "chatfixes" group: the fixes to reading the selection (a copy marked private, files from
// the Finder, the line code editors copy, a clipboard or an app that changes before ⌘C, a copy
// that comes late, text selected in the chat itself, the same text selected again), the
// shortcuts while Claude works, attachments put back after a stop, the step shown again after
// Back fails, pasted pictures read in the background, documents too large to read, the area
// picker for VoiceOver, and the glow fading out. Like the "attachments" group, it never reads
// the real selection, the user's clipboard or the screen: private pasteboards and stand-ins only.

private struct CopyFailedHere: Error {}

/// Hands out a picture only when it is asked for, and counts how often any was.
private final class CountingPicture: NSObject, NSPasteboardItemDataProvider {
    final class Count {
        var asked = 0
    }

    let data: Data
    let count: Count

    init(data: Data, count: Count) {
        self.data = data
        self.count = count
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        count.asked += 1
        item.setData(data, forType: type)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
}

extension SelfTest {
    func testChatFixes() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let reader = state.selectionReader
        await snooze(0.5)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty && state.phase == .idle }
        let formerMode = state.mode
        state.mode = .act
        state.draft = ""
        state.tray.clear()
        state.setHint(nil)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }

        let folder = root.appendingPathComponent("chat-fixes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clipboard = NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-fixes-clipboard"))
        let drop = NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-fixes-drop"))
        let paste = NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-fixes-paste"))
        let formerPrepare = reader.prepareToCopy
        let formerPicture = state.router.capturer.pictureForTesting
        defer {
            state.tray.clear()
            state.draft = ""
            state.setHint(nil)
            state.pasteboardForTesting = nil
            state.areaForTesting = nil
            state.areaPicker.cancel()
            reader.accessibilityForTesting = nil
            reader.selectionLengthForTesting = nil
            reader.frontAppForTesting = nil
            reader.pasteboardForTesting = nil
            reader.sendCopyForTesting = nil
            reader.userMayBeCopyingForTesting = nil
            reader.prepareToCopy = formerPrepare
            reader.copyTimeLimit = 1
            reader.lateCopyLimit = 3
            state.router.capturer.pictureForTesting = formerPicture
            state.overlay.setControlGlow(false)
            state.mode = formerMode
            for pasteboard in [clipboard, drop, paste] { pasteboard.releaseGlobally() }
            try? FileManager.default.removeItem(at: folder)
        }

        await testCopiesThatAreNotText(harness, clipboard: clipboard, folder: folder)
        await testWhatChangesBeforeTheCopy(harness, clipboard: clipboard)
        await testCopyThatComesLate(harness, clipboard: clipboard)
        await testTextSelectedInTheChat(harness)
        await testSameTextSelectedAgain(harness)
        await testShortcutsWhileClaudeWorks(harness)
        await testStopPutsAttachmentsBack(harness)
        await testBackThatFails(harness)
        await testPastedPicturesInTheBackground(harness, paste: paste)
        await testDocumentsTooLargeToRead(harness, drop: drop, folder: folder)
        await testAreaPickerForVoiceOver(harness)
        await testGlowFadesOut(harness)
    }

    /// The user's clipboard, as it is before: one item with kinds of data of its own.
    private func fillClipboard(_ clipboard: NSPasteboard) -> SelectionReader.Contents {
        clipboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("What the user had copied", forType: .string)
        item.setData(Data([5, 6, 7]), forType: NSPasteboard.PasteboardType("local.wingsuit.self-test"))
        clipboard.writeObjects([item])
        return SelectionReader.Contents(of: clipboard)
    }

    /// What Chromium-based editors such as Visual Studio Code put with a copy: their own kinds of
    /// data, as UTF-16 strings, each with its length.
    private func webCustomData(_ pairs: [(String, String)]) -> Data {
        var data = Data()
        func add32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func add(_ text: String) {
            let units = Array(text.utf16)
            add32(units.count)
            for unit in units { withUnsafeBytes(of: unit.littleEndian) { data.append(contentsOf: $0) } }
            if units.count % 2 == 1 { data.append(contentsOf: [0, 0]) }
        }
        add32(0)
        add32(pairs.count)
        for (type, value) in pairs {
            add(type)
            add(value)
        }
        return data
    }

    // MARK: - A copy marked private, files, and the line an editor copies

    private func testCopiesThatAreNotText(_ harness: TestHarness, clipboard: NSPasteboard, folder: URL) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        reader.frontAppForTesting = SelectionSource(appName: "MacPass", processID: 4343, bundleID: "test.wingsuit.notlisted-vault")
        reader.pasteboardForTesting = clipboard
        reader.accessibilityForTesting = { .nothing }
        reader.copyTimeLimit = 0.4
        reader.lateCopyLimit = 2
        _ = await waitUntil(5) { !reader.isWatchingForLateCopy }
        let shortcut = state.selectionHotKey?.title ?? "the shortcut"
        let selectFirst = AppState.selectFirstHint(shortcut: shortcut)
        var saved = fillClipboard(clipboard)
        var copies = 0

        // 1. A password manager that isn't off limits copies the selected entry's password, marked private.
        let secret = "correct horse battery staple"
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(secret, forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            clipboard.writeObjects([item])
        }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("a copy marked private, such as a password, is never attached, and the chat says why",
              copies == 1 && state.tray.isEmpty && state.hint?.text == AppState.privateCopyHint
                  && state.hint?.text == "That looks like a password, so Wingsuit didn’t read it.",
              otherwise: "\(copies) copies, \(state.tray.chips.count) chips, \(state.hint?.text ?? "no remark")")
        check("and the clipboard is put back exactly as it was", SelectionReader.Contents(of: clipboard) == saved,
              otherwise: clipboard.string(forType: .string) ?? "nothing")
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        check("the password is nowhere in the log", !log.isEmpty && !log.contains(secret))

        // 2. The same, from an app slow to copy: once it lands, it is put back, and not read either.
        reader.sendCopyForTesting = {
            copies += 1
            Task { @MainActor in
                await snooze(0.7)
                clipboard.clearContents()
                let item = NSPasteboardItem()
                item.setString(secret, forType: .string)
                item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                clipboard.writeObjects([item])
            }
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        let firstSaid = state.hint?.text
        _ = await waitUntil(4) { state.hint?.text == AppState.privateCopyHint && !reader.isWatchingForLateCopy }
        check("a copy marked private that comes late is put back too, never read, and the chat says why",
              firstSaid == selectFirst && state.hint?.text == AppState.privateCopyHint && state.tray.isEmpty
                  && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "first “\(firstSaid ?? "nothing")”, then “\(state.hint?.text ?? "nothing")”; \(state.tray.chips.count) chips")

        // 3. Files selected in the Finder: the files, not a quote of their names.
        reader.frontAppForTesting = SelectionSource(appName: "Finder", processID: 4444, bundleID: "com.apple.finder")
        let report = folder.appendingPathComponent("Report.txt")
        try? Data("Sales went up.\n".utf8).write(to: report)
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(report.absoluteString, forType: .fileURL)
            item.setString("Report.txt", forType: .string)
            clipboard.writeObjects([item])
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
        let file = state.tray.attachments.first
        check("files selected in the Finder are attached as the files, read as when dropped",
              file?.kind == .textFile && file?.name == "Report.txt" && file?.text == "Sales went up.\n" && !state.tray.hasSelection
                  && harness.panel.isVisible,
              otherwise: "\(file?.kind.rawValue ?? "nothing"): \(file?.label.title ?? "")")
        check("there are no buttons for selected text with them, and the clipboard is as it was",
              !state.tray.hasSelection && SelectionReader.Contents(of: clipboard) == saved)
        state.tray.clear()

        // 4. A code editor copies the line the caret is on when nothing is selected, and Accessibility can't tell.
        reader.frontAppForTesting = SelectionSource(appName: "Code", processID: 4545, bundleID: "com.microsoft.VSCode")
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            clipboard.setString("    return total + tax\n", forType: .string)
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("the line a code editor copies with nothing selected is not taken for a selection",
              state.tray.isEmpty && state.hint?.text == selectFirst && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"), \(state.hint?.text ?? "no remark")")

        // Lines really selected there are.
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            clipboard.setString("let tax = 0.15\nreturn total + tax\n", forType: .string)
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        check("lines selected in a code editor are", state.tray.selection?.text == "let tax = 0.15\nreturn total + tax\n",
              otherwise: state.hint?.text ?? "nothing attached")
        state.tray.clear()

        // 5. An editor that says, with what it copied, that nothing was selected.
        reader.frontAppForTesting = SelectionSource(appName: "Some Editor", processID: 4646, bundleID: "test.wingsuit.some-editor")
        let empty = webCustomData([("vscode-editor-data", "{\"version\":1,\"isFromEmptySelection\":true,\"mode\":\"swift\"}")])
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            let item = NSPasteboardItem()
            item.setString("let tax = 0.15\n", forType: .string)
            item.setData(empty, forType: NSPasteboard.PasteboardType(SelectionRules.webCustomDataType))
            clipboard.writeObjects([item])
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("an editor that says it copied with nothing selected is believed",
              state.tray.isEmpty && state.hint?.text == selectFirst && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"), \(state.hint?.text ?? "no remark")")
        saved = fillClipboard(clipboard)
        reader.sendCopyForTesting = nil
        state.setHint(nil)
    }

    // MARK: - What changes between the shortcut and ⌘C

    private func testWhatChangesBeforeTheCopy(_ harness: TestHarness, clipboard: NSPasteboard) async {
        let state = harness.state
        let reader = state.selectionReader
        let formerPrepare = reader.prepareToCopy
        defer { reader.prepareToCopy = formerPrepare }
        state.tray.clear()
        state.setHint(nil)
        let textEdit = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        reader.frontAppForTesting = textEdit
        reader.pasteboardForTesting = clipboard
        reader.accessibilityForTesting = { .nothing }
        _ = await waitUntil(5) { !reader.isWatchingForLateCopy }
        _ = fillClipboard(clipboard)
        var copies = 0

        // 1. The user copies something else while the shortcut's keys are still down: it is not
        // taken for the selection, and it is what the clipboard holds afterwards.
        reader.prepareToCopy = {
            await formerPrepare?()
            clipboard.clearContents()
            clipboard.setString("Copied meanwhile", forType: .string)
        }
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            clipboard.setString("The selected words", forType: .string)
        }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection || state.hint != nil }
        let meanwhile = SelectionReader.Contents(items: [[(type: NSPasteboard.PasteboardType.string.rawValue,
                                                            data: Data("Copied meanwhile".utf8))]])
        check("a clipboard that changes before ⌘C is kept anew: the copy is the selection, and the change stays",
              copies == 1 && state.tray.selection?.text == "The selected words" && SelectionReader.Contents(of: clipboard) == meanwhile,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"); the clipboard holds “\(clipboard.string(forType: .string) ?? "")”")
        state.tray.clear()

        // 2. The user switches to an app they put off limits before ⌘C is sent: nothing is copied from it.
        let vault = AppIdentity(bundleID: "test.wingsuit.fixvault", name: "Fix Vault")
        state.offLimits.add(vault)
        defer { state.offLimits.remove(vault.bundleID) }
        let before = fillClipboard(clipboard)
        let count = clipboard.changeCount
        reader.prepareToCopy = {
            await formerPrepare?()
            reader.frontAppForTesting = SelectionSource(appName: "Fix Vault", processID: 4747, bundleID: vault.bundleID)
        }
        let copiesBefore = copies
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("an off-limits app that comes to the front before ⌘C gets no ⌘C, and the chat says so",
              copies == copiesBefore && state.tray.isEmpty && state.hint?.text == AppState.offLimitsSelectionHint(app: "Fix Vault")
                  && clipboard.changeCount == count && SelectionReader.Contents(of: clipboard) == before,
              otherwise: "\(copies - copiesBefore) copies, \(state.hint?.text ?? "no remark")")

        // 3. Another app, not off limits: nothing is copied either, from an app the user didn't ask about.
        reader.frontAppForTesting = textEdit
        reader.prepareToCopy = {
            await formerPrepare?()
            reader.frontAppForTesting = SelectionSource(appName: "Safari", processID: 5151, bundleID: "com.apple.Safari")
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("nor does any other app that comes to the front meanwhile",
              copies == copiesBefore && state.tray.isEmpty && clipboard.changeCount == count,
              otherwise: "\(copies - copiesBefore) copies, \(state.hint?.text ?? "no remark")")
        reader.frontAppForTesting = textEdit
        reader.sendCopyForTesting = nil
        state.setHint(nil)
    }

    // MARK: - A copy that comes late

    private func testCopyThatComesLate(_ harness: TestHarness, clipboard: NSPasteboard) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        reader.frontAppForTesting = SelectionSource(appName: "Remote Desktop", processID: 4848, bundleID: "test.wingsuit.remote")
        reader.pasteboardForTesting = clipboard
        reader.accessibilityForTesting = { .nothing }
        reader.copyTimeLimit = 0.3
        reader.lateCopyLimit = 2
        _ = await waitUntil(5) { !reader.isWatchingForLateCopy }
        let saved = fillClipboard(clipboard)
        let shortcut = state.selectionHotKey?.title ?? "the shortcut"

        // An app slow to copy, with the user doing nothing meanwhile: once it lands, it is the selection.
        reader.sendCopyForTesting = {
            Task { @MainActor in
                await snooze(0.6)
                clipboard.clearContents()
                clipboard.setString("Words from a slow app", forType: .string)
            }
        }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        let first = state.hint?.text
        _ = await waitUntil(4) { state.tray.hasSelection && !reader.isWatchingForLateCopy }
        check("a copy from an app too slow to answer in time is attached once it lands, and the hint goes",
              first == AppState.selectFirstHint(shortcut: shortcut) && state.tray.selection?.text == "Words from a slow app"
                  && state.hint == nil && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"), hint “\(state.hint?.text ?? "none")”")
        state.tray.clear()

        // How the user may copy something themselves meanwhile: ⌘C, ⌘X or a click count; ⌘ for ⌘Tab or ⌘W doesn't.
        let tab = CopyingWatch(standIn: nil)
        tab.noticeKey(characters: "\t", keyCode: 48, command: true)
        tab.noticeKey(characters: "w", keyCode: 13, command: true)
        tab.noticeKey(characters: "c", keyCode: 8, command: false)
        let copyKey = CopyingWatch(standIn: nil)
        copyKey.noticeKey(characters: "c", keyCode: 8, command: true)
        let cut = CopyingWatch(standIn: nil)
        cut.noticeKey(characters: "x", keyCode: 7, command: true)
        let click = CopyingWatch(standIn: nil)
        click.noticeClick()
        check("only ⌘C, ⌘X or a click count as the user copying, not ⌘Tab or ⌘W",
              !tab.userMayHaveCopied && copyKey.userMayHaveCopied && cut.userMayHaveCopied && click.userMayHaveCopied)
        for watch in [tab, copyKey, cut, click] { watch.stop() }

        // When the user may have copied meanwhile, the change is theirs: it stays, and nothing is attached.
        reader.userMayBeCopyingForTesting = { true }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        _ = await waitUntil(4) { !reader.isWatchingForLateCopy }
        await snooze(0.2)
        check("a late change while the user may have copied is left, and not attached",
              clipboard.string(forType: .string) == "Words from a slow app" && state.tray.isEmpty,
              otherwise: "\(state.tray.chips.count) chips; the clipboard holds “\(clipboard.string(forType: .string) ?? "")”")
        reader.userMayBeCopyingForTesting = nil
        reader.sendCopyForTesting = nil
        reader.copyTimeLimit = 1
        reader.lateCopyLimit = 3
        _ = fillClipboard(clipboard)
        state.setHint(nil)
    }

    // MARK: - Text selected in Wingsuit's own chat

    private func testTextSelectedInTheChat(_ harness: TestHarness) async {
        let state = harness.state
        let reader = state.selectionReader
        let panel = harness.panel
        state.tray.clear()
        state.setHint(nil)
        let answer = "Wingsuit answers here, and these words can be selected."
        _ = await turn(harness, "Say something to select", [["say": .string(answer)]], mode: .answer)
        state.showPanel(focus: true)
        guard await waitUntil(2, { panel.isKey }) else {
            skip("text selected in the chat is the selection", "this part of the self-test leaves the keyboard alone")
            return
        }
        // The answer's text, as SwiftUI shows selectable text.
        func find(in view: NSView) -> NSView? {
            if view.acceptsFirstResponder, view.accessibilityValue() as? String == answer { return view }
            for subview in view.subviews { if let found = find(in: subview) { return found } }
            return nil
        }
        _ = await waitUntil(2) { panel.window.contentView.flatMap(find) != nil }
        guard let answerView = panel.window.contentView.flatMap(find) else {
            check("the answer in the chat can be selected", false, otherwise: harness.summary(last: 2))
            return
        }
        var asked = false
        var copies = 0
        reader.frontAppForTesting = SelectionSource(appName: "Mail", processID: 4949, bundleID: "com.apple.mail")
        reader.accessibilityForTesting = {
            asked = true
            return .text("A private email passage")
        }
        reader.sendCopyForTesting = { copies += 1 }
        panel.window.makeFirstResponder(answerView)
        answerView.setAccessibilitySelectedTextRange(NSRange(location: 0, length: 25))
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        let selection = state.tray.selection
        check("words selected in an answer in the chat are the selection, not what the app behind it has",
              selection?.text == "Wingsuit answers here, an" && selection?.source?.appName == "Wingsuit"
                  && SelectionReader.isOwn(selection?.source) && !asked && copies == 0,
              otherwise: "“\(selection?.text ?? "nothing")” from \(selection?.source?.appName ?? "nowhere"), Mail asked: \(asked)")
        check("Rewrite isn't offered for them, as the chat can't be typed in, and does nothing",
              state.tray.quickActions == [.explain, .summarize, .translate] && !state.tray.selectionCanBeTypedOver)
        let received = harness.received.count
        state.runQuickAction(.rewrite)
        await snooze(0.3)
        check("pressed anyway, Rewrite sends nothing", state.phase == .idle && harness.received.count == received)
        state.tray.clear()

        // What is in the text field, selected as it is when the chat takes the keyboard, isn't a selection to ask about.
        state.draft = "my next question"
        state.showPanel(focus: true)
        _ = await waitUntil(2) { panel.isKey }
        panel.window.composerEditor.selectAll(nil)
        asked = false
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        check("what is typed in the chat's text field is not; the app in front is asked as before",
              asked && state.tray.selection?.text == "A private email passage" && state.tray.selection?.source?.appName == "Mail",
              otherwise: "“\(state.tray.selection?.text ?? "nothing")”, asked: \(asked)")
        state.tray.clear()
        state.draft = ""
        reader.accessibilityForTesting = nil
        reader.sendCopyForTesting = nil
        state.setHint(nil)
    }

    // MARK: - The same text selected again, elsewhere

    private func testSameTextSelectedAgain(_ harness: TestHarness) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        reader.accessibilityForTesting = { .text("A paragraph pasted from Notes into Mail") }
        reader.frontAppForTesting = SelectionSource(appName: "Notes", processID: 5252, bundleID: "com.apple.Notes")
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        var other = Attachment(kind: .selection)
        other.text = "Something else"
        other.source = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.tray.add(other)
        reader.frontAppForTesting = SelectionSource(appName: "Mail", processID: 5353, bundleID: "com.apple.mail")
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.selection?.source?.appName == "Mail" }
        let texts = state.tray.attachments.map { $0.text ?? "" }
        check("the same text selected again in another app is one chip, from where it was selected last, and the newest",
              texts == ["Something else", "A paragraph pasted from Notes into Mail"] && state.tray.selection?.source?.appName == "Mail",
              otherwise: "\(texts), newest from \(state.tray.selection?.source?.appName ?? "nowhere")")
        state.tray.clear()
        reader.accessibilityForTesting = nil
    }

    // MARK: - The shortcuts while Claude works

    private func testShortcutsWhileClaudeWorks(_ harness: TestHarness) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        var asked = false
        reader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        reader.accessibilityForTesting = {
            asked = true
            return .text("Words for later")
        }
        let shortcut = state.selectionHotKey?.title ?? "the shortcut"
        let note = TranscriptItem.Kind.note(AppState.busySelectionNote(shortcut: shortcut))
        let sent = state.send(TestHarness.request("Take a moment", [["sleep": 1.5], ["say": "Done"]]), mode: .answer)
        _ = await waitUntil(3) { state.phase == .working }
        state.askAboutSelection()
        state.askAboutSelection()
        await snooze(0.2)
        check("while Claude works, the selection shortcut reads nothing, and the chat says why, once",
              sent && !asked && state.tray.isEmpty && harness.kinds.filter { $0 == note }.count == 1
                  && AppState.busySelectionNote(shortcut: shortcut).contains(shortcut),
              otherwise: harness.summary(last: 3))
        state.askAboutArea()
        await snooze(0.2)
        check("and Ask About an Area says so too, with no picker",
              !state.areaPicker.isShowing && harness.kinds.last == .note(AppState.busyAreaNote), otherwise: harness.summary(last: 2))
        _ = await waitUntil(10) { state.phase == .idle }
        reader.accessibilityForTesting = nil
    }

    // MARK: - A stop before anything came of the request

    private func testStopPutsAttachmentsBack(_ harness: TestHarness) async {
        let state = harness.state
        state.tray.clear()
        state.setHint(nil)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        func attachTwo() {
            for words in ["First passage", "Second passage"] {
                var selection = Attachment(kind: .selection)
                selection.text = words
                selection.source = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
                state.tray.add(selection)
            }
        }

        // Stopped at once, before the request even reached Claude.
        attachTwo()
        let words = TestHarness.request("Compare these", [["sleep": 3], ["say": "They differ"]])
        state.draft = words
        state.submitDraft()
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
        check("stopped before anything came of it, the request's attachments and words are back",
              state.tray.attachments.map { $0.text ?? "" } == ["First passage", "Second passage"] && state.draft == words,
              otherwise: "\(state.tray.chips.count) chips, draft “\(state.draft.prefix(30))”")
        state.tray.clear()
        state.draft = ""

        // Stopped once Claude has it, still before anything came of it.
        attachTwo()
        let received = harness.received.count
        state.draft = words
        state.submitDraft()
        _ = await waitUntil(5) { harness.received.count > received }
        state.stop()
        _ = await waitUntil(10) { state.phase == .idle }
        check("also once Claude had it", state.tray.chips.count == 2 && state.draft == words,
              otherwise: "\(state.tray.chips.count) chips, draft “\(state.draft.prefix(30))”")
        state.tray.clear()
        state.draft = ""

        // Stopped after Claude did something: the request counts, and nothing comes back.
        state.router.capturer.pictureForTesting = practicePicture()
        attachTwo()
        state.draft = TestHarness.request("Look, then wait", [["tool": "screenshot", "args": [:]], ["sleep": 3], ["say": "Seen"]])
        state.submitDraft()
        _ = await waitUntil(8) {
            state.items.contains { if case .action = $0.kind { return true } else { return false } }
        }
        state.stop()
        _ = await waitUntil(10) { state.phase == .idle }
        check("stopped after Claude did something, the attachments and words are not put back",
              state.tray.isEmpty && state.draft.isEmpty, otherwise: "\(state.tray.chips.count) chips, draft “\(state.draft.prefix(30))”")
        state.draft = ""
    }

    // MARK: - Back that comes to nothing

    private func testBackThatFails(_ harness: TestHarness) async {
        let state = harness.state
        let watcher = state.stepWatcher
        guard let picture = plainScreen(variant: 0) else {
            check("a picture of a screen can be made for the steps", false)
            return
        }
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = picture
        let formerSinceInput = watcher.secondsSinceInput
        let formerTimes = (settle: watcher.settleSeconds, between: watcher.secondsBetweenChecks, poll: watcher.pollInterval)
        let formerAdvances = state.advancesStepsByItself
        watcher.secondsSinceInput = { 1e9 }
        watcher.settleSeconds = 0.25
        watcher.secondsBetweenChecks = 0.1
        watcher.pollInterval = 0.05
        state.stepCheckForTesting = { _, _, _ in
            await snooze(0.1)
            return .waiting
        }
        defer {
            state.stepCheckForTesting = nil
            watcher.secondsSinceInput = formerSinceInput
            watcher.settleSeconds = formerTimes.settle
            watcher.secondsBetweenChecks = formerTimes.between
            watcher.pollInterval = formerTimes.poll
            state.router.capturer.pictureForTesting = formerPicture
            state.router.mappingForTesting = nil
            state.setAdvancesStepsByItself(formerAdvances)
            state.dismissHighlights()
            state.mode = .act
        }
        state.setAdvancesStepsByItself(true)
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        state.mode = .guide
        let menu: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Apple menu"]]]]
        let settings: JSONValue = ["tool": "highlight", "args": ["items": [["x": 520, "y": 360, "label": "System Settings"]]]]
        let followUps: JSONValue = [
            [settings, ["say": "Choose System Settings. [step 2/3]"]],       // Next Step
            [["error": "Claude Code lost its connection"]],                   // Back, which fails
        ]
        var done = await turn(harness, "Open System Settings", [menu, ["say": "Open the Apple menu. [step 1/3]"], ["then": followUps]],
                              mode: .guide)
        state.nextStep()
        done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Choose System Settings." } && done
        guard check("a step after the first is on show, watched, with Back", done && state.offersBack && state.isWatchingStep,
                    otherwise: harness.summary(last: 3)) else { return }
        let received = harness.received.count
        state.goBackAStep()
        _ = await waitUntil(8) { state.phase == .idle && harness.received.count > received }
        _ = await waitUntil(3) { state.isWatchingStep }
        let circles = state.overlay.model.highlights.map(\.label)
        check("when going back comes to nothing, the step that was on show is back: its circle, its count, Back and Next Step",
              circles == ["System Settings"] && state.hasHighlights && state.stepProgress?.title == "Step 2 of 3"
                  && state.offersBack && state.offersNextStep,
              otherwise: "circles \(circles), \(state.stepProgress?.title ?? "no count"); \(harness.summary(last: 3))")
        check("and it is watched again, as before", state.isWatchingStep && watcher.step?.instructions == "Choose System Settings."
              && watcher.step?.labels == ["System Settings"])
    }

    // MARK: - Pasted pictures, read in the background

    private func testPastedPicturesInTheBackground(_ harness: TestHarness, paste: NSPasteboard) async {
        let state = harness.state
        let panel = harness.panel
        state.tray.clear()
        state.setHint(nil)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { panel.isVisible }
        // Seven different pictures, as the same one twice is attached once.
        let pictures = (0..<7).compactMap { AttachmentFixturesForFixes.png(width: 60 + $0, height: 40) }
        guard pictures.count == 7, let picture = pictures.first else {
            check("pictures can be made to paste", false)
            return
        }
        state.pasteboardForTesting = paste
        defer { state.pasteboardForTesting = nil }
        let provider = CountingPicture.Count()
        let providers = pictures.map { CountingPicture(data: $0, count: provider) }
        paste.clearContents()
        let items = providers.map { picture in
            let item = NSPasteboardItem()
            item.setDataProvider(picture, forTypes: [.png])
            return item
        }
        paste.writeObjects(items)
        let started = Date()
        panel.window.composerEditor.paste(nil)
        let pasteTook = Date().timeIntervalSince(started)
        let chipsAtOnce = state.tray.chips.count
        let askedAtOnce = provider.asked
        _ = await waitUntil(10) { state.tray.chips.count == 5 && !state.tray.isLoading }
        check("of 7 pictures pasted, chips for 5 come at once, and their pictures are read afterwards",
              chipsAtOnce == 5 && askedAtOnce == 0 && pasteTook < 0.5,
              otherwise: "\(chipsAtOnce) chips, \(askedAtOnce) read at once, \(String(format: "%.2f", pasteTook)) s")
        check("only the 5 there is room for are read at all, and the chat says no more fit",
              provider.asked == 5 && state.tray.attachments.count == 5 && state.tray.attachments.allSatisfy { $0.kind == .picture }
                  && state.hint?.text == AttachmentTray.fullHint,
              otherwise: "\(provider.asked) read, \(state.tray.attachments.count) attached, \(state.hint?.text ?? "no remark")")
        state.tray.clear()
        state.setHint(nil)

        // Copied over before it was read: what is there now may be something else, so it is not attached.
        paste.clearContents()
        paste.setData(picture, forType: .png)
        let changed = Task { @MainActor in
            paste.clearContents()
            paste.setString("something else", forType: .string)
        }
        panel.window.composerEditor.paste(nil)
        await changed.value
        _ = await waitUntil(5) { !state.tray.isLoading }
        check("a picture copied over before it was read is not attached", state.tray.isEmpty,
              otherwise: "\(state.tray.chips.count) chips")
        state.tray.clear()
        state.setHint(nil)
    }

    // MARK: - Documents too large to read

    private func testDocumentsTooLargeToRead(_ harness: TestHarness, drop: NSPasteboard, folder: URL) async {
        let state = harness.state
        state.tray.clear()
        state.setHint(nil)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        /// A file of that many bytes that takes no room on the disk.
        func sparse(_ url: URL, bytes: Int) -> Bool {
            guard FileManager.default.createFile(atPath: url.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: url) else { return false }
            defer { try? handle.close() }
            return (try? handle.truncate(atOffset: UInt64(bytes))) != nil
        }
        let docx = folder.appendingPathComponent("Photos and notes.docx")
        let package = folder.appendingPathComponent("Scrapbook.rtfd", isDirectory: true)
        let small = folder.appendingPathComponent("Short note.rtf")
        try? FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let rtf = "{\\rtf1\\ansi\\deff0 {\\fonttbl {\\f0 Helvetica;}} \\f0 A short note in rich text.}"
        guard sparse(docx, bytes: AttachmentLimits.richTextFileBytes + 1),
              (try? Data(rtf.utf8).write(to: package.appendingPathComponent("TXT.rtf"))) != nil,
              sparse(package.appendingPathComponent("photo.tiff"), bytes: AttachmentLimits.richTextFileBytes + 1),
              (try? Data(rtf.utf8).write(to: small)) != nil else {
            check("documents can be made for the test", false)
            return
        }

        drop.clearContents()
        drop.writeObjects([docx as NSURL, package as NSURL, small as NSURL])
        let started = Date()
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(10) { state.tray.chips.count == 3 && !state.tray.isLoading }
        let took = Date().timeIntervalSince(started)
        let word = state.tray.attachments.first { $0.name == "Photos and notes.docx" }
        let scrapbook = state.tray.attachments.first { $0.name == "Scrapbook.rtfd" }
        let note = state.tray.attachments.first { $0.name == "Short note.rtf" }
        check("a document larger than 20 MB is attached by its name and place, not opened, and Claude is told why",
              word?.kind == .otherFile && word?.remark == AttachmentLimits.tooLargeToReadRemark && word?.path != nil && took < 5,
              otherwise: "\(word?.kind.rawValue ?? "nothing"): \(word?.remark ?? "no remark"), \(String(format: "%.1f", took)) s")
        check("so is a rich text package whose files together are", scrapbook?.kind == .otherFile
              && scrapbook?.remark == AttachmentLimits.tooLargeToReadRemark, otherwise: scrapbook?.kind.rawValue ?? "nothing")
        check("the chat says so", state.hint?.text.hasSuffix("is too large for Wingsuit to read, so Claude gets only its name.") == true,
              otherwise: state.hint?.text ?? "no remark")
        check("a small one is still read as its text", note?.kind == .textFile && note?.text?.contains("A short note in rich text.") == true,
              otherwise: "\(note?.kind.rawValue ?? "nothing"): \(note?.text ?? "")")
        state.tray.clear()
        state.setHint(nil)
    }

    // MARK: - The area picker, for VoiceOver

    private func testAreaPickerForVoiceOver(_ harness: TestHarness) async {
        let state = harness.state
        state.tray.clear()
        state.areaForTesting = nil
        guard let picture = practicePicture() else {
            check("a practice picture can be drawn", false)
            return
        }
        state.router.capturer.pictureForTesting = picture
        let announced = state.areaPicker.announcementsForTesting.count
        state.askAboutArea()
        _ = await waitUntil(3) { state.areaPicker.isShowing }
        guard let view = state.areaPicker.viewForTesting else {
            check("the area picker shows", false)
            return
        }
        check("VoiceOver hears what the area picker is, what to do in it and how to leave",
              view.isAccessibilityElement() && view.accessibilityRole() == .layoutArea
                  && view.accessibilityLabel() == "Ask About an Area" && view.accessibilityHelp() == AreaPickerView.instructions
                  && state.areaPicker.announcementsForTesting.count == announced + 1
                  && state.areaPicker.announcementsForTesting.last == "Drag over the area you want to ask about. Esc cancels.",
              otherwise: "\(view.accessibilityRole()?.rawValue ?? "no role"), “\(view.accessibilityLabel() ?? "")”, "
                  + "“\(view.accessibilityHelp() ?? "")”, announced \(state.areaPicker.announcementsForTesting.dropFirst(announced))")
        let cancelled = view.accessibilityPerformCancel()
        _ = await waitUntil(3) { !state.areaPicker.isShowing && harness.panel.isVisible }
        check("and VoiceOver's Escape cancels it, as Esc does", cancelled && !state.areaPicker.isShowing && state.tray.isEmpty)
    }

    // MARK: - The glow fades out

    private func testGlowFadesOut(_ harness: TestHarness) async {
        let overlay = harness.state.overlay
        overlay.setControlGlow(true)
        let shown = await waitUntil(3) { overlay.glowViewForTesting?.isOn == true && overlay.isShownClickThrough }
        await snooze(0.45)    // the fade in is over
        overlay.setControlGlow(false)
        _ = await waitUntil(1) { overlay.glowViewForTesting?.isOn == false }
        let fading = overlay.isShownClickThrough && overlay.glowIsFading
            && overlay.glowViewForTesting?.runningAnimations.contains("fade") == true
        let gone = await waitUntil(1) { !overlay.isShownClickThrough }
        check("when Claude is done, the glow fades out before its window goes", shown && fading && gone && !overlay.glowIsFading,
              otherwise: "shown \(shown), still up while fading \(fading), gone \(gone)")

        // Turned on again while it fades: it stays.
        overlay.setControlGlow(true)
        _ = await waitUntil(3) { overlay.glowViewForTesting?.isOn == true }
        await snooze(0.45)
        overlay.setControlGlow(false)
        await snooze(0.1)
        overlay.setControlGlow(true)
        await snooze(GlowLayerView.fadeSeconds + 0.3)
        check("turned on again while fading, the glow stays on", overlay.isShownClickThrough && overlay.glowViewForTesting?.isOn == true
              && !overlay.glowIsFading)
        overlay.setControlGlow(false)
        _ = await waitUntil(2) { !overlay.isShownClickThrough }
    }
}

/// Pictures made for this group.
private enum AttachmentFixturesForFixes {
    static func png(width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
