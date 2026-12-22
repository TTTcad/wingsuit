import AppKit
import Carbon.HIToolbox
import IOKit.pwr_mgt
import SwiftUI

extension SelfTest {
    // MARK: Small helpers

    /// Starts the harness once; both groups below share it.
    func sharedHarness() async -> TestHarness? {
        if let harness { return harness }
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else {
            skip("the stand-in for Claude Code", "it is written in Python, which this Mac does not have")
            return nil
        }
        guard let made = TestHarness(root: root, defaultsSuite: defaultsSuite) else {
            check("the stand-in for Claude Code can be set up", false)
            return nil
        }
        let version = await Subprocess.run(made.cliPath, ["--version"], timeout: 30)
        guard version?.status == 0 else {
            skip("the stand-in for Claude Code", "Python would not run it: \(version?.combined.prefix(200) ?? "no output")")
            return nil
        }
        made.state.start(registersHotKey: false)
        _ = await waitUntil(30) { made.state.setup.hasCheckedCLI }
        check("the stand-in is taken for Claude Code, signed in",
              made.state.setup.cliPath == made.cliPath && made.state.setup.cliVersion == "9.9.9"
                  && made.state.setup.signedIn == true && made.state.setup.isReady,
              "version \(made.state.setup.cliVersion ?? "?"), signed in \(String(describing: made.state.setup.signedIn))")
        harness = made
        made.state.showPanel(focus: false)
        _ = await waitUntil(10) { !made.launches.isEmpty }
        return made
    }

    /// Sends a request and waits for the app to be idle again.
    @discardableResult
    func turn(_ harness: TestHarness, _ words: String, _ steps: JSONValue, mode: AssistMode = .act,
              timeout: Double = 20, afterSending: (() -> Void)? = nil) async -> Bool {
        harness.state.draft = ""    // a failed request before this one may have left its words there
        guard harness.state.send(TestHarness.request(words, steps), mode: mode) else { return false }
        afterSending?()
        return await waitUntil(timeout) { harness.state.phase == .idle }
    }

