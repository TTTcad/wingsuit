import Foundation

// What the review of 1.4.0 as a whole found.

func runWhole14Tests() {
    testCopyingInTheBackground()
    testNameWrittenAnotherWay()
    testWordCount()
    testChangeThatEndsLate()
    testHalfOfATextToAskFor()
    testTextThatWasLeftOut()
    testFieldsForCodes()
    testUndoOnADiskThatWasConnectedAgain()
    testUndoThatIsAboutFiles()
    testPictureWithWhatIsOnlyToBeAnswered()
    testWhatLiesOverAWindow()
    testWhatToolsSay()
}

/// After Stop, a change to files isn't waited for. What it came to gets into the history all the same.
private func testChangeThatEndsLate() {
    section("Whole: a change to files that ends late")
    func draft() -> HistoryDraft {
        var draft = HistoryDraft(text: "Sort them", mode: "act", date: Date())
        draft.actionStarted(id: "a", toolName: "change_files", input: ["folder": "Downloads", "changes": [["do": "move", "from": ["a.txt", "b.txt"], "to": "In"]]])
        return draft
    }
    // Claude Code had an answer, or none, before the request was over.
    for isAnswered in [true, false] {
        var late = draft()
        if isAnswered { late.actionEnded(id: "a", state: .failed) }
        _ = late.finish(outcome: .stopped, reply: "", model: "")
        expectEqual(late.unreported, ["a": 0], "answered: \(isAnswered)")
    }
    var before = draft()
    before.actionEnded(id: "a", state: .failed)
    before.actionReworded(id: "a", text: "Moved 1 file, then stopped")
    before.actionEnded(id: "a", state: .done)
    let entry = before.finish(outcome: .stopped, reply: "", model: "")
    expectEqual(entry.actions.map(\.text), ["Moved 1 file, then stopped"], "over before the request is")
    expectEqual(entry.actions.map(\.state), [.done])
    expect(before.unreported.isEmpty)
    // One of which it was known stays as it was.
    var known = draft()
    known.actionReworded(id: "a", text: "Moved 1 file, then stopped")
    known.actionEnded(id: "a", state: .notDone)
    known.actionReworded(id: "a", text: "Something else")
    known.actionEnded(id: "a", state: .done)
    let kept = known.finish(outcome: .done, reply: "", model: "")
    expectEqual(kept.actions.map(\.text), ["Moved 1 file, then stopped"])
    expectEqual(kept.actions.map(\.state), [.notDone])
    expect(known.unreported.isEmpty)
}

/// Whatever copies to the clipboard is left alone in the background, by whatever name. The names are those of the Mac's own apps.
private func testCopyingInTheBackground() {
    section("Whole: the clipboard stays the user's")
    for action in ["copy:", "copyFont:", "copyRuler:", "cmdCopyAsPathname:", "cmdCopyAsLink:", "performCopyiCloudLink:", "cmdCreateOrCopyiCloudLink:", "copyLink:", "copyText:", "copySearchTerms:",
                   "copyEventLink:", "copyLinkToClipboard:", "copyCurrentSelectionToPasteboard:", "copyResourceFilePathToClipboard:", "copyToPasteboard:", "onCopyWithLink:", "_copyEvents:", "copyAsPDF:"] {
        expectEqual(BackgroundRules.refusal(action: action), BackgroundRules.clipboard, action)
    }
    // Another copy of something, or one somewhere else, and what only sounds like it.
    for action in ["copyMessagesToMailbox:", "copyValuesToNote:", "copyTo:", "copyItemsIntoFolder:", "duplicate:", "makeCopy:", "saveACopy:", "showCopyright:", "copyrightInfo:", "cmdResumeCopy:", "commit:", "perform:"] {
        expectEqual(BackgroundRules.refusal(action: action), nil, action)
    }
    let path = MenuEntry(title: "Copy “a.pdf” as Pathname", key: "C", modifiers: 2, action: "cmdCopyAsPathname:")
    expectEqual(BackgroundRules.refusal(for: path, menu: 3, of: 8), BackgroundRules.clipboard)
    guard let combo = try? KeyCombo.parse("cmd+alt+c") else { return expect(false, "⌥⌘C") }
    expectEqual(BackgroundRules.refusal(for: combo, in: "com.apple.finder"), BackgroundRules.clipboard, "the path of a file, in the Finder")
    expectEqual(BackgroundRules.refusal(for: combo, in: "com.apple.iWork.Pages"), nil, "a style, in Pages: there the name of the item tells")
}

