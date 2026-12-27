import Foundation

// Where the pieces of 1.4.0 meet each other, and those of 1.3.0.

func runTogether14Tests() {
    testWhereTheUserWantsIt()
    testBackgroundTagOfAdditions()
    testGivingWayInTheBackground()
    testInstantBesideClaude()
    testFilesGiveWay()
    testFileToolsAndTheScreen()
    testJoiningOn()
    testFirstLook()
}

/// What is said while Claude works can change where it is done, as the request itself says.
private func testWhereTheUserWantsIt() {
    section("Together: where the user wants it done")
    for words in ["do it here instead", "No, not in the background", "Do it here please", "You can take over the screen for this", "you may use my mouse", "Take over my screen, it’s fine",
                  "stop working in the background", "In the foreground, please", "fais-le ici", "Pas en arrière-plan", "Prends le contrôle", "au premier plan s’il te plaît", "Nicht im Hintergrund",
                  "hazlo aquí", "first in the background, then do the rest here instead"] {
        expectEqual(BackgroundWish.place(in: words), .screen, words)
        expectEqual(BackgroundWish.of(words, always: true), BackgroundWish.none, "also with the switch on: \(words)")
    }
    for words in ["in the background please", "do that in the background", "Not here, in the background", "don’t take over my screen", "Please do not take over my screen", "without taking over the screen, sort them",
                  "do it here instead. No, in the background after all", "en arrière-plan plutôt", "you don’t have to do it here, do it in the background"] {
        expectEqual(BackgroundWish.place(in: words), .background, words)
        expect(BackgroundWish.isAsked(words), words)
    }
    // These say nothing about it. Claude, who knows what they mean, can still say that the user has agreed to it.
    for words in ["the other one", "eggs too", "put it where I can see it", "take a picture of my screen", "use the screen recorder", "Mach das Licht aus", "take over from Sam",
                  "What’s on my screen?", "never do that here", "Let me watch my film", ""] {
        expectEqual(BackgroundWish.place(in: words), nil, words)
        expectEqual(BackgroundWish.of(words, always: true), .always, words)
    }
}

private func testBackgroundTagOfAdditions() {
    section("Together: additions say where, as a request does")
    expectEqual(Prompts.addition(["the blue one"], background: true), "[added while you work] [background: on]\nthe blue one")
    expectEqual(Prompts.addition(["the blue one", "no, green"], background: false), "[added while you work] [background: if asked]\nthe blue one\nno, green")
    expectEqual(Prompts.addition(["the blue one"]), "[added while you work]\nthe blue one", "not in Show me how or Just answer, where nothing is done on the Mac")
    func text(_ blocks: [JSONValue]) -> String { blocks.compactMap { $0["text"]?.stringValue }.joined(separator: "|") }
    let one = Addition(rowID: UUID(), text: "here instead")
    expectEqual(text(AdditionQueue.content([one], background: true, waiting: "[waiting: nothing]")), "[added while you work] [background: on]\n[waiting: nothing]\nhere instead",
                "what else Claude is told comes after the tags")
    // The words a request goes out with have its own tag.
    expectEqual(AdditionQueue.request(Prompts.userMessage("sort them", mode: .act, background: true), with: [one]),
                "[mode: do] [ask: important] [background: on]\nsort them\n\n[added while you work]\nhere instead")
}

/// In another app in the background, Claude has no need of the keyboard the user types with.
private func testGivingWayInTheBackground() {
    section("Together: giving way in the background")
    var floor = Floor()
    floor.typed(at: 10)
    expect(floor.isTaken(at: 11) && !floor.isTaken(at: 11, sharesKeyboard: false), "typing in the chat holds up only what needs the keyboard or the screen")
    expectEqual(floor.verdict(waitingSince: 11, now: 11), .wait)
    expectEqual(floor.verdict(waitingSince: 11, now: 11, sharesKeyboard: false), .goAhead)
    floor.typingEnded()
    floor.opened(at: 20)
    expect(floor.isTaken(at: 21) && !floor.isTaken(at: 21, sharesKeyboard: false), "so does opening the chat to look")
    floor.typingEnded()
    floor.shortcutPressed(at: 30)
    expect(floor.isTaken(at: 30.2, sharesKeyboard: false), "but whoever presses the shortcut has something to say")
    floor.talkingBegan()
    expect(floor.isTaken(at: 40, sharesKeyboard: false))
    expectEqual(floor.verdict(waitingSince: 40, now: 45, sharesKeyboard: false), .wait, "and so has whoever talks: the same as on the screen")
    floor.heard(words: true)
    expectEqual(floor.verdict(waitingSince: 40, now: 40 + Floor.longestWait, sharesKeyboard: false), .tellClaude)
    floor.talkingEnded()
    expect(!floor.isTaken(at: 41, sharesKeyboard: false))
}

