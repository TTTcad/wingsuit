import AppKit
import QuartzCore

// The "chat" group: “Just answer”, the step count and Back in “Show me how”,
// the chat's size and the glow's style.

extension SelfTest {
    func testChat() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        // Let any restart from the group before finish.
        await snooze(0.5)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }

        await testJustAnswer(harness)
        await testAnswerAskedAloud(harness)
        await testStepCountAndBack(harness)
        await testChatSize(harness)
        await testGlowStyles(harness)

        state.dismissHighlights()
        state.mode = .act
    }

    /// A picture exactly as large as the main screen, so its pixels are screen points.
    private func wholeScreenMapping() -> ScreenMapping {
        let screen = Displays.bounds(CGMainDisplayID())
        return ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height), displayX: 0, displayY: 0,
                             displayWidth: Double(screen.width), displayHeight: Double(screen.height))
    }

    /// What Claude said in the rows from `index` on.
    private func saidSince(_ state: AppState, _ index: Int) -> [String] {
        state.items.dropFirst(index).compactMap { item in
            if case .assistant(let text) = item.kind { return text } else { return nil }
        }
    }

    // MARK: - “Just answer”

    private func testJustAnswer(_ harness: TestHarness) async {
        let state = harness.state
        let formerPicture = state.router.capturer.pictureForTesting
        // Clicks and keys are recorded, as if Wingsuit could control the Mac, so the mode is all that
        // stands in their way. Nothing is ever opened in safe mode: had the mode let something through,
        // it would only be noted here.
        var events: [CGEventType] = []
        var opened: [ToolRouter.Opening] = []
        let formerRecorder = state.router.input.recorder
        state.router.input.recorder = { events.append($0.type) }
        state.router.openingRecorder = { opened.append($0) }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.mappingForTesting = nil
            state.router.input.recorder = formerRecorder
            state.router.openingRecorder = nil
        }
        // No app has this name, so not even a fault in safe mode could open one.
        let noSuchApp = "No Such App In The Self-Test"

        state.mode = .answer
        check("“Just answer” is kept as the chosen mode, and is still chosen at the next start",
              harness.defaults.string(forKey: "mode") == "answer" && AppState(defaults: harness.defaults).mode == .answer,
              harness.defaults.string(forKey: "mode") ?? "nothing kept")
        check("the three modes have names of their own", AssistMode.allCases.map(\.title) == ["Do it for me", "Show me how", "Just answer"])

        // Every tool that operates the Mac is refused, and Claude is told why.
        let operating: [JSONValue] = [
            ["tool": "click", "args": ["x": 10, "y": 10], "echo": true],
            ["tool": "type_text", "args": ["text": "hello"], "echo": true],
            ["tool": "press_key", "args": ["keys": "cmd+a"], "echo": true],
            ["tool": "scroll", "args": ["x": 10, "y": 10, "direction": "down"], "echo": true],
            ["tool": "drag", "args": ["from_x": 10, "from_y": 10, "to_x": 50, "to_y": 50], "echo": true],
            ["tool": "move_mouse", "args": ["x": 10, "y": 10], "echo": true],
            ["tool": "open_app", "args": ["name": .string(noSuchApp)], "echo": true],
            ["tool": "open_url", "args": ["url": "https://example.com"], "echo": true],
        ]
        var glowed = true
        var rows = state.items.count
        var done = await turn(harness, "Do it anyway", .array(operating), mode: .answer) {
            glowed = state.overlay.model.showsControlGlow
        }
        let refusals = saidSince(state, rows)
        check("in Just answer, clicking, typing, keys, scrolling, dragging, moving the pointer and opening things are all refused",
              done && refusals.count == operating.count && refusals.allSatisfy {
                  $0.hasPrefix("RESULT ") && $0.contains("chose \"Just answer\"") && $0.contains("must not operate the computer")
              }, harness.summary(last: 3))
        let actions = state.items.dropFirst(rows).compactMap { item -> TranscriptItem.ActionState? in
            if case .action(_, _, let actionState) = item.kind { return actionState } else { return nil }
        }
        check("each refused step is marked as not done", actions.count == operating.count && actions.allSatisfy { $0 == .failed },
              "\(actions)")
        check("and nothing was clicked, typed or opened, although Wingsuit could have", events.isEmpty && opened.isEmpty,
              "\(events.count) clicks and keys; \(opened)")
        check("the request went to Claude as “Just answer”, without the step rules of Show me how",
              (harness.received.last ?? "").hasPrefix("[mode: answer] [ask: ") && !(harness.received.last ?? "").contains("[steps:"),
              otherwise: harness.received.last?.prefix(80).description ?? "nothing")
        check("in Just answer, the screen edge does not glow", !glowed && !state.overlay.model.showsControlGlow)

        // Circling, and asking for an OK about something that is not to be done.
        await turn(harness, "Circle it", [
            ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]], "echo": true],
        ], mode: .answer)
        check("in Just answer, circling is refused too, and Claude is told why",
              (harness.lastAssistantText ?? "").contains("must not circle anything") && !state.hasHighlights
                  && state.overlay.model.highlights.isEmpty, harness.summary(last: 2))
        rows = state.items.count
        await turn(harness, "Ask me", [["tool": "request_approval", "args": ["action": "Delete the file"], "echo": true]], mode: .answer)
        check("and so is asking for an OK, as nothing is to be done",
              (harness.lastAssistantText ?? "").contains("nothing to ask permission for") && state.approval == nil
                  && !state.items.dropFirst(rows).contains { if case .approval = $0.kind { return true } else { return false } },
              harness.summary(last: 2))

        // Looking is allowed.
        if SafeMode.isOn {
            state.router.capturer.pictureForTesting = practicePicture()
            rows = state.items.count
            done = await turn(harness, "What’s on my screen?", [["tool": "screenshot", "echo": true], ["say": "A practice page. [step 1/2]"]],
                              mode: .answer)
            check("in Just answer, Claude can still look at the screen",
                  done && saidSince(state, rows).first?.hasPrefix("RESULT Screenshot, ") == true
                      && state.items.dropFirst(rows).contains { $0.kind == .action(title: "Looking at your screen", symbol: "eye", state: .done) },
                  harness.summary(last: 3))
            check("an answer is not a step: nothing is watched, no Next Step, no step count, and no mark is shown",
                  harness.lastAssistantText == "A practice page." && !state.offersNextStep && !state.isWatchingStep
                      && !state.stepWatcher.isWatching && state.stepProgress == nil, harness.summary(last: 2))
        }
        state.mode = .act
        check("going back to Do it for me is kept too", harness.defaults.string(forKey: "mode") == "act")

        // Do it for me may open apps. In the self-test that, too, is only noted.
        if SafeMode.isOn {
            rows = state.items.count
            done = await turn(harness, "Open it", [["tool": "open_app", "args": ["name": .string(noSuchApp)], "echo": true]])
            check("in Do it for me, opening an app goes through, and in the self-test nothing is opened on the screen",
                  done && opened == [.app(noSuchApp)] && saidSince(state, rows).first?.hasPrefix("RESULT Opened \(noSuchApp).") == true,
                  "\(opened); \(harness.summary(last: 2))")
        }
    }

    // MARK: - A question asked aloud with the chat closed

    /// In Just answer the answer is all there is to see, so the chat opens with it, without taking
    /// the keyboard. In Do it for me it stays closed, and the menu bar icon tells of the reply.
    private func testAnswerAskedAloud(_ harness: TestHarness) async {
        guard SafeMode.isOn else { return }    // the microphone is only rehearsed in safe mode
        let state = harness.state
        let panel = harness.panel
        let speech = state.speech
        let formerOpensBar = state.opensBarWhileTalking
        let formerPressOnce = state.pressOnceToTalk
        state.setOpensBarWhileTalking(false)
        // Holding the shortcut to talk, as with "Press once to talk" off. The "listening" group tests a single press.
        state.setPressOnceToTalk(false)
        defer {
            state.setOpensBarWhileTalking(formerOpensBar)
            state.setPressOnceToTalk(formerPressOnce)
            state.mode = .act
            state.showPanel(focus: false)
        }

        /// Holds the shortcut with the chat closed, says `words`, lets go, and waits until Claude is done.
        func askAloud(_ words: String, _ steps: JSONValue) async -> Bool {
            let before = harness.received.count
            state.hidePanel()
            state.hotKeyDown()
            let listening = await waitUntil(2) { state.voiceState == .listening }
            let closedMeanwhile = !panel.isVisible
            speech.rehearse(hearing: TestHarness.request(words, steps))
            state.hotKeyUp()
            speech.rehearse(hearing: nil, isFinal: true)
            let answered = await waitUntil(8) { harness.received.count > before && state.phase == .idle }
            return listening && closedMeanwhile && answered
        }

        state.mode = .answer
        var asked = await askAloud("What does this error mean?", [["say": "It means the disk is full."]])
        check("in Just answer, a question asked aloud with the chat closed opens the chat with the answer",
              asked && panel.isVisible && !state.replyWaiting && harness.lastAssistantText == "It means the disk is full."
                  && (harness.received.last ?? "").hasPrefix("[mode: answer] "), harness.summary(last: 2))
        check("without taking the keyboard from the app in front", !panel.isKey)
        asked = await askAloud("And this one?", [["result": "It is a warning, nothing more."]])
        check("also when the answer comes only as Claude finishes", asked && panel.isVisible && !state.replyWaiting
              && harness.lastAssistantText == "It is a warning, nothing more.", harness.summary(last: 2))

        state.mode = .act
        asked = await askAloud("Open my downloads", [["say": "Your downloads are open."]])
        check("in Do it for me the chat stays closed, and the menu bar icon tells of the reply",
              asked && !panel.isVisible && state.replyWaiting && harness.lastAssistantText == "Your downloads are open.",
              harness.summary(last: 2))
    }

    // MARK: - The step count, and Back

    private func testStepCountAndBack(_ harness: TestHarness) async {
        let state = harness.state
        let watcher = state.stepWatcher
        let pictures = (0..<4).compactMap { plainScreen(variant: $0) }
        guard check("pictures of a screen can be made for the steps", pictures.count == 4) else { return }
        state.router.mappingForTesting = wholeScreenMapping()
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = pictures[0]
        let formerSinceInput = watcher.secondsSinceInput
        let formerTimes = (settle: watcher.settleSeconds, between: watcher.secondsBetweenChecks, poll: watcher.pollInterval,
                           later: watcher.laterLooks)
        let formerAdvances = state.advancesStepsByItself
        // Quicker than for a person, as in the tests of watching steps.
        var lastInput = Date.distantPast
        var answers: [StepCheckAnswer] = []
        var asked: [WatchedStep] = []
        watcher.secondsSinceInput = { Date().timeIntervalSince(lastInput) }
        watcher.settleSeconds = 0.25
        watcher.secondsBetweenChecks = 0.1
        watcher.pollInterval = 0.05
        watcher.laterLooks = []
        state.stepCheckForTesting = { step, _, _ in
            asked.append(step)
            await snooze(0.15)
            return answers.isEmpty ? .waiting : answers.removeFirst()
        }
        defer {
            state.stepCheckForTesting = nil
            watcher.secondsSinceInput = formerSinceInput
            watcher.settleSeconds = formerTimes.settle
            watcher.secondsBetweenChecks = formerTimes.between
            watcher.pollInterval = formerTimes.poll
            watcher.laterLooks = formerTimes.later
            state.router.capturer.pictureForTesting = formerPicture
            state.router.mappingForTesting = nil
            state.setAdvancesStepsByItself(formerAdvances)
        }
        /// The user does something, and the screen shows `picture` from then on.
        func userActs(showing picture: CGImage) {
            state.router.capturer.pictureForTesting = picture
            lastInput = Date()
        }
        /// Waits for Claude to have answered with `text`, and for the app to be idle again.
        func answered(_ text: String) async -> Bool {
            await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == text }
        }

        state.setAdvancesStepsByItself(true)
        // A conversation of its own: the stand-in for Claude may still hold next steps from the tests before.
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty }
        state.mode = .guide
        let menu: JSONValue = ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Apple menu"]]]]
        let settings: JSONValue = ["tool": "highlight", "args": ["items": [["x": 520, "y": 360, "label": "System Settings"]]]]
        let followUps: JSONValue = [
            [settings, ["say": "Choose System Settings. [step 2]"]],                 // Next Step
            [menu, ["say": "Open the Apple menu. [step 1/4]"]],                      // Back
            [settings, ["say": "Now choose System Settings. [step 2/4]"]],           // seen done
            [menu, ["say": "Open the Apple menu again."]],                           // Back, without a number
            [["say": "Click Appearance in the sidebar. [step]"]],                    // Next Step, nothing to circle
            [settings, ["say": "Click Dark. [step 3/5]"]],                           // Next Step, more steps than thought
            [["sleep": 0.8], ["say": "All done."]],                                  // Next Step, the end
        ]

        var done = await turn(harness, "Turn on Dark Mode", [menu, ["say": "Open the Apple menu. [step 1/4]"], ["then": followUps]],
                              mode: .guide)
        check("the step count comes from Claude's step mark", done && state.stepProgress?.title == "Step 1 of 4"
              && state.offersNextStep && state.isWatchingStep, "\(state.stepProgress?.title ?? "no count"); \(harness.summary(last: 2))")
        check("the mark itself is not shown", harness.lastAssistantText == "Open the Apple menu.", harness.summary(last: 1))
        check("on the first step there is no Back", !state.offersBack)
        let receivedAtStart = harness.received.count

        // Next Step: Claude numbers the step, and the total carries on.
        state.nextStep()
        done = await answered("Choose System Settings.")
        check("the count goes on with the next step, keeping the total", done && state.stepProgress?.title == "Step 2 of 4",
              "\(state.stepProgress?.title ?? "no count"); \(harness.summary(last: 2))")
        check("from the second step on, Back is offered, and the step is watched",
              state.offersBack && state.isWatchingStep && watcher.step?.instructions == "Choose System Settings.")

        // Back.
        let askedBeforeBack = asked.count
        state.goBackAStep()
        check("Back stops watching the step that was showing, and takes its circle away at once",
              !state.isWatchingStep && !watcher.isWatching && !state.hasHighlights && !state.offersBack && !state.offersNextStep)
        userActs(showing: pictures[1])    // whatever the user does meanwhile belongs to no step
        done = await answered("Open the Apple menu.")
        check("Back asks Claude for the step before, with a message it was told to expect",
              done && harness.received.count == receivedAtStart + 2
                  && (harness.received.last ?? "").hasPrefix("[mode: show] [steps: watched] \(Prompts.backTag)")
                  && (harness.received.last ?? "").contains("pressed Back")
                  && harness.kinds.contains(.note("Going back a step…")),
              otherwise: "\(harness.received.last?.prefix(100) ?? "nothing"); \(harness.summary(last: 3))")
        check("the earlier step is shown with its own number, and Back goes away on the first step",
              state.stepProgress?.title == "Step 1 of 4" && !state.offersBack && state.offersNextStep && state.hasHighlights,
              state.stepProgress?.title ?? "no count")
        await snooze(0.5)
        check("the step that was left is not checked", asked.count == askedBeforeBack, "\(asked.count - askedBeforeBack) checks")
        check("the step shown again is watched as usual",
              state.isWatchingStep && watcher.step?.instructions == "Open the Apple menu." && watcher.step?.labels == ["Apple menu"])

        // The step shown again is done, and Wingsuit sees it.
        answers = [.done]
        userActs(showing: pictures[2])
        done = await answered("Now choose System Settings.")
        check("once that step is done, the next follows by itself, and is counted",
              done && asked.last?.instructions == "Open the Apple menu." && state.stepProgress?.title == "Step 2 of 4"
                  && state.offersBack && harness.kinds.contains(.note("That looks done. Looking for the next step…")),
              "\(state.stepProgress?.title ?? "no count"); \(harness.summary(last: 3))")

        // Back again: Claude leaves out the number this time, so Wingsuit counts back itself.
        state.goBackAStep()
        done = await answered("Open the Apple menu again.")
        check("without a number from Claude, Back counts one step back", done && state.stepProgress?.title == "Step 1 of 4"
              && !state.offersBack, state.stepProgress?.title ?? "no count")

        // Next Step to a step with nothing to circle, then Claude finds there are more steps.
        state.nextStep()
        done = await answered("Click Appearance in the sidebar.")
        check("without a number, the count goes on by one, also for a step with nothing to circle",
              done && state.stepProgress?.title == "Step 2 of 4" && !state.hasHighlights && state.offersBack && state.isWatchingStep,
              "\(state.stepProgress?.title ?? "no count"); \(harness.summary(last: 2))")

        // Just answer has no steps; back in Show me how, the step is still there.
        state.mode = .answer
        check("in Just answer there is no Next Step, no Back, and nothing is watched",
              !state.offersNextStep && !state.offersBack && !state.isWatchingStep && !watcher.isWatching)
        state.mode = .guide
        check("back in Show me how, the step, its count and Back are there again, and it is watched",
              state.offersNextStep && state.offersBack && state.isWatchingStep && state.stepProgress?.title == "Step 2 of 4")

        state.nextStep()
        done = await answered("Click Dark.")
        check("when Claude finds there are more steps, the total follows", done && state.stepProgress?.title == "Step 3 of 5",
              state.stepProgress?.title ?? "no count")

        // Back can't be pressed while Claude works.
        let receivedBeforeEnd = harness.received.count
        state.nextStep()
        _ = await waitUntil(5) { state.phase == .working }
        let offeredWhileWorking = state.offersBack || state.offersNextStep
        state.goBackAStep()
        done = await answered("All done.")
        check("while Claude works there is no Back, and it does nothing",
              done && !offeredWhileWorking && harness.received.count == receivedBeforeEnd + 1
                  && !(harness.received.last ?? "").contains(Prompts.backTag), harness.summary(last: 3))
        check("once Claude is done, the count goes away with Next Step and Back",
              state.stepProgress == nil && !state.offersNextStep && !state.offersBack && !state.isWatchingStep)
        check("no step mark was ever shown", !harness.kinds.contains {
            if case .assistant(let text) = $0 { return text.contains("[step") } else { return false }
        })

        // A new task counts from 1 again, without a total until Claude gives one.
        done = await turn(harness, "Something else", [menu, ["say": "Open the Apple menu. [step]"]], mode: .guide)
        check("a new task is counted from the first step again", done && state.stepProgress?.title == "Step 1"
              && !state.offersBack, state.stepProgress?.title ?? "no count")
        state.dismissHighlights()
        check("Hide Circles ends the step, and its count with it", !state.offersNextStep && !state.offersBack)
        state.mode = .act
    }

    // MARK: - Chat size

    private func testChatSize(_ harness: TestHarness) async {
        let state = harness.state
        let panel = harness.panel
        state.dismissHighlights()
        if !panel.isVisible { state.showPanel(focus: false) }
        // The bar goes back to its place a moment after the circles have gone.
        _ = await waitUntil(3) { !panel.isAside }
        await snooze(0.4)
        let standardFont = ComposerField.standardFontSize
        func fontIs(_ size: CGFloat) -> Bool { panel.composerField?.font?.pointSize == size }
        let start = panel.window.frame
        check("at first the chat is Standard: as wide as it always was, with its text as big",
              state.chatSize == .standard && panel.width == PanelMetrics.width && start.width == PanelMetrics.width && fontIs(standardFont),
              "\(start.width) wide, text \(panel.composerField?.font?.pointSize ?? 0)")
        let visible = panel.window.screen?.visibleFrame ?? .zero
        // Room on both sides to grow without meeting the edge of the screen.
        let hasRoom = start.minX - 60 >= visible.minX && start.maxX + 60 <= visible.maxX

        for size in [ChatSize.large, .small] {
            state.setChatSize(size)
            let width = size.width(standard: PanelMetrics.width)
            let font = size.fontSize(standardFont)
            let applied = await waitUntil(2) { panel.window.frame.width == width && fontIs(font) }
            let frame = panel.window.frame
            check("\(size.title): the chat is \(Int(width)) points wide at once, with \(font)-point text",
                  applied && state.chatWidth == width && panel.width == width,
                  "\(frame.width) wide, text \(panel.composerField?.font?.pointSize ?? 0)")
            let taller = await waitUntil(2) { size == .large ? panel.window.frame.height > start.height : panel.window.frame.height < start.height }
            check("\(size.title): everything in it grows or shrinks with it", taller,
                  "\(panel.window.frame.height) high, was \(start.height)")
            check("\(size.title): it stays on the screen\(hasRoom ? ", with its middle where it was" : "")",
                  visible.contains(panel.window.frame) && (!hasRoom || abs(panel.window.frame.midX - start.midX) <= 1),
                  "\(panel.window.frame) on \(visible), was \(start)")
            check("\(size.title): the size is kept, and chosen at the next start",
                  harness.defaults.string(forKey: "chatSize") == size.rawValue && AppState(defaults: harness.defaults).chatSize == size)
        }
        harness.defaults.set("enormous", forKey: "chatSize")
        check("a saved size that makes no sense is Standard", AppState(defaults: harness.defaults).chatSize == .standard)

        state.setChatSize(.standard)
        let back = await waitUntil(2) { panel.window.frame.width == PanelMetrics.width && fontIs(standardFont) }
        _ = await waitUntil(2) { panel.window.frame.height == start.height }
        check("back at Standard, the chat is exactly as before", back && harness.defaults.string(forKey: "chatSize") == "standard"
              && (!hasRoom || (abs(panel.window.frame.minX - start.minX) <= 0.5 && abs(panel.window.frame.height - start.height) <= 0.5)),
              "\(panel.window.frame), was \(start)")
    }

    // MARK: - Glow styles

    private func testGlowStyles(_ harness: TestHarness) async {
        let state = harness.state
        let overlay = state.overlay
        let formerReducesMotion = overlay.model.reducesMotion
        defer {
            overlay.setControlGlow(false)
            overlay.model.reducesMotion = formerReducesMotion
            state.setGlowStyle(.standard)
            state.setGlowsWhileWorking(true)
        }

        check("at first the glow is Soft, as it always was, and on", state.glowStyle == .soft && overlay.model.glowStyle == .soft && state.glowsWhileWorking)
        var kept = true
        for style in GlowStyle.allCases {
            state.setGlowStyle(style)
            kept = kept && state.glowStyle == style && overlay.model.glowStyle == style
                && harness.defaults.string(forKey: "glowStyle") == style.rawValue && AppState(defaults: harness.defaults).glowStyle == style
        }
        check("each glow style reaches the glow at once, is kept, and is chosen at the next start", kept)
        harness.defaults.set("sparkles", forKey: "glowStyle")
        check("a saved style that makes no sense is Soft", AppState(defaults: harness.defaults).glowStyle == .soft)

        // The glow itself, in each style, as it shows while Claude works.
        overlay.model.reducesMotion = false
        state.setGlowStyle(.soft)
        let idleShare = await cpuShare(seconds: 1.0)
        overlay.setControlGlow(true)
        let shown = await waitUntil(3) { overlay.glowViewForTesting?.isOn == true }
        guard check("the glow is drawn on the screen's edge, in a window clicks go through", shown && overlay.isShownClickThrough
                    && overlay.glowViewForTesting?.hitTest(NSPoint(x: 4, y: 4)) == nil) else { return }
        check("that window is left out of what Claude sees",
              overlay.windowNumber.map { state.router.capturer.excludedWindowNumbers().contains($0) } == true)

        var shares: [String] = []
        for style in GlowStyle.allCases {
            state.setGlowStyle(style)
            let look = style.look(reducesMotion: false)
            let arrived = await waitUntil(2) { overlay.glowViewForTesting?.style == style }
            await snooze(0.45)    // the fade in is over
            guard let view = overlay.glowViewForTesting else { break }
            let moving = view.runningAnimations
            let wanted: Set<String> = look.turnSeconds != nil ? ["turn"] : look.glowBreath != nil || look.lineBreath != nil ? ["breath"] : []
            check("\(style.title): it moves as it should, by itself", arrived && moving.subtracting(["fade"]) == wanted,
                  "\(moving.sorted())")
            // The window server puts the whole screen together again for every frame of it.
            let rates = view.frameRates
            check("\(style.title): it is drawn anew no more often than the glow from the start, 15 times a second (20 for the rainbow's turn)",
                  rates.allSatisfy { $0.most > 0 && $0.most <= ($0.name == "turn" ? 20 : 15) },
                  rates.map { "\($0.name) \($0.most)" }.joined(separator: ", "))
            let opacities = view.shownOpacities
            check("\(style.title): it shows as designed", opacities.container == 1
                  && abs(Double(opacities.glow) - (look.depth > 0 ? look.glowOpacity : 0)) < 0.01
                  && abs(Double(opacities.line) - look.lineOpacity) < 0.01, "\(opacities)")
            let share = await cpuShare(seconds: 1.5)
            shares.append("\(style.title) \(Int((share * 100).rounded()))%")
            check("\(style.title): showing it costs the app almost nothing", share < 0.1,
                  String(format: "%.1f%% of one core, %.1f%% with no glow", share * 100, idleShare * 100))
        }
        info("time the app spends on the glow", "with no glow \(Int((idleShare * 100).rounded()))%; " + shares.joined(separator: ", "))

        // With Reduce Motion, nothing moves.
        overlay.model.reducesMotion = true
        for style in GlowStyle.allCases {
            state.setGlowStyle(style)
            let still = await waitUntil(2) {
                guard let view = overlay.glowViewForTesting else { return false }
                return view.style == style && view.reducesMotion && view.runningAnimations.isDisjoint(with: ["breath", "turn"])
            }
            let opacities = overlay.glowViewForTesting?.shownOpacities
            check("\(style.title), with Reduce Motion: it stays still, and still shows",
                  still && (opacities?.container ?? 0) == 1 && max(opacities?.glow ?? 0, opacities?.line ?? 0) > 0.5,
                  "\(overlay.glowViewForTesting?.runningAnimations.sorted() ?? [])")
        }
        overlay.model.reducesMotion = false

        // Turned off in Settings while Claude works, and on again.
        state.setGlowsWhileWorking(false)
        let went = await waitUntil(2) { !overlay.isShownClickThrough && overlay.glowViewForTesting?.runningAnimations.isEmpty == true }
        overlay.setControlGlow(false)
        overlay.setControlGlow(true)
        await snooze(0.1)
        check("with the glow turned off in Settings, it goes at once and stays away, and that is kept",
              went && !overlay.model.showsControlGlow && !overlay.isShownClickThrough && !AppState(defaults: harness.defaults).glowsWhileWorking)
        state.setGlowsWhileWorking(true)
        check("turned on again while Claude works, it is back", await waitUntil(2) { overlay.isShownClickThrough && overlay.glowViewForTesting?.isOn == true }
              && AppState(defaults: harness.defaults).glowsWhileWorking && AppState(defaults: harness.defaults).glowStyle == state.glowStyle)

        // Off again.
        state.setGlowStyle(.pulse)
        _ = await waitUntil(2) { overlay.glowViewForTesting?.runningAnimations.contains("breath") == true }
        overlay.setControlGlow(false)
        let gone = await waitUntil(2) {
            !overlay.isShownClickThrough && overlay.glowViewForTesting?.isOn == false
                && overlay.glowViewForTesting?.runningAnimations.isEmpty == true
        }
        check("once Claude is done, the glow goes, and nothing of it keeps moving", gone,
              "\(overlay.glowViewForTesting?.runningAnimations.sorted() ?? [])")
    }

    /// The share of one processor core the app used over the next `seconds`.
    private func cpuShare(seconds: Double) async -> Double {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
                + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        }
        let startedAt = Date()
        let before = used()
        await snooze(seconds)
        return (used() - before) / max(Date().timeIntervalSince(startedAt), 0.001)
    }
}