/// Recognition changes its mind about “Hey Wingsuit” once it has called: what comes after it is the request all the same.
private func testNameWrittenAnotherWay() {
    section("Whole: “Hey Wingsuit”, written another way")
    /// “*” at the end: marked as the end of a phrase.
    func requests(_ first: String, _ reports: String...) -> [String] {
        guard var transcript = WakeTranscript(heard: first.replacingOccurrences(of: "*", with: ""), endsPhrase: first.hasSuffix("*")) else { return ["not called"] }
        return reports.map { report in
            transcript.update(report.replacingOccurrences(of: "*", with: ""), endsPhrase: report.hasSuffix("*"))
            return WakePhrase.tidied(transcript.request)
        }
    }
    // As in the recording in which it was seen.
    expectEqual(requests("Hey Wingsuit what's", "Hey Wingsuit the", "Hey, what's the the weather", "Hey, what's what's the weather", "Hey Siri, what's the weather", "Hey Siri, what's the weather tomorrow",
                         "Hey Siri, what's the weather tomorrow?").last, "What's the weather tomorrow?")
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit volume", "Hey Siri, volume up."), ["Volume", "Volume up."])
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit volume", "Hey Siri, volume up.", "Hey Wingsuit, volume up."), ["Volume", "Volume up.", "Volume up."], "and back again")
    // The name is gone altogether, for a moment or for good.
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit what's weather", "Hey, what's the weather", "Hey, what's the weather tomorrow?"), ["What's weather", "What's the weather", "What's the weather tomorrow?"])

    // What comes after a pause is something new, whether macOS marks that or not.
    expectEqual(requests("Hey Wingsuit*", "What's", "What's the weather tomorrow?").last, "What's the weather tomorrow?")
    expectEqual(requests("Hey Wingsuit", "What's", "What's the weather tomorrow?").last, "What's the weather tomorrow?")
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit open the door*", "Please open the door now"), ["Open the door", "Open the door Please open the door now"])
    expectEqual(requests("Hey Wingsuit open the door*", "Please open the door now"), ["Open the door Please open the door now"], "also when it had ended as Wingsuit was called")
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit open the door", "Open the door"), ["Open the door", "Open the door Open the door"], "said twice")
    expectEqual(requests("Hey Wingsuit", "Hey Wingsuit close all windows", "Except the ones in Safari"), ["Close all windows", "Close all windows Except the ones in Safari"])
    // Said again with more to it, where macOS doesn't mark the pause: no word of it is taken for the name.
    let time = "Hey Wingsuit, what's the time", inTokyo = "What's the time in Tokyo right now"
    for (first, then) in [(time, inTokyo), ("Hey Wingsuit, open the door", "Don't open the door of the garage"), ("Dis, hey Wingsuit, quelle heure est-il", "Quelle heure est-il à Tokyo maintenant"),
                          ("Hey Wingsuit, call Anna Dupont", "Please call Anna Dupont at work")] {
        expectEqual(requests("Hey Wingsuit", first, then).last?.hasSuffix(then), true, "\(first)… \(then): \(requests("Hey Wingsuit", first, then))")
    }
    // Nor once another recognition has heard it all again, and written the name another way, whether the pause is marked or not.
    for mark in [false, true] {
        var transcript = WakeTranscript(heard: time)
        transcript?.hearAgain()
        transcript?.update("Hey Siri, what's the time", endsPhrase: mark)
        transcript?.update(inTokyo)
        expectEqual(transcript?.request, "what's the time What's the time in Tokyo right now")
        transcript = WakeTranscript(heard: "Hey Wingsuit, open the door")
        transcript?.hearAgain()
        transcript?.update("A wind suit, open the door", endsPhrase: mark)
        transcript?.update("Don't open the door of the garage")
        expect(transcript?.request.hasSuffix("Don't open the door of the garage") == true, transcript?.request ?? "?")
    }
    // Heard again without either “hey” or the name: what it begins with is the request.
    var gone = WakeTranscript(heard: time)
    gone?.hearAgain()
    gone?.update("What's the time in Tokyo")
    expectEqual(gone?.request, "What's the time in Tokyo")
    // It can be heard again after that, as nothing has begun anew.
    var transcript = WakeTranscript(heard: "Hey Wingsuit volume")
    transcript?.update("Hey Siri, volume.")
    expect(transcript?.canHearAgain == true)
    transcript?.hearAgain()
    transcript?.update("Hey Wingsuit, volume up")
    expectEqual(transcript?.request, "volume up")
}