/// While Claude works in one app in the background, the user has the screen, and more can be done for them right away.
private func testInstantBesideClaude() {
    section("Together: done instantly beside Claude")
    let safari = InstantApp(bundleID: "com.apple.Safari", name: "Safari"), notes = InstantApp(bundleID: "com.apple.Notes", name: "Notes")
    let context = InstantContext(apps: InstantApps([safari, notes, InstantApp(bundleID: "com.apple.finder", name: "Finder")]))
    func allows(_ words: String, _ place: ClaudesPlace?, ask: AskLevel = .important, asksUser: Bool = false) -> Bool {
        guard let request = InstantParser.parse(words, knowing: context) else {
            expect(false, "“\(words)” is understood")
            return false
        }
        var situation = InstantRules.Situation(ask: ask, isWorking: true, claudesPlaces: place.map { [$0] } ?? [], isWaitingForUser: asksUser, hasTimers: true)
        situation.chatIsOpen = true
        return InstantRules.allows(request, in: situation)
    }
    let inNotes = ClaudesPlace(app: "com.apple.notes")
    for words in ["open Safari", "open Notes", "go to youtube.com", "search for banana bread", "open Downloads", "open Wi-Fi settings", "left half", "full screen", "minimize the window",
                  "what’s 15% of 80", "what time is it", "hide Safari", "turn on dark mode", "open your settings", "hide the chat"] {
        expect(allows(words, inNotes), "“\(words)” is for the user, who has the screen")
        expect(allows(words, ClaudesPlace()), "“\(words)”, before Claude has begun in an app")
        expect(!allows(words, nil), "“\(words)” is for Claude while it has the screen itself")
    }
    // What is as likely meant for Claude, what closes something, and what ends Claude's work.
    for words in ["scroll down", "go back", "copy this", "new tab", "close the window", "quit Safari", "take a screenshot", "lock the screen", "turn off the display", "show the desktop", "switch to show me how",
                  "new conversation"] {
        expect(!allows(words, inNotes), "“\(words)” goes to Claude")
    }
    expect(allows("volume 40%", nil) && allows("volume 40%", inNotes) && allows("set a timer for 5 minutes", inNotes), "the rest is as it was")
    // Nothing gets into the app Claude works in.
    let inSafari = ClaudesPlace(app: "com.apple.Safari", isUsualBrowser: true)
    expect(!allows("go to youtube.com", inSafari) && !allows("search for banana bread", inSafari), "a page could open in Claude's window")
    expect(allows("open Safari", inSafari), "going there oneself is as with a click in the Dock")
    expect(!allows("hide Safari", inSafari) && !allows("open Downloads", ClaudesPlace(app: "com.apple.finder")) && !allows("open Wi-Fi settings", ClaudesPlace(app: "com.apple.systempreferences")))
    expect(allows("hide this app", inNotes) && !allows("hide this app", ClaudesPlace(app: "com.apple.Notes", hasUser: true)), "the app in front, unless it is Claude's")
    expect(!allows("open Safari and scroll down", inNotes), "all of it, or none")
    // Who wants to be asked first is.
    expect(!allows("open Safari", inNotes, ask: .everyAction) && allows("open Safari", inNotes, ask: .changes) && !allows("turn on dark mode", inNotes, ask: .changes))
    expect(!allows("open Safari", inNotes, asksUser: true), "with a question of Claude's on screen, it may be the answer")
    // Asked for in the background, a search is Claude's, whether it is working or not.
    for words in ["search for cats in the background", "google cats while I work"] {
        let request = InstantParser.parse(words, knowing: context)
        expect(request?.commands.allSatisfy(\.leavesScreenAlone) == false && BackgroundWish.isAsked(words), "“\(words)”")
    }
    expect([InstantCommand.sound(.mute), .timer(.cancel), .media(.next)].allSatisfy(\.leavesScreenAlone))
}

