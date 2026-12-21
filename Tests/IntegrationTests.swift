import CoreGraphics
import Foundation

// Unit tests for how the features work together: what every picture leaves out, clicks that
// would land in Wingsuit's own windows, quick requests with attachments, the history of a list
// of actions, and the sounds at the end of a request. Called from main.swift.

func runIntegrationTests() {
    testWhatEveryPictureLeavesOut()
    testOwnWindowsInTheWay()
    testQuickRequestsWithAttachments()
    testHistoryOfAList()
    testHistoryOfHowItWasAsked()
    testEndOfRequestSounds()
    testAreaAttachmentCaption()
    testPromptAfterMerging()
}

private func window(_ id: UInt32, pid: Int32, _ frame: CGRect, bundleID: String? = nil, onScreen: Bool = true) -> WindowFacts {
    WindowFacts(windowID: id, bundleID: bundleID, appName: "", processID: pid, frame: frame, layer: 0, isOnScreen: onScreen)
}

private func testWhatEveryPictureLeavesOut() {
    section("Together: every picture leaves out Wingsuit, every window of it, and the off-limits apps")
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let me: Int32 = 10
    let windows = [
        window(1, pid: me, CGRect(x: 400, y: 600, width: 640, height: 200), bundleID: "local.wingsuit.app"),    // the chat
        window(2, pid: me, display, bundleID: "local.wingsuit.app"),                                            // the overlay
        window(7, pid: me, CGRect(x: 200, y: 100, width: 600, height: 500), bundleID: "local.wingsuit.app"),    // History
        window(8, pid: me, CGRect(x: 900, y: 0, width: 24, height: 24), bundleID: "local.wingsuit.app"),        // the menu bar icon
        window(3, pid: 20, CGRect(x: 100, y: 100, width: 800, height: 600), bundleID: "com.1password.1password"),
        window(6, pid: 40, CGRect(x: 0, y: 0, width: 1440, height: 875), bundleID: "com.apple.Safari"),
    ]
    let running = [(bundleID: "local.wingsuit.app", name: "Wingsuit"), (bundleID: "com.1password.1password", name: "1Password"),
                   (bundleID: "com.apple.Safari", name: "Safari")]
    let processes = [(bundleID: "local.wingsuit.app", processID: me), (bundleID: "com.1password.1password", processID: Int32(20)),
                     (bundleID: "com.apple.Safari", processID: Int32(40))]
    let offLimits = CaptureExclusions.plan(windows: windows, runningApps: running, offLimits: ["com.1password.1password"],
                                           ownWindows: [1, 2], display: display)
    expectEqual(offLimits.filter(windows: windows, apps: processes, me: me), CaptureExclusions.Filter(excludedApps: [me, 20]),
                "Wingsuit and the off-limits app are left out whole: History, Settings and dialogs too, and windows that open meanwhile")
    let nothingOff = CaptureExclusions.plan(windows: windows, runningApps: running, offLimits: [], ownWindows: [1, 2], display: display)
    expectEqual(nothingOff.filter(windows: windows, apps: processes, me: me), CaptureExclusions.Filter(excludedApps: [me]),
                "with nothing off limits, Wingsuit alone, whole")
    expectEqual(nothingOff.ownWindows, [1, 2], "its own windows that were asked for are still named")

    // The screen capture may not list Wingsuit among its apps: then its windows go one by one.
    let othersOnly = processes.filter { $0.processID != me }
    expectEqual(offLimits.filter(windows: windows, apps: othersOnly, me: me),
                CaptureExclusions.Filter(excludedApps: [20], excludedWindows: [1, 2, 7, 8]),
                "not listed, every window of Wingsuit's is left out by number, with the off-limits app whole")
    expectEqual(nothingOff.filter(windows: windows, apps: othersOnly, me: me), CaptureExclusions.Filter(excludedWindows: [1, 2, 7, 8]),
                "and with nothing off limits, only Wingsuit's windows")
    let twice = [(bundleID: "local.wingsuit.app", processID: me), (bundleID: "local.wingsuit.app", processID: me)]
    expectEqual(nothingOff.filter(windows: windows, apps: twice, me: me).excludedApps, [me], "a process is named once")
}

