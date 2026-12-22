import Foundation

// Unit tests for how the pieces of 1.3.0 work together: talking while Claude works, instant commands, waiting, and what
// Claude is told.

func runWholeTests() {
    testWordsForClaudeOrTheMusic()
    testStopOrStopTheMusic()
    testReminderOfWhat()
    testLookingAtTheChat()
    testNotesWithAdditions()
    testWhatClaudeIsTold()
}

private func parsed(_ text: String) -> InstantRequest? { InstantParser.parse(text, knowing: InstantTestMac.context()) }

private func testWordsForClaudeOrTheMusic() {
    section("Together: words for Claude, or for the music")
    typealias Situation = InstantRules.Situation
    func allows(_ text: String, _ situation: Situation) -> Bool {
        guard let request = parsed(text) else {
            expect(false, "“\(text)” isn't understood")
            return false
        }
        return InstantRules.allows(request, in: situation)
    }
    let idle = Situation(hasTimers: true), working = Situation(isWorking: true, hasTimers: true)
    let asked = Situation(claudeAsked: true, hasTimers: true), replied = Situation(claudeJustReplied: true, hasTimers: true)

    // “Wait”, “cancel” and “never mind” as they are said while Claude works: how a correction begins.
    for text in ["wait", "no, wait", "oh wait", "ok wait", "please wait", "stop", "cancel", "cancel that", "never mind"] {
        expect(!allows(text, working) && !allows(text, idle), "“\(text)” is never a command by itself")
    }
    // What doesn't say what it is about is the music, or the screen, with nothing going on.
    let pauses = ["pause", "pause it", "please pause", "mets en pause", "fais pause"]
    let skips = ["skip this", "skip it", "skip", "passe ça"]
    let others = ["next", "the next one", "next one", "previous one", "suivant", "a bit darker", "darker", "brighter", "plus sombre"]
    for text in pauses + skips + others + ["resume", "keep playing", "stop playing", "pause and volume up"] {
        expect(allows(text, idle), "“\(text)” with nothing going on")
        expect(!allows(text, working), "“\(text)” while Claude works is for Claude")
    }
    for text in pauses { expect(allows(text, asked) && allows(text, replied), "“\(text)” is no answer, nor about what Claude did") }
    for text in skips { expect(!allows(text, asked) && allows(text, replied), "“\(text)” can be an answer; after a reply it is the song Claude put on") }
    for text in others { expect(!allows(text, asked) && !allows(text, replied), "“\(text)” can be an answer, or about what Claude did") }
    // What says it is done at once whatever Claude does.
    for text in ["next song", "skip this song", "pause the music", "pause the video", "stop the music", "arrête la musique", "volume up", "louder",
                 "make the screen darker", "brightness up", "screen darker", "set a timer for 5 minutes", "cancel the timer"] {
        expect(allows(text, idle) && allows(text, working), "“\(text)”")
    }
    for text in ["next song", "pause the music", "volume up", "screen darker"] { expect(allows(text, asked) && allows(text, replied), "“\(text)” is no answer") }
}

private func testStopOrStopTheMusic() {
    section("Together: “Hey Wingsuit, stop”, or “stop the music”")
    func heard(_ words: String) -> StopHeard? { StopHeard.of(words, knowing: InstantTestMac.context()) }
    for words in ["stop", "Stop.", "please stop", "no no stop", "wait, stop", "arrête", "use the hey Wingsuit stop"] {
        expectEqual(heard(words), .soon(StopHeard.quiet), "“\(words)” may be the start of more")
    }
    for words in ["stop the", "stop my", "stop playing", "arrête l'", "arrête la", "arrête le", "stop la"] {
        expectEqual(heard(words), .soon(StopHeard.quietInTheMiddle), "“\(words)” is likely to be")
    }
    // Recognition can write a word before it has heard the end of it.
    for words in ["stop the time", "stop the vid", "stop the pod", "stop the count", "stop the mus", "stop my time", "arrête le min", "arrête la mus", "arrête la vid"] {
        expectEqual(heard(words), .soon(StopHeard.quietInTheMiddle), "“\(words)” may be a word cut off")
    }
    for words in ["stop, that's wrong", "stop that", "stop it", "stop everything", "stop, Claude", "stop at the second one", "stop playing around",
                  "arrête tout", "halt", "stop the car"] {
        expectEqual(heard(words), .now, "“\(words)” stops Claude at once")
    }
    for words in ["stop the music", "please stop the music", "wait, stop the music", "stop the timer", "stop the video", "stop playing music",
                  "arrête la musique", "arrête le minuteur", "stop the music and click the blue one", "stop the video in Safari"] {
        expectEqual(heard(words), .somethingElse, "“\(words)” leaves Claude alone")
    }
    for words in ["", "wait", "the other one", "cancel", "cancel the timer", "don't stop the music"] { expectEqual(heard(words), nil, "“\(words)”") }
    expect(StopHeard.quiet < 1 && StopHeard.quietInTheMiddle < ListeningTimings.pressOnce.quiet, "nobody waits long for it")
    // With nothing done instantly, only Claude can be meant.
    expectEqual(StopHeard.of("stop", knowing: nil), .now)
    expectEqual(StopHeard.of("stop the music", knowing: nil), .now)
}

