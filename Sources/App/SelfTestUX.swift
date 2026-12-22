import AppKit
import SwiftUI

// Wording and layout that tell the user where a button goes and what it is for: buttons that
// leave for System Settings say so; one name for asking about an area; the buttons beside a
// memory say which memory they are for, and deleting one asks first; each explanation in Settings
// sits with its own control; and recording the shortcut for selected text keeps its row on one
// line. Nothing is shown on screen, and no dialog opens.

extension SelfTest {
    func testUX() async {
        let suiteName = defaultsSuite + "-ux"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("the wording can be tried on settings of its own", false)
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }
        let state = AppState(defaults: suite, memoryFile: root.appendingPathComponent("ux-memory.json"))
        // Nothing is asked of macOS about permissions.
        state.setup.override = SetupChecker.Override(cliPath: nil, canSeeScreen: true, canControl: true, voice: .allowed)
        state.setup.refreshPermissions()

        testButtonsSayWhereTheyGo(state)
        testOneNameForAskingAboutAnArea(state)
        testDeletingAMemory(state, suite)
        await testExplanationsByTheirControls(state)
        await testSelectionShortcutRow(state)
    }

    // MARK: Buttons that leave Wingsuit

    private func testButtonsSayWhereTheyGo(_ state: AppState) {
        let listener = state.wakeListener
        let usualOpen = listener.openSettingsPage
        let usualAsk = listener.askForVoiceAccess
        defer {
            listener.openSettingsPage = usualOpen
            listener.askForVoiceAccess = usualAsk
            listener.status = .off
        }
        // What each button beside a “Hey Wingsuit” problem does, pressed, and what it says.
        let problems: [WakeProblem] = [.notAsked, .notAllowed, .noOnDeviceRecognition(.french), .notInLanguage(.japanese),
                                       .dictationOff, .keepsFailing("No microphone was found.")]
        var wrong: [String] = []
        for problem in problems {
            var opened = 0
            var asked = 0
            listener.openSettingsPage = { _ in opened += 1 }
            listener.askForVoiceAccess = { done in
                asked += 1
                done()
            }
            listener.status = .problem(problem)
            let title = listener.status.buttonTitle
            state.followWakeRemedy()
            let expected = opened > 0 ? Wording.openSystemSettings : asked > 0 ? "Allow…" : nil
            if title != expected || opened + asked > 1 { wrong.append("\(problem.logText): “\(title ?? "no button")”") }
        }
        check("in Settings, each button beside a “Hey Wingsuit” problem that opens System Settings says “Open System Settings”, "
              + "never just “Open Settings”", wrong.isEmpty, otherwise: wrong.joined(separator: "; "))

        // The buttons under a remark in the chat lead to System Settings too.
        check("in the chat, the button beside a remark about voice says “Open System Settings”",
              Hint.Action.allCases.allSatisfy { $0.buttonTitle == ($0 == .whatsNew ? "What’s New" : "Open System Settings") },
              otherwise: Hint.Action.allCases.map(\.buttonTitle).joined(separator: ", "))
        // And the one under a shortcut another app uses opens Wingsuit's own Settings, for a new shortcut.
        check("the button under a shortcut another app uses says what it is for, not which Settings",
              Wording.changeShortcut == "Change Shortcut…" && Wording.openSystemSettings != Wording.changeShortcut)
    }

    // MARK: Asking about an area

    private func testOneNameForAskingAboutAnArea(_ state: AppState) {
        let menus = MenuController(app: state)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menus.fillMainMenu(menu, includesShow: false)
        let item = menu.items.first { $0.title == "\(Wording.askAboutArea)…" }
        let hints = [AppState.clipboardHint(.privateContent), AppState.clipboardHint(.tooMuch)]
        check("the hints point to asking about an area by the name the menus and the button beside the text field use",
              Wording.askAboutArea == "Ask About an Area" && item != nil
                  && hints.allSatisfy { $0.hasSuffix("or use \(Wording.askAboutArea).") },
              otherwise: menu.items.map(\.title).joined(separator: " | ") + " — " + hints.joined(separator: " / "))
        let words = [AreaPickerView.instructions, AppState.areaFailedHint]
        check("what is said while asking about an area calls it an area too",
              words.allSatisfy { $0.contains("area") && !$0.contains("part of the screen") }, otherwise: words.joined(separator: " / "))
    }

    // MARK: The buttons beside a memory

    private func testDeletingAMemory(_ state: AppState, _ suite: UserDefaults) {
        let memory = state.memory
        memory.forgetEverything()
        defer { memory.forgetEverything() }
        _ = memory.add("Uses Safari for browsing and Notes for lists")
        _ = memory.add("Their dog is called Biscuit")
        _ = memory.add("Keeps work documents in the Projects folder in iCloud Drive, sorted by year and client")
        let items = memory.items
        guard items.count == 3 else {
            check("three memories to delete from", false, otherwise: "\(items.count)")
            return
        }

        // VoiceOver lists the buttons on their own: each says which memory it is for.
        let labels = items.flatMap { [MemoryRowWording.editLabel($0.text), MemoryRowWording.deleteLabel($0.text)] }
        check("the Edit and Delete buttons beside each memory say which memory they are for",
              Set(labels).count == labels.count && labels[0] == "Edit “Uses Safari for browsing and Notes for lists”"
                  && labels[3] == "Delete “Their dog is called Biscuit”"
                  && labels[5] == "Delete “Keeps work documents in the Projects folder in iCloud Drive…”",
              otherwise: labels.joined(separator: " | "))

        // Deleting one asks first, naming it.
        var asked: [String] = []
        var answers: [(Bool) -> Void] = []
        var actions = SettingsActions()
        actions.confirmDeleteMemory = { text, answer in
            asked.append(text)
            answers.append(answer)
        }
        let dog = items[1]
        MemorySettingsSection.delete(dog, memory, actions)
        check("deleting a memory asks first, about that memory, and deletes nothing until answered",
              asked == [dog.text] && memory.items.count == 3, otherwise: "asked \(asked), \(memory.items.count) left")
        answers.last?(false)
        check("saying no keeps it", memory.items.map(\.id) == items.map(\.id))
        MemorySettingsSection.delete(dog, memory, actions)
        answers.last?(true)
        let reread = AppState(defaults: suite, memoryFile: root.appendingPathComponent("ux-memory.json"))
        check("saying yes deletes that one memory and no other, for good",
              memory.items.map(\.id) == [items[0].id, items[2].id] && reread.memory.items.map(\.id) == [items[0].id, items[2].id],
              otherwise: memory.items.map(\.text).joined(separator: " | "))

        // Changed while the question was up.
        let safari = items[0]
        MemorySettingsSection.delete(safari, memory, actions)
        _ = memory.edit(id: safari.id, text: "Uses Safari for browsing")
        answers.last?(true)
        let work = items[2]
        MemorySettingsSection.delete(work, memory, actions)
        memory.delete(id: work.id)
        _ = memory.add("Likes short replies")
        answers.last?(true)
        check("the one asked about goes even if it was reworded meanwhile; one already gone takes nothing else with it",
              memory.items.map(\.text) == ["Likes short replies"], otherwise: memory.items.map(\.text).joined(separator: " | "))

        // Without a stand-in, the self-test never shows the dialog, and nothing is deleted.
        MemorySettingsSection.delete(memory.items[0], memory, SettingsActions())
        check("the question is a dialog of its own, never shown in the self-test, where it deletes nothing",
              memory.items.count == 1)
        check("the dialog says which memory, and that it can’t be undone",
              MemoryRowWording.deleteDetail(dog.text)
                  == "This deletes “Their dog is called Biscuit” from what Claude remembers about you. It can’t be undone.")

        // The section under the tab says what it holds, not “Memory” again.
        check("Memory’s section is named for what it holds, not the tab’s name again",
              MemorySettingsSection.header == "What Claude remembers" && MemorySettingsSection.header != SettingsTab.memory.title)
    }

    // MARK: Settings, laid out

    /// A Settings window nobody sees, made as the app makes it.
    private func uxSettingsWindow(_ state: AppState, recorder: ShortcutRecorder? = nil,
                                  selectionRecorder: ShortcutRecorder? = nil) -> SettingsWindow {
        let view = SettingsView(app: state, recorder: recorder ?? ShortcutRecorder(app: state, systemShortcuts: { [] }),
                                actions: SettingsActions(), selectionRecorder: selectionRecorder)
        let window = SettingsWindowController.makeWindow(app: state, view: view)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.fitHeight(animated: false)
        window.layoutIfNeeded()
        return window
    }

    private func uxViews<Kind: NSView>(_ kind: Kind.Type, in view: NSView?) -> [Kind] {
        guard let view else { return [] }
        return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { uxViews(kind, in: $0) }
    }

    /// The form's own scroll view: the one with the most in it.
    private func uxDocument(_ window: NSWindow) -> NSView? {
        uxViews(NSScrollView.self, in: window.contentView)
            .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }?.documentView
    }

    /// Lets the window lay out what changed.
    private func settled(_ window: NSWindow) async {
        await snooze(0.3)
        window.layoutIfNeeded()
        await snooze(0.1)
        window.layoutIfNeeded()
    }

    /// How far down the tab the topmost switch is.
    private func topSwitch(_ window: NSWindow) -> CGFloat? {
        guard let document = uxDocument(window) else { return nil }
        return uxViews(NSSwitch.self, in: document).map { control in
            let frame = control.convert(control.bounds, to: document)
            return document.isFlipped ? frame.minY : document.frame.height - frame.maxY
        }.min()
    }

    /// The Claude tab on its own, `width` wide: how far down its first switch, “Do simple things
    /// instantly”, is.
    private func firstSwitch(_ state: AppState, width: CGFloat) async -> CGFloat? {
        let tab = ClaudeSettingsTab(app: state, actions: SettingsActions())
            .formStyle(.grouped)
            .toggleStyle(.switch)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 760), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: tab)
        defer { window.close() }
        await settled(window)
        return topSwitch(window)
    }

    private func testExplanationsByTheirControls(_ state: AppState) async {
        let usual = state.askLevel
        defer { state.setAskLevel(usual) }
        // One of the longer explanations, “Before anything that changes something…”: two lines as wide as
        // Settings is, three when narrower. Nothing above the picker's explanation changes with the width.
        state.setAskLevel(.changes)
        let wide = await firstSwitch(state, width: SettingsWindowController.size.width)
        let narrow = await firstSwitch(state, width: 420)
        check("on the Claude tab, what the ask level means shows under its picker, between it and “Do simple things instantly”",
              wide.map { wide in narrow.map { $0 > wide + 6 } ?? false } ?? false,
              otherwise: "the switch \(wide.map { "\(Int($0))" } ?? "not found") from the top, "
                  + "then \(narrow.map { "\(Int($0))" } ?? "not found") when narrower")
        check("which says what it does under it, not only on hover",
              InstantSettingsSection.title == "Do simple things instantly" && InstantSettingsSection.detail.contains("without asking Claude"))
        check("and so does “Show me how: move on by itself”",
              ClaudeSettingsTab.movesOnDetail.hasPrefix("Wingsuit watches what you do.") && ClaudeSettingsTab.movesOnDetail.contains("Next Step"))
    }

    /// Recording the shortcut for selected text adds only its note under the row, as recording the
    /// main shortcut does: the buttons stay beside the label.
    private func testSelectionShortcutRow(_ state: AppState) async {
        let recorder = ShortcutRecorder(app: state, systemShortcuts: { [] })
        let selectionRecorder = ShortcutRecorder(app: state, target: .selection, systemShortcuts: { [] })
        defer {
            recorder.cancel()
            selectionRecorder.cancel()
        }
        state.settingsTabs.show(.voice)
        let window = uxSettingsWindow(state, recorder: recorder, selectionRecorder: selectionRecorder)
        defer { window.close() }
        func height() async -> CGFloat {
            await settled(window)
            return uxDocument(window)?.frame.height ?? 0
        }
        let resting = await height()
        selectionRecorder.start()
        let recordingSelection = await height()
        selectionRecorder.cancel()
        let back = await height()
        recorder.start()
        let recordingMain = await height()
        recorder.cancel()
        let selectionGrowth = recordingSelection - resting
        let mainGrowth = recordingMain - resting
        // Each adds its note, of one line or two. Buttons dropping under the label would add a whole
        // row of buttons on top, more than 20 points, so a few points either way are no sign of it.
        check("recording the shortcut for selected text adds a line for its note and no more: its buttons stay beside its label, "
              + "as the main shortcut’s do",
              state.selectionHotKey != nil && resting > 0 && selectionGrowth > 5 && selectionGrowth <= mainGrowth + 8
                  && abs(back - resting) < 1,
              otherwise: "resting \(resting), recording it \(recordingSelection), back \(back), recording the main one \(recordingMain)")
    }
}