private func testOwnWindowsInTheWay() {
    section("Together: a click where one of Wingsuit's own windows is in front")
    let me: Int32 = 10
    let bar = window(1, pid: me, CGRect(x: 400, y: 700, width: 640, height: 120))
    let overlay = window(2, pid: me, CGRect(x: 0, y: 0, width: 1440, height: 900))
    let history = window(7, pid: me, CGRect(x: 200, y: 100, width: 600, height: 500))
    let safari = window(6, pid: 40, CGRect(x: 0, y: 0, width: 1440, height: 875))
    let notes = window(9, pid: 50, CGRect(x: 700, y: 300, width: 300, height: 300))
    let passThrough: Set<UInt32> = [1, 2]
    // Front to back.
    let screen = [overlay, bar, notes, history, safari]
    expect(OwnWindows.cover(CGPoint(x: 300, y: 200), windows: screen, me: me, passThrough: passThrough),
           "History is in front there: the click would land in it, though screenshots don't show it")
    expect(!OwnWindows.cover(CGPoint(x: 750, y: 350), windows: screen, me: me, passThrough: passThrough),
           "another app's window in front of History takes the click")
    expect(!OwnWindows.cover(CGPoint(x: 1200, y: 400), windows: screen, me: me, passThrough: passThrough),
           "beside it, the app underneath takes it")
    expect(!OwnWindows.cover(CGPoint(x: 800, y: 750), windows: screen, me: me, passThrough: passThrough),
           "the chat bar steps aside for Claude's clicks, and the overlay lets every click through")
    let barOverHistory = [overlay, window(1, pid: me, CGRect(x: 250, y: 150, width: 300, height: 100)), history, safari]
    expect(OwnWindows.cover(CGPoint(x: 300, y: 200), windows: barOverHistory, me: me, passThrough: passThrough),
           "through the bar, History behind it is still Wingsuit's")
    let hidden = [overlay, window(7, pid: me, CGRect(x: 200, y: 100, width: 600, height: 500), onScreen: false), safari]
    expect(!OwnWindows.cover(CGPoint(x: 300, y: 200), windows: hidden, me: me, passThrough: passThrough),
           "a window that is not on screen is in nobody's way")
    expect(!OwnWindows.cover(CGPoint(x: 300, y: 200), windows: [], me: me, passThrough: passThrough), "nothing known, nothing refused")
}

private func testQuickRequestsWithAttachments() {
    section("Together: requests with something attached, and Auto")
    // One simple action that doesn't point at what is attached stays quick.
    for text in ["open Safari", "scroll down", "ouvre Safari", "new tab"] {
        expect(QuickRequest.isQuick(text, mode: .act, attachments: 1), "still quick with an attachment: \(text)")
    }
    // About what is attached: a closer look.
    for text in ["what is this?", "open this", "click it", "copy this", "what's in the picture", "open the file",
                 "translate this", "c’est quoi ?", "ouvre ce fichier", "which tab is open", "what app is this",
                 "zoom in here", "copy the text"] {
        expect(!QuickRequest.isQuick(text, mode: .act, attachments: 2), "not quick with attachments: \(text)")
    }
    // The same words, with nothing attached, are as they were.
    for text in ["copy this", "which tab is open", "what app is this"] {
        expect(QuickRequest.isQuick(text, mode: .act), "quick with nothing attached: \(text)")
    }
    expect(!QuickRequest.isQuick("open Safari", mode: .answer, attachments: 1), "Just answer is never quick")
    expect(!QuickRequest.isQuick("open Safari", mode: .guide, attachments: 1), "nor Show me how")
}

