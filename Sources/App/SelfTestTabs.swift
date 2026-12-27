import AppKit
import Carbon.HIToolbox
import SwiftUI

// The tabs of the Settings window: the tab on show, kept for next time; Settings opening at the
// tab of what pointed there; ⌃Tab and ⌃⇧Tab; every setting on its tab, once; the window's size;
// and the two shortcuts never sharing their keys. Nothing is shown on screen.

extension SelfTest {
    func testSettingsTabs() async {
        let suiteName = defaultsSuite + "-tabs"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("the tabs can be tried on settings of their own", false)
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }
        let state = tabsState(suite)

        testKeepingTheTab(state, suite)
        testOpeningAtATab(state)
        await testTabsInTheWindow(state)
        await testEverySettingOnce(state)
        testShortcutsNeverShareKeys(state, suite)
    }

    /// The app as it starts with these settings, with a memory of its own.
    private func tabsState(_ suite: UserDefaults) -> AppState {
        AppState(defaults: suite, memoryFile: root.appendingPathComponent("tabs-memory.json"))
    }

    // MARK: The tab on show

    private func testKeepingTheTab(_ state: AppState, _ suite: UserDefaults) {
        check("the first time, Settings opens at General", state.settingsTabs.current == .general,
              otherwise: state.settingsTabs.current.title)
        state.settingsTabs.show(.privacy)
        check("the tab on show is kept, and Settings opens there after a restart too",
              state.settingsTabs.current == .privacy && suite.string(forKey: SettingsTabSelection.defaultsKey) == "privacy"
                  && tabsState(suite).settingsTabs.current == .privacy,
              otherwise: suite.string(forKey: SettingsTabSelection.defaultsKey) ?? "nothing kept")
        suite.set("shortcuts", forKey: SettingsTabSelection.defaultsKey)
        check("a tab kept that is no longer there opens General", tabsState(suite).settingsTabs.current == .general)
        state.settingsTabs.show(.saved)
        state.settingsTabs.move(by: 1)
        let afterLast = state.settingsTabs.current
        state.settingsTabs.move(by: -1)
        check("going on from the last tab comes round to the first, and back",
              afterLast == .general && state.settingsTabs.current == .saved
                  && suite.string(forKey: SettingsTabSelection.defaultsKey) == "saved",
              otherwise: "\(afterLast.title), then \(state.settingsTabs.current.title)")
    }

    // MARK: Opening Settings at a tab

    private func testOpeningAtATab(_ state: AppState) {
        var opened = 0
        let openSettings = state.openSettings
        state.openSettings = { opened += 1 }
        defer { state.openSettings = openSettings }

        state.settingsTabs.show(.general)
        state.openMemorySettings()
        check("the “Saved to memory” line in the chat opens Settings at Memory",
              opened == 1 && state.settingsTabs.current == .memory && state.memory.wantsToBeShown,
              otherwise: "opened \(opened) times, at \(state.settingsTabs.current.title)")
        state.memory.wantsToBeShown = false

        // As “Change Shortcut…” does under a shortcut another app uses.
        state.openSettings(at: .voice)
        check("Settings opens at the tab asked for", opened == 2 && state.settingsTabs.current == .voice)

        // The menu bar menu.
        let menus = MenuController(app: state)
        var openedFromMenu = 0
        menus.openSettings = { openedFromMenu += 1 }
        func mainMenu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu, includesShow: false)
            return menu
        }
        func click(_ item: NSMenuItem?) {
            guard let item, let action = item.action else { return }
            NSApp.sendAction(action, to: item.target, from: item)
        }
        state.settingsTabs.show(.claude)
        click(mainMenu().items.first { $0.title == "Saved Requests" }?.submenu?.items.first { $0.title == "Manage Saved Requests…" })
        check("“Manage Saved Requests…” opens Settings at Saved", openedFromMenu == 1 && state.settingsTabs.current == .saved,
              otherwise: "opened \(openedFromMenu) times, at \(state.settingsTabs.current.title)")
        state.settingsTabs.show(.privacy)
        click(mainMenu().items.first { $0.title == "Settings…" })
        check("“Settings…” opens it where it was left", openedFromMenu == 2 && state.settingsTabs.current == .privacy,
              otherwise: "opened \(openedFromMenu) times, at \(state.settingsTabs.current.title)")
    }

    // MARK: In the window

    /// A Settings window nobody sees, made as the app makes it.
    /// `limit`: the most height for the tabs and what is in them, as on a small screen; nil for the usual.
    private func tabsWindow(_ state: AppState, limit: CGFloat? = nil,
                            recorder: ShortcutRecorder? = nil, selectionRecorder: ShortcutRecorder? = nil) -> SettingsWindow {
        let view = SettingsView(app: state, recorder: recorder ?? ShortcutRecorder(app: state, systemShortcuts: { [] }),
                                actions: SettingsActions(), selectionRecorder: selectionRecorder)
        let window = SettingsWindowController.makeWindow(app: state, view: view)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.heightLimit = limit
        window.fitHeight(animated: false)
        window.layoutIfNeeded()
        return window
    }

    private func key(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, _ characters: String = "") -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                         keyCode: UInt16(keyCode))
    }

    private func testTabsInTheWindow(_ state: AppState) async {
        state.settingsTabs.show(.voice)
        let window = tabsWindow(state)
        check("the window’s title is the tab on show", window.title == "Voice", otherwise: window.title)
        state.settingsTabs.show(.claude)
        check("and changes with it", window.title == "Claude", otherwise: window.title)

        // ⌃Tab and ⌃⇧Tab, wherever the keyboard is in the window.
        if let controlTab = key(kVK_Tab, [.control], "\t"), let controlShiftTab = key(kVK_Tab, [.control, .shift], "\t") {
            window.sendEvent(controlTab)
            let next = state.settingsTabs.current
            window.sendEvent(controlShiftTab)
            window.sendEvent(controlShiftTab)
            check("⌃Tab goes to the next tab, and ⌃⇧Tab to the one before",
                  next == .memory && state.settingsTabs.current == .voice && window.title == "Voice",
                  otherwise: "\(next.title), then \(state.settingsTabs.current.title)")
        } else {
            check("⌃Tab can be pressed", false)
        }
        let others = [key(kVK_Tab, []), key(kVK_Tab, [.shift]), key(kVK_Tab, [.command]), key(kVK_Tab, [.option]),
                      key(kVK_ANSI_A, [.control], "a"), key(kVK_Tab, [.control, .option])]
        check("Tab on its own, ⇧Tab and other keys leave the tabs alone, for moving about in a tab",
              others.allSatisfy { $0.map { SettingsWindow.tabSteps($0) == nil } ?? false })
        if let commandW = key(kVK_ANSI_W, [.command], "w") {
            check("⌘W still closes the window", window.performKeyEquivalent(with: commandW))
        }

        // Shortcuts are recorded only while their fields show.
        let controller = SettingsWindowController(app: state, actions: SettingsActions())
        state.settingsTabs.show(.voice)
        controller.recorder.start()
        state.settingsTabs.show(.voice)
        let stillRecording = controller.recorder.isRecording && state.hotKeyIsSetAside
        state.settingsTabs.show(.memory)
        check("going to another tab stops recording a shortcut, and switches the shortcuts on again",
              stillRecording && !controller.recorder.isRecording && !state.hotKeyIsSetAside)
        state.settingsTabs.show(.voice)
        controller.selectionRecorder.start()
        state.settingsTabs.move(by: 1)
        check("and the same while recording the one for selected text",
              !controller.selectionRecorder.isRecording && !state.hotKeyIsSetAside)

        // Apps opening and quitting are watched only while the list of off-limits apps shows.
        state.offLimits.stopWatchingRunningApps()
        state.settingsTabs.show(.privacy)
        let privacy = tabsWindow(state)
        let watching = await waitUntil(2) { state.offLimits.isWatchingRunningApps }
        state.settingsTabs.show(.general)
        let stopped = await waitUntil(2) { !state.offLimits.isWatchingRunningApps }
        check("Privacy watches the apps that open and quit, for “Add App”, and stops when another tab shows",
              watching && stopped, otherwise: "watching: \(watching), stopped: \(stopped)")
        state.offLimits.startWatchingRunningApps()
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        check("closing the window stops it too", !state.offLimits.isWatchingRunningApps)
        privacy.close()
        window.close()

        // Each tab makes the window as tall as it needs, no more, and up to a limit; past it, it scrolls.
        if #available(macOS 15, *) {
            await testFittingTheTabs(state)
        } else {
            info("each tab makes the window as tall as it needs", "not looked at: macOS 14 doesn't tell, so every tab is as tall as the screen allows")
        }

        // Memory, asked for from the chat while Settings shows another tab.
        state.settingsTabs.show(.claude)
        let open = tabsWindow(state)
        await snooze(0.3)
        let elsewhere = field("Something Claude should always know, like “I use Chrome”", in: open) == nil
        state.memory.wantsToBeShown = true
        let shown = await waitUntil(2) { !state.memory.wantsToBeShown }
        await snooze(0.3)
        check("Memory asked for from the chat shows, whatever tab was on show",
              elsewhere && shown && state.settingsTabs.current == .memory && open.title == "Memory"
                  && field("Something Claude should always know, like “I use Chrome”", in: open) != nil,
              otherwise: "at \(state.settingsTabs.current.title), asked for: \(!shown)")
        open.close()

        // And at Memory already, scrolled down to the end of a long list, on a small screen: back to the top.
        let kept = state.memory.items
        for number in 1...8 { state.memory.add("Something to remember for the tabs, number \(number)") }
        let small = tabsWindow(state, limit: 300)
        await snooze(0.4)
        if let scroller = formScroller(small), let document = scroller.documentView {
            let end = document.isFlipped ? max(0, document.frame.height - scroller.contentView.bounds.height) : 0
            scroller.contentView.scroll(to: NSPoint(x: 0, y: end))
            scroller.reflectScrolledClipView(scroller.contentView)
        }
        await snooze(0.3)
        let scrolledDown = addFieldFromTop(small)
        state.memory.wantsToBeShown = true
        let shownAgain = await waitUntil(2) { !state.memory.wantsToBeShown }
        await snooze(0.4)
        let afterwards = addFieldFromTop(small)
        check("Memory asked for while it shows, scrolled down, goes back to the top",
              (scrolledDown.map { $0 > 160 } ?? true) && shownAgain && (afterwards.map { $0 < 160 } ?? false),
              otherwise: "the field to add \(scrolledDown.map { "\(Int($0))" } ?? "out of sight") from the top, then "
                  + (afterwards.map { "\(Int($0))" } ?? "out of sight"))
        small.close()
        state.memory.forgetEverything()
        for item in kept { state.memory.add(item.text) }
    }

    /// How a window of Settings shows the tab on show: as tall as its settings, all in sight; or as
    /// tall as it can be, and scrolling.
    private struct Fit: CustomStringConvertible {
        let tab: SettingsTab
        let window: CGFloat
        let settings: CGFloat
        let inSight: CGFloat

        var scrolls: Bool { settings > inSight + 0.5 }
        var description: String { "\(tab.title): window \(window), settings \(settings), in sight \(inSight)" }
    }

    private func fit(of window: SettingsWindow) async -> Fit? {
        // Measured, then resized once that is over.
        await snooze(0.3)
        window.layoutIfNeeded()
        await snooze(0.1)
        window.layoutIfNeeded()
        guard let tab = window.tabs?.current, let scroller = formScroller(window), let document = scroller.documentView else { return nil }
        return Fit(tab: tab, window: window.contentRect(forFrameRect: window.frame).height, settings: document.frame.height,
                   inSight: scroller.contentView.bounds.height)
    }

    @available(macOS 15, *)
    private func testFittingTheTabs(_ state: AppState) async {
        let limit = SettingsWindowController.size.height
        let minimum = SettingsWindowController.minimumHeight
        let window = tabsWindow(state)
        var fits: [Fit] = []
        for tab in SettingsTab.allCases {
            state.settingsTabs.show(tab)
            if let fit = await fit(of: window) { fits.append(fit) }
        }
        // As tall as the settings of the tab and the row of tabs above them, or the most there is
        // room for and scrolling, or the least the window is with room to spare.
        let wrong = fits.filter { fit in
            if fit.scrolls { return abs(fit.window - limit) >= 1 }
            if abs(fit.window - minimum) < 1 { return fit.inSight < fit.settings - 0.5 }
            return abs(fit.inSight - fit.settings) >= 1.5 || abs(fit.window - (fit.inSight + SettingsTabBar.height + 1)) >= 1.5
        }
        check("each tab makes the window as tall as it needs, with all of it in sight and nothing left over",
              fits.count == SettingsTab.allCases.count && wrong.isEmpty,
              otherwise: (wrong.isEmpty ? fits : wrong).map(\.description).joined(separator: "; "))
        let heights = Set(fits.map { Int($0.window.rounded()) })
        check("so the tabs aren't all as tall", heights.count > 1, otherwise: fits.map(\.description).joined(separator: "; "))

        // Settings added to a tab: the window grows with them.
        state.settingsTabs.show(.voice)
        let before = await fit(of: window)
        state.setWakeForPreview(on: true, status: .listening)
        let after = await fit(of: window)
        state.setWakeForPreview(on: false, status: .off)
        let back = await fit(of: window)
        check("when settings show up in a tab, the window grows to show them too, as far as there is room, and shrinks once they go",
              before.map { before in after.map { $0.window > before.window + 10 && (!$0.scrolls || abs($0.window - limit) < 1) } ?? false } ?? false
                  && back.map { abs($0.window - (before?.window ?? 0)) < 1 } ?? false,
              otherwise: [before, after, back].map { $0?.description ?? "not measured" }.joined(separator: "; "))

        // Every few hours, and with Check Now, Claude Code looks for a newer version of itself.
        state.settingsTabs.show(.general)
        func claudeCode(_ install: ClaudeCodeInstall, looking: Bool) async -> Fit? {
            state.setup.setStateForPreview(cliPath: "claude", version: "2.1.1354", signedIn: true, canSeeScreen: true, canControl: true,
                                           voice: state.setup.voice, install: install, isUpdatingCLI: looking)
            return await fit(of: window)
        }
        let looking = await claudeCode(.updatesItself, looking: true)
        var others: [Fit?] = []
        for install in [ClaudeCodeInstall.updatesItself, .homebrew, .npm, .other] { others.append(await claudeCode(install, looking: false)) }
        check("the line about Claude Code is as tall whatever it says, so the window stays as it is while Claude Code looks for updates",
              looking.map { looking in others.allSatisfy { $0.map { abs($0.settings - looking.settings) < 1 && abs($0.window - looking.window) < 1 } ?? false } } ?? false,
              otherwise: ([looking] + others).map { $0?.description ?? "not measured" }.joined(separator: "; "))
        window.close()

        // A small screen: shorter, and what doesn't fit scrolls.
        let short = tabsWindow(state, limit: 420)
        var shortFits: [Fit] = []
        for tab in SettingsTab.allCases {
            state.settingsTabs.show(tab)
            if let fit = await fit(of: short) { shortFits.append(fit) }
        }
        let tooTall = shortFits.filter { $0.window > 420.5 || ($0.scrolls && $0.window < 419.5) }
        check("on a small screen, no tab makes the window taller than there is room for, and what doesn't fit scrolls",
              shortFits.count == SettingsTab.allCases.count && tooTall.isEmpty && shortFits.contains(where: \.scrolls),
              otherwise: (tooTall.isEmpty ? shortFits : tooTall).map(\.description).joined(separator: "; "))
        short.close()
    }

    /// The form's own scroll view: the one with the most in it.
    private func formScroller(_ window: NSWindow) -> NSScrollView? {
        subviews(NSScrollView.self, of: window.contentView).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// How far below the top of what shows the field to add a memory is; nil if it is out of sight.
    private func addFieldFromTop(_ window: NSWindow) -> CGFloat? {
        window.contentView?.layoutSubtreeIfNeeded()
        guard let scroller = formScroller(window), let document = scroller.documentView,
              let add = field("Something Claude should always know, like “I use Chrome”", in: window) else { return nil }
        let frame = add.convert(add.bounds, to: document)
        let visible = scroller.documentVisibleRect
        guard visible.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
        return document.isFlipped ? frame.minY - visible.minY : visible.maxY - frame.maxY
    }

    // MARK: Every setting, once

    private func subviews<Kind: NSView>(_ kind: Kind.Type, of view: NSView?) -> [Kind] {
        guard let view else { return [] }
        return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { subviews(kind, of: $0) }
    }

    private func field(_ prompt: String, in window: NSWindow) -> NSTextField? {
        subviews(NSTextField.self, of: window.contentView).first { $0.placeholderString == prompt }
    }

    /// Every switch that was in Settings before it had tabs is on the tab it belongs to, and on no other.
    private func testEverySettingOnce(_ state: AppState) async {
        let selectionRecorder = ShortcutRecorder(app: state, target: .selection, systemShortcuts: { [] })
        let window = tabsWindow(state, selectionRecorder: selectionRecorder)
        // General: two sounds, notifications, opening at login, and two that came later: updating by itself,
        // and what Claude is doing beside its cursor.
        // Voice: press once to talk, the closest voice, the chat while talking, “Hey Wingsuit”, listening on, listening
        // sounds. Claude: Show me how moving on, thinking less, and three that came later too: looking
        // things up on the web, doing simple things instantly, and working in the background; then helpers. Memory: remembering.
        // Privacy: the history. Saved: none.
        let wanted: [SettingsTab: Int] = [.general: 7, .voice: 7, .claude: 6, .memory: 1, .privacy: 1, .saved: 0]
        var found: [String] = []
        var addFields: [SettingsTab] = []
        for tab in SettingsTab.allCases {
            state.settingsTabs.show(tab)
            await snooze(0.3)
            window.layoutIfNeeded()
            let switches = subviews(NSSwitch.self, of: window.contentView).count
            found.append("\(tab.title) \(switches)")
            if field("Something Claude should always know, like “I use Chrome”", in: window) != nil { addFields.append(tab) }
        }
        let expected = SettingsTab.allCases.map { "\($0.title) \(wanted[$0] ?? -1)" }
        check("every switch is on the tab it belongs to: the 13 from before there were tabs, updates, web lookups, what Claude is doing, simple things, working in the background, helpers, the closest voice, the glow and sending sooner", found == expected,
              otherwise: found.joined(separator: ", "))
        check("what is remembered can be added to on Memory, and nowhere else", addFields == [.memory],
              otherwise: addFields.map(\.title).joined(separator: ", "))
        window.close()
    }

    // MARK: The two shortcuts

    private func testShortcutsNeverShareKeys(_ state: AppState, _ suite: UserDefaults) {
        // None registered: this AppState was never started.
        let letterK = HotKeyChoice(keyCode: UInt32(kVK_ANSI_K), modifiers: [.control, .option])
        _ = state.useRecordedHotKey(letterK, systemShortcuts: [])
        guard let selection = state.selectionHotKey else {
            check("the shortcut for selected text is on at first", false)
            return
        }
        check("the two shortcuts start out different", !selection.hasSameKeys(as: state.hotKey))

        let refusedMain = state.useRecordedHotKey(selection, systemShortcuts: [])
        check("the main shortcut can't take the keys that ask about selected text",
              refusedMain == "\(selection.title) already asks about selected text. Pick another."
                  && state.hotKey == letterK && state.selectionHotKey == selection,
              otherwise: refusedMain ?? "taken")
        let refusedSelection = state.useRecordedSelectionHotKey(letterK, systemShortcuts: [])
        check("nor the other way round",
              refusedSelection == "\(letterK.title) is already Wingsuit’s shortcut. Pick another."
                  && state.hotKey == letterK && state.selectionHotKey == selection,
              otherwise: refusedSelection ?? "taken")
        // The same keys, with Caps Lock on.
        let withCapsLock = HotKeyChoice(keyCode: letterK.keyCode, modifiers: letterK.modifiers.union(.capsLock))
        check("however they are pressed", state.useRecordedSelectionHotKey(withCapsLock, systemShortcuts: []) != nil
              && withCapsLock.hasSameKeys(as: letterK) && state.selectionHotKey == selection)
        check("and they are told apart from other keys", !letterK.hasSameKeys(as: nil)
              && !letterK.hasSameKeys(as: HotKeyChoice(keyCode: letterK.keyCode, modifiers: [.control]))
              && !letterK.hasSameKeys(as: HotKeyChoice(keyCode: UInt32(kVK_ANSI_J), modifiers: letterK.modifiers)))

        // Reset on the main shortcut, when its standard keys ask about selected text.
        let mainRecorder = ShortcutRecorder(app: state, systemShortcuts: { [] })
        let standard = mainRecorder.standard
        let tookStandard = state.useRecordedSelectionHotKey(standard, systemShortcuts: []) == nil
        mainRecorder.reset()
        check("Reset is refused, with why, when the standard shortcut asks about selected text",
              tookStandard && mainRecorder.problem == "\(standard.title) already asks about selected text. Pick another."
                  && state.hotKey == letterK && state.selectionHotKey == standard && !state.hotKeyIsSetAside,
              otherwise: mainRecorder.problem ?? "nothing said")

        // A shortcut set some other way takes the keys, and the one for selected text makes way.
        state.setHotKey(standard)
        let movedAside = state.selectionHotKey
        check("a main shortcut set with the keys for selected text gets them, and that shortcut moves to others",
              state.hotKey == standard && movedAside != nil && !(movedAside?.hasSameKeys(as: standard) ?? true)
                  && suite.string(forKey: "selectionHotKey") == movedAside?.id,
              otherwise: "\(state.hotKey.title) and \(movedAside?.title ?? "off")")

        // Turned off and on again, or reset, it never takes the main shortcut's keys.
        let controlShiftX = HotKeyChoice.selectionChoices[0]
        state.setSelectionHotKeyOn(false)
        state.setHotKey(controlShiftX)
        state.setSelectionHotKeyOn(true)
        let selectionRecorder = ShortcutRecorder(app: state, target: .selection, systemShortcuts: { [] })
        let turnedOn = state.selectionHotKey
        selectionRecorder.reset()
        check("with ⌃⇧X as the main shortcut, the one for selected text turns on, and resets, with other keys",
              turnedOn != nil && !(turnedOn?.hasSameKeys(as: controlShiftX) ?? true)
                  && !(state.selectionHotKey?.hasSameKeys(as: controlShiftX) ?? true) && selectionRecorder.problem == nil,
              otherwise: "\(turnedOn?.title ?? "off"), then \(state.selectionHotKey?.title ?? "off")")
        let previewKept = state.selectionHotKey
        state.setSelectionHotKeyForPreview(controlShiftX)
        check("not even for a picture", state.selectionHotKey == previewKept)

        // Saved with the same keys, as by an older version: the one for selected text makes way.
        suite.set(controlShiftX.id, forKey: "hotKey")
        suite.set(controlShiftX.id, forKey: "selectionHotKey")
        let restarted = tabsState(suite)
        check("both saved with the same keys, the one for selected text makes way at the next start",
              restarted.hotKey == controlShiftX && restarted.selectionHotKey != nil
                  && !(restarted.selectionHotKey?.hasSameKeys(as: controlShiftX) ?? true),
              otherwise: "\(restarted.hotKey.title) and \(restarted.selectionHotKey?.title ?? "off")")
    }
}