private func testReminderOfWhat() {
    section("Together: a reminder without what it is about")
    for text in ["Remind me in 20 minutes", "wake me in 20 minutes", "rappelle-moi dans 20 minutes", "remind me in 20 minutes please"] {
        expect(parsed(text)?.leavesOutWhat == true, "“\(text)…”")
    }
    for text in ["remind me in 20 minutes to check the oven", "remind me to check the oven in 20 minutes", "set a timer for 5 minutes", "volume up"] {
        expect(parsed(text)?.leavesOutWhat == false, "“\(text)” is all there is")
    }
}

private func testLookingAtTheChat() {
    section("Together: opening the chat to see how it is going")
    var floor = Floor()
    floor.opened(at: 100)
    expect(floor.isTaken(at: 100) && floor.isTaken(at: 100 + Floor.openingLingers - 0.1) && !floor.isTaken(at: 100 + Floor.openingLingers + 0.01),
           "Claude waits a few seconds")
    expect(Floor.openingLingers < Floor.typingLingers / 2 && floor.isInTextField, "the keyboard is the user's all the same")
    floor.typed(at: 104)
    expect(floor.isTaken(at: 104 + Floor.typingLingers - 0.1), "with the first key, as long as for anyone who types")
    floor.opened(at: 105)
    expect(floor.isTaken(at: 104 + Floor.typingLingers - 0.1), "which opening it once more doesn't cut short")

    // Whether they have done anything there, for what Claude is told once its keys have waited long enough.
    var other = Floor()
    expect(!other.onlyLooks)
    other.opened(at: 100)
    expect(other.onlyLooks, "nothing has been done in it yet")
    other.opened(at: 103)
    expect(other.onlyLooks, "nor with the shortcut pressed once more")
    other.typed(at: 104)
    expect(!other.onlyLooks, "a key is something")
    other.opened(at: 105)
    expect(!other.onlyLooks, "and stays that")
    other.typingEnded()
    other.opened(at: 110)
    expect(other.onlyLooks, "until what was typed has gone")
    other.typingEnded()
    expect(!other.onlyLooks && !other.isInTextField)
}

private func testNotesWithAdditions() {
    section("Together: what goes to Claude with something added")
    let now = Date(timeIntervalSince1970: 1_797_888_720)
    func text(_ additions: [Addition], waiting: String? = nil, done: InstantNotes = InstantNotes()) -> String? {
        AdditionQueue.content(additions, waiting: waiting, done: done, now: now).last?["text"]?.stringValue
    }
    let plain = Addition(rowID: UUID(), text: "make the timer 10 minutes")
    expectEqual(text([plain]), "[added while you work]\nmake the timer 10 minutes", "with nothing else to say, only the words")
    var done = InstantNotes()
    done.add(request: "set a timer for 5 minutes", outcome: "Timer set for 5 minutes.", at: now.addingTimeInterval(-20))
    expectEqual(text([plain], waiting: "[waiting: w1 \"5-minute timer\" at 21:37]", done: done), """
        [added while you work]
        [waiting: w1 "5-minute timer" at 21:37]
        \(InstantNotes.tag) "set a timer for 5 minutes" - Timer set for 5 minutes.]
        make the timer 10 minutes
        """, "the timer it is about, and that Wingsuit set it")
    // Done in part before it turned out to be for Claude.
    let half = Addition(rowID: UUID(), text: "next song and cancel the timer",
                        alreadyDone: InstantNotes.Thing(date: now, request: "next song and cancel the timer", outcome: "Next track."))
    let told = "\(InstantNotes.tag) \"next song and cancel the timer\" - Next track.]"
    expectEqual(text([half]), "[added while you work]\n\(told)\nnext song and cancel the timer")
    expectEqual(AdditionQueue.request("[mode: do]\nopen Safari", with: [half], now: now),
                "[mode: do]\nopen Safari\n\n[added while you work]\n\(told)\nnext song and cancel the timer", "also before the request has gone")
}

private func testWhatClaudeIsTold() {
    section("Together: what Claude is told")
    let all = Prompts.system + ToolCatalog.tools.compactMap(\.description).joined()
    expect(!all.contains("open a menu and click an item") && !all.contains("opening a menu and clicking an item"), "menus are what choose_menu is for")
    expect(Prompts.additionsSection.contains("undo that yourself"), "“no, the other one” is no reason to ask")
    expect(WaitPrompts.section.contains("in every mode"), "a reminder can be set in Just answer too")
    expect(Prompts.additionsSection.contains("or what is left of it"), "something half done isn't done again from the start")
}