/// A list of changes to files ends after the one under way once the user has said something more, as a list of actions does.
private func testFilesGiveWay() {
    section("Together: files give way to the user")
    let home = FoldersTestHome()
    home.choose("Downloads")
    for number in 0..<6 { home.write("Downloads/\(number).txt", "\(number)") }
    let disk = home.disk()
    let list: JSONValue = ["summary": "", "folder": "Downloads", "changes": [["do": "move", "from": .array((0..<6).map { .string("\($0).txt") }), "to": "In"]]]
    guard case .success(let plan) = home.plan(list, on: disk) else { return expect(false, home.problem(list)) }
    var runner = home.runner(disk)
    var asked = 0
    // The user begins to talk after the second change, and has said it three looks later.
    runner.pace = { asked += 1; return asked < 3 ? .goOn : asked < 6 ? .wait : .end }
    var begun: [Int] = []
    runner.progress = { begun.append($0) }
    let run = runner.run(plan)
    expect(run.gaveWay && !run.wasStopped && run.failed == nil && !run.isWhole, "it isn't stopped, and nothing went wrong")
    expectEqual(run.done.count, 3, "the folder and two files, each whole")
    expect(begun == [0, 1, 2] && asked == 6, "nothing more was begun while the user talked: \(begun), \(asked)")
    expectEqual(home.names("Downloads/In").count, 2)
    expectEqual(home.names("Downloads").count, 5, "the rest is where it was")
    let reply = FileWording.reply(run, alreadyThere: 0, reader: disk.reader)
    expect(reply.hasPrefix("It ended after 3 of 7 changes, in the order of the list. Done so far: moved 2 files into 1 new folder."), reply)
    expect(!reply.contains("stopped"), reply)
    let undone = runner.undo(run.done)
    expect(undone.back == 3 && home.names("Downloads").count == 6, "and what was done can be undone")
    // Said before anything was done, it is for whoever is about to begin. One that has begun does something.
    runner.pace = { .end }
    let only = runner.run(plan).done
    expectEqual(only.count, 1)
    // Nothing came of it after all: the list goes on.
    expectEqual(runner.undo(only).back, 1)
    var looks = 0
    runner.pace = { looks += 1; return looks < 4 ? .wait : .goOn }
    expect(runner.run(plan).isWhole, "it waits, and goes on")
    // Stopped while it waited.
    runner.pace = { .wait }
    var asks = 0
    runner.isStopped = { asks += 1; return asks > 5 }
    let other: JSONValue = ["summary": "", "folder": "Downloads", "changes": [["do": "move", "from": ["In/0.txt", "In/1.txt"], "to": "Out"]]]
    if case .success(let plan) = home.plan(other, on: disk) { expect(runner.run(plan).wasStopped, "Stop ends a list that waits") } else { expect(false, home.problem(other)) }
}

/// Files have nothing to do with the screen: whoever has it.
private func testFileToolsAndTheScreen() {
    section("Together: tools, and what they need")
    for tool in ToolName.allCases {
        expect(!tool.usesScreen || tool.operatesComputer, tool.rawValue)
        expectEqual(tool.usesScreen, tool.operatesComputer && !tool.worksWithFiles && !tool.managesHelpers, tool.rawValue)
    }
    expect(ToolName.changeFiles.operatesComputer && !ToolName.changeFiles.usesScreen, "changing files is left out where Claude may not act, and takes nobody's screen")
    expect(!ToolName.learnTask.operatesComputer && !ToolName.learnTask.onlyLooks, "watching the user begins in every mode, and not while they have something to say")
    // What only looks is done as asked while the user says something, so nothing may come of it.
    for tool in ToolName.allCases where tool.onlyLooks { expect(!tool.operatesComputer && !tool.keepsMemory, tool.rawValue) }
    let undo = InstantParser.parse("undo", knowing: InstantContext(apps: InstantApps([])))
    expect(undo?.commands == [.page(.undo)])
    if let undo {
        expect(InstantRules.allows(undo, in: InstantRules.Situation()), "“undo” is about what is written in the app in front")
        expect(!InstantRules.allows(undo, in: InstantRules.Situation(claudeChangedFiles: true)), "unless Claude has just changed files")
    }
}

/// What goes on from something is for Claude while it works, or right after it has: only questions could be taken for either.
private func testJoiningOn() {
    section("Together: “and the date too”")
    let context = InstantContext(apps: InstantApps([InstantApp(bundleID: "com.apple.Safari", name: "Safari")]))
    for words in ["and the date too", "the date as well", "also the time", "and the battery", "et la date aussi", "la date aussi"] {
        guard let request = InstantParser.parse(words, knowing: context) else { expect(false, words); continue }
        expect(request.joinsOn, words)
        expect(!InstantRules.allows(request, in: InstantRules.Situation(isWorking: true)), "Claude adds it: \(words)")
        expect(!InstantRules.allows(request, in: InstantRules.Situation(claudeJustReplied: true)), "right after it is done, too: \(words)")
        expect(InstantRules.allows(request, in: InstantRules.Situation()), "with no Claude about, it is a question: \(words)")
    }
    for words in ["what's the date", "the date", "what time is it", "and mute the sound too", "and open Safari"] {
        guard let request = InstantParser.parse(words, knowing: context) else { expect(false, words); continue }
        expect(InstantRules.allows(request, in: InstantRules.Situation(claudeJustReplied: true)), words)
    }
}