    /// With `window` nil, the key arrives without a window, as it does while
    /// the app is active and none of its windows takes keys.
    private func postKey(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [],
                         to window: NSWindow?) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window?.windowNumber ?? 0, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
        await snooze(0.2)
    }

    private func postClick(at point: CGPoint, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            NSApp.postEvent(event, atStart: false)
            await snooze(0.05)
        }
        await snooze(0.25)
    }

    /// Asks the app to look at Claude Code again, until what it finds is as expected.
    func recheck(_ harness: TestHarness, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<40 {
            harness.state.refreshClaudeSoon()
            if await waitUntil(0.3, condition) { return true }
        }
        return condition()
    }

    private func isRunning(_ pid: Int) -> Bool { pid > 0 && kill(pid_t(pid), 0) == 0 }

    /// Whether the next key would land in the text field.
    private func canType(in panel: PanelController) async -> Bool {
        await waitUntil(1) {
            guard panel.isKey, let field = panel.composerField, let editor = field.currentEditor() else { return false }
            return field.isEditable && panel.window.firstResponder === editor
        }
    }

    private var typingGoesThroughAPlainLayout: Bool {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(current, kTISPropertyInputSourceType) else { return false }
        return CFEqual(Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue(), kTISTypeKeyboardLayout)
    }

    // MARK: - The floating bar

    func testPanel() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let window = panel.window
        // A tap of the shortcut opens and closes the bar with "Press once to talk" off.
        // With it on, a single press talks; the "listening" group tests that.
        state.setPressOnceToTalk(false)
        defer { state.setPressOnceToTalk(true) }

        // Started from a command line, the test itself may be the active app.
        // Step back first, so the checks below see what a user would see.
        let activeAtStart = NSApp.isActive
        if activeAtStart {
            NSApp.hide(nil)
            _ = await waitUntil(2) { !NSApp.isActive }
            NSApp.unhideWithoutActivation()
            await snooze(0.3)
        }
        info("Wingsuit before the bar is shown",
             "\(activeAtStart ? "was the active app; stepped back" : "not the active app"); now active: \(NSApp.isActive)")
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        state.showPanel(focus: true)
        _ = await waitUntil(2) { panel.isVisible && panel.composerField != nil }
        await snooze(0.4)

        // Where it is.
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        check("the bar appears", panel.isVisible)
        check("it is 580 points wide and sits at the bottom centre",
              abs(window.frame.width - PanelMetrics.width) < 0.5 && abs(window.frame.midX - visible.midX) <= 1
                  && abs(window.frame.minY - (visible.minY + BarPlacement.bottomGap)) <= 1,
              "\(window.frame) in \(visible)")
        check("it floats above other windows and follows you to every desktop",
              window.level == .floating && window.collectionBehavior.contains(.canJoinAllSpaces)
                  && window.collectionBehavior.contains(.fullScreenAuxiliary))

        // The keyboard.
        // (A bar that has the keyboard counts as "active" inside AppKit; what
        // matters is which app macOS itself shows in front.)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontNow = NSWorkspace.shared.frontmostApplication?.processIdentifier
        check("showing it does not pull Wingsuit in front of your app",
              frontNow == frontBefore && frontNow != ownPID && !NSRunningApplication.current.isActive
                  && NSWorkspace.shared.menuBarOwningApplication?.processIdentifier != ownPID,
              otherwise: "front app changed \(frontNow != frontBefore), front is Wingsuit \(frontNow == ownPID), "
                  + "frontmost flag \(NSRunningApplication.current.isActive), AppKit active \(NSApp.isActive)")
        check("it takes the keyboard when opened", panel.isKey)
        let field = panel.composerField
        _ = await waitUntil(1) { field != nil && window.firstResponder === field?.currentEditor() }
        check("the text field is ready to type in", field != nil && window.firstResponder === field?.currentEditor(),
              otherwise: "first responder: \(String(describing: window.firstResponder))")

        // Typing.
        if let editor = window.firstResponder as? NSTextView {
            editor.insertText("open safari", replacementRange: NSRange(location: NSNotFound, length: 0))
            _ = await waitUntil(1) { state.draft == "open safari" }
            check("what is typed reaches the app", state.draft == "open safari", state.draft)
        } else {
            check("what is typed reaches the app", false, "no text editor has the keyboard")
        }

        let plainLayout = typingGoesThroughAPlainLayout
        if plainLayout, let key = KeyboardLayout.key(for: "x", commandHeld: false) {
            await postKey(key.keyCode, "x", to: window)
            check("a key press lands in the text field", state.draft == "open safarix", state.draft)
        } else {
            skip("a key press lands in the text field", "an input method is switched on, which would rewrite test keystrokes")
        }

        if let key = KeyboardLayout.key(for: "a", commandHeld: true) {
            await postKey(key.keyCode, "a", modifiers: [.command], to: window)
            let editor = window.firstResponder as? NSTextView
            check("⌘A selects everything typed",
                  editor?.selectedRange() == NSRange(location: 0, length: (state.draft as NSString).length),
                  otherwise: "\(String(describing: editor?.selectedRange()))")
        }
        check("⌘V has somewhere to paste", NSApp.target(forAction: #selector(NSText.paste(_:)), to: nil, from: nil) != nil)
        check("⌘C and ⌘X have something to act on",
              NSApp.target(forAction: #selector(NSText.copy(_:)), to: nil, from: nil) != nil
                  && NSApp.target(forAction: #selector(NSText.cut(_:)), to: nil, from: nil) != nil)

        // Closed and opened again, a half-written request is still safe.
        state.draft = "Half a request"
        await snooze(0.2)
        state.hidePanel()
        state.showPanel(focus: true)
        _ = await waitUntil(1) { panel.isKey && window.firstResponder === field?.currentEditor() }
        await snooze(0.3)
        check("a half-written request is there again, ready to go on",
              state.draft == "Half a request" && (window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 14, length: 0),
              otherwise: "\(String(describing: (window.firstResponder as? NSTextView)?.selectedRange()))")

        // An input method is putting a character together.
        if let editor = window.firstResponder as? NSTextView {
            editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            let composing = editor.hasMarkedText()
            await postKey(53, "\u{1B}", to: window)
            check("while an input method is composing, Esc belongs to it", composing && panel.isVisible,
                  otherwise: "composing \(composing), visible \(panel.isVisible)")
            if !panel.isVisible { state.showPanel(focus: true); await snooze(0.3) }
            (window.firstResponder as? NSTextView)?.unmarkText()
        }

        // Growing with the text.
        state.draft = ""
        await snooze(0.4)
        let restingFrame = window.frame
        state.draft = Array(repeating: "A long request that wraps on to several lines so the field has to grow.", count: 3)
            .joined(separator: " ")
        _ = await waitUntil(2) { window.frame.height > restingFrame.height + 20 }
        let grownFrame = window.frame
        check("the bar grows upward as a request gets longer",
              grownFrame.height > restingFrame.height + 20 && abs(grownFrame.minY - restingFrame.minY) < 0.5,
              "\(Int(restingFrame.height)) → \(Int(grownFrame.height)) points")
        state.draft = Array(repeating: "Much, much more text than four lines can hold.", count: 40).joined(separator: " ")
        await snooze(0.5)
        let fullFrame = window.frame
        check("it stops growing at four lines", fullFrame.height < restingFrame.height + 90 && fullFrame.height >= grownFrame.height,
              "\(Int(fullFrame.height)) points")
        state.draft = ""
        _ = await waitUntil(2) { abs(window.frame.height - restingFrame.height) < 0.5 }
        check("and shrinks back when the text is gone", abs(window.frame.height - restingFrame.height) < 0.5,
              "\(Int(window.frame.height)) points")

        // Sending with Return, and what happens to the keyboard meanwhile.
        state.draft = TestHarness.request("Say hello", [["sleep": 0.6], ["say": "Hello from the stand-in"]])
        await snooze(0.2)
        if let editor = window.firstResponder as? NSTextView {
            if plainLayout {
                await postKey(36, "\r", to: window)
            } else {
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            }
            let started = await waitUntil(2) { state.phase == .working }
            check("Return sends the request", started && state.draft.isEmpty, otherwise: "phase \(state.phase), draft \(state.draft.count) characters")
            await snooze(0.25)
            check("while Claude works, the bar gives the keyboard back", !panel.isKey && !window.allowsKeyStatus && panel.isVisible,
                  otherwise: "key \(panel.isKey), may take key \(window.allowsKeyStatus), visible \(panel.isVisible)")
            state.showPanel(focus: true)
            await snooze(0.2)
            check("and cannot take it again until Claude is done", !panel.isKey)
            _ = await waitUntil(10) { state.phase == .idle }
            check("the answer appears in the bar", harness.lastAssistantText == "Hello from the stand-in", harness.summary())
            check("afterwards the bar may take the keyboard again", window.allowsKeyStatus)
        } else {
            check("Return sends the request", false, "no text editor has the keyboard")
        }

        // Clicking in the field brings the keyboard back for a follow-up.
        await snooze(0.5)    // let the bar finish resizing around the answer
        if let field = panel.composerField, let content = window.contentView {
            let middle = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
            let target = content.hitTest(middle)
            check("before that click, the bar does not have the keyboard", !panel.isKey)
            await postClick(at: middle, in: window)
            _ = await waitUntil(1) { panel.isKey && field.currentEditor() != nil && window.firstResponder === field.currentEditor() }
            check("one click in the text field brings the keyboard back",
                  panel.isKey && field.currentEditor() != nil && window.firstResponder === field.currentEditor(),
                  otherwise: "key \(panel.isKey), first responder \(String(describing: window.firstResponder)), the click reached \(String(describing: target))")
            check("and that click still leaves your app in front",
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore && !NSRunningApplication.current.isActive)
        }

        // Something else has the keyboard for a moment, the way Spotlight does.
        state.draft = "Half a request"
        let other = NSPanel(contentRect: NSRect(x: visible.midX, y: visible.maxY - 60, width: 40, height: 30),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.makeKeyAndOrderFront(nil)
        let wasTaken = await waitUntil(1) { !panel.isKey }
        other.orderOut(nil)
        await snooze(0.2)
        if !panel.isKey { window.makeKey() }    // what macOS does by itself when the other thing is an app of its own
        let isBack = await canType(in: panel)
        check("when the bar gets the keyboard back, typing goes on where it was", wasTaken && isBack && state.draft == "Half a request"
              && (window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 14, length: 0),
              otherwise: "taken \(wasTaken), key \(panel.isKey), first responder \(String(describing: window.firstResponder))")
        state.draft = ""
        await snooze(0.2)

        // Shift-Return makes a new line instead of sending.
        if plainLayout, panel.isKey, let editor = window.firstResponder as? NSTextView {
            editor.insertText("line one", replacementRange: NSRange(location: NSNotFound, length: 0))
            await postKey(36, "\r", modifiers: [.shift], to: window)
            check("Shift-Return starts a new line", state.draft == "line one\n" && state.phase == .idle, state.draft.debugDescription)
            state.draft = ""
            await snooze(0.2)
        } else {
            skip("Shift-Return starts a new line", "needs a plain keyboard layout and the keyboard")
        }

        // Esc and ⌘W put the bar away.
        if !panel.isKey { state.showPanel(focus: true); await snooze(0.3) }
        await postKey(53, "\u{1B}", to: window)
        check("Esc hides the bar", !panel.isVisible)
        state.showPanel(focus: true)
        _ = await waitUntil(0.5) { panel.isVisible && panel.isKey }
        check("it comes back with the keyboard", panel.isVisible && panel.isKey,
              otherwise: "visible \(panel.isVisible), keyboard \(panel.isKey)")
        if let key = KeyboardLayout.key(for: "w", commandHeld: true) {
            await postKey(key.keyCode, "w", modifiers: [.command], to: window)
            check("⌘W hides the bar", !panel.isVisible)
        }
        state.showPanel(focus: true)
        await snooze(0.3)

        // The header: dragging by its empty part, and its buttons.
        if let content = window.contentView {
            let blank = CGPoint(x: 150, y: window.frame.height - 22)
            let hit = content.hitTest(blank)
            check("the top of the bar can be grabbed to move it", hit is DragHandleView, otherwise: "a click there reaches \(String(describing: hit))")
            let pill = CGPoint(x: PanelMetrics.width - 150, y: window.frame.height - 22)
            check("buttons in the header are not swallowed by the drag area", !(content.hitTest(pill) is DragHandleView)
                  || content.hitTest(CGPoint(x: PanelMetrics.width - 24, y: window.frame.height - 22)) != nil)

            await postClick(at: blank, in: window)
            check("a plain click there does not count as moving the bar",
                  harness.defaults.string(forKey: PanelController.homeKey) == nil)

            let closeButton = CGPoint(x: PanelMetrics.width - 26, y: window.frame.height - 22)
            await postClick(at: closeButton, in: window)
            check("the close button hides the bar on the first click", !panel.isVisible)
            state.showPanel(focus: true)
            await snooze(0.3)
        }

        // The shortcut: a tap closes and opens the bar.
        state.hotKeyDown()
        state.hotKeyUp()
        check("a tap on the shortcut closes the open bar", !panel.isVisible)
        state.hotKeyDown()
        state.hotKeyUp()
        _ = await waitUntil(0.5) { panel.isVisible && panel.isKey }
        check("another tap opens it, with the keyboard", panel.isVisible && panel.isKey,
              otherwise: "visible \(panel.isVisible), keyboard \(panel.isKey)")

        await testMoving(harness, visible: visible)

        // Clicks pass through while Claude clicks.
        panel.setClickThrough(true)
        let passes = window.ignoresMouseEvents
        panel.setClickThrough(false)
        check("the bar can let clicks pass through it", passes && !window.ignoresMouseEvents)

        // Settings stick.
        state.mode = .guide
        check("the chosen mode is remembered", harness.defaults.string(forKey: "mode") == "guide")
        state.mode = .act

        // The checklist, opened by hand, closes with the bar.
        state.showSetup()
        await snooze(0.3)
        check("the checklist can be opened by hand", state.showsChecklist && panel.isVisible)
        state.hidePanel()
        check("and is put away with the bar", !state.showsChecklist)
        state.showSetup()
        await snooze(0.3)
        state.hotKeyDown()
        state.hotKeyUp()
        check("a tap on the shortcut puts the checklist away as well", !state.showsChecklist && !panel.isVisible)
        state.showSetup()
        await snooze(0.3)
        state.finishSetup()
        await snooze(0.4)
        check("its Done button leads to the text field", !state.showsChecklist && panel.isVisible && panel.isKey)

        await testEscape(harness)

        // Opening the app.
        state.hidePanel()
        state.presentAtLaunch(openedAtLogin: true, afterRestart: false)
        await snooze(0.8)
        check("opened at login with everything set up, it stays out of the way", !panel.isVisible)
        state.presentAtLaunch(openedAtLogin: false, afterRestart: false)
        _ = await waitUntil(2) { panel.isVisible && panel.isKey }
        check("opened by hand, it shows the bar, ready to type in", panel.isVisible && panel.isKey && !state.showsChecklist)

        // Command-N.
        if let key = KeyboardLayout.key(for: "n", commandHeld: true) {
            let hadRows = !state.items.isEmpty
            state.draft = "Not sent yet"
            await postKey(key.keyCode, "n", modifiers: [.command], to: window)
            check("⌘N starts a new conversation", hadRows && state.items.isEmpty)
            check("and leaves what is being written alone", state.draft == "Not sent yet", state.draft)
            state.draft = ""
        }
        // Command-comma, as the menus show beside Settings….
        if let key = KeyboardLayout.key(for: ",", commandHeld: true), !key.needsShift {
            var opened = 0
            let openSettings = state.openSettings
            state.openSettings = { opened += 1 }
            await postKey(key.keyCode, ",", modifiers: [.command], to: window)
            check("⌘, opens Settings", opened == 1)
            state.openSettings = openSettings
        } else {
            skip("⌘, opens Settings", "needs a keyboard layout with a comma key")
        }
        func letter(_ characters: String, _ plain: String) -> String {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: plain, isARepeat: false, keyCode: 9)
                .map(AppState.shortcutLetter) ?? "no event"
        }
        check("⌘V works on keyboards without a V", [letter("v", "v"), letter("v", "ω"), letter("V", "V"), letter("м", "м")] == ["v", "v", "v", ""],
              otherwise: "\([letter("v", "v"), letter("v", "ω"), letter("V", "V"), letter("м", "м")])")
        // Dvorak – QWERTY ⌘: with Command held, the keys are those of QWERTY.
        check("on layouts whose Command keys differ, what Command makes of a key counts",
              letter("w", ",") == "w" && letter(",", "w") == "", otherwise: "\(letter("w", ",")) \(letter(",", "w"))")
        func character(_ characters: String, _ plain: String) -> String {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: plain, isARepeat: false, keyCode: 43)
                .map(AppState.shortcutCharacter) ?? "no event"
        }
        check("⌘, is found the same way", [character(",", ","), character(",", "б"), character(",", "w"), character("w", ",")] == [",", ",", ",", "w"],
              otherwise: "\([character(",", ","), character(",", "б"), character(",", "w"), character("w", ",")])")
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        await testUpdateWithOpenChat(state)
    }

    /// Esc in the bar does one thing at a time.
    private func testEscape(_ harness: TestHarness) async {
        let state = harness.state
        let panel = harness.panel
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        await turn(harness, "Circle", [["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]]], mode: .guide)
        state.router.mappingForTesting = nil
        state.mode = .guide
        let hadCircle = state.hasHighlights && state.offersNextStep
        state.showPanel(focus: true)
        await snooze(0.3)
        await postKey(53, "\u{1B}", to: panel.window)
        check("Esc puts circles away first", hadCircle && !state.hasHighlights && !state.offersNextStep && panel.isVisible)
        await postKey(53, "\u{1B}", to: panel.window)
        check("and then the bar", !panel.isVisible)
        state.mode = .act
        state.showPanel(focus: true)
        await snooze(0.3)

        guard SafeMode.isOn else { return }
        state.draft = "Keep this"
        state.toggleVoice()
        _ = await waitUntil(2) { state.voiceState == .listening }
        state.speech.rehearse(hearing: "something else")
        await postKey(53, "\u{1B}", to: panel.window)
        check("while listening, Esc only stops that and brings back what was typed",
              state.voiceState == .off && state.draft == "Keep this" && panel.isVisible, "\(state.voiceState), \(state.draft)")
        check("and typing can go on at once", await canType(in: panel), otherwise: "\(String(describing: panel.window.firstResponder))")
        state.draft = ""
        state.hotKeyDown()
        _ = await waitUntil(2) { state.voiceState == .listening }
        await postKey(53, "\u{1B}", modifiers: [.control, .shift], to: panel.window)
        check("also while the shortcut is still held down", state.voiceState == .off && panel.isVisible, "\(state.voiceState)")
        state.hotKeyUp()

        // The keyboard is with nobody: Wingsuit is the active app, and the bar does not take keys while Claude works.
        var working = state.send(TestHarness.request("Work", [["sleep": 20]]), mode: .act)
        await snooze(0.3)
        let claudes = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)
        claudes?.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
        if let claudes, let event = NSEvent(cgEvent: claudes) { NSApp.postEvent(event, atStart: false) } else { working = false }
        await snooze(0.3)
        check("Claude does not stop itself by pressing Esc", working && state.phase == .working)
        await postKey(53, "\u{1B}", modifiers: [.shift], to: nil)
        _ = await waitUntil(3) { state.phase == .idle }
        check("Esc stops Claude even if no window has the keyboard", working && harness.kinds.last == .note("Stopped."), harness.summary())

        // From the Settings window too, but not while a new shortcut is being recorded there.
        let settings = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable],
                                      backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        state.hidePanel()
        working = state.send(TestHarness.request("Work", [["sleep": 20]]), mode: .act)
        await snooze(0.3)
        state.setHotKeyAside(true)
        await postKey(53, "\u{1B}", to: settings)
        check("while a new shortcut is being recorded, Esc is left to that", working && state.phase == .working)
        state.setHotKeyAside(false)
        await postKey(53, "\u{1B}", to: settings)
        _ = await waitUntil(3) { state.phase == .idle }
        check("otherwise Esc in Settings stops Claude too", working && harness.kinds.last == .note("Stopped."), harness.summary())
        settings.close()

        // macOS gives keys from other apps only to those who start listening once they are allowed to.
        let times = state.timesListenedForEscape
        state.setup.override?.canControl = false
        state.setup.refreshPermissions()
        state.setup.override?.canControl = true
        state.setup.refreshPermissions()
        state.setup.refreshPermissions()
        check("the app starts to listen for Esc again whenever Accessibility changes", state.timesListenedForEscape == times + 2,
              "\(state.timesListenedForEscape - times) times")
        state.finishSetup()
        await snooze(0.3)
    }

    /// Moving the bar by hand, and out of the way of circles.
    private func testMoving(_ harness: TestHarness, visible: CGRect) async {
        let state = harness.state
        let panel = harness.panel
        let window = panel.window
        let home = window.frame
        let pointer = CGPoint(x: visible.midX, y: visible.midY)
        func topLeft(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.minX, y: frame.maxY) }
        func drag(to corner: CGPoint) {
            panel.userDragged(to: corner, pointer: pointer)
            panel.userFinishedDragging()
        }

        panel.userDragged(to: CGPoint(x: -5000, y: -5000), pointer: pointer)
        let cornered = window.frame
        check("it cannot be dragged off the screen",
              abs(cornered.minX - (visible.minX + BarPlacement.margin)) < 0.5 && abs(cornered.minY - (visible.minY + BarPlacement.margin)) < 0.5,
              "\(cornered.origin)")
        drag(to: CGPoint(x: home.minX + 60, y: visible.maxY - 100))
        let moved = window.frame
        panel.hide()
        panel.show(focus: false)
        check("it reopens where it was left", window.frame == moved && abs(moved.minX - home.minX - 60) < 0.5
              && abs(moved.maxY - (visible.maxY - 100)) < 0.5, "\(moved)")
        let nextLaunch = PanelController(defaults: harness.defaults)
        nextLaunch.setContentHeight(moved.height)
        check("and also the next time the app is opened", nextLaunch.window.frame == moved, "\(nextLaunch.window.frame)")

        state.draft = Array(repeating: "A long request that wraps on to several lines so the field has to grow.", count: 3)
            .joined(separator: " ")
        _ = await waitUntil(2) { window.frame.height > moved.height + 20 }
        check("near the top of the screen it grows downward", window.frame.height > moved.height + 20
              && abs(window.frame.maxY - moved.maxY) < 0.5, "top edge \(moved.maxY) → \(window.frame.maxY)")
        state.draft = ""
        _ = await waitUntil(2) { abs(window.frame.height - moved.height) < 0.5 }

        // Circles.
        let area = window.frame.insetBy(dx: 100, dy: 10)
        panel.avoid([area])
        check("it steps aside for circles", panel.isAside && !window.frame.intersects(area) && visible.contains(window.frame),
              "\(window.frame)")
        panel.avoid([])
        check("and goes back when they are gone", !panel.isAside && window.frame == moved)
        panel.avoid([area])
        drag(to: CGPoint(x: visible.minX + 40, y: visible.midY))
        let chosen = window.frame
        check("moved by hand while circles are showing, it stays where it was put", !panel.isAside
              && abs(chosen.minX - visible.minX - 40) < 0.5 && abs(chosen.maxY - visible.midY) < 0.5, "\(chosen)")
        panel.avoid([])
        check("and that is its place from then on", window.frame == chosen)

        drag(to: topLeft(home))
        check("it can be put back", window.frame == home, "\(window.frame) vs \(home)")
    }

    // MARK: - Whole requests

    func testFlows() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        // Let any restart from the previous group finish.
        await snooze(1.0)

        // 1. A plain answer.
        let launchesAtStart = harness.launches.count
        let ok = await turn(harness, "Say hello", [["say": "Hello there"]])
        check("a request is answered", ok && harness.lastAssistantText == "Hello there", harness.summary())
        check("the answer is shown once", harness.kinds.filter { $0 == .assistant("Hello there") }.count == 1)
        check("the model's real name is shown", state.resolvedModel == "claude-sonnet-5-5" && state.modelTitle == "Auto · Sonnet 5.5",
              "\(state.resolvedModel ?? "none") → \(state.modelTitle)")
        check("Claude Code's own list of models has arrived and is kept", state.listedModels.count == 4
              && harness.defaults.data(forKey: "listedModels") != nil, "\(state.listedModels.map(\.value))")
        check("Claude Code was started ahead of time, once", harness.launches.count == launchesAtStart && launchesAtStart >= 1,
              "\(harness.launches.count) starts")
        // Auto, the default, starts it on the stronger of its two models, by its family's name.
        let expected = ClaudeLaunch.arguments(ClaudeLaunchOptions(model: AutoModels.fallback.full, effort: .standard,
                                                                  mcpConfigPath: AppPaths.mcpConfigFile.path,
                                                                  systemPrompt: Prompts.system(webLookups: true), webLookups: true))
        let lastLaunch = harness.launches.count - 1
        check("it was started with exactly the intended settings", harness.launchArguments(lastLaunch) == expected,
              otherwise: harness.launchArguments(lastLaunch).prefix(12).joined(separator: " "))
        if let launch = harness.launches.last {
            let keys = (launch["env"]?.arrayValue ?? []).compactMap(\.stringValue)
            let stray = keys.filter { ClaudeLaunch.removesFromEnvironment($0) && ClaudeLaunch.environment[$0] == nil }
            check("it was handed no stray account settings", stray.isEmpty, otherwise: stray.joined(separator: ", "))
            let directory = URL(fileURLWithPath: launch["cwd"]?.stringValue ?? "/").resolvingSymlinksInPath().path
            check("it runs in the app's own empty folder",
                  directory == AppPaths.sessionDirectory.resolvingSymlinksInPath().path, directory)
        }
        let permissions = (try? FileManager.default.attributesOfItem(atPath: AppPaths.mcpConfigFile.path))?[.posixPermissions] as? Int
        check("the tool settings file is readable by you alone", permissions == 0o600, String(permissions ?? 0, radix: 8))

        // 2. An answer that only arrives with the closing message.
        await turn(harness, "Closing text only", [["result": "Only the closing text"]])
        check("an answer that comes only at the end is still shown", harness.lastAssistantText == "Only the closing text", harness.summary())

        // 3. Asking for the user's OK.
        var sent = state.send(TestHarness.request("Send it", [
            ["tool": "request_approval", "args": ["action": "Send the email to Dana"], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        check("Claude's request for your OK is shown", sent && state.approval?.action == "Send the email to Dana"
              && state.statusLine == "Waiting for your OK…" && panel.isVisible, state.statusLine)
        check("the screen edge glows while Claude is in control", state.overlay.model.showsControlGlow)
        state.answerApproval(true, event: nil)
        check("a click in the very moment the question appears does not allow anything", state.approval != nil && state.phase == .working)
        _ = await waitUntil(2) { state.approvalCanBeAllowed }
        // A click made by Claude itself must not count as your answer.
        let forged = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)
        forged?.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
        if let forged, let forgedEvent = NSEvent(cgEvent: forged) {
            state.answerApproval(true, event: forgedEvent)
            await snooze(0.2)
            check("a click made by Claude cannot answer for you", state.approval != nil && state.phase == .working)
        }
        // VoiceOver presses a button without a click. The latest event is then any other one.
        let other = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.window.windowNumber,
                                       context: nil, subtype: 0, data1: 0, data2: 0)
        state.answerApproval(true, event: other)
        _ = await waitUntil(5) { state.phase == .idle }
        check("allowing it tells Claude to go ahead", (harness.lastAssistantText ?? "")
              .hasPrefix("RESULT APPROVED. The user allowed exactly this: “Send the email to Dana”."), harness.summary())
        check("the conversation shows what was allowed, once",
              harness.kinds.filter { $0 == .approval(action: "Send the email to Dana", answer: .allowed) }.count == 1
                  && !harness.kinds.contains { if case .action = $0 { return true } else { return false } }, harness.summary())
        check("afterwards the glow is gone and the bar is back to normal",
              !state.overlay.model.showsControlGlow && state.approval == nil && state.statusLine.isEmpty && panel.window.allowsKeyStatus)

        sent = state.send(TestHarness.request("Delete it", [
            ["tool": "request_approval", "args": ["action": "Delete the file"], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        state.answerApproval(false, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        check("refusing it tells Claude not to", sent && (harness.lastAssistantText ?? "").hasPrefix("RESULT DENIED."), harness.summary())
        check("and the conversation shows that too", harness.kinds.contains(.approval(action: "Delete the file", answer: .denied)))

        sent = state.send(TestHarness.request("Ask me later", [
            ["tool": "request_approval", "args": ["action": "Restart the Mac"], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        state.resolveApproval(.noAnswer)    // what happens after five minutes
        _ = await waitUntil(5) { state.phase == .idle }
        check("without an answer it is not done, and Claude is told why", sent
              && (harness.lastAssistantText ?? "").hasPrefix("RESULT NO ANSWER.")
              && harness.kinds.contains(.approval(action: "Restart the Mac", answer: .noAnswer)), harness.summary())
        await testAnsweringByClick(harness)
        await testActionsSentWithQuestions(harness)
        await testAskLevels(harness)

        // The checklist must not take the place of Stop, or of a question.
        sent = state.send(TestHarness.request("Ask", [["tool": "request_approval", "args": ["action": "Do it"]], ["say": "Fine"]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        state.setup.override?.canSeeScreen = false
        state.setup.refreshPermissions()
        check("a permission that is taken away does not hide what Claude is doing", sent && !state.setup.isReady && !state.showsChecklist)
        state.answerApproval(false, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        check("the checklist comes up afterwards", state.showsChecklist)
        state.setup.override?.canSeeScreen = true
        state.setup.refreshPermissions()
        state.finishSetup()

        sent = state.send(TestHarness.request("Ask", [["tool": "request_approval", "args": ["action": "Do it"]], ["say": "Fine"]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        for canSeeScreen in [false, true] {
            state.setup.override?.canSeeScreen = canSeeScreen
            state.showPanel(focus: false)    // looks at the permissions
        }
        state.answerApproval(false, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        check("a permission that comes back while Claude works does not cover the answer",
              sent && state.setup.isReady && !state.showsChecklist && harness.lastAssistantText == "Fine", harness.summary())

        // 4. Stop while Claude waits for an answer.
        let launchesBeforeStops = harness.launches.count
        sent = state.send(TestHarness.request("Pay", [
            ["tool": "request_approval", "args": ["action": "Pay the invoice"], "echo": true], ["say": "Paid"],
        ]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        state.stop()
        check("Stop withdraws the question at once", state.approval == nil && state.phase != .working)
        var stopped = await waitUntil(3) { state.phase == .idle }
        check("Stop ends the request", sent && stopped && harness.kinds.last == .note("Stopped."), harness.summary())
        check("nothing Claude says after Stop is shown", !harness.kinds.contains(.assistant("Paid")))
        check("a question that was withdrawn leaves no answer behind",
              !harness.kinds.contains { if case .approval("Pay the invoice", _) = $0 { return true } else { return false } }, harness.summary())

        let waiting = TranscriptItem.Kind.action(title: "Waiting a moment", symbol: "hourglass", state: .running)
        sent = state.send(TestHarness.request("Wait", [["tool": "wait", "args": ["seconds": 10]], ["say": "Waited"]]), mode: .act)
        _ = await waitUntil(5) { harness.kinds.last == waiting }
        await snooze(0.2)
        let stoppedAt = Date()
        state.stop()
        stopped = await waitUntil(3) { state.phase == .idle }
        check("Stop cuts short a step that is under way, and marks it stopped, not failed",
              sent && stopped && Date().timeIntervalSince(stoppedAt) < 1.5 && !harness.kinds.contains(.assistant("Waited"))
                  && harness.kinds.contains(.action(title: "Waiting a moment", symbol: "hourglass", state: .stopped)), harness.summary())

        // 5. Stop during a long step; a second request is refused meanwhile.
        sent = state.send(TestHarness.request("Long job", [["say": "Working on it"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working on it" }
        let rowsBefore = state.items.count
        check("a second request is refused while one is running",
              !state.send("Another one", mode: .act) && state.items.count == rowsBefore)
        state.setModel("haiku")
        check("the model cannot be changed mid-request", state.modelID == ModelCatalog.defaultID)
        let pressed = Date()
        state.stop()
        stopped = await waitUntil(3) { state.phase == .idle }
        check("Stop ends a long step promptly", stopped && harness.kinds.last == .note("Stopped.") && Date().timeIntervalSince(pressed) < 2,
              String(format: "%.2f s; %@", Date().timeIntervalSince(pressed), harness.summary()))
        await turn(harness, "Still there?", [["say": "Still here"]])
        check("the same conversation carries on after a Stop",
              harness.lastAssistantText == "Still here" && harness.launches.count == launchesBeforeStops && harness.dividerCount == 0,
              "\(harness.launches.count - launchesBeforeStops) restarts, \(harness.dividerCount) dividers")

        // 6. Stop before the request has even left.
        let receivedBefore = harness.received.count
        sent = state.send(TestHarness.request("Never mind", [["say": "This must not appear"]]), mode: .act)
        state.stop()
        check("Stop right after Send ends at once", sent && state.phase == .idle && harness.kinds.last == .note("Stopped."))
        await snooze(0.6)
        check("and the request never reaches Claude", harness.received.count == receivedBefore
              && !harness.kinds.contains(.assistant("This must not appear")))

        // 7. "Show me how" may look and point, never operate.
        sent = state.send(TestHarness.request("Show me", [
            ["tool": "click", "args": ["x": 10, "y": 10], "echo": true], ["sleep": 0.4],
        ]), mode: .guide)
        _ = await waitUntil(5) { (harness.lastAssistantText ?? "").hasPrefix("RESULT") }
        check("in Show me how, a click is refused", (harness.lastAssistantText ?? "").contains("Show me how"), harness.summary())
        check("in Show me how, the screen edge does not glow", !state.overlay.model.showsControlGlow)
        _ = await waitUntil(5) { state.phase == .idle }
        check("the refused step is marked as not done",
              harness.kinds.contains(.action(title: "Clicking", symbol: "cursorarrow.click", state: .failed)))

        if SafeMode.isOn {
            await turn(harness, "Click", [["tool": "click", "args": ["x": 10, "y": 10], "echo": true]])
            check("without Accessibility, a click is refused and Claude is told why",
                  (harness.lastAssistantText ?? "").contains("not allowed to control"), harness.summary())
            await turn(harness, "Look", [["tool": "screenshot", "echo": true]])
            check("without Screen Recording, looking is refused and Claude is told why",
                  (harness.lastAssistantText ?? "").contains("not allowed to see the screen"), harness.summary())
        }
        await turn(harness, "Click blind", [["tool": "highlight", "args": ["items": [["x": 5, "y": 5, "label": "x"]]], "echo": true]], mode: .guide)
        check("coordinates are refused until Claude has looked at the screen",
              (harness.lastAssistantText ?? "").contains("Take a screenshot first"), harness.summary())

        // 8. The bar can be closed while Claude works.
        sent = state.send(TestHarness.request("Get ready", [["sleep": 0.8], ["say": "Ready"]]), mode: .act)
        state.hidePanel()
        let hidden = !panel.isVisible && state.phase == .working
        _ = await waitUntil(5) { state.phase == .idle }
        check("closed while Claude works, the bar comes back with the answer", sent && hidden && panel.isVisible
              && harness.lastAssistantText == "Ready", harness.summary())

        // 9. The rules Claude Code itself asks about.
        await turn(harness, "Permissions", [
            ["permission": "mcp__wingsuit__click"], ["permission": "Bash"], ["unsupported": "hook_callback"],
        ])
        let said = harness.kinds.suffix(3)
        check("Wingsuit's own tools are allowed when Claude Code asks",
              said.contains(.assistant("PERMISSION allow")), harness.summary())
        check("any other tool is refused when Claude Code asks", said.contains(.assistant("PERMISSION deny")))
        check("questions the app does not understand get a clear no", said.contains(.assistant("UNSUPPORTED error")))

        // 10. Noise and size.
        await turn(harness, "Noise", [
            ["raw": "this is not json"], ["raw": "{\"type\":\"mystery\",\"x\":1}"], ["raw": "[1,2,3]"],
            ["tool": "clear_highlights", "pad": 2_500_000], ["say": "B", "times": 30_000],
        ], timeout: 30)
        check("stray output is ignored and very long lines are read whole",
              harness.lastAssistantText?.count == 30_000
                  && harness.kinds.contains(.action(title: "Clearing the circles", symbol: "circle.dashed", state: .done)),
              "\(harness.lastAssistantText?.count ?? 0) characters")

        // 11. The step limit, and the transcript's own limit.
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        let finished = await turn(harness, "Loop", [["tool": "clear_highlights", "repeat": 301, "echo": true]], timeout: 90)
        check("a request is cut off after 300 steps", finished && (harness.lastAssistantText ?? "").contains("limit of 300 steps"),
              harness.lastAssistantText?.prefix(80).description ?? harness.summary())
        check("the conversation on screen never grows without bound", state.items.count <= AppState.maximumItems, "\(state.items.count) rows")

        // 12. A tool call outside any request.
        try? FileManager.default.removeItem(at: harness.directory.appendingPathComponent("late.txt"))
        await turn(harness, "Late", [["say": "Done"], ["late": ["tool": "click", "args": ["x": 1, "y": 1]]]])
        _ = await waitUntil(5) { harness.lateToolAnswer != nil }
        check("a tool call made after the request has ended is refused",
              (harness.lateToolAnswer ?? "").contains("No request from the user is in progress"), harness.lateToolAnswer ?? "no answer")
    }

    // MARK: - "Show me how"

    func testCircles() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let screen = Displays.bounds(CGMainDisplayID())
        // A picture exactly as large as the screen, so its pixels are screen points.
        let mapping = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                    displayX: Double(screen.origin.x), displayY: Double(screen.origin.y),
                                    displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        state.router.mappingForTesting = mapping
        defer { state.router.mappingForTesting = nil }
        state.mode = .guide
        if !panel.isVisible { state.showPanel(focus: false) }
        await snooze(0.2)
        let home = panel.window.frame
        let target = Displays.globalPoint(fromAppKit: CGPoint(x: home.midX, y: home.midY))
        let receivedBefore = harness.received.count

        var done = await turn(harness, "Show me where", [
            ["tool": "highlight", "args": ["items": [["x": .double(Double(target.x)), "y": .double(Double(target.y)), "label": "Click here"]]], "echo": true],
            ["say": "Click the circled spot."],
            ["then": [[["say": "All done."]]]],
        ], mode: .guide)
        let circles = state.overlay.model.highlights
        check("a circle is drawn where Claude points",
              done && state.hasHighlights && circles.count == 1 && circles[0].label == "Click here"
                  && abs(circles[0].point.x - target.x) < 1 && abs(circles[0].point.y - target.y) < 1 && circles[0].number == nil,
              "\(circles.map { "\($0.point) \($0.label)" })")
        let covered = state.overlay.highlightAreas()
        check("the bar steps aside so it does not cover the circle",
              !covered.contains { $0.intersects(panel.window.frame) } && panel.window.frame.origin != home.origin,
              "bar \(panel.window.frame), circle \(covered)")

        check("the bar offers to go on", state.offersNextStep && state.clickFinishesStep)

        state.userClicked(atOverlayPoint: CGPoint(x: target.x + 300, y: max(target.y - 300, 5)))
        check("a click elsewhere leaves the circle alone", state.hasHighlights)
        state.userClicked(atOverlayPoint: CGPoint(x: target.x + 8, y: target.y - 6))
        check("clicking the circled spot removes the circle", !state.hasHighlights && state.overlay.model.highlights.isEmpty)
        await snooze(0.3)
        check("the bar does not jump back under the pointer right away", panel.window.frame.origin != home.origin)
        let followed = await waitUntil(5) { harness.kinds.contains(.note("You clicked it. Looking for the next step…")) }
        done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "All done." }
        check("Claude is then asked for the next step by itself", followed && done, harness.summary())
        check("that follow-up is the message Claude was told to expect",
              harness.received.count == receivedBefore + 2 && (harness.received.last ?? "").hasPrefix("[mode: show]")
                  && (harness.received.last ?? "").contains("clicked the spot you circled"),
              otherwise: harness.received.last?.prefix(120).description ?? "nothing")
        check("when Claude says it is finished, no circle is left", !state.hasHighlights && !state.offersNextStep)
        let returned = await waitUntil(3) { panel.window.frame.minX == home.minX && panel.window.frame.minY == home.minY }
        check("and the bar goes back to its place", returned, "\(panel.window.frame.origin) vs \(home.origin)")

        // Several circles are numbered, and never more than six.
        var many: [JSONValue] = []
        for index in 0..<8 {
            many.append(["x": .int(200 + index * 120), "y": 300, "label": .string("Step \(index + 1)")])
        }
        await turn(harness, "Many", [["tool": "highlight", "args": ["items": .array(many)], "echo": true]], mode: .guide)
        let numbered = state.overlay.model.highlights
        check("at most six circles are shown, numbered in order",
              numbered.count == 6 && numbered.map(\.number) == [1, 2, 3, 4, 5, 6]
                  && (harness.lastAssistantText ?? "").contains("6 circles"),
              "\(numbered.count) circles; \(harness.lastAssistantText ?? "")")

        // "Hide circles" removes them without asking Claude anything.
        let beforeHide = harness.received.count
        state.dismissHighlights()
        await snooze(1.3)
        check("Hide circles removes them and asks Claude nothing",
              !state.hasHighlights && harness.received.count == beforeHide && state.phase == .idle)

        // A point outside the picture is refused.
        await turn(harness, "Outside", [
            ["tool": "highlight", "args": ["items": [["x": 99_999, "y": 5, "label": "nowhere"]]], "echo": true],
        ], mode: .guide)
        check("a point outside the screenshot is refused",
              (harness.lastAssistantText ?? "").contains("outside the latest screenshot") && !state.hasHighlights, harness.summary())
        await turn(harness, "Far outside", [
            ["tool": "highlight", "args": ["items": [["x": 1e300, "y": -1e300, "label": "nowhere"]]], "echo": true],
        ], mode: .guide)
        check("so is one that makes no sense at all",
              (harness.lastAssistantText ?? "").contains("outside the latest screenshot") && !state.hasHighlights, harness.summary())

        // The display changed after the screenshot was taken.
        state.router.mappingForTesting = ScreenMapping(imageWidth: 800, imageHeight: 600, displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width) + 200, displayHeight: Double(screen.height))
        await turn(harness, "Other display", [
            ["tool": "highlight", "args": ["items": [["x": 100, "y": 100, "label": "here"]]], "echo": true],
        ], mode: .guide)
        check("coordinates from before the display changed are refused",
              (harness.lastAssistantText ?? "").contains("display has changed") && !state.hasHighlights, harness.summary())
        state.router.mappingForTesting = mapping

        // Circles from one request do not survive into the next.
        await turn(harness, "Circle again", [["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]]], mode: .guide)
        let hadCircle = state.hasHighlights
        await turn(harness, "Something else", [["say": "Sure"]], mode: .act)
        check("a new request clears the old circles", hadCircle && !state.hasHighlights && !state.offersNextStep)

        state.mode = .act
    }

    /// "Show me how", when the step is not simply a click on the circled spot.
    func testStepsThatAreNotClicks() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        defer { state.router.mappingForTesting = nil }
        state.mode = .guide
        let spot = CGPoint(x: 400, y: 300)
        let clickHere: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Click here"]]]]
        let typeHere: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Type here", "click": false]]]]

        // Typing: a click in the field is not the end of the step.
        await turn(harness, "Typing step", [typeHere, ["say": "Type your name, then press Next Step."], ["then": [[["say": "Typed it."]]]]], mode: .guide)
        check("for a step that is not a click, the bar offers Next Step", state.offersNextStep && !state.clickFinishesStep)
        state.userClicked(atOverlayPoint: spot)
        check("a click there leaves the circle alone", state.hasHighlights && state.offersNextStep)
        state.nextStep()
        var done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Typed it." }
        check("Next Step asks Claude to go on", done && (harness.received.last ?? "").contains("pressed Next Step")
              && harness.kinds.contains(.note("Step done. Looking for the next one…")), harness.summary())

        // Quick users click before Claude has finished its sentence.
        var sent = state.send(TestHarness.request("Quick click", [clickHere, ["sleep": 1.2], ["say": "Click the circle."],
                                                                  ["then": [[["say": "That was quick."]]]]]), mode: .guide)
        _ = await waitUntil(5) { state.hasHighlights }
        state.userClicked(atOverlayPoint: spot)
        check("a click while Claude is still talking removes the circle", sent && !state.hasHighlights && state.phase == .working)
        done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "That was quick." }
        check("and counts as soon as Claude has finished", done && (harness.received.last ?? "").contains("clicked the spot you circled"),
              harness.summary())

        // "Do it for me" instead.
        await turn(harness, "Change of mind", [clickHere, ["say": "Click it."]], mode: .guide)
        let received = harness.received.count
        state.mode = .act
        check("after switching to Do it for me, no next step is offered", !state.offersNextStep)
        state.userClicked(atOverlayPoint: spot)
        await snooze(1.4)
        check("and a click asks Claude nothing", !state.hasHighlights && harness.received.count == received && state.phase == .idle)
        state.mode = .guide

        // The next step cannot be fetched.
        await turn(harness, "Bad luck", [clickHere, ["say": "Click it."], ["then": [[["error": "API Error: Connection error."]], [["say": "Second try."]]]]],
                   mode: .guide)
        state.userClicked(atOverlayPoint: spot)
        done = await waitUntil(8) { state.phase == .idle && harness.kinds.last == .problem("Couldn’t reach Claude. Check your internet connection and try again.") }
        check("if fetching the next step fails, it can be tried again", done && state.offersNextStep && state.draft.isEmpty, harness.summary())
        state.nextStep()
        done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Second try." }
        check("and then the task goes on", done, harness.summary())

        // Claude Code has gone in the meantime, and with it what the task was. A new one is
        // started at once, ready for the next request, but it is asked nothing about the task.
        let forgotten = TranscriptItem.Kind.note(AppState.forgottenTaskNote)
        state.automaticRestarts = []
        await turn(harness, "Forgotten", [clickHere, ["say": "Click it."]], mode: .guide)
        var asked = harness.received.count
        var launches = harness.launches.count
        kill(harness.currentPID, SIGKILL)
        var replaced = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        state.userClicked(atOverlayPoint: spot)
        done = await waitUntil(3) { harness.kinds.last == forgotten }
        check("a new Claude Code is not asked to continue what it knows nothing about",
              replaced && done && harness.received.count == asked && state.phase == .idle, harness.summary())
        // The same with Next Step.
        await turn(harness, "Forgotten again", [typeHere, ["say": "Type your name, then press Next Step."]], mode: .guide)
        asked = harness.received.count
        launches = harness.launches.count
        kill(harness.currentPID, SIGKILL)
        replaced = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        let offered = state.offersNextStep
        state.nextStep()
        done = await waitUntil(3) { harness.kinds.last == forgotten }
        check("nor is it asked for the next step",
              replaced && offered && done && harness.received.count == asked && state.phase == .idle, harness.summary())
        // A change in Settings starts another Claude Code just as Next Step is pressed.
        await turn(harness, "Forgotten once more", [typeHere, ["say": "Type your name, then press Next Step."]], mode: .guide)
        asked = harness.received.count
        launches = harness.launches.count
        let effort = state.effort
        state.setEffort(effort == .high ? .medium : .high)
        state.nextStep()
        done = await waitUntil(5) { harness.kinds.last == forgotten && state.phase == .idle }
        replaced = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        check("nor the one started for new settings while Next Step was on its way",
              done && replaced && harness.received.count == asked, harness.summary())
        launches = harness.launches.count
        state.setEffort(effort)
        _ = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }

        // The user starts to talk right after doing the step.
        if SafeMode.isOn {
            await turn(harness, "Interrupted", [clickHere, ["say": "Click it."], ["then": [[["say": "On we go."]]]]], mode: .guide)
            let asked = harness.received.count
            state.userClicked(atOverlayPoint: spot)
            state.toggleVoice()
            _ = await waitUntil(2) { state.voiceState == .listening }
            await snooze(1.3)
            check("Claude does not go on while the user is talking", harness.received.count == asked && state.phase == .idle)
            state.cancelVoice()
            check("the step is not lost if nothing comes of that", state.offersNextStep)
            state.nextStep()
            done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "On we go." }
            check("and Next Step goes on from there", done, harness.summary())

            // A long task, with more pictures than usual.
            state.router.capturer.pictureForTesting = practicePicture()
            await turn(harness, "Long way", [["tool": "screenshot", "repeat": .int(AppState.screenshotsBeforeFreshStart + 1)], clickHere, ["say": "Click it."],
                                            ["then": [[["say": "Still on it."]]]]], mode: .guide, timeout: 60)
            state.router.capturer.pictureForTesting = nil
            let starts = harness.launches.count
            let holder = Int(harness.currentPID)
            state.nextStep()
            done = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Still on it." }
            check("a guided task does not lose its thread after many pictures",
                  done && harness.receivedPIDs.last == holder, harness.summary())
            // Once the task no longer needs it, a fresh Claude Code takes its place at once, also
            // while the user starts to talk.
            state.toggleVoice()
            let talking = await waitUntil(2) { state.voiceState == .listening }
            // (Listening ends by itself after 7 seconds without a word.)
            let freshReady = await waitUntil(5) { harness.launches.count == starts + 1 && state.session.isAlive }
            check("once the task is over, a fresh Claude Code takes the place of the full one, also while the user talks",
                  talking && freshReady && state.voiceState == .listening, "\(harness.launches.count - starts) starts")
            state.cancelVoice()
            await turn(harness, "Something new", [["say": "New"]])
            check("a new request after that starts afresh, without waiting for another start",
                  harness.lastAssistantText == "New" && harness.launches.count == starts + 1
                      && harness.receivedPIDs.last != holder, "\(harness.launches.count - starts) starts")
        }

        // A guide that never ends.
        let limit = AppState.maximumGuideFollowUps
        let endless = JSONValue.array(Array(repeating: [typeHere, ["say": "And another."]], count: limit + 5))
        await turn(harness, "Endless", [typeHere, ["say": "First."], ["then": endless]], mode: .guide)
        let before = harness.received.count
        sent = state.offersNextStep
        while state.offersNextStep, harness.received.count - before <= limit + 1 {
            state.nextStep()
            _ = await waitUntil(5) { state.phase == .idle && (state.offersNextStep || harness.kinds.last == .note("That’s a lot of steps. Ask again to keep going.")) }
        }
        check("a guide stops asking Claude for more after \(limit) steps", sent && harness.received.count - before == limit
              && harness.kinds.last == .note("That’s a lot of steps. Ask again to keep going."), "\(harness.received.count - before) steps")
        state.dismissHighlights()
        await testWatchingSteps(harness)
        state.dismissHighlights()
        state.mode = .act
    }

    /// A plain picture of a screen with a dark bar in one of a few places, so
    /// that each `variant` looks different from the others.
    func plainScreen(variant: Int, caret: Bool = false) -> CGImage? {
        let width = 720
        let height = 450
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 30 + variant * 110, y: 200, width: 90, height: 30))
        // A text caret, as thin as one, away from the box.
        if caret { context.fill(CGRect(x: 600, y: 320, width: 2, height: 24)) }
        return context.makeImage()
    }

    /// In "Show me how", the next step follows by itself once the user has done one.
    func testWatchingSteps(_ harness: TestHarness) async {
        guard SafeMode.isOn else { return }
        let state = harness.state
        let watcher = state.stepWatcher
        let pictures = (0..<6).compactMap { plainScreen(variant: $0) }
        guard check("pictures of a screen can be made", pictures.count == 6) else { return }
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = pictures[0]
        var lastInput = Date.distantPast
        var answers: [StepCheckAnswer] = []
        var asked: [(step: WatchedStep, hadBefore: Bool)] = []
        watcher.secondsSinceInput = { Date().timeIntervalSince(lastInput) }
        watcher.settleSeconds = 0.25
        watcher.secondsBetweenChecks = 0.1
        watcher.pollInterval = 0.05
        state.stepCheckForTesting = { step, before, _ in
            asked.append((step, before != nil))
            await snooze(0.15)
            return answers.isEmpty ? .waiting : answers.removeFirst()
        }
        defer {
            state.stepCheckForTesting = nil
            watcher.secondsSinceInput = { 1e9 }
            watcher.settleSeconds = 1
            watcher.secondsBetweenChecks = 2
            watcher.pollInterval = 0.25
            watcher.maximumChecks = 12
            watcher.maximumFailures = 2
            watcher.laterLooks = [3.0, 8.0]
            state.router.capturer.pictureForTesting = formerPicture
            state.router.mappingForTesting = nil
            state.setAdvancesStepsByItself(true)
        }
        /// The user types, clicks or drags, and the screen shows `picture` from then on.
        func userActs(showing picture: CGImage? = nil) {
            if let picture { state.router.capturer.pictureForTesting = picture }
            lastInput = Date()
        }
        // A conversation of its own: the stand-in for Claude still holds next steps from the tests before.
        state.startNewConversation()
        state.mode = .guide
        let nameBox: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Name", "click": false]]]]

        await turn(harness, "Watch me", [nameBox, ["say": "Type your name in the Name box."],
                                         ["then": [[["say": "Now press Return. [step]"]], [["say": "All done."]]]]], mode: .guide)
        check("after a step is shown, Wingsuit watches for it to be done",
              state.offersNextStep && state.isWatchingStep && watcher.isWatching && state.phase == .idle, harness.summary())
        check("it knows what the step is", watcher.step?.instructions == "Type your name in the Name box."
              && watcher.step?.labels == ["Name"] && watcher.step?.spots.count == 1, "\(String(describing: watcher.step))")
        await snooze(0.4)
        check("nothing is checked while the user does nothing", asked.isEmpty && watcher.timesLooked == 0)

        // The screen changes by itself: no reason to look.
        state.router.capturer.pictureForTesting = pictures[1]
        await snooze(0.5)
        check("a screen that changes by itself is not a reason to ask", asked.isEmpty && watcher.timesLooked == 0)
        state.router.capturer.pictureForTesting = pictures[0]

        // The user does something that leaves the screen as it was.
        userActs()
        var happened = await waitUntil(3) { watcher.timesLooked >= 1 }
        await snooze(0.3)
        check("something done that changes nothing on the screen is looked at, but not asked about",
              happened && asked.isEmpty, "looked \(watcher.timesLooked) times")
        check("those pictures leave the pointer out, which moves without anything being done",
              state.router.capturer.lastAskedForPointer == false)

        // Typing, not finished yet.
        let rowsBefore = state.items.count
        let receivedBefore = harness.received.count
        answers = [.waiting]
        userActs(showing: pictures[1])
        happened = await waitUntil(3) { asked.count == 1 && !state.isCheckingStep }
        check("once the user has done something that changes the screen and paused, the step is checked",
              happened && asked.first?.hadBefore == true && asked.first?.step.instructions == "Type your name in the Name box.",
              "\(asked.count) checks")
        check("not done yet: the step stays, and the watching goes on, without a word in the conversation",
              state.offersNextStep && state.isWatchingStep && state.hasHighlights && state.phase == .idle
                  && harness.received.count == receivedBefore && state.items.count == rowsBefore, harness.summary())

        // While the user keeps going, nothing is asked until they pause.
        lastInput = Date().addingTimeInterval(60)    // "just now", for a whole minute
        state.router.capturer.pictureForTesting = pictures[2]
        await snooze(0.6)
        check("nothing is asked while the user is still busy", asked.count == 1)

        // Done.
        answers = [.done]
        userActs(showing: pictures[2])
        happened = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Now press Return." }
        check("once it is done, the next step follows by itself",
              happened && asked.count == 2 && (harness.received.last ?? "").contains("watched the screen")
                  && harness.kinds.contains(.note("That looks done. Looking for the next step…")), harness.summary())
        check("a step with nothing to circle is watched too, and its mark is not shown",
              state.offersNextStep && state.isWatchingStep && !state.hasHighlights
                  && !harness.kinds.contains { if case .assistant(let text) = $0 { return text.contains("[step]") } else { return false } },
              harness.summary())
        check("the checker is told about it", watcher.step?.instructions == "Now press Return." && watcher.step?.labels == [])

        // Switching it off, and on again.
        state.setAdvancesStepsByItself(false)
        check("with the setting off, nothing is watched, and Next Step is still there", !state.isWatchingStep && state.offersNextStep)
        userActs(showing: pictures[3])
        await snooze(0.5)
        check("and nothing is checked", asked.count == 2)
        state.setAdvancesStepsByItself(true)
        check("switched on again, the step is watched again", state.isWatchingStep)
        state.mode = .act
        check("in Do it for me, nothing is watched", !state.isWatchingStep)
        state.mode = .guide
        check("back in Show me how, the step is watched again", state.isWatchingStep && state.offersNextStep)

        // A check that comes too late is not acted on.
        answers = [.done]
        userActs(showing: pictures[4])
        _ = await waitUntil(3) { state.isCheckingStep }
        let checksBefore = asked.count
        state.nextStep()
        happened = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "All done." }
        await snooze(0.4)
        check("Next Step while a check is going on goes on once, not twice",
              happened && asked.count == checksBefore && harness.received.count - receivedBefore == 2
                  && (harness.received.last ?? "").contains("pressed Next Step"), harness.summary())
        check("at the end of the task nothing more is watched, and Next Step is gone",
              !state.offersNextStep && !state.isWatchingStep && !watcher.isWatching, harness.summary())

        // Giving up, and failures.
        for (answer, reason) in [(StepCheckAnswer.waiting, "checked often enough"), (.failed("Offline"), "checks fail")] {
            await turn(harness, "Again", [nameBox, ["say": "Type your name."]], mode: .guide)
            await snooze(0.3)    // the watcher takes its picture of the step as it was shown
            watcher.maximumChecks = 2
            answers = [answer, answer]
            let start = asked.count
            if case .failed = answer {
                // A check that fails is made again, with nothing new done.
                userActs(showing: pictures[1])
                _ = await waitUntil(5) { asked.count >= start + 2 && !state.isCheckingStep }
            } else {
                for picture in [pictures[1], pictures[3]] {
                    let count = asked.count
                    userActs(showing: picture)
                    _ = await waitUntil(3) { asked.count > count && !state.isCheckingStep }
                }
            }
            check("once the step has been \(reason), it waits for Next Step", asked.count == start + 2
                  && !state.isWatchingStep && state.offersNextStep && state.phase == .idle, "\(asked.count - start) checks")
            state.dismissHighlights()
            watcher.maximumChecks = 12
        }

        // Hiding the circles ends the step, and with it the watching.
        await turn(harness, "Hide", [nameBox, ["say": "Type your name."]], mode: .guide)
        check("a new step is watched", state.isWatchingStep)
        state.dismissHighlights()
        check("Hide Circles stops the watching", !state.isWatchingStep && !watcher.isWatching)

        // The user does the step while Claude is still finishing its turn.
        state.router.capturer.pictureForTesting = pictures[0]
        answers = [.done]
        let checksBeforeEarly = asked.count
        let early = state.send(TestHarness.request("Early", [nameBox, ["say": "Type your name."], ["sleep": 0.8],
                                                             ["then": [[["say": "Next one."]]]]]), mode: .guide)
        _ = await waitUntil(5) { state.hasHighlights }
        await snooze(0.1)    // the picture of the step as it was shown is taken
        userActs(showing: pictures[2])
        happened = await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == "Next one." }
        check("what the user does while Claude is still finishing counts too, against the screen as the step was shown",
              early && happened && asked.count == checksBeforeEarly + 1 && asked.last?.hadBefore == true, harness.summary())

        // What the user does meanwhile that leaves the screen as the step was shown, such as
        // scrolling the chat, is no reason to ask.
        state.router.capturer.pictureForTesting = pictures[0]
        let checksBeforeScroll = asked.count
        let scrolled = state.send(TestHarness.request("Scroll", [nameBox, ["say": "Type your name."], ["sleep": 0.8]]), mode: .guide)
        _ = await waitUntil(5) { state.hasHighlights }
        await snooze(0.1)
        userActs()
        happened = await waitUntil(8) { state.phase == .idle && state.isWatchingStep }
        await snooze(0.6)
        check("what the user does while Claude is still finishing, and changes nothing on the screen, is not asked about",
              scrolled && happened && asked.count == checksBeforeScroll && state.isWatchingStep, "\(asked.count - checksBeforeScroll) checks")
        answers = [.waiting]
        userActs(showing: pictures[2])
        happened = await waitUntil(3) { asked.count > checksBeforeScroll && !state.isCheckingStep }
        check("what they do next is checked against the screen as the step was shown",
              happened && asked.count == checksBeforeScroll + 1 && asked.last?.hadBefore == true, "\(asked.count - checksBeforeScroll) checks")
        state.dismissHighlights()

        // What the user did takes a moment to show, such as an app that opens.
        watcher.laterLooks = [0.8]
        state.router.capturer.pictureForTesting = pictures[0]
        await turn(harness, "Later", [nameBox, ["say": "Open the app."], ["then": [[["say": "It opened."]]]]], mode: .guide)
        await snooze(0.3)
        let checksBeforeLater = asked.count
        let looksBeforeLater = watcher.timesLooked
        answers = [.done]
        userActs()    // nothing shows at first
        _ = await waitUntil(3) { watcher.timesLooked > looksBeforeLater }
        check("at first nothing has changed, so nothing is asked", state.isWatchingStep && asked.count == checksBeforeLater)
        state.router.capturer.pictureForTesting = pictures[3]    // then it does, with nothing more done
        happened = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "It opened." }
        check("a moment later the screen is looked at again, and the step is found done",
              happened && asked.count == checksBeforeLater + 1 && watcher.timesLooked == looksBeforeLater + 2,
              "\(asked.count - checksBeforeLater) checks, \(watcher.timesLooked - looksBeforeLater) looks; \(harness.summary())")

        // Later looks ask only once something has appeared, and do not use up the step's checks.
        if let caret = plainScreen(variant: 0, caret: true) {
            watcher.laterLooks = [0.6, 1.4]
            watcher.maximumChecks = 1
            state.router.capturer.pictureForTesting = pictures[0]
            await turn(harness, "Blink", [nameBox, ["say": "Type your name."]], mode: .guide)
            await snooze(0.3)    // the watcher takes its picture of the step as it was shown
            let checksBeforeBlink = asked.count
            let looksBeforeBlink = watcher.timesLooked
            answers = [.waiting]
            userActs()    // nothing shows at first
            _ = await waitUntil(3) { watcher.timesLooked > looksBeforeBlink }
            state.router.capturer.pictureForTesting = caret    // then only a caret blinks
            happened = await waitUntil(3) { watcher.timesLooked > looksBeforeBlink + 1 }
            check("a later look asks nothing about a caret that blinks",
                  happened && asked.count == checksBeforeBlink && state.isWatchingStep,
                  "\(asked.count - checksBeforeBlink) checks, \(watcher.timesLooked - looksBeforeBlink) looks")
            state.router.capturer.pictureForTesting = pictures[3]    // and then a window appears
            happened = await waitUntil(3) { asked.count > checksBeforeBlink && !state.isCheckingStep }
            check("but once something appears it asks, without using up the step's checks",
                  happened && asked.count == checksBeforeBlink + 1 && state.isWatchingStep && watcher.checksMade == 0,
                  "\(asked.count - checksBeforeBlink) checks, \(watcher.checksMade) counted")
            answers = [.waiting]
            userActs(showing: caret)    // the user does something
            happened = await waitUntil(3) { asked.count > checksBeforeBlink + 1 && !state.isCheckingStep }
            check("a check after something the user did is counted: with one allowed, Next Step is then the way on",
                  happened && asked.count == checksBeforeBlink + 2 && !state.isWatchingStep && state.offersNextStep,
                  "\(asked.count - checksBeforeBlink) checks")
            state.dismissHighlights()
            watcher.maximumChecks = 12
        }
        watcher.laterLooks = [3.0, 8.0]

        // Switched off while a step is shown, and on again later: only what is done from then on counts.
        state.setAdvancesStepsByItself(false)
        state.router.capturer.pictureForTesting = pictures[0]
        await turn(harness, "Off", [nameBox, ["say": "Type your name."]], mode: .guide)
        let checksBeforeOff = asked.count
        check("switched off, a step that is shown is not watched", !state.isWatchingStep && state.offersNextStep)
        userActs()    // such as the click that switches it on
        await snooze(0.3)
        state.setAdvancesStepsByItself(true)
        await snooze(0.5)
        check("switched on later, what was done before does not count", state.isWatchingStep && asked.count == checksBeforeOff,
              "\(asked.count - checksBeforeOff) checks")
        answers = [.waiting]
        userActs(showing: pictures[2])
        happened = await waitUntil(3) { asked.count > checksBeforeOff && !state.isCheckingStep }
        check("and what is done from then on is asked about, with the picture from before it",
              happened && asked.count == checksBeforeOff + 1 && asked.last?.hadBefore == true, "\(asked.count - checksBeforeOff) checks")
        state.dismissHighlights()

        // A picture that cannot be taken is tried again; only two in a row end the watching.
        watcher.laterLooks = []
        watcher.secondsBetweenChecks = 1.0
        state.router.capturer.pictureForTesting = pictures[0]
        await turn(harness, "No picture", [nameBox, ["say": "Type your name."]], mode: .guide)
        await snooze(0.3)    // the watcher takes its picture of the step as it was shown
        let checksBeforeNoPicture = asked.count
        for round in 1...2 {
            state.router.capturer.pictureForTesting = nil
            userActs()
            happened = await waitUntil(3) { watcher.pictureFailures == 1 }
            state.router.capturer.pictureForTesting = pictures[0]
            let retried = await waitUntil(3) { watcher.pictureFailures == 0 }
            check("a picture that cannot be taken now and then is tried again (\(round))",
                  happened && retried && state.isWatchingStep && asked.count == checksBeforeNoPicture)
        }
        state.router.capturer.pictureForTesting = nil
        userActs()
        happened = await waitUntil(5) { !state.isWatchingStep }
        check("two in a row end the watching, and Next Step is the way on",
              happened && state.offersNextStep && asked.count == checksBeforeNoPicture)
        state.router.capturer.pictureForTesting = pictures[0]
        state.dismissHighlights()
        watcher.secondsBetweenChecks = 0.1
        watcher.laterLooks = [3.0, 8.0]

        // Busy: a check waits until Claude is done.
        await turn(harness, "Busy", [nameBox, ["say": "Type your name."]], mode: .guide)
        let checksBeforeBusy = asked.count
        let sentBusy = state.send(TestHarness.request("Something else", [["sleep": 1.0], ["say": "Other answer"]]), mode: .guide)
        userActs(showing: pictures[5])
        await snooze(0.6)
        check("a new request ends the step, and nothing is checked meanwhile",
              sentBusy && !state.isWatchingStep && asked.count == checksBeforeBusy)
        _ = await waitUntil(8) { state.phase == .idle }
    }

    /// "Ask before acting", from Never to Before every action.
    func testAskLevels(_ harness: TestHarness) async {
        guard SafeMode.isOn, let picture = practicePicture() else { return }
        let state = harness.state
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = picture
        var clicks: [Int] = []    // in pixels of the picture
        var keys = 0
        let scale = Displays.bounds(CGMainDisplayID()).width / CGFloat(picture.width)
        state.router.input.recorder = { event in
            if event.type == .leftMouseDown { clicks.append(Int((event.location.x / scale).rounded())) }
            if event.type == .keyDown { keys += 1 }
        }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.input.recorder = nil
            state.setAskLevel(.standard)
        }
        func approvalRows() -> Int {
            harness.kinds.filter { if case .approval = $0 { return true } else { return false } }.count
        }
        check("at first Claude asks only for important things", state.askLevel == .important
              && (harness.received.last ?? "").hasPrefix("[mode: do] [ask: important] [background: if asked] [time: "), harness.received.last ?? "")

        // Never: Claude is told, and a question it asks anyway needs no answer.
        state.setAskLevel(.never)
        let rows = approvalRows()
        var sent = state.send(TestHarness.request("Send it", [
            ["tool": "request_approval", "args": ["action": "Send the message to Sam"], "echo": true],
        ]), mode: .act)
        var done = await waitUntil(5) { state.phase == .idle }
        check("with Never, Claude is told not to ask", sent && done && (harness.received.last ?? "").hasPrefix("[mode: do] [ask: never] [background: if asked] [time: "),
              harness.received.last ?? "")
        check("and a question it asks anyway is allowed without showing a card",
              (harness.lastAssistantText ?? "").hasPrefix("RESULT APPROVED. The user chose in Wingsuit's settings never to be asked first")
                  && state.approval == nil && approvalRows() == rows, harness.summary())

        // Before every action: Wingsuit asks itself, and circles the spot.
        state.setAskLevel(.everyAction)
        let steps: JSONValue = [["tool": "screenshot"], ["tool": "click", "args": ["x": 120, "y": 80], "echo": true]]
        for allowed in [true, false] {
            clicks = []
            sent = state.send(TestHarness.request("Click", steps), mode: .act)
            _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
            let circles = state.overlay.model.highlights.map(\.point)
            let expected = CGPoint(x: 120 * scale, y: 80 * scale)
            check("with Before every action, Wingsuit asks before a click Claude did not ask about, and circles the spot",
                  sent && state.approval?.action == "Click the circled spot" && clicks.isEmpty && circles.count == 1
                      && abs(circles[0].x - expected.x) < 1.5 && abs(circles[0].y - expected.y) < 1.5,
                  "\(state.approval?.action ?? "no question"); circles \(circles)")
            check("and Claude is told which level was chosen", (harness.received.last ?? "").hasPrefix("[mode: do] [ask: every] [background: if asked] [time: "))
            state.answerApproval(allowed, event: nil)
            done = await waitUntil(8) { state.phase == .idle }
            let last = harness.lastAssistantText ?? ""
            if allowed {
                check("allowed, it is done, and the circle goes", done && clicks == [120] && last.hasPrefix("RESULT Clicked.")
                      && !state.overlay.hasHighlights, "clicks \(clicks); \(last)")
            } else {
                check("refused, it is not done, and Claude is told", done && clicks.isEmpty
                      && last.hasPrefix("RESULT DENIED. The user did not allow this: “Click the circled spot”."), "clicks \(clicks); \(last)")
                let lastAction = harness.kinds.last { if case .action = $0 { return true } else { return false } }
                check("and the click is shown as not done, rather than done",
                      lastAction == .action(title: "Clicking", symbol: "cursorarrow.click", state: .stopped), "\(String(describing: lastAction))")
            }
        }

        // Claude's own question covers the next action, and only that one.
        clicks = []
        keys = 0
        sent = state.send(TestHarness.request("Two clicks", [
            ["tool": "screenshot"],
            ["tool": "request_approval", "args": ["action": "Click OK, then Done"]],
            ["tool": "click", "args": ["x": 50, "y": 50]],
            ["tool": "click", "args": ["x": 60, "y": 60]],
            ["tool": "type_text", "args": ["text": "hello"], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
        check("Claude asks in its own words", state.approval?.action == "Click OK, then Done")
        state.answerApproval(true, event: nil)
        _ = await waitUntil(8) { state.approval?.action == "Click the circled spot" && state.approvalCanBeAllowed }
        check("its question covers the next action only", sent && clicks == [50] && state.approval?.action == "Click the circled spot",
              "clicks \(clicks); \(state.approval?.action ?? "no question")")
        state.answerApproval(true, event: nil)
        _ = await waitUntil(8) { state.approval?.action == "Type “hello”" && state.approvalCanBeAllowed }
        check("typing is asked about with the words to be typed, and nothing circled",
              clicks == [50, 60] && keys == 0 && state.approval?.action == "Type “hello”" && !state.overlay.hasHighlights,
              "clicks \(clicks); \(state.approval?.action ?? "no question")")
        state.answerApproval(true, event: nil)
        done = await waitUntil(8) { state.phase == .idle }
        check("and once allowed it is typed", done && keys > 0 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Typed"),
              harness.lastAssistantText ?? "")

        // Nothing is asked about that could only fail.
        clicks = []
        let rowsBeforeBadClick = approvalRows()
        sent = state.send(TestHarness.request("Bad click", [
            ["tool": "screenshot"], ["tool": "click", "args": ["x": 120, "y": 80, "button": "sideways"], "echo": true],
        ]), mode: .act)
        done = await waitUntil(8) { state.phase == .idle }
        check("a step that can't be done is not asked about, and Claude hears what is wrong",
              sent && done && approvalRows() == rowsBeforeBadClick && clicks.isEmpty
                  && (harness.lastAssistantText ?? "").hasPrefix("RESULT button must be left, right or middle."),
              harness.lastAssistantText ?? "")

        // Nor text with characters that apps take for keys, or a key this keyboard does not have.
        keys = 0
        for (arguments, answer) in [
            (["tool": "type_text", "args": ["text": "Sounds good\u{0003}"], "echo": true] as JSONValue,
             "RESULT text contains U+0003, which apps can take for a key."),
            (["tool": "type_text", "args": ["text": "Up\u{F700}"], "echo": true], "RESULT text contains U+F700"),
            (["tool": "press_key", "args": ["keys": "☃"], "echo": true], "RESULT This keyboard has no key for “☃”."),
        ] {
            sent = state.send(TestHarness.request("Keys", [arguments]), mode: .act)
            done = await waitUntil(8) { state.phase == .idle }
            check("not asked about, nor done: \(answer.dropFirst(7).prefix(40))",
                  sent && done && approvalRows() == rowsBeforeBadClick && keys == 0
                      && (harness.lastAssistantText ?? "").hasPrefix(answer), harness.lastAssistantText ?? "")
        }

        // One of Wingsuit's own windows, such as Settings, has the keyboard and can't hand it back.
        let formerHandBack = state.router.handKeyboardBack
        var handedBack = 0
        state.router.handKeyboardBack = { handedBack += 1; return false }
        sent = state.send(TestHarness.request("Type", [
            ["tool": "type_text", "args": ["text": "hello"], "echo": true],
        ]), mode: .act)
        done = await waitUntil(8) { state.phase == .idle }
        state.router.handKeyboardBack = formerHandBack
        check("keys are neither asked about nor pressed while a Wingsuit window keeps the keyboard",
              sent && done && handedBack == 1 && keys == 0 && approvalRows() == rowsBeforeBadClick
                  && (harness.lastAssistantText ?? "").hasPrefix("RESULT Not done: one of Wingsuit's own windows"),
              harness.lastAssistantText ?? "")

        // While the user decides, another app comes to the front: the keys are not pressed there.
        keys = 0
        sent = state.send(TestHarness.request("Type", [
            ["tool": "type_text", "args": ["text": "hello\nthere", "press_enter": true], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
        check("the question says where Return is pressed",
              state.approval?.action == "Type “hello ⏎ there”, pressing Return at ⏎, then press Return", state.approval?.action ?? "no question")
        let formerFocus = state.router.keyboardFocus
        state.router.keyboardFocus = { KeyboardFocus(app: 4242, clicks: 0) }
        state.answerApproval(true, event: nil)
        done = await waitUntil(8) { state.phase == .idle }
        state.router.keyboardFocus = formerFocus
        check("if another app came to the front meanwhile, nothing is typed, and Claude is told",
              sent && done && keys == 0 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Not done: while the user was deciding"),
              harness.lastAssistantText ?? "")

        // A click while deciding: the one on Allow is no reason not to type, one somewhere else is,
        // even when the pointer is back on the chat by the time Allow is clicked.
        let mouse = state.router.input.mouse
        for clickedElsewhere in [false, true] {
            keys = 0
            sent = state.send(TestHarness.request("Type", [
                ["tool": "type_text", "args": ["text": "hello"], "echo": true],
            ]), mode: .act)
            _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
            if clickedElsewhere { mouse.pressed(.elsewhere(window: nil)) }    // in another text field, say
            await snooze(0.7)
            mouse.pressed(.chat)    // on Allow
            state.answerApproval(true, event: nil)
            done = await waitUntil(8) { state.phase == .idle }
            let result = harness.lastAssistantText ?? ""
            if clickedElsewhere {
                check("after a click somewhere else while deciding, nothing is typed, though Allow was clicked on the chat",
                      sent && done && keys == 0 && result.hasPrefix("RESULT Not done: while the user was deciding"), result)
            } else {
                check("the click on Allow itself is no reason not to type",
                      sent && done && keys > 0 && result.hasPrefix("RESULT Typed"), result)
            }
        }

        // Changed while Claude works: Wingsuit's own part applies at once, and Settings says what applies when.
        state.setAskLevel(.important)
        clicks = []
        sent = state.send(TestHarness.request("Slow click", [
            ["tool": "screenshot"], ["sleep": 1.0], ["tool": "click", "args": ["x": 120, "y": 80], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working }
        check("nothing is noted while the level is the one Claude was told", state.askLevelNote == nil)
        state.setAskLevel(.changes)
        check("a level that Claude itself goes by is noted as being for the next request",
              state.askLevelNote == "Claude goes by this from your next request.", state.askLevelNote ?? "no note")
        state.setAskLevel(.everyAction)
        check("Before every action is noted as applying already",
              state.askLevelNote == "Already for what Claude is doing now.", state.askLevelNote ?? "no note")
        _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
        check("and Wingsuit asks before the click", sent && state.approval?.action == "Click the circled spot" && clicks.isEmpty,
              state.approval?.action ?? "no question")
        if let circle = state.overlay.model.highlights.first?.point {
            state.userClicked(atOverlayPoint: CGPoint(x: circle.x + 4, y: circle.y + 4))
        }
        check("a click near the circled spot while the question is open leaves the circle there",
              state.overlay.hasHighlights && state.approval != nil)
        state.answerApproval(true, event: nil)
        done = await waitUntil(8) { state.phase == .idle }
        check("allowed, it is clicked", done && clicks == [120], "clicks \(clicks)")
        check("once Claude is done, nothing is noted", state.askLevelNote == nil)

        // Sent with Before every action, Claude leaves the asking to Wingsuit. Lowered meanwhile to
        // anything but Never, Wingsuit goes on asking until the request is done.
        clicks = []
        sent = state.send(TestHarness.request("Slow click", [
            ["tool": "screenshot"], ["sleep": 1.0], ["tool": "click", "args": ["x": 120, "y": 80], "echo": true],
        ]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working }
        state.setAskLevel(.changes)
        check("lowered from Before every action, Settings says Wingsuit still asks until the request is done",
              state.askLevelNote == "From your next request. Until then, Wingsuit still asks before every action.",
              state.askLevelNote ?? "no note")
        _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
        check("and Wingsuit still asks before the click", sent && state.approval?.action == "Click the circled spot" && clicks.isEmpty,
              state.approval?.action ?? "no question")
        state.answerApproval(true, event: nil)
        done = await waitUntil(8) { state.phase == .idle }
        check("allowed, that is clicked too", done && clicks == [120], "clicks \(clicks)")

        // For important things: the usual, with no questions from Wingsuit itself.
        state.setAskLevel(.important)
        clicks = []
        sent = state.send(TestHarness.request("Click", steps), mode: .act)
        done = await waitUntil(8) { state.phase == .idle }
        check("with the usual level, actions are not asked about one by one", sent && done && clicks == [120] && state.approval == nil)
    }

    // MARK: - Nobody there

    /// The Mac is locked, or its screen turns off, while Claude works.
    func testPresence() async {
        guard SafeMode.isOn else {
            skip("a locked Mac", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        func post(_ name: Notification.Name) { state.presence.center.post(name: name, object: nil) }

        let news: [(Notification.Name, String)] = [
            (PresenceWatcher.lockedNotification, "Stopped, because your Mac was locked."),
            (NSWorkspace.screensDidSleepNotification, "Stopped, because your screen turned off."),
            (NSWorkspace.willSleepNotification, "Stopped, because your Mac went to sleep."),
            (NSWorkspace.sessionDidResignActiveNotification, "Stopped, because another user logged in."),
        ]
        for (name, note) in news {
            let sent = state.send(TestHarness.request("Work", [["say": "Working"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
            _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
            post(name)
            post(name)    // some of these come in pairs
            let ended = await waitUntil(3) { state.phase == .idle }
            check("Claude ends its work: \(note)", sent && ended && harness.kinds.last == .note(note)
                  && harness.kinds.filter { $0 == .note(note) }.count == 1, harness.summary())
        }
        var rows = state.items.count
        for (name, _) in news { post(name) }
        await snooze(0.2)
        check("nothing is said about it when Claude was not working", state.items.count == rows)

        // Without the news, Claude's next step finds out.
        state.router.absence = { .locked }
        let sent = state.send(TestHarness.request("Work", [["tool": "wait"], ["say": "Went on"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .idle }
        state.router.absence = { PresenceWatcher.current() }
        check("if the news comes late, Claude's next step finds out", sent && harness.kinds.last == .note("Stopped, because your Mac was locked.")
              && !harness.kinds.contains(.assistant("Went on")), harness.summary())

        // A question is withdrawn, and the microphone goes off.
        _ = state.send(TestHarness.request("Ask", [["tool": "request_approval", "args": ["action": "Do it"]]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        post(PresenceWatcher.lockedNotification)
        check("a question is withdrawn", state.approval == nil)
        _ = await waitUntil(5) { state.phase == .idle }
        state.draft = "Typed"
        state.toggleVoice()
        _ = await waitUntil(2) { state.voiceState == .listening }
        state.speech.rehearse(hearing: "something private")
        post(PresenceWatcher.lockedNotification)
        check("nothing listens to the room any more", state.voiceState == .off && !state.speech.isActive && state.draft == "Typed", state.draft)
        state.draft = ""

        // The screen stays on for as long as Claude works, and no longer.
        func keepsScreenOn() -> Bool {
            var all: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess,
                  let table = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
            return (table[NSNumber(value: getpid())] ?? []).contains { ($0["AssertType"] as? String ?? "").contains("DisplaySleep") }
        }
        let before = keepsScreenOn()
        _ = state.send(TestHarness.request("Work", [["sleep": 0.6], ["say": "Done"]]), mode: .act)
        await snooze(0.3)
        let during = keepsScreenOn()
        _ = await waitUntil(5) { state.phase == .idle }
        await snooze(0.1)
        check("the screen does not turn off while Claude works", !before && during && !keepsScreenOn(),
              "before \(before), during \(during), after \(keepsScreenOn())")

        // What macOS says about the login session.
        rows = 0
        let samples: [([String: Any], Absence?)] = [
            (["kCGSSessionOnConsoleKey": true], nil), (["kCGSSessionOnConsoleKey": 1], nil), ([:], nil),
            (["CGSSessionScreenIsLocked": 1, "kCGSSessionOnConsoleKey": 1], .locked), (["CGSSessionScreenIsLocked": false], nil),
            (["kCGSSessionOnConsoleKey": 0], .switchedUser),
        ]
        for (session, expected) in samples where PresenceWatcher.absence(in: session) == expected { rows += 1 }
        check("a locked Mac is told from an unlocked one", rows == samples.count, "\(rows) of \(samples.count)")
    }

    // MARK: - Claude Code going wrong

    func testFailures() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await turn(harness, "To begin with", [["say": "Hello"]])    // so there is a conversation, and a model that worked

        // It crashes with something to say.
        var launches = harness.launches.count
        var dividers = harness.dividerCount
        await turn(harness, "Crash", [["say": "Starting"], ["exit": 3, "stderr": "Something exploded inside"]])
        check("if Claude Code crashes, the request ends with what it said",
              state.phase == .idle && harness.kinds.last == .problem("Something exploded inside"), harness.summary())
        await turn(harness, "After the crash", [["say": "Back again"]])
        check("the next request starts Claude Code afresh",
              harness.lastAssistantText == "Back again" && harness.launches.count == launches + 1,
              "\(harness.launches.count - launches) restarts")
        check("and the bar marks where the new conversation begins", harness.dividerCount == dividers + 1, harness.summary())
        await turn(harness, "Crash, and say why later", [["say": "Starting"], ["exit": 3, "stderr_later": "Something exploded a moment ago"]])
        check("what it said is waited for, should it get through only a moment after Claude Code has gone",
              state.phase == .idle && harness.kinds.last == .problem("Something exploded a moment ago"), harness.summary())
        await turn(harness, "After that crash", [["say": "Here again"]])

        // It crashes without a word.
        await turn(harness, "Vanish", [["exit": 0]])
        check("if Claude Code just disappears, the bar says so",
              harness.kinds.last == .problem("Claude Code stopped unexpectedly. Try again."), harness.summary())

        // It ends by itself between requests.
        launches = harness.launches.count
        dividers = harness.dividerCount
        await turn(harness, "Answer and leave", [["say": "Goodbye"], ["quit": 0]])
        await snooze(1.2)
        check("Claude Code ending by itself between requests is not treated as an error",
              harness.lastAssistantText == "Goodbye" && state.phase == .idle && harness.kinds.last == .assistant("Goodbye"))
        await turn(harness, "Hello again", [["say": "Hello again"]])
        check("the next request simply starts it again",
              harness.lastAssistantText == "Hello again" && harness.launches.count == launches + 2 && harness.dividerCount == dividers + 2,
              "\(harness.launches.count - launches) starts, \(harness.dividerCount - dividers) dividers")

        // It does not listen to Stop.
        launches = harness.launches.count
        var sent = state.send(TestHarness.request("Stuck", [["say": "Stuck"], ["hang": "deaf"]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Stuck" }
        var pressed = Date()
        state.stop()
        var ended = await waitUntil(8) { state.phase == .idle }
        var took = Date().timeIntervalSince(pressed)
        check("a Claude Code that ignores Stop is ended after about three seconds",
              sent && ended && harness.kinds.last == .note("Stopped.") && took > 2.5 && took < 6, String(format: "%.1f s", took))

        sent = state.send(TestHarness.request("Stubborn", [["say": "Stubborn"], ["hang": "ignore-term"]]), mode: .act)
        _ = await waitUntil(8) { harness.lastAssistantText == "Stubborn" }
        pressed = Date()
        state.stop()
        ended = await waitUntil(12) { state.phase == .idle }
        took = Date().timeIntervalSince(pressed)
        check("even one that resists being ended is gone within seconds",
              sent && ended && harness.kinds.last == .note("Stopped.") && took < 9.5, String(format: "%.1f s", took))
        let pids = harness.launches.compactMap { $0["pid"]?.intValue }
        await snooze(0.3)
        let alive = pids.suffix(2).filter { kill(pid_t($0), 0) == 0 }
        check("neither of them is left running", alive.isEmpty, otherwise: "still running: \(alive)")
        await turn(harness, "Recovered", [["say": "Recovered"]])
        check("the app recovers and answers the next request", harness.lastAssistantText == "Recovered" && harness.launches.count == launches + 2,
              "\(harness.launches.count - launches) starts")

        // It gives in to Stop only when it is told to end, and is slow to go.
        launches = harness.launches.count
        sent = state.send(TestHarness.request("Slow goodbye", [["say": "Slow"], ["hang": "slow-goodbye"]]), mode: .act)
        _ = await waitUntil(8) { harness.lastAssistantText == "Slow" }
        let slowOne = Int(harness.currentPID)
        state.stop()
        ended = await waitUntil(12) { state.phase == .idle }
        check("the bar is only ready again once it has really gone", sent && ended && !isRunning(slowOne) && harness.kinds.last == .note("Stopped."),
              harness.summary())
        await turn(harness, "Right after", [["say": "Right after"]])
        check("a request sent right after that is answered, and its last words are not shown",
              harness.lastAssistantText == "Right after" && harness.launches.count == launches + 1
                  && !harness.kinds.contains(.assistant("A last word")), harness.summary())

        // It does not get through to the app's tools.
        harness.setToolsFail(true)
        state.startNewConversation()
        _ = await waitUntil(8) { harness.launches.count == launches + 2 }
        await turn(harness, "Without tools", [["sleep": 0.5], ["say": "I would click on Safari now"]])
        check("without its tools, Claude is not left talking to itself",
              harness.kinds.last == .problem("Claude Code couldn’t reach Wingsuit’s tools. Try again.") && state.draft.hasPrefix("Without tools"),
              harness.summary())
        harness.setToolsFail(false)
        _ = await waitUntil(8) { harness.launches.count == launches + 3 }
        kill(harness.currentPID, SIGKILL)    // it may have started just before
        await snooze(0.6)
        await turn(harness, "With tools", [["tool": "clear_highlights"], ["say": "All there"]])
        check("the next request works again", harness.lastAssistantText == "All there"
              && !harness.kinds.contains(.assistant("I would click on Safari now")), harness.summary())

        // It freezes completely: it neither reads what it is sent nor reacts to anything.
        let frozen = Int(harness.currentPID)
        kill(harness.currentPID, SIGSTOP)
        sent = state.send(String(repeating: "A very long request. ", count: 20_000), mode: .act)
        await snooze(0.1)
        var slowest = 0.0
        for _ in 0..<20 {
            let asked = Date()
            await snooze(0.02)
            slowest = max(slowest, Date().timeIntervalSince(asked))
        }
        check("a frozen Claude Code does not freeze the bar", sent && slowest < 1, String(format: "longest pause %.2f s", slowest))
        pressed = Date()
        state.stop()
        ended = await waitUntil(12) { state.phase == .idle }
        took = Date().timeIntervalSince(pressed)
        check("and Stop still gets rid of it", ended && took < 9.5 && !isRunning(frozen), String(format: "%.1f s", took))
        await turn(harness, "Thawed", [["say": "Thawed"]])
        check("after which everything works again", harness.lastAssistantText == "Thawed", harness.summary())
        launches = harness.launches.count

        // While it tries again by itself, the bar says what is going on.
        sent = state.send(TestHarness.request("Trouble on the way", [
            ["retry": "overloaded", "status": 529], ["sleep": 0.5], ["retry": "unknown"], ["sleep": 0.5],
            ["retry": "rate_limit", "status": 429], ["sleep": 0.5], ["tidying": true], ["sleep": 0.5], ["tidying": false], ["sleep": 0.5],
            ["say": "Got through"],
        ]), mode: .act)
        var seen: [String] = []
        ended = await waitUntil(10) {
            if seen.last != state.statusLine { seen.append(state.statusLine) }
            return state.phase == .idle
        }
        let expected = ["Thinking…", "Claude is busy. Trying again…", "No connection. Trying again…", "Trying again…",
                        "Tidying up a long conversation…", "Thinking…", ""]
        check("while Claude Code tries again, the bar says why", sent && ended && seen == expected, "\(seen)")

        // Errors Claude Code reports.
        await turn(harness, "Limit", [["error": "You've hit your session limit · resets 3pm (America/Toronto)"]])
        if case .problem(let text)? = harness.kinds.last {
            check("a usage limit is explained as one, with the time it resets",
                  text.hasPrefix("You’ve reached your Claude usage limit for now.") && text.contains("resets 3pm"), text)
        } else {
            check("a usage limit is explained as one, with the time it resets", false, harness.summary())
        }
        check("the words of a request that came to nothing are put back", state.draft.hasPrefix("Limit\n"), String(state.draft.prefix(40)))
        await turn(harness, "Offline", [["error": "API Error: Connection error."]])
        check("no internet is explained as such",
              harness.kinds.last == .problem("Couldn’t reach Claude. Check your internet connection and try again."), harness.summary())
        await turn(harness, "Busy", [["error": "API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}"]])
        check("a busy Claude is explained as such",
              harness.kinds.last == .problem("Claude is very busy right now. Wait a minute, then try again."), harness.summary())
        await turn(harness, "Half done", [["tool": "clear_highlights"], ["error": "Something nobody has seen before"]])
        check("any other error is shown in Claude Code's own words",
              harness.kinds.last == .problem("Something nobody has seen before"), harness.summary())
        check("the words are not put back once Claude has done something", state.draft.isEmpty)
        check("after an error the same conversation is still there", harness.launches.count == launches)

        // The conversation no longer fits.
        dividers = harness.dividerCount
        await turn(harness, "Too long", [["error": "Prompt is too long"]])
        _ = await waitUntil(8) { harness.launches.count == launches + 1 }
        check("a conversation that got too long is started afresh", harness.launches.count == launches + 1
              && harness.kinds.last == .problem("This conversation got too long for Claude to carry on. Ask again and Claude starts fresh."),
              harness.summary())
        await turn(harness, "Room again", [["say": "Room again"]])
        check("and the bar marks where it starts over", harness.lastAssistantText == "Room again" && harness.dividerCount == dividers + 1,
              harness.summary())

        // A model that turns out not to work.
        state.setModel("claude-nope-1")
        await turn(harness, "Wrong model", [
            ["error": "There's an issue with the selected model (claude-nope-1). It may not exist or you may not have access to it. Run --model to pick a different model."],
        ])
        check("after a model Claude can't use, the bar goes back to the one that worked",
              state.modelID == ModelCatalog.defaultID && harness.kinds.last
                  == .problem("Claude can’t use Nope 1. It may not exist, or your plan may not include it. You’re back on Auto."),
              harness.summary())
        await turn(harness, "Right model", [["say": "Right model"]])
        let modelArguments = harness.launchArguments(harness.launches.count - 1)
        check("and requests work again", harness.lastAssistantText == "Right model"
              && modelArguments.firstIndex(of: "--model").map { modelArguments[$0 + 1] } == AutoModels.fallback.full, harness.summary())

        // Signed out, then signed in again.
        launches = harness.launches.count
        harness.setSignedOut(true)
        await turn(harness, "While signed out", [["error": "Failed to authenticate: OAuth session expired and could not be refreshed"]])
        check("a signed-out Claude Code is reported in plain words",
              harness.kinds.last == .problem("You’re signed out of Claude. Sign in, then try again."), harness.summary())
        _ = await waitUntil(8) { state.setup.signedIn == false }
        check("the checklist comes back, asking for a sign-in", state.setup.signedIn == false && state.showsChecklist)
        let rows = state.items.count
        check("no request is sent while signed out", !state.send("Hello?", mode: .act) && state.items.count == rows)
        harness.setSignedOut(false)
        let noticed = await recheck(harness) { state.setup.isReady }
        check("signing in is noticed", noticed && state.setup.signedIn == true)
        _ = await waitUntil(2) { state.showsSetupOnRequest }
        check("the checklist says that everything is ready, until Done is pressed", state.showsSetupOnRequest)
        state.finishSetup()
        check("Done puts it away", !state.showsChecklist)
        _ = await waitUntil(8) { harness.launches.count == launches + 1 }
        check("Claude Code is restarted so it picks up the new sign-in", harness.launches.count == launches + 1,
              "\(harness.launches.count - launches) restarts")
        await turn(harness, "Signed in again", [["say": "Welcome back"]])
        check("signed in, requests work again", harness.lastAssistantText == "Welcome back", harness.summary())
    }

    /// Changes to Claude Code and its sign-in that the checklist has to deal with.
    func testAccountChanges() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await turn(harness, "To begin with", [["say": "Hello"]])
        let setup = state.setup

        // Claude turns the sign-in down although Claude Code calls itself signed in.
        let refusal: JSONValue = [["error": "Failed to authenticate. API Error: 401 {\"type\":\"error\",\"error\":{\"type\":\"authentication_error\"}}"]]
        await turn(harness, "Turned down", refusal)
        check("a sign-in that is no longer accepted brings the checklist back, whatever Claude Code says about it",
              setup.signedIn == true && setup.signInRejected && !setup.signInKeepsFailing && state.showsChecklist)
        await snooze(1.5)
        check("and it stays there", setup.signInRejected && state.showsChecklist)
        setup.trySignInAgain()
        check("Try Again leaves it to the next request to find out", setup.isReady)
        await turn(harness, "Turned down again", refusal)
        check("if signing in again made no difference, the checklist says so", setup.signInRejected && setup.signInKeepsFailing)

        // The sign-in in Terminal: the script itself, and the note it leaves for the app.
        let receipt = AppPaths.supportDirectory.appendingPathComponent("signed-in")
        let script = harness.directory.appendingPathComponent("sign in.command")
        func runScript() async -> Subprocess.Output? {
            try? setup.terminalScript(intro: "It's only a test.", arguments: ["auth", "login"], outro: "That's all.", receipt: receipt)
                .write(to: script, atomically: true, encoding: .utf8)
            return await Subprocess.run("/bin/zsh", [script.path], timeout: 30)
        }
        let refuses = harness.directory.appendingPathComponent("refuse-login")
        FileManager.default.createFile(atPath: refuses.path, contents: nil)
        _ = await runScript()
        check("a sign-in in Terminal that fails leaves no note", !FileManager.default.fileExists(atPath: receipt.path))
        try? FileManager.default.removeItem(at: refuses)
        let output = await runScript()
        // The app looks for the note now and then, and may have taken it already.
        check("one that works says so and leaves a note", (FileManager.default.fileExists(atPath: receipt.path) || !setup.signInRejected)
              && (output?.standardOutput ?? "").contains("It's only a test.") && (output?.standardOutput ?? "").contains("Login successful.")
              && (output?.standardOutput ?? "").contains("That's all."), otherwise: output?.combined.suffix(300).description ?? "it did not run")
        let renewed = await recheck(harness) { setup.isReady }
        check("the app takes the note and carries on", renewed && !FileManager.default.fileExists(atPath: receipt.path))
        state.finishSetup()
        await turn(harness, "Accepted", [["say": "Accepted"]])
        check("once a request has worked, the trouble is forgotten", harness.lastAssistantText == "Accepted" && !setup.signInKeepsFailing,
              harness.summary())

        // An old Claude Code.
        let launches = harness.launches.count
        harness.setVersion("2.1.100")
        var noticed = await recheck(harness) { setup.cliVersion == "2.1.100" }
        check("a Claude Code too old for Sonnet 5.5 is noticed", noticed && setup.needsUpdate && !setup.isReady && state.showsChecklist)
        check("nothing is asked of it before that is settled", !state.send("Hello?", mode: .act) && state.phase == .idle)
        setup.skipUpdate()
        check("the update can be put off", setup.isReady && setup.isOutdated && !setup.needsUpdate)
        harness.setVersion("2.1.101")
        noticed = await recheck(harness) { setup.cliVersion == "2.1.101" }
        check("another old one is mentioned again", noticed && setup.needsUpdate)
        harness.setVersion(nil)
        noticed = await recheck(harness) { setup.cliVersion == "9.9.9" }
        check("a newer one settles it", noticed && setup.isReady && !setup.isOutdated)
        state.finishSetup()
        check("a mere update does not interrupt the conversation", harness.launches.count == launches && !state.items.isEmpty,
              "\(harness.launches.count - launches) restarts")
    }

    /// Presses the two buttons of a question with the mouse while the bar does not
    /// have the keyboard, as is always the case then. These clicks come from the app
    /// itself, like the ones Claude makes, so each must reach its button and be turned away.
    private func testAnsweringByClick(_ harness: TestHarness) async {
        let state = harness.state
        let window = harness.panel.window
        func timesIgnored(_ button: String) -> Int {
            Log.flush()
            let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
            return log.components(separatedBy: "Ignored a click on \(button) that").count - 1
        }
        guard state.send(TestHarness.request("Press", [["tool": "request_approval", "args": ["action": "Press a button"], "echo": true]]), mode: .act) else {
            check("a question can be asked", false)
            return
        }
        _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        await snooze(0.4)    // the bar has finished resizing
        // Measured from the bar's bottom right corner. The text field is below them.
        for (button, place) in [("Allow", CGPoint(x: 58, y: 94)), ("Don’t Allow", CGPoint(x: 142, y: 94))] {
            let before = timesIgnored(button)
            await postClick(at: CGPoint(x: window.frame.width - place.x, y: place.y), in: window)
            check("a click on \(button) reaches it at once, and does not count when Claude made it",
                  timesIgnored(button) == before + 1 && state.approval != nil && !harness.panel.isKey, otherwise: harness.summary())
        }
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
    }

    /// Claude asks for the user's OK and sends the action itself along with the question.
    func testActionsSentWithQuestions(_ harness: TestHarness) async {
        guard SafeMode.isOn, let picture = practicePicture() else { return }
        let state = harness.state
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = picture
        var clicks: [Int] = []    // in pixels of the picture
        var keys = 0
        let scale = Displays.bounds(CGMainDisplayID()).width / CGFloat(picture.width)
        state.router.input.recorder = { event in
            if event.type == .leftMouseDown { clicks.append(Int((event.location.x / scale).rounded())) }
            if event.type == .keyDown { keys += 1 }
        }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.input.recorder = nil
        }
        // The third one is still being written while the user answers.
        let steps: JSONValue = [
            ["tool": "screenshot"],
            ["together": [["tool": "click", "args": ["x": 50, "y": 50]], ["tool": "request_approval", "args": ["action": "Send it"]],
                          ["tool": "click", "args": ["x": 100, "y": 100], "pause": 2], ["tool": "screenshot"],
                          ["tool": "press_key", "args": ["keys": "return"]]]],
            ["tool": "click", "args": ["x": 200, "y": 200], "echo": true],
        ]
        for allowed in [true, false] {
            clicks = []
            keys = 0
            let sent = state.send(TestHarness.request("Send", steps), mode: .act)
            _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
            let beforeAnswer = clicks
            state.answerApproval(allowed, event: nil)
            _ = await waitUntil(10) { state.phase == .idle }
            let last = harness.lastAssistantText ?? ""
            let together = harness.kinds.compactMap { if case .assistant(let text) = $0, text.hasPrefix("TOGETHER") { return text } else { return nil } }.last ?? ""
            func times(_ words: String) -> Int { together.components(separatedBy: words).count - 1 }
            let detail = "clicks \(clicks), keys \(keys); \(together); \(harness.summary())"
            if allowed {
                check("what Claude sent along with a question is not carried out, even after a yes; what comes before and after it is",
                      sent && beforeAnswer == [50] && clicks == [50, 200] && keys == 0 && last.hasPrefix("RESULT Clicked.")
                          && times("before the user had answered") == 2, detail)
            } else {
                check("after a no, neither that nor anything else is done",
                      sent && clicks == [50] && keys == 0 && last.contains("has not allowed something")
                          && times("has not allowed something") == 2, detail)
            }
        }
    }

    // MARK: - Voice

    /// The self-test's safe mode never touches the microphone; the test supplies what was "heard".
    func testVoice() async {
        guard SafeMode.isOn else {
            skip("voice", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let speech = state.speech
        func listening() async -> Bool { await waitUntil(2) { state.voiceState == .listening } }
        state.mode = .act
        // Holding the shortcut to talk, as with "Press once to talk" off. The "listening" group tests a single press.
        state.setPressOnceToTalk(false)
        defer { state.setPressOnceToTalk(true) }

        // The microphone button.
        state.draft = "Please "
        state.toggleVoice()
        check("the microphone button starts listening", await listening())
        speech.rehearse(hearing: "say")
        check("spoken words follow what was typed", state.draft == "Please say", state.draft)
        speech.rehearse(hearing: TestHarness.request("say hello", [["say": "Hello to your voice"]]))
        let paused = await waitUntil(3) { state.voiceState == .finishing }
        check("after a pause, the microphone goes off", paused && state.phase == .idle)
        speech.rehearse(hearing: nil, isFinal: true)
        let sent = await waitUntil(6) { harness.lastAssistantText == "Hello to your voice" }
        check("and everything is sent", sent && (harness.received.last ?? "").contains("\nPlease say hello\n")
              && state.voiceState == .off, harness.summary())
        _ = await waitUntil(5) { state.phase == .idle }
        check("and the text field is empty again", state.draft.isEmpty)
        state.draft = "Dear Anna,\n"
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(hearing: "thank you")
        check("typed text that ends with a line break keeps it: the spoken words go on the next line",
              state.draft == "Dear Anna,\nthank you", state.draft)
        state.cancelVoice()

        // Cancelling.
        let received = harness.received.count
        state.draft = "Keep this"
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(hearing: "something else")
        state.cancelVoice()
        check("cancelling brings back what was typed", state.voiceState == .off && state.draft == "Keep this", state.draft)
        speech.rehearse(hearing: "too late", isFinal: true)
        await snooze(0.3)
        check("words that arrive afterwards are ignored", state.draft == "Keep this" && harness.received.count == received)
        state.draft = ""

        // Nothing understood, and what can be wrong.
        state.toggleVoice()
        _ = await listening()
        state.toggleVoice()    // the button again: finished talking
        _ = await waitUntil(3) { state.voiceState == .off }
        check("if nothing was understood, the bar says so", state.hint == Hint(text: "Claude didn’t catch that. Try again, or type instead."))
        state.toggleVoice()
        check("the remark goes away with the next try", await listening() && state.hint == nil)
        speech.rehearseRefusal()
        check("a microphone that is not allowed is explained, with a way to fix it", state.voiceState == .off
              && state.hint?.action == .openVoiceSettings, state.hint?.text ?? "no remark")
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(trouble: .dictationIsOff)
        check("so is Dictation being off", state.voiceState == .off && state.hint?.action == .openDictationSettings, state.hint?.text ?? "no remark")
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(trouble: .nothingHeard)
        check("silence is not treated as a fault", state.hint?.text.hasPrefix("Claude didn’t catch that") == true, state.hint?.text ?? "no remark")
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(trouble: .other("a rehearsed fault"))
        check("a fault in speech recognition is named", state.voiceState == .off
              && state.hint == Hint(text: "Speech recognition isn’t working right now. Try again, or type instead."))
        check("none of this reached Claude", harness.received.count == received && state.phase == .idle)

        // Half a sentence is never sent.
        let missedTheEnd = Hint(text: "Claude may have missed the end. Check the text, then press Return.")
        func isKept(_ words: String) -> Bool {
            state.voiceState == .off && state.phase == .idle && state.draft == words && state.hint == missedTheEnd && panel.isVisible
                && harness.received.count == received
        }
        func listenAgain(holding: Bool = false) async {
            state.draft = ""
            if holding { state.hotKeyDown() } else { state.toggleVoice() }
            _ = await listening()
        }
        speech.longestWait = 0.5
        await listenAgain()
        speech.rehearse(hearing: "delete everything")
        state.toggleVoice()
        check("while the last words are worked out, the bar says so", state.voiceState == .finishing)
        _ = await waitUntil(3) { state.voiceState == .off }
        check("if the last words never come, the request is not sent but shown", isKept("delete everything"), state.draft)
        check("and the keyboard is ready to complete it", await canType(in: panel), otherwise: "\(String(describing: panel.window.firstResponder))")
        speech.longestWait = 4
        await listenAgain()
        speech.rehearse(hearing: "delete everything except")
        speech.rehearse(trouble: .other("a rehearsed fault"))
        check("the same goes for a fault in the middle of a sentence", isKept("delete everything except"), state.draft)
        check("and there, too, typing can go on", await canType(in: panel), otherwise: "\(String(describing: panel.window.firstResponder))")
        await listenAgain()
        speech.rehearse(hearing: "delete everything except the")
        speech.rehearse(hearing: nil, isFinal: true)
        check("and if recognition ends by itself while the user talks", isKept("delete everything except the"), state.draft)
        await listenAgain(holding: true)
        speech.rehearse(hearing: "delete all")
        await snooze(1.2)
        speech.rehearse(hearing: nil, isFinal: true)
        check("or while the shortcut is still held", isKept("delete all"), state.draft)
        state.hotKeyUp()
        state.longestHold = 0.8
        await listenAgain(holding: true)
        speech.rehearse(hearing: "a very long story")
        _ = await waitUntil(3) { state.voiceState == .finishing }
        speech.rehearse(hearing: "a very long story that", isFinal: true)
        check("or if it has been held for too long", isKept("a very long story that") && !state.pushToTalkActive, state.draft)
        state.hotKeyUp()
        state.longestHold = 60

        // Another microphone takes over.
        await listenAgain()
        speech.rehearse(hearing: "delete the")
        speech.rehearseAnotherMicrophone()
        await snooze(0.5)
        check("changing the microphone does not end listening", state.voiceState == .listening && state.draft == "delete the")
        speech.rehearse(hearing: "old")
        speech.rehearse(hearing: "old pictures")
        check("what was said before is kept", state.draft == "delete the old pictures", state.draft)
        speech.problemForTesting = "The microphone couldn’t be started."
        speech.rehearseAnotherMicrophone()
        _ = await waitUntil(2) { state.voiceState == .off }
        check("also if the new microphone does not work", isKept("delete the old pictures"), state.draft)
        speech.problemForTesting = nil
        await listenAgain()
        speech.problemForTesting = "The microphone couldn’t be started."
        speech.rehearseAnotherMicrophone()
        _ = await waitUntil(2) { state.voiceState == .off }
        check("if nothing had been said yet, the bar says what is wrong", state.hint == Hint(text: "The microphone couldn’t be started.") && state.draft.isEmpty,
              state.hint?.text ?? "no remark")
        speech.problemForTesting = nil
        await listenAgain()
        speech.rehearse(hearing: "again and again")
        for _ in 0..<6 where state.voiceState == .listening {
            speech.rehearseAnotherMicrophone()
            await snooze(0.45)
        }
        check("a microphone that keeps changing ends it", isKept("again and again"), state.draft)
        await listenAgain()
        speech.rehearse(hearing: "just")
        speech.rehearseAnotherMicrophone()
        state.toggleVoice()
        check("finishing right between two microphones does not wait", isKept("just"), "\(state.voiceState)")
        state.draft = ""
        await snooze(0.5)
        check("and nothing listens afterwards", !speech.isActive && state.voiceState == .off)

        // Holding the shortcut while the bar is closed: it stays closed.
        state.hidePanel()
        state.draft = "Typed earlier"
        state.hotKeyDown()
        check("holding the shortcut listens without opening the bar", await listening() && state.pushToTalkActive && !panel.isVisible)
        speech.rehearse(hearing: TestHarness.request("hold to talk", [["say": "Heard you"]]))
        await snooze(2.6)
        check("a pause changes nothing while the keys are held", state.voiceState == .listening && harness.received.count == received)
        state.hotKeyUp()
        check("letting go ends it", !state.pushToTalkActive && state.voiceState == .finishing)
        speech.rehearse(hearing: nil, isFinal: true)
        let heard = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Heard you" }
        let sentWords = harness.received.last ?? ""
        check("and sends what was said, and nothing else", heard && sentWords.contains("\nhold to talk\n") && !sentWords.contains("Typed earlier"),
              harness.summary())
        check("the bar stays closed, and the menu bar icon says that Claude has replied", !panel.isVisible && state.replyWaiting)
        check("what was typed before is still there for later", state.draft == "Typed earlier", state.draft)
        state.showPanel(focus: false)
        check("opening the bar shows the reply", panel.isVisible && !state.replyWaiting && harness.lastAssistantText == "Heard you")
        state.draft = ""

        // The chat is opened while the user talks: still only what was said is sent.
        state.hidePanel()
        state.draft = "Typed earlier"
        let beforeOpened = harness.received.count
        state.hotKeyDown()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("opened meanwhile", [["say": "Seen it meanwhile"]]))
        state.showPanel(focus: false)
        state.hotKeyUp()
        speech.rehearse(hearing: nil, isFinal: true)
        let openedMeanwhile = await waitUntil(5) { harness.received.count > beforeOpened && state.phase == .idle }
        let sentMeanwhile = harness.received.last ?? ""
        check("if the chat is opened while the user talks, still only what was said is sent",
              openedMeanwhile && sentMeanwhile.contains("\nopened meanwhile\n") && !sentMeanwhile.contains("Typed earlier")
                  && state.draft == "Typed earlier", sentMeanwhile)
        check("and the reply is in the open chat", panel.isVisible && !state.replyWaiting
              && harness.lastAssistantText == "Seen it meanwhile", harness.summary())
        state.draft = ""

        // "Show me how", asked with the chat closed: the next step comes without opening it either.
        let bounds = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(bounds.width), imageHeight: Int(bounds.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(bounds.width), displayHeight: Double(bounds.height))
        state.mode = .guide
        state.hidePanel()
        let beforeGuide = harness.received.count
        state.hotKeyDown()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("guide me", [
            ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]], ["say": "Click Here."],
            ["then": [[["say": "That was all."]]]],
        ]))
        state.hotKeyUp()
        speech.rehearse(hearing: nil, isFinal: true)
        let guided = await waitUntil(5) { harness.received.count > beforeGuide && state.phase == .idle }
        check("a step asked for with the chat closed is shown with it closed", guided && state.offersNextStep && !panel.isVisible,
              harness.summary())
        state.nextStep()
        let followed = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "That was all." }
        check("and so is the next one", followed && !panel.isVisible && state.replyWaiting, harness.summary())
        state.router.mappingForTesting = nil
        state.mode = .act
        state.showPanel(focus: false)
        state.hidePanel()

        func askAloud(_ steps: JSONValue) async -> Bool {
            let before = harness.received.count
            state.hidePanel()
            state.hotKeyDown()
            _ = await listening()
            speech.rehearse(hearing: TestHarness.request("aloud", steps))
            state.hotKeyUp()
            speech.rehearse(hearing: nil, isFinal: true)
            return await waitUntil(5) { harness.received.count > before }
        }
        let asked = await askAloud([["tool": "request_approval", "args": ["action": "Delete the file"]], ["say": "Asked"]])
        _ = await waitUntil(5) { state.approval != nil }
        check("it opens when Claude needs your OK", asked && state.approval != nil && panel.isVisible)
        state.answerApproval(false, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        let failed = await askAloud([["error": "API Error: Connection error."]])
        _ = await waitUntil(5) { state.phase == .idle }
        var endsInProblem = false
        if case .some(.problem) = harness.kinds.last { endsInProblem = true }
        check("and when something goes wrong", failed && endsInProblem && panel.isVisible && !state.replyWaiting, harness.summary())
        state.hidePanel()
        state.hotKeyDown()
        _ = await listening()
        state.hotKeyUp()
        _ = await waitUntil(3) { state.voiceState == .off }
        check("if nothing was heard, nothing happens", !panel.isVisible && state.hint == nil && state.phase == .idle)
        state.hotKeyDown()
        _ = await listening()
        speech.rehearseRefusal()
        check("a microphone that is not allowed opens the bar to say so", panel.isVisible && state.hint?.action == .openVoiceSettings,
              state.hint?.text ?? "no remark")
        state.hotKeyUp()
        state.hidePanel()

        // The first way, chosen again in Settings: the bar opens while the user talks.
        // (The words of the request that failed above are still in the text field, ready to be sent again.)
        check("the words of a spoken request that failed are kept, ready to send again", !state.draft.isEmpty)
        state.draft = ""
        state.setOpensBarWhileTalking(true)
        let beforeOpenBar = harness.received.count
        state.hotKeyDown()
        check("with “Open the chat while I talk” on, holding the shortcut opens the chat", await listening() && panel.isVisible)
        speech.rehearse(hearing: TestHarness.request("bar open", [["say": "Seen it"]]))
        state.hotKeyUp()
        speech.rehearse(hearing: nil, isFinal: true)
        let seenInBar = await waitUntil(5) { harness.received.count > beforeOpenBar && state.phase == .idle }
        check("and the answer is in the open bar, as before", seenInBar && panel.isVisible && !state.replyWaiting
              && harness.lastAssistantText == "Seen it", harness.summary())
        state.setOpensBarWhileTalking(false)
        state.hidePanel()

        // Let go before the microphone is even on.
        state.hotKeyDown()
        _ = await waitUntil(1) { state.pushToTalkActive }
        state.hotKeyUp()
        _ = await waitUntil(4) { state.voiceState == .off }
        check("letting go at once ends quietly", state.voiceState == .off && state.phase == .idle)

        // While Claude works too, but not once the bar is closed.
        let started = state.send(TestHarness.request("Busy", [["sleep": 1.0], ["say": "Not busy any more"]]), mode: .act)
        state.toggleVoice()
        let listensWhileWorking = await listening()
        check("the microphone button works while Claude does", started && listensWhileWorking && state.phase == .working)
        state.cancelVoice()
        _ = await waitUntil(5) { state.phase == .idle }
        check("and Claude goes on when nothing comes of it", harness.lastAssistantText == "Not busy any more", harness.summary())
        state.toggleVoice()
        _ = await listening()
        state.hidePanel()
        check("closing the bar stops listening", state.voiceState == .off && !speech.isActive)
        state.showPanel(focus: false)
    }

    // MARK: - Menus

    func testMenus() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        _ = await waitUntil(5) { !state.listedModels.isEmpty }
        let menus = MenuController(app: state)
        func modelTitles() -> [String] {
            let menu = NSMenu()
            menus.fillModelMenu(menu)
            return menu.items.map(\.title)
        }
        func ticked() -> String? {
            let menu = NSMenu()
            menus.fillModelMenu(menu)
            return menu.items.first { $0.state == .on }?.title
        }
        func mainMenu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            return menu
        }

        let titles = modelTitles()
        check("the model menu gives the versions this Claude Code offers",
              ["Sonnet 5.5  —", "Opus 5.5  —", "Haiku 5.5  —", "Fable  —"].allSatisfy { wanted in titles.contains { $0.hasPrefix(wanted) } },
              titles.joined(separator: " | "))
        check("the one in use is ticked", ticked() == "Auto  —  Quick requests use Haiku 5.5, the rest use Sonnet 5.5", ticked() ?? "none")
        check("only Fable is marked as possibly costing extra",
              titles.filter { $0.contains("paid usage credits") }.map { String($0.prefix(5)) } == ["Fable"])
        check("the app remembers which costly model was agreed to", !state.hasAcceptedExtraCost(of: "fable"))
        state.acceptExtraCost(of: "fable")
        check("and does not ask twice", state.hasAcceptedExtraCost(of: "fable") && !state.hasAcceptedExtraCost(of: "claude-fable-9"))

        // New models are out, and Claude Code knows them.
        harness.setModels([
            ["value": "sonnet", "resolvedModel": "claude-sonnet-6", "displayName": "Sonnet", "description": "Sonnet 6 · Newer still"],
            ["value": "claude-saga-1", "resolvedModel": "claude-saga-1", "displayName": "Saga 1", "description": "Saga 1 · Tells long stories"],
        ])
        state.startNewConversation()
        _ = await waitUntil(8) { state.listedModels.count == 2 }
        let newTitles = modelTitles()
        check("when new models come out, the menu has them by itself",
              newTitles.contains { $0.hasPrefix("Sonnet 6  —") } && newTitles.contains("Saga 1  —  Tells long stories"),
              newTitles.joined(separator: " | "))
        check("and Auto moves to the new version by itself, with no Haiku to use for quick requests",
              state.autoModels.full == "claude-sonnet-6" && newTitles.contains("Auto  —  Every request uses Sonnet 6"),
              newTitles.joined(separator: " | "))
        harness.setModels(nil)
        await turn(harness, "Which one", [["say": "The newest"]])
        check("which is the one that answers, as the bar shows", state.resolvedModel == "claude-sonnet-6" && state.modelTitle == "Auto · Sonnet 6",
              "\(state.resolvedModel ?? "none") → \(state.modelTitle)")
        state.startNewConversation()
        _ = await waitUntil(8) { state.listedModels.count == 4 }

        // The main menu.
        let entries = mainMenu().items.map(\.title)
        check("the menu has Settings…, where the shortcut, voice language and Open at Login went",
              entries.contains("Settings…") && !entries.contains("Voice Language") && !entries.contains("Shortcut")
                  && !entries.contains("Open at Login"), entries.joined(separator: " | "))
        var settingsOpened = 0
        menus.openSettings = { settingsOpened += 1 }
        if let item = mainMenu().items.first(where: { $0.title == "Settings…" }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
        check("and it opens the Settings window", settingsOpened == 1)
        // The shortcut is shown beside the item that does what a single press of it does.
        func hasShortcut(_ title: String) -> Bool {
            let item = mainMenu().items.first { $0.title == title }
            return item?.keyEquivalent == state.hotKey.menuKeyEquivalent && item?.keyEquivalentModifierMask == state.hotKey.modifiers
        }
        let entriesNow = mainMenu().items.map(\.title)
        check("with “Press once to talk” on, Talk to Wingsuit has the shortcut beside it, and Show Wingsuit does not",
              state.pressOnceToTalk && hasShortcut("Talk to Wingsuit") && entriesNow.contains("Show Wingsuit") && !hasShortcut("Show Wingsuit"),
              "\(state.hotKey.title): \(entriesNow.joined(separator: " | "))")
        state.setPressOnceToTalk(false)
        check("with it off, Show Wingsuit has the shortcut beside it, as before",
              hasShortcut("Show Wingsuit") && !mainMenu().items.contains { $0.title == "Talk to Wingsuit" }, state.hotKey.title)
        state.setPressOnceToTalk(true)
        check("nothing to stop while nothing is going on", !mainMenu().items.contains { $0.title == "Stop Claude" })
        _ = state.send(TestHarness.request("Menu", [["sleep": 20]]), mode: .act)
        let busy = mainMenu()
        check("while Claude works, the menu can stop it", busy.items.first?.title == "Stop Claude" && busy.items.first?.isEnabled == true)
        check("and settings that need a restart are off",
              busy.items.first { $0.title == "New Conversation" }?.isEnabled == false
                  && busy.items.first { $0.title == "Setup Checklist…" }?.isEnabled == false)
        await snooze(0.5)
        if let stop = busy.items.first, let action = stop.action { NSApp.sendAction(action, to: stop.target, from: stop) }
        let stopped = await waitUntil(4) { state.phase == .idle }
        check("Stop Claude does what it says", stopped && harness.kinds.last == .note("Stopped."), harness.summary())
    }

    // MARK: - Settings

    func testSettings() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await turn(harness, "To begin with", [["say": "Hello"]])

        var launches = harness.launches.count
        state.setModel("opus")
        check("choosing a model is remembered", state.modelID == "opus" && harness.defaults.string(forKey: "model") == "opus"
              && state.modelTitle == "Opus 5.5", state.modelTitle)
        _ = await waitUntil(8) { harness.launches.count == launches + 1 }
        let modelArguments = harness.launchArguments(harness.launches.count - 1)
        check("Claude Code is restarted with the new model", harness.launches.count == launches + 1
              && modelArguments.firstIndex(of: "--model").map { modelArguments[$0 + 1] } == "opus",
              "\(harness.launches.count - launches) restarts")
        await turn(harness, "Which model", [["say": "Opus here"]])
        check("the header shows the model now in use", state.resolvedModel == "claude-opus-5-5[1m]" && state.modelTitle == "Opus 5.5",
              state.modelTitle)

        launches = harness.launches.count
        state.setEffort(.high)
        _ = await waitUntil(8) { harness.launches.count == launches + 1 }
        let effortArguments = harness.launchArguments(harness.launches.count - 1)
        check("changing how careful Claude is restarts it with that setting",
              harness.launches.count == launches + 1 && effortArguments.firstIndex(of: "--effort").map { effortArguments[$0 + 1] } == "high"
                  && harness.defaults.string(forKey: "effort") == "high")

        state.setModel("not a model; rm -rf")
        check("a model name that could not be real is refused", state.modelID == "opus")

        launches = harness.launches.count
        state.startNewConversation()
        check("New conversation clears the bar", state.items.isEmpty && state.draft.isEmpty)
        _ = await waitUntil(8) { harness.launches.count == launches + 1 }
        await turn(harness, "Fresh", [["say": "Fresh start"]])
        check("and Claude starts with a clean slate",
              harness.launches.count == launches + 1 && harness.kinds.count == 2 && harness.dividerCount == 0, harness.summary())

        await testSettingsWindow(harness)
    }

    /// What the Settings window changes, without opening it on screen.
    private func testSettingsWindow(_ harness: TestHarness) async {
        let state = harness.state

        // The accent colour.
        state.setAccent(.pink)
        check("a new accent colour reaches the bar and the circles at once, and is kept",
              state.accent == .pink && state.overlay.model.accent == .pink && harness.defaults.string(forKey: "accent") == "pink"
                  && AppState(defaults: harness.defaults).accent == .pink)
        let glowSize = CGSize(width: 120, height: 80)
        let blueGlow = GlowImage.image(for: glowSize, accent: .blue)?.dataProvider?.data as Data?
        let orangeGlow = GlowImage.image(for: glowSize, accent: .orange)?.dataProvider?.data as Data?
        check("the glow around the screen takes the colour too", blueGlow != nil && orangeGlow != nil && blueGlow != orangeGlow)
        func luminance(_ color: AccentColor.RGB) -> Double {
            func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
        }
        let tooLight = AccentColor.allCases.filter { luminance($0.startRGB) > 0.55 || luminance($0.endRGB) > 0.40 }
        check("every accent colour is dark enough for white text, like the first one", tooLight.isEmpty,
              otherwise: tooLight.map(\.title).joined(separator: ", "))

        // A colour of one's own, from the colour wheel.
        let ownColor = AccentColor(picked: NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
        state.setAccent(ownColor ?? .standard)
        check("a colour picked on the wheel is used at once, and kept",
              ownColor == .custom(0xFF8000) && state.accent == .custom(0xFF8000) && state.overlay.model.accent == .custom(0xFF8000)
                  && harness.defaults.string(forKey: "accent") == "custom-FF8000"
                  && AppState(defaults: harness.defaults).accent == .custom(0xFF8000),
              harness.defaults.string(forKey: "accent") ?? "nothing saved")
        let gray = AccentColor(picked: NSColor(white: 0.5, alpha: 1))
        let pattern = AccentColor(picked: NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2), flipped: false) { _ in true }))
        check("any colour can be picked, but not a pattern", gray?.rawValue.hasPrefix("custom-") == true && pattern == nil,
              String(describing: gray))
        let picks: [AccentColor] = [.custom(0xFFFFFF), .custom(0xFFFF00), .custom(0xDDDDDD), .custom(0x00FFFF),
                                    .custom(0x000000), .custom(0x0000FF), .custom(0x7FFFD4), .custom(0x101820),
                                    .custom(0x0000A0), .custom(0x400000), .custom(0x003000), .custom(0x2E1A47)]
        let hardToRead = picks.filter {
            luminance($0.startRGB) > 0.55 + 1e-9 || luminance($0.endRGB) > 0.40 + 1e-9
                || luminance($0.startRGB) < AccentColor.darkestStart - 1e-9 || luminance($0.endRGB) < AccentColor.darkestEnd - 1e-9
        }
        check("a colour picked on the wheel is made dark enough for white text, and light enough to see", hardToRead.isEmpty,
              otherwise: hardToRead.map(\.rawValue).joined(separator: ", "))
        let darkBlue = AccentColor.custom(0x0000A0).startRGB
        check("a dark colour stays the colour it was, only lighter", darkBlue.blue > 0.9 && darkBlue.red < darkBlue.blue
              && darkBlue.green < darkBlue.blue, "\(darkBlue)")
        check("the ready-made colours are lighter than that already", AccentColor.allCases.allSatisfy {
            luminance($0.startRGB) >= AccentColor.darkestStart && luminance($0.endRGB) >= AccentColor.darkestEnd
        })
        check("only six hex digits after “custom-” are a saved colour",
              AccentColor(rawValue: "custom-3a7bd5") == .custom(0x3A7BD5) && AccentColor(rawValue: "custom-12345") == nil
                  && AccentColor(rawValue: "custom-+12345") == nil && AccentColor(rawValue: "custom-1234567") == nil
                  && AccentColor(rawValue: "custom-GGGGGG") == nil && AccentColor(rawValue: "Custom-123456") == nil
                  && AccentColor(rawValue: "pink") == .pink && AccentColor(rawValue: "") == nil)
        harness.defaults.set("custom-nonsense", forKey: "accent")
        check("a saved colour that makes no sense is blue again", AppState(defaults: harness.defaults).accent == .standard)
        state.setAccent(.standard)

        // The other switches.
        state.setPlaysDoneSound(true)
        state.setPlaysApprovalSound(false)
        state.setOpensBarWhileTalking(true)
        state.setVoiceLanguage(.japanese)
        state.setAskLevel(.everyAction)
        state.setAdvancesStepsByItself(false)
        let reread = AppState(defaults: harness.defaults)
        check("the other settings are kept too", reread.playsDoneSound && !reread.playsApprovalSound && reread.opensBarWhileTalking
              && reread.voiceLanguage == .japanese && reread.askLevel == .everyAction && !reread.advancesStepsByItself)
        state.setPlaysDoneSound(false)
        state.setPlaysApprovalSound(true)
        state.setOpensBarWhileTalking(false)
        state.setVoiceLanguage(.system)
        state.setAskLevel(.standard)
        state.setAdvancesStepsByItself(true)
        let freshSuite = NSTemporaryDirectory() + "wingsuit-fresh-settings-\(getpid())"
        if let fresh = UserDefaults(suiteName: freshSuite) {
            let first = AppState(defaults: fresh)
            check("at first: a sound for questions, none when done, the chat closed while talking, and blue",
                  first.playsApprovalSound && !first.playsDoneSound && !first.opensBarWhileTalking && first.accent == .blue
                      && first.voiceLanguage == .system)
            check("and Claude asks only for important things, and steps move on by themselves",
                  first.askLevel == .important && first.advancesStepsByItself)
            fresh.removePersistentDomain(forName: freshSuite)
        }
        check("every voice language is offered in its own words, once",
              Set(VoiceLanguage.allCases.map(\.title)).count == VoiceLanguage.allCases.count && VoiceLanguage.allCases.count == 11)

        // Recording a shortcut, with the keys handed over as the window would.
        let original = state.hotKey
        // As on a Mac where ⌃Space switches between keyboard languages.
        let taken = [SystemShortcut(keyCode: 49, modifiers: [.control])]
        let recorder = ShortcutRecorder(app: state, systemShortcuts: { taken })
        func press(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, repeating: Bool = false) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                               isARepeat: repeating, keyCode: UInt16(keyCode)) else { return }
            recorder.handle(event)
        }
        let letterK = 40
        let letter = KeyboardLayout.character(forKeyCode: UInt16(letterK))?.uppercased() ?? "?"

        recorder.start()
        check("recording a new shortcut switches the old one off meanwhile", recorder.isRecording && state.hotKeyIsSetAside)
        if let held = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [.control, .option], timestamp: 0,
                                       windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: 58) {
            recorder.handle(held)
        }
        check("the keys held down show while they are pressed", recorder.heldModifiers == [.control, .option])
        press(letterK, [.command])
        check("a shortcut apps use for their own commands is refused",
              recorder.problem?.hasPrefix("Apps use ⌘\(letter)") == true && recorder.isRecording && state.hotKey == original,
              recorder.problem ?? "taken")
        press(letterK, [])
        check("so is a key on its own, which types", recorder.problem?.hasPrefix("Add ⌃, ⌥ or ⌘") == true, recorder.problem ?? "taken")
        press(letterK, [.option, .shift])
        check("and ⌥ with a letter, which types a character too", recorder.problem?.contains("is used for typing") == true,
              recorder.problem ?? "taken")
        press(49, [.control])
        check("and one macOS uses", recorder.problem?.hasPrefix("macOS already uses ⌃Space") == true, recorder.problem ?? "taken")
        press(53, [.control])
        check("Esc can't be part of it", recorder.problem?.hasPrefix("Esc stops Claude") == true, recorder.problem ?? "taken")
        check("none of those changed the shortcut", state.hotKey == original && state.hotKeyIsSetAside)
        press(53, [])
        check("Esc stops recording, and the old shortcut is switched on again",
              !recorder.isRecording && !state.hotKeyIsSetAside && state.hotKey == original && recorder.problem == nil)

        recorder.start()
        press(letterK, [.control, .option], repeating: true)
        check("a key repeating as it is held is not a new press", recorder.isRecording && state.hotKey == original)
        press(letterK, [.control, .option])
        check("a good shortcut is taken at once",
              !recorder.isRecording && !state.hotKeyIsSetAside && recorder.problem == nil
                  && state.hotKey.title == "⌃⌥\(letter)" && state.hotKey.spokenName == "Control-Option-\(letter)",
              state.hotKey.title)
        check("and kept", harness.defaults.string(forKey: "hotKey") == state.hotKey.id
              && AppState(defaults: harness.defaults).hotKey == state.hotKey, state.hotKey.id)
        check("the bar and menus can show it", state.hotKey.menuKeyEquivalent == letter.lowercased()
              && state.hotKey.keys.map(\.cap) == ["⌃ control", "⌥ option", letter])

        recorder.start()
        press(97, [])
        check("a function key works on its own", state.hotKey.title == "F6" && state.hotKey.spokenName == "F6"
              && state.hotKey.menuKeyEquivalent == UnicodeScalar(NSF6FunctionKey).map { String(Character($0)) }, state.hotKey.title)
        recorder.start()
        press(49, [.control, .shift])
        check("the keys of a shortcut offered before are saved under its old name", state.hotKey.id == "control-shift-space")
        recorder.start()
        press(letterK, [.control, .option])
        recorder.reset()
        check("Reset goes back to the first shortcut macOS isn't using",
              state.hotKey == HotKeyChoice.firstAvailable(systemShortcuts: taken) && state.hotKey.id == "control-shift-space"
                  && !state.hotKeyIsSetAside && recorder.problem == nil, state.hotKey.title)
        check("a saved shortcut that can't work is not used", HotKeyChoice.choice(id: "keys-40-1048576") == nil
              && HotKeyChoice.choice(id: "keys-999-262144") == nil && HotKeyChoice.choice(id: "keys-x-y") == nil
              && HotKeyChoice.choice(id: "control-shift-space") != nil)

        let controller = SettingsWindowController(app: state, actions: SettingsActions())
        controller.recorder.start()
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        check("clicking away from the window stops recording", !controller.recorder.isRecording && !state.hotKeyIsSetAside)
        state.setHotKey(original)

        // Keys that Claude presses while it works are not taken for the user's.
        recorder.start()
        let claudesKey = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(letterK), keyDown: true)
        claudesKey?.flags = [.maskControl, .maskAlternate]
        claudesKey?.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
        let tookClaudes = claudesKey.flatMap { NSEvent(cgEvent: $0) }.map { recorder.handle($0) } ?? true
        check("a key that Claude presses is not recorded", !tookClaudes && recorder.isRecording && state.hotKey == original)
        recorder.cancel()

        // A small screen: the window is shorter, and what is in it scrolls.
        check("on a small screen the window is as tall as fits",
              SettingsWindowController.contentSize(visibleHeight: 2000).height == SettingsWindowController.size.height
                  && SettingsWindowController.contentSize(visibleHeight: nil) == SettingsWindowController.size
                  && abs(SettingsWindowController.contentSize(visibleHeight: 600).height - 572) <= 6
                  && SettingsWindowController.contentSize(visibleHeight: 200).height == SettingsWindowController.minimumHeight,
              "\(SettingsWindowController.contentSize(visibleHeight: 600))")
        let short = SettingsWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowController.size),
                                   styleMask: SettingsWindowController.styleMask, backing: .buffered, defer: false)
        short.isReleasedWhenClosed = false
        short.contentView = SettingsWindowController.hostingView(SettingsView(app: state, recorder: recorder, actions: SettingsActions()))
        short.setContentSize(NSSize(width: SettingsWindowController.size.width, height: 420))
        short.layoutIfNeeded()
        await snooze(0.3)
        short.layoutIfNeeded()
        let shortHeight = short.contentRect(forFrameRect: short.frame).height
        check("and its contents do not make it taller again", abs(shortHeight - 420) < 1, "\(shortHeight)")
        short.close()

        // The window's contents, laid out but not shown.
        let hosting = NSHostingView(rootView: SettingsView(app: state, recorder: recorder, actions: SettingsActions()))
        hosting.frame = NSRect(origin: .zero, size: SettingsWindowController.size)
        hosting.layoutSubtreeIfNeeded()
        check("the Settings window's contents can be laid out", hosting.fittingSize.width > 0)

        // An idle bar makes way for the window, and keeps what is in it.
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        let itemsBefore = state.items.count
        state.makeWayForSettings()
        check("opening Settings puts the idle bar away, with everything in it kept",
              !harness.panel.isVisible && state.items.count == itemsBefore && itemsBefore > 0)
        state.showPanel(focus: false)
    }

    /// Many requests in a row, with pictures and new conversations: nothing may pile up.
    func testEndurance() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        state.router.capturer.pictureForTesting = practicePicture()
        defer { state.router.capturer.pictureForTesting = nil }

        /// Memory in use, in megabytes, and the number of open files, pipes and connections.
        func usage() -> (memory: Double, files: Int) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            let files = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
            return (status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0, files)
        }
        var answered = 0
        func requests(_ numbers: ClosedRange<Int>) async {
            for number in numbers {
                await turn(harness, "Request \(number)", [["tool": "screenshot"], ["tool": "wait", "args": ["seconds": 0.2]], ["say": .string("Answer \(number)")]])
                if harness.lastAssistantText == "Answer \(number)" { answered += 1 }
                if number % 15 == 0 { state.startNewConversation() }
            }
        }
        func running() -> Int { harness.launches.compactMap { $0["pid"]?.intValue }.filter(isRunning).count }
        let launched = harness.launches.count
        await requests(1...15)
        await snooze(2)
        let before = usage()
        await requests(16...60)
        await snooze(2)
        let after = usage()
        check("sixty requests in a row are all answered", answered == 60, otherwise: "\(answered)")
        check("memory does not pile up", after.memory < before.memory + 40,
              String(format: "%.0f → %.0f MB", before.memory, after.memory))
        check("no file, pipe or connection is left open", after.files <= before.files + 2, "\(before.files) → \(after.files) open")
        // The one for the next conversation takes a moment to start, and longer on a busy Mac.
        _ = await waitUntil(10) { harness.launches.count == launched + 4 && running() == 1 }
        check("old copies of Claude Code are gone", running() == 1, "\(harness.launches.count) started, \(running()) running")
    }

    /// Quitting takes everything down with it. The harness cannot be used after this.
    func testQuitting() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await turn(harness, "To begin with", [["say": "Hello"]])
        let checkHistoryAtQuit = await requestUnderWayAtQuit(harness)
        let lastPID = Int(harness.currentPID)
        state.shutDown()
        checkHistoryAtQuit()
        let gone = await waitUntil(4) { !isRunning(lastPID) }
        check("quitting ends Claude Code", lastPID > 0 && gone)
        let relays = harness.relays
        let relaysGone = await waitUntil(4) { !relays.contains(where: isRunning) }
        check("none of the relays that were started is left running", !relays.isEmpty && relaysGone,
              "\(relays.count) started, \(relays.filter(isRunning).count) left")
        check("quitting removes the tool settings file", !FileManager.default.fileExists(atPath: AppPaths.mcpConfigFile.path))
        harness.panel.hide()
        self.harness = nil
    }
}