private func batchInput(_ actions: String) -> JSONValue {
    json(#"{"actions":"# + actions + "}")
}

private func testHistoryOfAList() {
    section("Together: the history shows each action of a list, as far as it got")
    let doActions = ToolCatalog.qualifiedPrefix + "do_actions"
    let list = batchInput(#"[{"action":"click","x":1,"y":2},{"action":"wait","seconds":1},{"action":"type_text","text":"hunter2"},{"action":"press_key","keys":"cmd+t"}]"#)
    func run(_ end: (inout HistoryDraft) -> Void) -> [HistoryAction] {
        var draft = HistoryDraft(text: "Fill it in", mode: "act", date: Date(timeIntervalSince1970: 0))
        draft.actionStarted(id: "list", toolName: doActions, input: list)
        end(&draft)
        return draft.finish(outcome: .stopped, reply: "", model: "Sonnet 5.5").actions
    }

    let all = run { $0.actionEnded(id: "list", state: .done, progress: ActionBatch.Progress(done: 4)) }
    expectEqual(all.map(\.text), ["Clicked", "Typed text (7 characters)", "Pressed ⌘T"],
                "one line for each action but the wait, without what was typed")
    expectEqual(all.map(\.state), [.done, .done, .done], "all done")
    let stopped = run { $0.actionEnded(id: "list", state: .notDone, progress: ActionBatch.Progress(done: 2)) }
    expectEqual(stopped.map(\.state), [.done, .notDone, .notDone], "stopped after the wait: the click was done, the rest not")
    let failed = run { $0.actionEnded(id: "list", state: .notDone, progress: ActionBatch.Progress(done: 2, failedAt: 2)) }
    expectEqual(failed.map(\.state), [.done, .failed, .notDone], "the action that failed, and what came after it")
    let nothing = run { $0.actionEnded(id: "list", state: .failed, progress: ActionBatch.Progress(done: 0)) }
    expectEqual(nothing.map(\.state), [.notDone, .notDone, .notDone], "refused as a whole: nothing was done")
    let noWord = run { $0.actionEnded(id: "list", state: .failed) }
    expectEqual(noWord.map(\.state), [.failed, .failed, .failed], "without word of how far it got, as the list ended")
    let never = run { _ in }
    expectEqual(never.map(\.state), [.notDone, .notDone, .notDone], "never heard of again in a request that wasn't done: not done")
    let twice = run {
        $0.actionEnded(id: "list", state: .notDone, progress: ActionBatch.Progress(done: 2))
        $0.actionEnded(id: "list", state: .done, progress: ActionBatch.Progress(done: 4))
    }
    expectEqual(twice.map(\.state), [.done, .notDone, .notDone], "the first word on it counts")

    var unreadable = HistoryDraft(text: "x", mode: "act", date: Date(timeIntervalSince1970: 0))
    unreadable.actionStarted(id: "bad", toolName: doActions, input: json(#"{"actions":"click"}"#))
    expect(unreadable.finish(outcome: .done, reply: "", model: "").actions.isEmpty, "a list that can't be read has no lines")

    // Alongside an action by itself.
    var mixed = HistoryDraft(text: "x", mode: "act", date: Date(timeIntervalSince1970: 0))
    mixed.actionStarted(id: "one", toolName: ToolCatalog.qualifiedPrefix + "open_app", input: json(#"{"name":"Safari"}"#))
    mixed.actionStarted(id: "list", toolName: doActions, input: list)
    mixed.actionEnded(id: "one", state: .done)
    mixed.actionEnded(id: "list", state: .notDone, progress: ActionBatch.Progress(done: 1))
    let lines = mixed.finish(outcome: .done, reply: "", model: "").actions
    expectEqual(lines.map(\.text), ["Opened Safari", "Clicked", "Typed text (7 characters)", "Pressed ⌘T"])
    expectEqual(lines.map(\.state), [.done, .done, .notDone, .notDone])

    // Many lists count towards the most kept.
    let full = ActionBatch.maximumActions
    let many = batchInput("[" + Array(repeating: #"{"action":"press_key","keys":"down"}"#, count: full).joined(separator: ",") + "]")
    var long = HistoryDraft(text: "x", mode: "act", date: Date(timeIntervalSince1970: 0))
    let lists = HistoryDraft.maximumActions / full + 3
    for index in 0..<lists { long.actionStarted(id: "list\(index)", toolName: doActions, input: many) }
    let kept = long.finish(outcome: .done, reply: "", model: "")
    expectEqual(kept.actions.count, HistoryDraft.maximumActions, "no more lines than are kept")
    expectEqual(kept.moreActions, lists * full - HistoryDraft.maximumActions, "the rest are counted")
}

private func testHistoryOfHowItWasAsked() {
    section("Together: the history says a request was spoken, and how many things went with it")
    var draft = HistoryDraft(text: "Tidy my desk", mode: "answer", date: Date(timeIntervalSince1970: 0), spoken: true, attachments: 2)
    let entry = draft.finish(outcome: .done, reply: "Done.", model: "Auto · Haiku 5.5")
    expect(entry.spoken && entry.attachments == 2 && entry.mode == "answer" && entry.model == "Auto · Haiku 5.5")
    let data = HistoryLog(entries: [entry]).encoded()
    let text = String(decoding: data, as: UTF8.self)
    expect(text.contains("\"spoken\"") && text.contains("\"attachments\""), "both are kept")
    expectEqual(HistoryLog.decoded(from: data)?.entries, [entry], "and read back")
    let typed = HistoryEntry(date: Date(timeIntervalSince1970: 0), text: "Typed", mode: "act")
    let plain = String(decoding: HistoryLog(entries: [typed]).encoded(), as: UTF8.self)
    expect(!plain.contains("\"spoken\"") && !plain.contains("\"attachments\""), "neither is written when there is nothing to say")
    let odd = json(#"{"entries":[{"date":0,"text":"Odd","spoken":"yes","attachments":-3}]}"#)
    let oddEntry = HistoryLog.decoded(from: Data(odd.serializedString().utf8))?.entries.first
    expect(oddEntry?.spoken == false && oddEntry?.attachments == 0, "nonsense is left out: \(String(describing: oddEntry))")
    var negative = HistoryDraft(text: "x", mode: "act", date: Date(timeIntervalSince1970: 0), attachments: -1)
    expectEqual(negative.finish(outcome: .done, reply: "", model: "").attachments, 0)

    expectEqual(HistoryWording.attachmentsFact(0), nil)
    expectEqual(HistoryWording.attachmentsFact(1), "With 1 attachment")
    expectEqual(HistoryWording.attachmentsFact(3), "With 3 attachments")
    let summary = HistoryWording.summary(of: entry, when: "Today at 9:41")
    expect(summary.contains("Just answer · Today at 9:41 · Spoken · With 2 attachments · Auto · Haiku 5.5 · Done"),
           "a copied request says so too: \(summary)")
    expect(!HistoryWording.summary(of: typed, when: "Today").contains("Spoken"), "not for a typed one")
}

private func testEndOfRequestSounds() {
    section("Together: one sound at a time at the end of a request")
    let outcomes: [RequestOutcome] = [.done, .stopped, .didNotFinish("Stopped, because your Mac was locked."), .failed("No connection.")]
    let replies = ["All done.", "Which folder should I tidy?"]
    var cases = 0
    for outcome in outcomes {
        for doneSoundIsOn in [false, true] {
            for listensOn in [false, true] {
                for reply in replies {
                    for showsStep in [false, true] {
                        let sounds = EndOfRequestSounds.at(outcome, doneSoundIsOn: doneSoundIsOn, listensOnWithSound: listensOn)
                        let notice = DoneNotice.afterRequest(outcome, reply: reply, request: "Tidy", chatIsSeen: false, isOn: true,
                                                             doneSoundPlays: sounds.doneSound, showsStep: showsStep,
                                                             quiet: sounds.quietNotification)
                        let playing = (sounds.doneSound ? 1 : 0) + (notice?.playsSound == true ? 1 : 0) + (listensOn ? 1 : 0)
                        expect(playing <= 1, "\(outcome), done sound \(doneSoundIsOn), listening on \(listensOn): \(playing) sounds")
                        cases += 1
                    }
                }
            }
        }
    }
    expectEqual(cases, 64)
    expectEqual(EndOfRequestSounds.at(.done, doneSoundIsOn: true, listensOnWithSound: false),
                EndOfRequestSounds(doneSound: true, quietNotification: false), "done: the done sound, and the notification says it quietly")
    expectEqual(EndOfRequestSounds.at(.done, doneSoundIsOn: true, listensOnWithSound: true),
                EndOfRequestSounds(doneSound: false, quietNotification: true), "listening on: only its own sound")
    expectEqual(EndOfRequestSounds.at(.stopped, doneSoundIsOn: true, listensOnWithSound: false),
                EndOfRequestSounds(doneSound: false, quietNotification: false), "no done sound for what isn't done")
    expectEqual(DoneNotice.afterRequest(.done, reply: "All done.", request: "Tidy", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: false)?.playsSound, true, "with no sound of Wingsuit's, the notification has one")
    expectEqual(DoneNotice.afterRequest(.didNotFinish("x"), reply: "", request: "Tidy", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: false, quiet: true)?.playsSound, false, "quiet means quiet, whatever it says")
    expectEqual(DoneNotice.afterRequest(.didNotFinish("x"), reply: "", request: "Tidy", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: false)?.playsSound, true, "but a request that didn't finish is heard otherwise")
}

private func testAreaAttachmentCaption() {
    section("Together: a marked part of the screen without the off-limits apps")
    let mapping = ScreenMapping(imageWidth: 1440, imageHeight: 900, displayX: 0, displayY: 0, displayWidth: 1440, displayHeight: 900)
    var area = Attachment(kind: .area)
    area.area = ScreenArea(rect: CGRect(x: 100, y: 100, width: 300, height: 200), displayID: 1, displayNumber: 1,
                           displayCount: 1, mapping: mapping)
    let plain = AttachmentMessage.introduction(of: area, number: nil)
    expect(plain.hasSuffix("use that screenshot's coordinates."), plain)
    area.remark = OffLimits.caption(hiddenApps: ["1Password"])
    let told = AttachmentMessage.introduction(of: area, number: 1)
    expect(told.hasPrefix("Attachment 1: a part of the screen the user marked.")
           && told.hasSuffix("coordinates. Windows of 1Password are hidden for privacy: the user has put that app off limits."),
           "Claude is told, as for a screenshot: \(told)")
}

private func testPromptAfterMerging() {
    section("Together: the system prompt")
    let prompt = Prompts.system
    for heading in ["# Modes", "# Working", "# Asking first", "# Attachments", "# Safety", "# Memory", "# Off-limits apps"] {
        expectEqual(prompt.components(separatedBy: "\n" + heading + "\n").count, 2, "one section \(heading)")
    }
    for tag in ["[mode: do]", "[mode: show]", "[mode: answer]"] {
        expectEqual(prompt.components(separatedBy: "\n" + tag + " ").count, 2, "each mode is explained once: \(tag)")
    }
    expect(prompt.contains("Wingsuit's own windows, such as its chat bar, circles, glow, Settings and History, never appear in screenshots."),
           "every window of Wingsuit's is said to be left out")
    expect(!prompt.contains("The Wingsuit window"), "not only the chat, as before")
    expect(prompt.contains("do_actions") && prompt.contains(Prompts.stepMarker) && prompt.contains("press Back"))
    expect(!prompt.contains("\n\n\n"), "no empty sections")
}