private func testWordCount() {
    section("Whole: how many words were heard")
    var spoken = SpokenText()
    expectEqual(spoken.wordCount, 0)
    spoken.update("What time is it?")
    expectEqual(spoken.wordCount, 4)
    spoken.hearAgain()
    spoken.update("What time")
    expectEqual(spoken.wordCount, 4, "until it has got as far")
    spoken.update("What time is it")
    expectEqual(spoken.wordCount, 4, "without its mark, it is as many")
    spoken.update("What time is it in Tokyo")
    expectEqual(spoken.wordCount, 6)
}

// MARK: - Teaching

private let desk = TaughtPlace(app: "Helpdesk", bundleID: "com.example.helpdesk", window: "Search")
private func desk(_ window: String) -> TaughtPlace { TaughtPlace(app: desk.app, bundleID: desk.bundleID, window: window) }

private func notes(_ events: [TaughtEvent]) -> TeachNotes {
    var notes = TeachNotes()
    events.forEach { notes.note($0) }
    return notes
}

private func press(_ number: Int, _ kind: TaughtControl.Kind, _ name: String, in place: TaughtPlace) -> TaughtEvent {
    .pressed(number, on: TaughtControl(kind: kind, name: name), button: .left, times: 1, held: [], in: place)
}

/// Types `typed` in a search field, picks what comes up and goes on, and gives what Claude is told if it is to ask for that text.
private func told(_ typed: String, picks picked: String?, then window: String, _ button: String) -> String {
    var done = notes([.typed(typed, field: TaughtControl(kind: .searchField, name: "Search"), in: desk)] + (picked.map { [press(1, .item, $0, in: desk)] } ?? []) + [press(2, .button, button, in: desk(window))])
    done.setUse(.askEachTime, ofText: 1)
    return Prompts.teachMessage(done, language: "en")
}