/// Which requests go with a picture of the screen.
private func testFirstLook() {
    section("Together: the first look")
    for words in ["Reply to Sam that I'll be late", "click the first link", "Make this plain text", "Can you open my mail?", "Archive the three newsletters", "what does this error mean?", "is that button safe to press",
                  "Mets la facture dans le dossier", "Peux-tu ouvrir la page ?", "Write a thank-you note", "Tell me when the download is done", "when Sam answers, open the chat", "when Sam answers open the chat", "Quand Sam répond, ouvre la conversation", "that one", "yes", "Thanks, now send it",
                  "Remember this page", "Is it done?", "Will you archive them", "Qu’est-ce que c’est que ce bouton ?", "Look up this error online"] {
        expect(FirstLook.isWorthIt(words, mode: .act), "Claude would look at the screen first: \(words)")
    }
    let others = ["Remind me at 5 to call the bank", "in 45 minutes tell me to stretch", "Set a timer for the eggs", "what's the weather in Paris", "Who wrote Moby-Dick?", "how many ounces are in a pound", "Will it rain in Paris tomorrow?",
                  "When does the library open tomorrow?", "Look up the opening hours on the web", "What’s on in Lyon this weekend?", "Rappelle-moi à 17 h d’appeler la banque", "Quel temps fait-il à Lyon ?", "Est-ce que les magasins ferment ce soir ?",
                  "Dans 10 minutes, préviens-moi", "Remember that I write to Sam in French", "I always use Chrome for work, remember that", "J’écris à Sam en français, retiens ça", "Retiens que je préfère Safari", "Thanks!", "Merci beaucoup.", "", "  "]
    for words in others { expect(!FirstLook.isWorthIt(words, mode: .act), "this is plainly about something else: \(words)") }
    expect(FirstLook.isWorthIt("How do I share my screen?", mode: .guide) && !FirstLook.isWorthIt("Remind me at 5", mode: .guide), "how it is done is shown on the screen")
    for words in ["What does this error mean?", "What’s on my screen?", "Who is the person here?", "C’est quoi ?", "Que veut dire cette phrase ?"] {
        expect(FirstLook.isWorthIt(words, mode: .answer), "a question about what is before the user: \(words)")
    }
    for words in others + ["Is it done?", "Write a thank-you note", "How do I share my screen in a call?", "What happened in Paris this week?"] where !words.contains("my screen") {
        expect(!FirstLook.isWorthIt(words, mode: .answer), "Just answer looks only when it is asked about the screen: \(words)")
    }
    expect(!FirstLook.isWorthIt("Make this shorter", mode: .act, attachments: 1) && !FirstLook.isWorthIt("What is this?", mode: .answer, attachments: 1), "with something attached, it is about that")
    expect(!FirstLook.isWorthIt("Archive the newsletters", mode: .act, isInBackground: true), "in the background, Claude gets a picture of one window")
    expect(FirstLook.isWorthIt("Archive this in the background", mode: .act, isInBackground: true), "but it has to see what the user points at")
    expect(FirstLook.isWorthIt("How do I share my screen?", mode: .guide, isInBackground: true) && FirstLook.isWorthIt("What does this mean?", mode: .answer, isInBackground: true), "and nothing is shown or answered in the background")
    expect(!FirstLook.isWorthIt("Tidy my downloads", mode: .act, folders: ["Desk", "Downloads"]) && FirstLook.isWorthIt("Tidy my downloads", mode: .act), "files in a chosen folder need none, and in the Finder they do")
    expect(!FirstLook.isWorthIt("Range mon dossier Téléchargements", mode: .act, folders: ["Téléchargements"]))
    expect(FirstLook.isWorthIt("Put this in Downloads", mode: .act, folders: ["Downloads"]) && FirstLook.isWorthIt("Tidy my downloads", mode: .guide, folders: ["Downloads"]), "but what the user points at is on the screen, and so is how it is done")
    expect(FirstLook.isWorthIt("Close the window", mode: .act, folders: ["", "–"]), "a folder without a name is in no request")
    let prompt = Prompts.system
    expect(prompt.contains("a screenshot Wingsuit took as they asked") && prompt.contains("if none came with the message") && prompt.contains("such as the one that came with the request")
               && prompt.contains("Unless one came with the message, take a screenshot when the question is about the screen"), "Claude knows of it, and takes no other")
}