/// Of a text that stays on the Mac, no word is told: its last one is what the names of what was picked are known by, and must not
/// be taken out before the whole.
private func testHalfOfATextToAskFor() {
    section("Whole: no half of a text to ask for is told")
    for (typed, picked, name) in [("Anna Dupont", "Ticket 4411 Anna Dupont open", "Anna Dupont"), ("Dr Maria Keller", "Patient: Dr Maria Keller, 41", "Dr Maria Keller"), ("Project Falcon", "Q3 Project Falcon review", "Project Falcon")] {
        let message = told(typed, picks: picked, then: "\(name) – Helpdesk", "Reply to \(name)")
        expect(message.contains("window “[text 1] – Helpdesk”") && message.contains("the button “Reply to [text 1]”"), "“\(typed)”: \(message)")
        for word in typed.split(separator: " ") { expect(!message.contains(word), "“\(typed)”: \(message)") }
    }
    // As lists of people write it, or with something in between.
    for (typed, picked) in [("Anna Dupont", "Dupont, Anna (Paris)"), ("anna dup", "Dupont, Anna (Paris)"), ("dup", "Dupont, Anna (Paris)"), ("Anna Dupont", "Dupont Anna"), ("Anna Dupont", "4411 – Dupont, Anna – open")] {
        for (window, button) in [("Dupont, Anna – Helpdesk", "Reply to Dupont, Anna"), ("Anna Dupont – Helpdesk", "Reply to Anna Dupont"), ("Helpdesk: Dupont, Anna", "Open DUPONT Anna")] where typed != "dup" || picked.contains(",") {
            let message = told(typed, picks: picked, then: window, button)
            expect(!message.lowercased().contains("anna") && !message.lowercased().contains("dupont") && message.contains("Helpdesk"), "“\(typed)”, \(window): \(message)")
        }
    }
    let between = told("Anna Dupont", picks: nil, then: "Anna M. Dupont – Helpdesk", "Write to anna.dupont@example.com")
    expect(between.contains("window “[the match for text 1] – Helpdesk”") && !between.lowercased().contains("anna") && !between.lowercased().contains("dupont"), between)
    let long = told("Falconer Omar", picks: nil, then: "Desk", "Reply to Omar Falconer")
    expect(!long.contains("Omar"), "its first word at the end of a name is no text that was cut short: \(long)")
    // One word of it alone is an ordinary one, and so is a name that has only some of them.
    let project = told("Project Falcon", picks: "Q3 Project Falcon review", then: "Helpdesk", "New Project")
    expect(project.contains("the button “New Project”"), project)
    expect(told("anna dup", picks: nil, then: "Helpdesk", "Reply to Anna Duval").contains("“Reply to Anna Duval”"))

    func stretches(_ typed: String, isBegun: Bool = false, _ name: String) -> [String] {
        TeachNotes.stretches(of: typed.split(separator: " ").map(String.init), isBegun: isBegun, in: name).map { String(name[$0]) }
    }
    expectEqual(stretches("anna dupont", "To Ánna and Dupont, or Dupont/Anna"), ["Ánna and Dupont", "Dupont/Anna"])
    expectEqual(stretches("anna dupont", "Dupont, Anna – Dupont (Anna)"), ["Dupont, Anna", "Dupont (Anna"])
    expectEqual(stretches("anna dup", "Dupont, Anna"), [])
    expectEqual(stretches("anna dup", isBegun: true, "Dupont, Anna"), ["Dupont, Anna"])
    expectEqual(stretches("an an", "an and an"), ["an and an"], "a word twice has to be there twice")
    expectEqual(stretches("anna", "anna"), [], "a single word is looked for as it is")
    expectEqual(stretches("a b", ""), [])
}

/// A text left out is kept back as well as one to ask for: it may be a secret, typed in the wrong field.
private func testTextThatWasLeftOut() {
    section("Whole: a text left out")
    let secret = "Summer2026! blue", login = desk("Sign In")
    let page = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Shop", page: "https://example.com/")
    let results = TaughtPlace(app: "Safari", bundleID: "com.example.safari", window: "Results for \(secret)", page: "https://example.com/search/Summer2026%21%20blue")
    var done = notes([press(1, .button, "Start", in: page), .typed(secret, field: TaughtControl(kind: .textField, name: "Email"), in: page), press(2, .button, "Next", in: results),
                      press(3, .link, "Search for \(secret)", in: results), press(4, .button, "Open", in: login)])
    let pictures = [1: Set(["com.example.safari"]), 2: ["com.example.safari"], 3: ["com.example.safari"], 4: ["com.example.helpdesk"]]
    var asked = done
    asked.setUse(.askEachTime, ofText: 1)
    done.leaveOut(text: 1)
    expect(done.texts.isEmpty && done.steps.count == 4, "it is gone from the card")
    expectEqual(TeachPictures.chosen(for: done, having: pictures), TeachPictures.chosen(for: asked, having: pictures), "no picture goes that wouldn't if it were to be asked for")
    expectEqual(TeachPictures.chosen(for: done, having: pictures), [1, 4])
    let message = Prompts.teachMessage(done, language: "en")
    expect(!message.contains("Summer") && !message.contains("blue") && message.contains("window “Results for [left out]”") && message.contains("the link “[left out]”") && message.contains("web page https://example.com/:"), message)
    expect(!message.contains("typed") && Prompts.teachSystem.contains("[left out]"), "Claude isn't told that anything was typed, and what the mark is for: \(message)")
    // What was picked for it says as much, and a step taken away before it changes nothing.
    var two = notes([.typed("Hello", field: nil, in: desk), .typed("Anna Dup", field: nil, in: desk), press(1, .item, "Dupont, Anna (Paris)", in: desk), press(2, .button, "Write to Dupont", in: desk("Dupont, Anna"))])
    two.leaveOut(text: 1)
    two.leaveOut(text: 2)
    let both = Prompts.teachMessage(two, language: "en")
    expect(!both.contains("Dupont") && !both.contains("Anna") && both.contains("the item “[left out]”") && both.contains("window “[left out]”"), both)
    // A slip that was typed again where it belongs: the task needs it, and Claude is given it anyway.
    var slip = notes([.typed("john", field: nil, in: desk), press(1, .searchField, "Find", in: desk), .typed("john smith", field: nil, in: desk), press(2, .item, "John Smith", in: desk), press(3, .item, "", in: desk)])
    slip.leaveOut(text: 1)
    expect(Prompts.teachMessage(slip, language: "en").contains("the item “John Smith”"), Prompts.teachMessage(slip, language: "en"))
    expectEqual(TeachPictures.chosen(for: slip, having: [1: [], 3: []]), [1, 3])
    slip.setUse(.askEachTime, ofText: 2)
    expect(Prompts.teachMessage(slip, language: "en").contains("the item “[text 2]”"), "to be asked for, it goes by that: \(Prompts.teachMessage(slip, language: "en"))")
    expectEqual(TeachPictures.chosen(for: slip, having: [1: [], 3: []]), [], "and the slip shows it, too")
    // What wasn't kept, as keys pressed in a drawing app, was no text: the pictures are what Claude needs then.
    var keys = notes([.typed(nil, field: nil, in: desk), press(1, .item, "", in: desk)])
    expectEqual(TeachPictures.chosen(for: keys, having: [1: []]), [])
    keys.leaveOut(text: 1)
    expectEqual(TeachPictures.chosen(for: keys, having: [1: []]), [1])
    expect(keys.forClaude() == keys)
}

private func testFieldsForCodes() {
    section("Whole: codes by any name")
    func use(_ text: String, _ field: String) -> TaughtText.Use { TaughtText(id: 1, text: text, field: TaughtControl(kind: .textField, name: field), place: desk).use }
    for field in ["Authentication code", "Enter code", "6-digit code", "Code de confirmation", "Code", "SMS code:", "Bestätigungscode", "Entrez les 6 chiffres", "Login code", "Verification code"] {
        expectEqual(use("482913", field), .askEachTime, field)
        expectEqual(use("482 913", field), .askEachTime, field)
    }
    for (text, field) in [("90210", "Zip code"), ("10115", "Postcode"), ("75011", "Code postal"), ("0514", "Area code"), ("1234", "Country code"), ("482913", "Promo code"), ("482913", "Product code"),
                          ("482913", "Code produit"), ("482913", "Amount"), ("Meet at 5", "Code"), ("123", "Code"), ("482913482913", "Code"), ("482913", "Codec")] {
        expectEqual(use(text, field), .sameEachTime, "\(field) \(text)")
    }
}

// MARK: - Files

/// A network drive has another number each time it is connected, and so may a stick. The files on it are the same.
private func testUndoOnADiskThatWasConnectedAgain() {
    section("Whole: undoing changes once a disk was connected again")
    func later(_ steps: [DoneStep], number: UInt64 = 0) -> [DoneStep] {
        steps.map { step in
            var step = step
            step.facts?.identity.device += 7
            step.facts?.identity.number += number
            step.original?.identity.device += 7
            return step
        }
    }
    func change() -> (test: FoldersTestHome, done: [DoneStep]) {
        let test = FoldersTestHome()
        test.choose("Share")
        for name in ["a.pdf", "b.pdf", "c.txt"] { test.write("Share/\(name)", name) }
        let run = test.change(["folder": "Share", "changes": [["do": "move", "from": ["a.pdf"], "to": "In"], ["do": "rename", "from": ["b.pdf"], "to": "B.pdf"], ["do": "copy", "from": ["B.pdf"], "to": "In"],
                                                              ["do": "trash", "from": ["c.txt"]], ["do": "new_folder", "to": "Empty"]]])
        expect(run?.isWhole == true, run?.failed?.problem.message ?? "no run")
        test.write("Share/Empty/.DS_Store")
        return (test, run?.done ?? [])
    }
    let (test, done) = change()
    expectEqual(test.runner(test.disk()).undo(later(done)), FileRunner.Undone(back: 6))
    expect(test.names("Share").filter { !$0.hasPrefix(".") } == ["a.pdf", "b.pdf", "c.txt"], "\(test.names("Share"))")
    expectEqual(test.inTrash, ["B.pdf", "Empty"], "what goes to the Trash is still made sure of")
    let (other, changed) = change()
    let refused = other.runner(other.disk()).undo(later(changed, number: 1))
    expect(refused.back == 0 && refused.obstacles.filter { $0 == .notInTrash }.count == 1 && refused.obstacles.filter { $0 == .changed }.count == refused.obstacles.count - 1, "something else is something else: \(refused.obstacles)")
}

/// “Undo that” is about the files for as long as the chat offers to undo them, and “undo” right after Claude has changed them.
private func testUndoThatIsAboutFiles() {
    section("Whole: undoing files by saying so")
    let changedAt = Date(timeIntervalSince1970: 1_000_000)
    func undo(after seconds: Double, ended: Double? = nil, undoKey: Double? = nil) -> [Bool] {
        let means = InstantRules.undoIsForFiles(changedAt: changedAt, endedAt: ended.map(changedAt.addingTimeInterval), undoKeyAt: undoKey.map(changedAt.addingTimeInterval), now: changedAt.addingTimeInterval(seconds), seconds: 120)
        return [means.that, means.alone]
    }
    expectEqual(undo(after: 30), [true, true])
    expectEqual(undo(after: 130, ended: 5), [true, false], "“undo that” still is, two minutes later")
    expectEqual(undo(after: 3600, ended: 5), [true, false])
    expectEqual(undo(after: 200, ended: 150), [true, true], "a long request counts from its end")
    expectEqual(undo(after: 200, ended: 150, undoKey: 170), [false, false], "but what was pasted since is what ⌘Z takes back")
    expectEqual(undo(after: 200, ended: 150, undoKey: -20), [true, true])
    func isInstant(_ text: String, _ situation: InstantRules.Situation) -> Bool {
        InstantParser.parse(text, knowing: InstantContext(apps: InstantApps([]))).map { InstantRules.allows($0, in: situation) } ?? false
    }
    for text in ["undo that", "undo it"] { expect(!isInstant(text, .init(filesCanBeUndone: true)) && isInstant(text, .init()), text) }
    expect(isInstant("undo", .init(filesCanBeUndone: true)) && !isInstant("undo", .init(claudeChangedFiles: true, filesCanBeUndone: true)))
    expect(isInstant("copy this", .init(claudeChangedFiles: true, filesCanBeUndone: true)))
}

// MARK: - The screen

/// Whatever is on the screen stays there with what only asks for words, also when it isn't put as a question.
private func testPictureWithWhatIsOnlyToBeAnswered() {
    section("Whole: no picture with what is only to be answered")
    for words in ["Tell me a joke", "Tell me another joke", "Tell me a scary story", "Explain quantum computing", "Translate good morning into Japanese", "Give me a recipe for pancakes", "Search the web for flights to Rome", "No thanks",
                  "Forget it", "Forget what I said about Sam", "Oublie que je préfère Safari", "Convert 5 miles to kilometres", "Define entropy", "Look up flights to Rome", "Google flights to Rome", "Tell me about black holes", "Can you explain quantum computing?", "Please tell me a joke",
                  "Raconte-moi une blague", "Explique-moi comment marche un volcan", "Traduis bonjour en japonais", "Peux-tu m’expliquer pourquoi il neige ?", "Donne-moi une recette de crêpes"] {
        expect(!FirstLook.isWorthIt(words, mode: .act), words)
    }
    for words in ["Explain the error", "Translate the email into French", "Translate it", "Explain", "Suggest a reply", "Spell check the document", "Convert the file to PDF", "Look up this error online", "Explain what it says", "Tell me about the open file",
                  "Tell me when the download is done", "Write a thank-you note", "Google Chrome is stuck", "Look up my next appointment", "Traduis le mail", "Explique-moi l’erreur", "Explain this and tell me a joke", "Open Mail and tell me a joke"] {
        expect(FirstLook.isWorthIt(words, mode: .act), words)
    }
}

/// Of the small windows over Claude's, those of another window of the app are left alone: the user may be signing in there.
private func testWhatLiesOverAWindow() {
    section("Whole: what lies over a window and belongs to it")
    let ours = ScreenWindow(number: 1, frame: CGRect(x: 100, y: 80, width: 800, height: 600))
    func over(_ number: UInt32, layer: Int = 0, _ x: CGFloat = 200, _ size: CGFloat = 300) -> ScreenWindow { ScreenWindow(number: number, layer: layer, frame: CGRect(x: x, y: 100, width: size, height: 200)) }
    func belongs(_ above: [ScreenWindow], others: Set<UInt32> = [], floating: [CGRect]? = nil) -> [UInt32] { ours.belongings(above, others: others, floating: floating).map(\.number).sorted() }
    expectEqual(belongs([]), [])
    expectEqual(belongs([over(2), over(3)]), [2, 3], "a sheet, and a pop-over on it")
    expectEqual(belongs([over(4), over(3), over(2)], others: [3]), [2], "a bubble over another window is that one's")
    expectEqual(belongs([over(4), over(3, 2000), over(2)], others: [3]), [2], "wherever that window is")
    expectEqual(belongs([over(5, 890, 40), over(6, 950)]), [], "what hardly lies over it, or not at all, isn't in its picture")
    let menu = over(9, layer: 101), palette = over(8, layer: 3, 400)
    expectEqual(belongs([menu, palette, over(3), over(2)], others: [3]), [2, 8, 9], "what floats over everything belongs to it while the user is elsewhere")
    expectEqual(belongs([menu, palette, over(3), over(2)], others: [3], floating: []), [2], "and to the user's while they are in another one")
    expectEqual(belongs([menu, palette, over(3)], others: [3], floating: [menu.frame]), [9], "but for a menu that came up because of Claude")
    expectEqual(belongs([menu, palette], others: [8]), [9], "never what is known to be another's")
    let floats = ScreenWindow(number: 1, layer: 3, frame: ours.frame)
    expectEqual(floats.belongings([menu, palette, over(7, layer: 3)], others: [8], floating: []).map(\.number), [7], "a window that floats itself has others as high as it is")
}

// MARK: - What Claude is told

private func testWhatToolsSay() {
    section("Whole: what Claude is told once")
    func control(_ tool: String) -> String { ToolCatalog.tools.first { $0.name == tool }?.inputSchema["properties"]?["control"]?["description"]?.stringValue ?? "" }
    expect(!control("click").contains("menu") && control("click") == control("scroll") && control("choose_menu").contains("pop-up menu"), "pop-up menus are choose_menu's")
    expect(!Prompts.system.contains("learn_task") && !Prompts.system.contains("Every tool that changes something returns"), "files are changed without a picture")
    expect(Prompts.filesSection.contains("looked through or, in do mode, changed"), "no folder is asked for in vain")
    func said(_ flag: String) -> String { ToolCatalog.tools.first { $0.name == "bring_to_front" }?.inputSchema["properties"]?[flag]?["description"]?.stringValue ?? "" }
    expect(said("user_agreed").contains("what is in front of them") && BackgroundWording.prefersBackground.contains("user_agreed") && !BackgroundWording.wantsBackground.contains("user_agreed"))
    // Having the screen for something is one thing, and wanting to see it there another.
    expect(!said("user_agreed").contains("see it") && !said("user_wants_to_see").contains("take over") && said("user_wants_to_see").contains("stays there"))
    expect(Prompts.backgroundSection.contains("bring_to_front and user_wants_to_see") && BackgroundWording.prefersBackground.contains("user_wants_to_see") && !Prompts.system.contains("user_agreed"))
}
