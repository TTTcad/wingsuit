import CoreGraphics
import Foundation

// “Undo that” and “now close it”, right after something was done instantly: what the words are, when they are about it, what goes
// back to what, and which window or tab is closed.

func runUndoCloseTests() {
    testUndoCloseWords()
    testUndoCloseWordsElsewhere()
    testUndoSteps()
    testUndoMeans()
    testUndoCloseRules()
    testUndoCloseQuiet()
    testUndoCloseWording()
    testUndoCloseNotes()
    testWhatWasOpened()
    testOpenedInAWindow()
    testWindowGoesBack()
}

private let start = Date(timeIntervalSince1970: 1_000_000)
private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

private func context(_ justDone: InstantJustDone?, _ language: InstantLanguage = .english) -> InstantContext {
    var context = InstantTestMac.context(language: language)
    context.justDone = justDone
    return context
}

/// Something of each kind was changed, and nothing done by hand since.
private let changed = InstantJustDone(steps: [[.sound], [.brightness], [.darkMode]], undoIsThis: true)
private let opened = InstantJustDone(opened: true)

private func list(_ text: String) -> [String] {
    text.split(separator: "\n").flatMap { $0.trimmingCharacters(in: .whitespaces).components(separatedBy: " | ") }
}

// MARK: - The words

private func testUndoCloseWords() {
    section("Undo and close: the words")
    let undoAlone = list("""
        undo | Undo. | undo please | please undo | undo this | undo the last one | undo the last change | undo the last thing | undo the last action | ok undo | annule | annule !
        annule la dernière action | annule la dernière modification | annule le dernier changement | annuler | tu peux annuler
        """)
    let undoThat = list("""
        undo that | Undo that. | undo it | please undo that | can you undo that | undo that please | undo that again | undo that change | No, undo that | no undo that | Oops, undo that!
        Never mind, undo that. | wait, undo that | actually undo that | undo what you just did | undo what you did | undo the last thing you did | undo that now | OK now undo that
        put it back | put that back | put it back the way it was | put it back to how it was | put it back how it was before | put things back | put everything back | put things back the way they were | change it back
        set it back | switch it back | take that back | go back to how it was | back to how it was | back to what it was before | make it how it was before | make it like before | like before | revert | revert that
        cancel that | cancel it | restore it | reverse that | and now undo that
        annule ça | Annule ça. | annule cela | annule-le | annulez ça | peux-tu annuler ça | tu peux annuler ça s'il te plaît | non, annule ça | oups annule ça | défais ça | annule ce que tu viens de faire
        annule ce que tu as fait | remets ça comme avant | remets comme avant | remets-le comme avant | remets tout comme avant | remets ça comme c'était | remets ça comme c'était avant | remets le comme il était
        remets-la comme elle était avant | peux-tu remettre ça comme avant | comme avant | reviens comme avant | annule cette action
        """)
    func brief(_ text: String, _ justDone: InstantJustDone, _ language: InstantLanguage = .english) -> String { InstantTestMac.brief(text, context(justDone, language)) }
    for text in undoAlone + undoThat {
        for language in InstantLanguage.allCases { expectEqual(brief(text, changed, language), "put back sound", "“\(text)” right after “volume 40%”, on a Mac in \(language)") }
    }
    // Once the user has clicked somewhere, only words that say “that” are about it.
    var clicked = changed
    clicked.undoIsThis = false
    for text in undoAlone { expectEqual(brief(text, clicked), InstantTestMac.brief(text), "“\(text)” with something clicked since is what it always is") }
    for text in undoThat { expectEqual(brief(text, clicked), "put back sound", "“\(text)” with something clicked since") }
    // With nothing left, it is said so, rather than taking back what the user wrote.
    let allBack = InstantJustDone(isAllBack: true, undoIsThis: true, wentBack: true)
    for text in ["undo", "undo that", "put it back", "annule ça"] { expectEqual(brief(text, allBack), "put back nothing", "“\(text)” once more") }
    // Several at once.
    for (text, expected) in [("undo undo", "sound, brightness"), ("undo, undo", "sound, brightness"), ("undo that, undo that", "sound, brightness"), ("undo undo undo", "sound, brightness, darkMode"),
                             ("undo undo undo undo", "sound, brightness, darkMode, nothing"), ("undo that and undo that", "sound, brightness")] {
        expectEqual(brief(text, changed), "put back " + expected, "“\(text)”")
    }
    expectEqual(brief("undo undo undo undo undo undo", changed), "Claude", "more than anybody means")
    // Named, it has to be that.
    for (text, kind) in [("put the volume back", InstantChangeKind.sound), ("undo the volume", .sound), ("undo the volume change", .sound), ("put the sound back", .sound), ("bring the volume back", .sound), ("bring the sound back to how it was", .sound), ("set the sound back to what it was", .sound), ("put the volume back how it was", .sound),
                         ("remets le son comme avant", .sound), ("remets le volume comme il était", .sound), ("put the brightness back", .brightness), ("turn the brightness back to how it was", .brightness),
                         ("remets la luminosité comme avant", .brightness), ("put the window back", .window), ("move the window back where it was", .window), ("remets la fenêtre à sa place", .window),
                         ("remets la fenêtre où elle était", .window), ("switch the model back", .model), ("undo the model change", .model), ("go back to the previous model", .model), ("change the model back to what it was", .model),
                         ("remets le modèle comme avant", .model), ("reviens au modèle précédent", .model), ("reviens au modèle d'avant", .model), ("repasse à l'ancien modèle", .model)] {
        expectEqual(brief(text, .init(steps: [[kind]])), "put back \(kind.rawValue)", "“\(text)”")
        for other in InstantChangeKind.allCases where other != kind { expectEqual(brief(text, .init(steps: [[other]])), InstantTestMac.brief(text), "“\(text)” after something else was changed") }
        expectEqual(brief(text, allBack), InstantTestMac.brief(text), "“\(text)” with nothing left")
    }

    // These turn the sound on again, as they always do: the Mac's own key may have switched it off since.
    for text in ["bring the sound back", "bring the audio back", "bring back the sound"] {
        expect(InstantParser.parse(text, knowing: context(changed))?.commands == [.sound(.unmute)], "“\(text)” right after “volume 40%”")
    }

    let closes = list("""
        close it | Close it. | now close it | Now close it! | close it now | close that | close this | okay close it | and now close it | then close it | please close it | can you close it | you can close it now
        close it again | close it back up | shut it | go ahead and close it | no, close it | actually, close it | close it please | now close that please
        ferme-le | Ferme-le. | ferme-la | ferme ça | maintenant ferme-le | ferme-le maintenant | ferme cela | fermez-le | tu peux le fermer | peux-tu le fermer | peux-tu la fermer | referme-le | referme ça | tu peux fermer ça
        """)
    for text in closes {
        for language in InstantLanguage.allCases { expectEqual(brief(text, opened, language), "close what was opened", "“\(text)” right after “open Safari”, on a Mac in \(language)") }
        expect(["Claude", InstantTestMac.brief(text)].contains(brief(text, changed)), "“\(text)” right after “volume 40%” is for Claude")
    }
    for text in undoAlone + undoThat { expectEqual(brief(text, opened), InstantTestMac.brief(text), "“\(text)” right after “open Safari” is what it always is") }
    expect(InstantParser.parse("ferme-le", knowing: context(opened))?.language == .french && InstantParser.parse("close it", knowing: context(opened, .french))?.language == .english, "answered in their language")

    // “Ferme le…” may go on with “Discord”, so nobody hurries. That is all there was, once nothing more comes.
    for text in ["ferme le", "ferme la"] {
        let request = InstantParser.parse(text, knowing: context(opened, .french))
        expect(request?.commands == [.closeOpened] && request?.leavesOutWhat == true, "“\(text)”")
    }
    expect(InstantParser.parse("ferme-le", knowing: context(opened))?.leavesOutWhat == false && InstantParser.parse("annule-le", knowing: context(changed))?.leavesOutWhat == false)
    // Every phrase there is, and the lists above between them.
    expect(InstantAfterwards.phrases.count > 1000, "\(InstantAfterwards.phrases.count) phrases")
    for (phrase, wish, _) in InstantAfterwards.phrases where wish == .close || InstantTestMac.brief(phrase).hasPrefix("page") {
        expect(wish == .close || phrase.hasPrefix("undo") || phrase.hasPrefix("annule"), "“\(phrase)” is something else already")
    }
}

/// Whatever is no such thing stays what it is, also right after something was changed or opened.
private func testUndoCloseWordsElsewhere() {
    section("Undo and close: words that aren't about it")
    let all = InstantJustDone(steps: changed.steps, undoIsThis: true, opened: true)
    var spoken = context(all), known = 0
    spoken.isSpoken = true
    for (table, language) in [(InstantPhraseTable.english, InstantLanguage.english), (InstantPhraseTable.french, .french)] {
        for line in table.split(separator: "\n") {
            guard let arrow = line.range(of: " <- ") else { continue }
            let expected = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
            // These are what it is all about.
            if expected.hasPrefix("page undo") || expected == "wingsuit stop" { continue }
            for phrase in line[arrow.upperBound...].components(separatedBy: " | ") {
                known += 1
                expectEqual(InstantParser.parse(phrase, knowing: context(all, language)), InstantParser.parse(phrase, knowing: context(nil, language)), "“\(phrase)”")
            }
        }
    }
    expect(known > 1500, "only \(known) phrases")
    for phrase in list(InstantPhraseTable.forClaude) where !["Close it", "Close this", "undo the last thing you did"].contains(phrase) {
        // Half a sentence in French is all of it once nothing more comes.
        let request = InstantParser.parse(phrase, knowing: context(all, .french))
        expect(request == nil || request?.leavesOutWhat == true, "“\(phrase)” is for Claude, not: \(InstantTestMac.brief(phrase, context(all, .french)))")
    }
    for phrase in list("""
        undo the | undo my | undo what | undo everything you did | undo my last email | undo that and send it | undo that in Pages | close it and open Notes | close it without saving | close it if it's empty | close it in five minutes
        close them | close them all | close everything | close | close the | close it all | don't close it | don't undo that | why did you undo that | did you close it | how do I undo that | how do I close it | how do I close it?
        put it | put it in the back | put it back on the desktop | put it back in the folder | put it back to normal | put it back to 50 | put the file back | put my photos back | put the tab back | take it back to the store
        cancel | cancel my order | cancel the meeting | cancel that meeting | cancel it tomorrow | never mind | stop | stop that | wait | no | oops | arrête | arrête ça | laisse tomber
        restore my files | restore the window | revert the commit | reverse the list | shut it down | shut down | quit it | quit that | close it down for the night
        annule la commande | annule ma réunion | annule mon abonnement | annule ça et envoie-le | défais mes valises | remets | remets le | remets ça | remets la table | remets le son comme il faut | comme ça | avant
        ferme | ferme les | ferme-les | ferme tout | ferme le courriel | ferme-le et ouvre Notes | ferme la porte | ne le ferme pas | ne ferme pas ça | tu l'as fermé
        """) {
        let request = InstantParser.parse(phrase, knowing: context(all)), usual = InstantParser.parse(phrase, knowing: context(nil))
        expectEqual(request, usual, "“\(phrase)”")
    }
    // Nothing was done here: all of it is what it always is.
    for (text, expected) in [("undo that", "page undo"), ("undo", "page undo"), ("annule ça", "wingsuit stop"), ("cancel that", "wingsuit stop"), ("put it back", "Claude"), ("close it", "Claude"), ("ferme-le", "Claude")] {
        expectEqual(InstantTestMac.brief(text), expected, "“\(text)”")
    }
}

// MARK: - What goes back

private func sound(_ from: Double, _ to: Double, wasMuted: Bool = false, isMuted: Bool = false, output: UInt32 = 1) -> InstantChange {
    .sound(from: .init(level: from, isMuted: wasMuted, output: output), to: [.init(level: to, isMuted: isMuted, output: output)])
}
private let opus = ModelOption(id: "opus", title: "Opus 5.6", detail: ""), automatic = ModelOption(id: "auto", title: "Auto", detail: "")
private let louder = InstantCommand.sound(.up(.normal)), dark = InstantCommand.display(.darkMode(true)), safari = InstantCommand.app(.open, InstantApp(bundleID: "com.apple.Safari", name: "Safari"))

private func testUndoSteps() {
    section("Undo and close: one step at a time")
    var done = InstantLastDone()
    func note(_ commands: [InstantCommand], _ changes: [InstantChange] = [], opened: [InstantOpened] = [], work: UsersWork = UsersWork(), at seconds: Double) {
        done.note(commands, changes: changes, opened: opened, work: work, at: after(seconds))
    }
    // “Volume up” three times: “undo that” takes back the last one, and saying it again the one before.
    note([louder], [sound(0.5, 0.625)], at: 0)
    note([louder], [sound(0.625, 0.75)], at: 5)
    note([louder], [sound(0.75, 0.875)], at: 10)
    for before in [0.75, 0.625, 0.5] {
        guard case .sound(let from, _)? = done.takeStep()?.first else { return expect(false, "a step back to \(before)") }
        expectEqual(from.level, before)
        note([.putBack([[.sound]])], at: 20)
    }
    expect(done.takeStep() == nil && done.wentBack && done.steps.isEmpty)
    // With nothing left, saying it again makes it no newer: two minutes after the last thing went back, “undo that” is something else again.
    note([.putBack([[]])], at: 90)
    expect(done.at == after(20) && done.wentBack)
    // “Switch to Opus”, and once more: that changed nothing.
    done = InstantLastDone()
    note([.wingsuit(.model(opus))], [.model(from: automatic, to: opus)], at: 0)
    note([.wingsuit(.model(opus))], [.model(from: opus, to: opus)], at: 1)
    expect(done.meant(at: after(2), claudeEndedAt: nil, filesChangedAt: nil, work: UsersWork())?.undoIsThis == true, "“undo” is about the model then, and not about a text")
    expectEqual(done.takeStep(), [.model(from: automatic, to: opus)])
    // Said while Claude works, it comes once Claude is done: until then, “undo that” is about it, but only as the last thing done here, and not for long.
    let haiku = ModelOption(id: "haiku", title: "Haiku 5.5", detail: ""), toHaiku = InstantChange.nextModel(from: nil, to: haiku, inUse: opus)
    let isMeant = InstantJustDone(steps: [[.model]], claudeWorks: true)
    done = InstantLastDone()
    note([.wingsuit(.model(haiku))], [toHaiku], at: 0)
    expectEqual(done.meantWhileWorking(at: after(5)), isMeant)
    expectEqual(done.meantWhileWorking(at: after(InstantLastDone.secondsItIsMeantWhileWorking + 1)), nil)
    expect(InstantLastDone.secondsItIsMeantWhileWorking <= InstantLastDone.secondsItIsMeant)
    note([.wingsuit(.model(haiku))], [.nextModel(from: haiku, to: haiku, inUse: opus)], at: 6)
    expectEqual(done.meantWhileWorking(at: after(7)), isMeant, "said twice, it is one switch")
    expectEqual(done.takeStep(), [toHaiku])
    note([.putBack([[.model]])], at: 8)
    expectEqual(done.meantWhileWorking(at: after(9)), nil, "it is back already: “cancel that” stops Claude")
    for (commands, changes) in [([louder], [sound(0.5, 0.625)]), ([InstantCommand.media(.pause)], []), ([.answer(.time(nil))], []), ([.wingsuit(.model(haiku)), louder], [toHaiku, sound(0.5, 0.625)])] as [([InstantCommand], [InstantChange])] {
        done = InstantLastDone()
        note([.wingsuit(.model(haiku))], [toHaiku], at: 0)
        note(commands, changes, at: 1)
        expectEqual(done.meantWhileWorking(at: after(2)), nil, "\(commands.map(\.kind)) came after it")
    }
    done = InstantLastDone()
    note([.wingsuit(.model(opus))], [.model(from: automatic, to: opus)], at: 0)
    expectEqual(done.meantWhileWorking(at: after(2)), nil, "a switch made before Claude began is nothing that waits")
    done.forget()
    expect(toHaiku.kind == .model && toHaiku.changedSomething && !InstantChange.nextModel(from: haiku, to: haiku, inUse: opus).changedSomething)
    for text in ["undo that", "cancel that", "annule ça", "undo it"] { expectEqual(InstantTestMac.brief(text, context(isMeant)), InstantTestMac.brief("undo that", context(isMeant)), "“\(text)”") }
    // That is what Claude did.
    for text in ["undo what you just did", "undo what you did", "put everything back", "annule ce que tu viens de faire", "remets tout comme avant"] {
        expect(InstantParser.parse(text, knowing: context(isMeant))?.commands != [.putBack([[.model]])], "“\(text)”, while Claude works")
        expectEqual(InstantParser.parse(text, knowing: context(InstantJustDone(steps: [[.model]])))?.commands, [.putBack([[.model]])], "“\(text)”, with Claude done")
    }
    for text in ["stop", "stop that", "cancel", "arrête", "arrête ça", "stop it", "undo that and stop"] {
        expect(InstantParser.parse(text, knowing: context(isMeant))?.commands != [.putBack([[.model]])], "“\(text)” stops Claude")
    }
    expect(!InstantCommand.putBack([[.model]]).actsOnTheMac && InstantCommand.putBack([[.model], [.sound]]).actsOnTheMac && InstantCommand.putBack([[]]).actsOnTheMac)
    // At full volume, “volume up” changes nothing: the one before it did.
    done = InstantLastDone()
    note([louder], [sound(0.9, 1)], at: 0)
    note([louder], [sound(1, 1)], at: 1)
    note([louder], [sound(1, 1)], at: 2)
    expectEqual(done.takeStep(), [sound(0.9, 1)])
    // But not Dark Mode from before that, as nobody means that.
    note([dark], [.darkMode(from: false, to: true)], at: 3)
    note([louder], [sound(1, 1)], at: 4)
    expect(done.takeStep() == nil)
    expectEqual(done.takeStep(), [.darkMode(from: false, to: true)], "said once more, it is")
    // A while later, or once the user has written something, there is no going back to what was before that.
    for (work, seconds) in [(UsersWork(wroteAt: after(30), workedAt: after(30)), 60.0), (UsersWork(), 500)] {
        done = InstantLastDone()
        note([louder], [sound(0.5, 0.625)], at: 0)
        note([louder], [sound(0.625, 0.75)], work: work, at: seconds)
        expect(done.takeStep() == [sound(0.625, 0.75)] && done.takeStep() == nil, "after \(seconds) s")
    }
    done = InstantLastDone()
    note([louder], [sound(0.5, 0.625)], at: 0)
    note([louder], [sound(0.625, 0.75)], work: UsersWork(workedAt: after(3)), at: 6)
    expect(done.steps.count == 2, "a click in between is no matter")
    // But with both of them back, “that” may well be what was clicked: that is for Claude, and no ⌘Z.
    func meant(_ seconds: Double, _ work: UsersWork = UsersWork()) -> InstantJustDone? { done.meant(at: after(seconds), claudeEndedAt: nil, filesChangedAt: nil, work: work) }
    let clicked = UsersWork(workedAt: after(3)), forClaude = InstantJustDone(undoIsThis: true, wentBack: true)
    for seconds in [8.0, 10] {
        _ = done.takeStep()
        note([.putBack([[.sound]])], work: clicked, at: seconds)
    }
    expectEqual(meant(12, clicked), forClaude)
    done = InstantLastDone()
    note([louder], [sound(0.5, 0.625)], at: 0)
    _ = done.takeStep()
    note([.putBack([[.sound]])], work: clicked, at: 6)
    expectEqual(meant(8, clicked), forClaude, "archived a mail after “volume up”, and said “undo that” twice")
    note([louder], [sound(0.5, 0.625)], work: clicked, at: 9)
    _ = done.takeStep()
    note([.putBack([[.sound]])], work: clicked, at: 10)
    expectEqual(meant(12, clicked)?.isAllBack, true, "a change after that is one of its own")
    // Anything else in between ends it.
    let page = InstantOpened(.app, in: InstantApp(bundleID: "com.apple.Safari", name: "Safari"), before: AppWindows(), at: after(5))
    for commands in [[InstantCommand.page(.paste)], [.answer(.time(nil))], [.media(.pause)], [.timer(.cancel)], [.wingsuit(.history)], [.closeOpened], [.page(.scrollDown(.normal))], [.window(.close)], [louder, .page(.newTab)]] {
        done = InstantLastDone()
        note([louder], [sound(0.5, 0.625)], at: 0)
        note(commands, commands.contains(louder) ? [sound(0.6, 0.7)] : [], at: 5)
        expect(done.steps.isEmpty && done.opened == nil && done.at == nil, "\(commands.map(\.kind))")
    }
    note([louder], [], at: 6)
    expect(done.steps.isEmpty && done.at == nil, "an output whose volume can't be set")
    // What was opened: just that, and only one.
    note([louder], [sound(0.5, 0.625)], at: 7)
    note([safari], opened: [page], at: 8)
    expect(done.opened == page && done.steps.isEmpty)
    for others in [[louder], [dark], [InstantCommand.media(.pause)], [.window(.place(.leftHalf))], [.answer(.time(nil))]] {
        note([safari] + others, others == [louder] ? [sound(0.1, 0.2)] : [], opened: [page], at: 8)
        expect(done.opened == page && done.steps.isEmpty, "“open Safari and \(others.map(\.kind))”")
    }
    for commands in [[safari, .app(.open, InstantApp(bundleID: "com.apple.Notes", name: "Notes"))], [safari, .page(.newTab)], [safari, .window(.close)], [safari, .system(.spotlight)], [safari, .frontApp(.quit)]] {
        note(commands, opened: commands.count(where: \.opensSomething) == 2 ? [page, page] : [page], at: 9)
        expect(done.opened == nil, "“it” may be another by then: \(commands.map(\.kind))")
    }
    note([safari], opened: [], at: 10)
    expect(done.opened == nil, "it didn't open")
    done.forget()
    expect(done.at == nil && done.steps.isEmpty && !done.wentBack)
    // No more than anybody goes back.
    for number in 0..<50 { note([louder], [sound(Double(number) / 100, Double(number + 1) / 100)], at: Double(number)) }
    expect(done.steps.count == InstantLastDone.mostSteps && done.steps.last == [sound(0.49, 0.5)])

    // Several things in one request are one step; the same twice is one change.
    var changes: [InstantChange] = []
    changes.note(sound(0.5, 0.4))
    changes.note(.darkMode(from: false, to: true))
    changes.note(sound(0.4, 0.3))
    expectEqual(changes, [sound(0.5, 0.3), .darkMode(from: false, to: true)])
    changes.note(sound(0.3, 0.2, output: 2))
    expectEqual(changes.count, 3, "headphones that were plugged in meanwhile are another thing")
    let (one, other) = (AppElement(NSObject()), AppElement(NSObject()))
    func moved(_ window: AppElement, _ from: CGFloat, _ to: CGFloat) -> InstantChange {
        .window(WindowChange(processID: 1, bundleID: "a", app: "A", window: window, before: .init(frame: CGRect(x: from, y: 0, width: 400, height: 300)), after: .init(frame: CGRect(x: to, y: 0, width: 400, height: 300))))
    }
    changes = []
    changes.note(moved(one, 0, 100))
    changes.note(moved(one, 100, 200))
    expectEqual(changes, [moved(one, 0, 200)])
    changes.note(moved(other, 0, 100))
    expectEqual(changes.count, 2)

    // What changed something, and what didn't.
    for (change, isOne) in [(sound(0.5, 0.6), true), (sound(0.5, 0.5), false), (sound(0.5, 0.505), false), (sound(0.5, 0.516), true), (sound(0.5, 0.5, isMuted: true), true), (sound(0.5, 0.5, wasMuted: true, isMuted: true), false),
                            (.sound(from: .init(level: 0.5), to: [.init(level: 0.8), .init(level: 0.5)]), true), (.brightness(from: 0.5, to: [0.5, 0.5]), false), (.brightness(from: 0.5, to: [0.625, 0.62]), true),
                            (.darkMode(from: true, to: true), false), (.darkMode(from: true, to: false), true), (moved(one, 0, 0), false), (moved(one, 0, 50), true),
                            (.hiding(apps: [], name: "Safari", wasInFront: false), false), (.hiding(apps: ["a"], name: nil, wasInFront: false), true),
                            (.model(from: automatic, to: opus), true), (.model(from: opus, to: opus), false)] as [(InstantChange, Bool)] {
        expectEqual(change.changedSomething, isOne, "\(change)")
    }
    // The same volume on another output is another volume.
    let now = InstantVolume(level: 0.4, output: 1)
    expect(now.isAbout(.init(level: 0.405, output: 1)) && !now.isAbout(.init(level: 0.4, output: 2)) && !now.isAbout(.init(level: 0.4, isMuted: true, output: 1)) && !now.isAbout(.init(level: 0.4156, output: 1)))
}

private func testUndoMeans() {
    section("Undo and close: when “that” is what was just done")
    var changedSound = InstantLastDone(), wasOpened = InstantLastDone(), wentBack = InstantLastDone()
    changedSound.note([louder], changes: [sound(0.5, 0.625)], opened: [], work: UsersWork(), at: start)
    wasOpened.note([safari], changes: [], opened: [InstantOpened(.app, in: InstantApp(bundleID: "com.apple.Safari", name: "Safari"), before: AppWindows(), at: start)], work: UsersWork(), at: start)
    wentBack.note([.putBack([[.sound]])], changes: [], opened: [], work: UsersWork(), at: start)
    func meant(_ done: InstantLastDone, after seconds: Double = 5, claude: Double? = nil, files: Double? = nil, wrote: Double? = nil, worked: Double? = nil) -> InstantJustDone? {
        done.meant(at: after(seconds), claudeEndedAt: claude.map(after), filesChangedAt: files.map(after), work: UsersWork(wroteAt: wrote.map(after), workedAt: (worked ?? wrote).map(after)))
    }
    let undo = InstantJustDone(steps: [[.sound]], undoIsThis: true)
    expectEqual(meant(changedSound), undo)
    expectEqual(meant(changedSound, after: 119), undo)
    expectEqual(meant(changedSound, after: 121), nil, "two minutes later, “that” is something else")
    // Claude has done something since; or before, which doesn't matter.
    expectEqual(meant(changedSound, claude: 2), nil)
    expectEqual(meant(changedSound, claude: -2), undo, "said right after a reply of Claude's, but this was done after that")
    expectEqual(meant(wasOpened, claude: 2), nil)
    expectEqual(meant(wasOpened, claude: -2), .init(opened: true))
    // Files Claude has changed: “that” is what came last.
    expectEqual(meant(changedSound, files: 2), nil)
    expectEqual(meant(changedSound, files: -2), undo)
    expectEqual(meant(wentBack, files: -2), .init(undoIsThis: true, wentBack: true), "with all of it back, it is about the files again")
    expectEqual(meant(wentBack, files: -600), .init(undoIsThis: true, wentBack: true), "or about nothing at all, but never about the user's words")
    expectEqual(meant(wentBack), .init(isAllBack: true, undoIsThis: true, wentBack: true))
    expectEqual(meant(wasOpened, files: 2), .init(opened: true), "which “close it” isn't about")
    // What the user has written since is what they undo.
    expectEqual(meant(changedSound, wrote: 2), nil)
    expectEqual(meant(wentBack, wrote: 2), nil)
    expectEqual(meant(wentBack, worked: 2), .init(wentBack: true), "with all of it back, “that” may be what was clicked since, such as a mail that was archived")
    expectEqual(meant(wentBack, worked: -2), .init(isAllBack: true, undoIsThis: true, wentBack: true))
    expectEqual(meant(changedSound, wrote: -2), undo)
    // A click may have been in a drawing: “undo” alone is for ⌘Z then.
    expectEqual(meant(changedSound, worked: 2), .init(steps: [[.sound]]))
    expectEqual(meant(wasOpened, wrote: 2), .init(opened: true), "whether that can still be closed is looked at then")
    expectEqual(InstantLastDone().meant(at: start, claudeEndedAt: nil, filesChangedAt: nil, work: UsersWork()), nil)
}

// MARK: - The rules

private func testUndoCloseRules() {
    section("Undo and close: when it goes to Claude all the same")
    typealias Situation = InstantRules.Situation
    func request(_ text: String, _ justDone: InstantJustDone) -> InstantRequest {
        InstantParser.parse(text, knowing: context(justDone)) ?? InstantRequest(commands: [], language: .english)
    }
    let undo = request("undo that", changed), close = request("now close it", opened), darkBack = request("undo that", .init(steps: [[.darkMode]]))
    for one in [undo, close, darkBack] {
        expect(InstantRules.allows(one, in: Situation()), "\(one.commands)")
        // Right after Claude's reply, too, as this was done since: `InstantLastDone.meant` sees to that.
        expect(InstantRules.allows(one, in: Situation(claudeJustReplied: true)) && InstantRules.allows(one, in: Situation(undoKeyIsForSomethingElse: true)))
        for (name, situation) in [("Claude works", Situation(isWorking: true)), ("Claude works in the background", Situation(isWorking: true, claudesPlaces: [ClaudesPlace(app: "com.apple.Notes")])),
                                  ("a question is on the screen", Situation(isWorking: true, isWaitingForUser: true)), ("a step is", Situation(isWaitingForUser: true)),
                                  ("something is attached", Situation(hasAttachments: true)), ("“Show me how”", Situation(mode: .guide)), ("“Just answer”", Situation(mode: .answer)),
                                  ("“Before every action”", Situation(ask: .everyAction))] {
            expect(!InstantRules.allows(one, in: situation), "\(name): \(one.commands)")
        }
        expect(one.commands.allSatisfy { !$0.isForUndoKey && !$0.isWorthKeeping && $0.actsOnTheMac && !$0.leavesScreenAlone && !$0.bringsSomethingForward })
    }
    // Said after Claude's question, “volume up” and “switch to Opus” are done here, and so is “undo that” after them. The model can be changed whatever goes on.
    let modelBack = request("undo that", .init(steps: [[.model]]))
    for (one, isDone) in [(request("undo that", .init(steps: [[.sound]])), true), (request("undo that", .init(steps: [[.brightness]])), true), (modelBack, true), (undo, true), (darkBack, false), (close, false),
                          (request("undo undo undo", changed), false)] {
        expectEqual(InstantRules.allows(one, in: Situation(claudeAsked: true)), isDone, "\(one.commands) after a question")
        expect(!InstantRules.allows(InstantRequest(commands: one.commands, language: .english, agreesFirst: true), in: Situation(claudeAsked: true)), "“yes, and undo that”")
    }
    // “Shall I leave it, or undo that?”
    for one in [request("undo that", .init(steps: [[.sound]])), modelBack, undo] { expect(!InstantRules.allows(one, in: Situation(claudeAsked: true, asksToUndo: true)), "\(one.commands)") }
    for question in ["Shall I leave it, or undo that?", "Should I put it back?", "Veux-tu que je l’annule ?", "Dois-je remettre l’ancien ?"] { expect(InstantAfterwards.isAsked(in: question), question) }
    for question in ["Should I rename them all?", "Which color?", "Dois-je continuer ?"] { expect(!InstantAfterwards.isAsked(in: question), question) }
    for situation in [Situation(), Situation(isWorking: true), Situation(isWorking: true, isWaitingForUser: true), Situation(isWaitingForUser: true), Situation(claudeAsked: true), Situation(hasAttachments: true),
                      Situation(mode: .guide), Situation(mode: .answer), Situation(ask: .everyAction)] {
        expect(InstantRules.allows(modelBack, in: situation), "the model goes back: \(situation)")
    }
    // “Before changing anything”: the sound can be put back without a question, as it can be changed.
    expect(InstantRules.allows(undo, in: Situation(ask: .changes)) && !InstantRules.allows(darkBack, in: Situation(ask: .changes)) && !InstantRules.allows(close, in: Situation(ask: .changes)))
    expect(!InstantRules.allows(request("undo undo undo", changed), in: Situation(ask: .changes)), "with Dark Mode among them")
    // “Redo that” is what was just put back, for Claude. ⇧⌘Z would bring back words.
    for text in ["redo", "redo that", "rétablis ça"] {
        let redo = InstantParser.parse(text, knowing: InstantTestMac.context()) ?? InstantRequest(commands: [], language: .english)
        expect(InstantRules.allows(redo, in: Situation()) && !InstantRules.allows(redo, in: Situation(wentBack: true)), "“\(text)”")
    }
    // Nor is ⌘Z pressed for “undo and mute”, right after “volume 40%”.
    for text in ["undo and mute", "undo, then open Safari", "undo"] {
        let several = InstantParser.parse(text, knowing: InstantTestMac.context()) ?? InstantRequest(commands: [], language: .english)
        expect(InstantRules.allows(several, in: Situation()) && !InstantRules.allows(several, in: Situation(undoIsThis: true)), "“\(text)”")
    }
    expect(InstantRules.allows(undo, in: Situation(undoIsThis: true)))
    // Files that Claude changed ten minutes ago, then “volume up”, and “undo” twice. The app reads it with what was just done, and then without.
    var lastDone = InstantLastDone()
    lastDone.note([louder], changes: [sound(0.5, 0.625)], opened: [], work: UsersWork(), at: start)
    func undoIs(_ text: String, at seconds: Double, work: UsersWork = UsersWork()) -> [InstantCommand]? {
        let justDone = lastDone.meant(at: after(seconds), claudeEndedAt: after(-590), filesChangedAt: after(-590), work: work)
        let situation = Situation(filesCanBeUndone: true, undoIsThis: justDone?.undoIsThis ?? false, wentBack: justDone?.wentBack ?? false)
        return [justDone, nil].lazy.compactMap { InstantParser.parse(text, knowing: context($0)) }.first { InstantRules.allows($0, in: situation) }?.commands
    }
    expectEqual(undoIs("undo", at: 3), [.putBack([[.sound]])])
    _ = lastDone.takeStep()
    lastDone.note([.putBack([[.sound]])], changes: [], opened: [], work: UsersWork(), at: after(4))
    for text in ["undo", "undo that", "annule ça"] { expectEqual(undoIs(text, at: 6), nil, "“\(text)” once more is for Claude, and takes back no words of the user's") }
    expectEqual(undoIs("undo", at: 9, work: UsersWork(workedAt: after(8))), [.page(.undo)], "once they have gone on in an app, it is ⌘Z there")
    // The volume, then “undo that”, then a mail that is archived with a click: “undo that” is about the mail, for Claude, as it always was.
    for (text, expected) in [("undo that", nil), ("undo it", nil), ("annule la dernière action", [.page(.undo)]), ("undo", [.page(.undo)])] as [(String, [InstantCommand]?)] {
        let justDone = lastDone.meant(at: after(9), claudeEndedAt: nil, filesChangedAt: nil, work: UsersWork(workedAt: after(8)))
        let situation = Situation(undoKeyIsForSomethingElse: true, undoIsThis: justDone?.undoIsThis ?? false, wentBack: justDone?.wentBack ?? false)
        let command = [justDone, nil].lazy.compactMap { InstantParser.parse(text, knowing: context($0)) }.first { InstantRules.allows($0, in: situation) }?.commands
        expectEqual(command, expected, "“\(text)” with something clicked after the volume went back")
    }
    // What each command changes, and what opens something.
    let app = InstantApp(bundleID: "a", name: "A")
    for (command, kind) in [(InstantCommand.sound(.mute), InstantChangeKind.sound), (.sound(.to(5)), .sound), (.brightness(.down(.bit)), .brightness), (.display(.darkMode(nil)), .darkMode), (.window(.minimize), .window),
                            (.window(.place(.centered)), .window), (.window(.nextDisplay), .window), (.window(.fullScreen(false)), .window), (.app(.hide, app), .hiding), (.frontApp(.hide), .hiding), (.frontApp(.hideOthers), .hiding),
                            (.wingsuit(.model(opus)), .model)] {
        expectEqual(command.changes, kind, "\(command)")
    }
    for command in [InstantCommand.window(.close), .app(.quit, app), .frontApp(.quit), .media(.pause), .page(.zoomIn(.normal)), .page(.paste), .display(.off), .display(.lock), .system(.screenshot), .timer(.cancel), .closeOpened, .putBack([[.sound]]), safari] {
        expectEqual(command.changes, nil, "\(command)")
    }
    for command in [safari, .browser, .folder(.downloads)] { expect(command.opensSomething) }
    for command in [InstantCommand.app(.quit, app), .page(.newTab), .system(.apps), .wingsuit(.settings(nil)), .closeOpened, louder] { expect(!command.opensSomething, "\(command)") }
}

private func testUndoCloseQuiet() {
    section("Undo and close: how long to wait for more words")
    func quiet(_ text: String, _ justDone: InstantJustDone, words: Int? = nil) -> CommandQuiet? {
        InstantParser.parse(text, knowing: context(justDone)).map { InstantQuiet.quiet(for: $0, words: text.split(separator: " ").count) }
    }
    for text in ["undo that", "annule ça", "cancel that"] { expect(quiet(text, changed).map { $0.seconds <= 0.6 && $0.goesAtOnce } == true, "“\(text)” is as quick as “close the tab”") }
    for text in ["close it", "now close it", "ferme-le", "ferme ça"] { expect(quiet(text, opened).map { $0.seconds <= 0.6 && $0.goesAtOnce } == true, "“\(text)” is as quick as “close the tab”") }
    expect(quiet("undo", changed).map { $0.seconds == 0.9 && !$0.goesAtOnce } == true, "“undo…” may go on")
    for text in ["put it back", "change it back", "revert"] { expect(quiet(text, changed).map { $0.seconds >= 0.9 && !$0.goesAtOnce } == true, "“\(text)” may go on: “to 50”, “on”, “the way it was”") }
    expect(quiet("put it back the way it was", changed).map(\.goesAtOnce) == true)
    // The beginning of one that goes at once, whose last word isn't written yet.
    expect(InstantBeginnings.isOne("now close", knowing: context(opened)) && InstantBeginnings.isOne("shut", knowing: context(opened)) && !InstantBeginnings.isOne("shut", knowing: context(nil)))
}

// MARK: - What is said

private func testUndoCloseWording() {
    section("Undo and close: what is said")
    func say(_ backs: [InstantBack], _ language: InstantLanguage = .english) -> String {
        InstantTestMac.plain(InstantWording.line(for: .putBack([[.sound]]), .back(backs), language)?.text ?? "nothing")
    }
    for (back, english, french) in [
        (InstantBack.sound(.init(level: 0.65)), "Volume is back to 65%.", "Le volume est revenu à 65 %."),
        (.sound(.init(level: 0.65, isMuted: true)), "Muted again.", "Le son est de nouveau coupé."),
        (.brightness(0.5), "Brightness is back to 50%.", "La luminosité est revenue à 50 %."),
        (.darkMode(false), "Dark Mode is off again.", "Le mode sombre est de nouveau désactivé."),
        (.darkMode(true), "Dark Mode is on again.", "Le mode sombre est de nouveau activé."),
        (.window(.init(frame: .zero)), "The window is back where it was.", "La fenêtre est revenue à sa place."),
        (.window(.init(frame: .zero, isFullScreen: true)), "The window is full screen again.", "La fenêtre est de nouveau en plein écran."),
        (.hiding("Safari"), "Safari is showing again.", "Safari est de nouveau affiché."), (.hiding(nil), "Your other apps are showing again.", "Tes autres apps sont de nouveau affichées."),
        (.leftAlone(.sound, level: 0.5), "The volume has been changed since, so it stays at 50%.", "Le volume a été changé depuis, alors il reste à 50 %."),
        (.model("Auto"), "Back to Auto.", "C’est de nouveau Auto."),
        (.modelStays("Sonnet 5.6"), "Still using Sonnet 5.6.", "On reste avec Sonnet 5.6."),
        (.modelWaits("Haiku 5.5"), "Switching to Haiku 5.5 once Claude is done.", "Ce sera Haiku 5.5 dès que Claude aura fini."),
        (.staysMuted, "The sound is off now, so it stays that way.", "Le son est coupé maintenant, alors il le reste."),
    ] {
        expectEqual(say([back]), english)
        expectEqual(say([back], .french), french)
    }
    expectEqual(say([.darkMode(false), .sound(.init(level: 0.65))]), "Dark Mode is off again. Volume is back to 65%.")
    for kind in InstantChangeKind.allCases {
        for language in InstantLanguage.allCases {
            for back in [InstantBack.leftAlone(kind, level: nil), .leftAlone(kind, level: 0.5), .failed(kind)] {
                let text = InstantWording.text(for: .notPutBack(back), language)
                expect(text.hasSuffix(".") && !text.contains("'") && text.count < 110, text)
                expectEqual(back.kind, kind)
                expect(!back.isBack)
            }
            expect(InstantFailure.notPutBack(.failed(kind)).isForClaude && !InstantFailure.notPutBack(.leftAlone(kind, level: nil)).isForClaude, "what the user has changed since is nothing for Claude to put back")
        }
    }
    expect(InstantBack.modelStays("a").isBack && InstantBack.modelWaits("a").isBack && InstantBack.modelStays("a").kind == .model && InstantBack.modelWaits("a").kind == .model)
    expect(InstantBack.staysMuted.kind == .sound && !InstantBack.staysMuted.isBack && !InstantFailure.notPutBack(.staysMuted).isForClaude)
    // A window that was told to close may be gone by the time Claude looks, and another one be in front.
    expect(!InstantFailure.takesLongToClose("Pages").isForClaude && InstantFailure.windowStays("Pages").isForClaude)
    expectEqual(InstantWording.text(for: .takesLongToClose("Pages"), .english), "Pages is taking a while to close.")
    expectEqual(InstantWording.text(for: .nothingToPutBack, .english), "There’s nothing more to put back.")
    expect(!InstantFailure.nothingToPutBack.isForClaude && !InstantFailure.asksBeforeClosing("Pages").isForClaude)
    expectEqual(InstantWording.text(for: .asksBeforeClosing("Pages"), .english), "Pages is asking you something before it closes.")

    func closed(_ command: InstantCommand, _ app: String, _ language: InstantLanguage = .english) -> String {
        guard let opened = InstantOpened(command, in: InstantApp(bundleID: "a", name: app), before: AppWindows(), at: start) else { return "nothing" }
        return InstantWording.line(for: .closeOpened, .closed(opened), language)?.text ?? "nothing"
    }
    let youTube = InstantCommand.website(InstantSite(name: "YouTube", address: "https://www.youtube.com"), .usual), search = InstantCommand.search(InstantSearch(words: "cats", engine: .google), .usual)
    let wifi = InstantParser.parse("open Wi-Fi settings", knowing: InstantTestMac.context())?.commands.first ?? .closeOpened
    for (command, app, english, french) in [(safari, "Safari", "Closed the Safari window.", "J’ai fermé la fenêtre de Safari."), (safari, "Aperçu", "Closed the Aperçu window.", "J’ai fermé la fenêtre d’Aperçu."),
                                            (youTube, "Safari", "Closed YouTube.", "J’ai fermé YouTube."), (search, "Safari", "Closed the search.", "J’ai fermé la recherche."),
                                            (.folder(.downloads), "Finder", "Closed Downloads.", "J’ai fermé Téléchargements."), (.folder(.trash), "Finder", "Closed the Trash.", "J’ai fermé la corbeille."),
                                            (wifi, "System Settings", "Closed System Settings.", "J’ai fermé les réglages du Mac.")] {
        expectEqual(closed(command, app), english)
        expectEqual(closed(command, app, .french), french)
    }
    expectEqual(closed(louder, "A"), "nothing")
    for command in [InstantCommand.putBack([[.sound]]), .closeOpened] { expect(!InstantWording.symbol(for: command).isEmpty) }
}

private func testUndoCloseNotes() {
    section("Undo and close: what Claude is told")
    var notes = InstantNotes()
    notes.add(InstantNotes.Thing(date: start, request: "volume 40%", outcome: "Volume 40%.", more: InstantAfterwards.note([sound(0.65, 0.4)], [])))
    expectEqual(notes.line(now: after(5)), "[done instantly by Wingsuit, not by you: \"volume 40%\" - Volume 40%. (The volume was 65% before.)]")
    expectEqual(InstantAfterwards.note([.brightness(from: 0.5, to: [0.7]), .darkMode(from: false, to: true)], []), "The brightness was 50% before. Dark Mode was off before.")
    expectEqual(InstantAfterwards.note([sound(0.65, 0.4, wasMuted: true)], []), "The volume was 65%, and muted, before.")
    expectEqual(InstantAfterwards.note([.model(from: automatic, to: opus)], []), "It was Auto before.")
    expectEqual(InstantAfterwards.note([], []), nil)
    func note(_ command: InstantCommand, _ app: String, _ before: AppWindows) -> String { InstantOpened(command, in: InstantApp(bundleID: "a", name: app), before: before, at: start)?.note ?? "" }
    let some = AppWindows(isOpen: true, list: [.init(number: 1, title: "Mail")])
    expectEqual(note(safari, "Safari", some), "Safari was open already, with windows of the user's: this brought them to the front, and opened no other.")
    expectEqual(note(safari, "Safari", AppWindows()), "Safari wasn't open before.")
    expectEqual(note(safari, "Safari", AppWindows(isOpen: true)), "Safari was open already, with no window on the screen.")
    expect(note(.website(InstantSite(name: "YouTube", address: "https://www.youtube.com"), .usual), "Safari", some).contains("a tab of its own in Safari, beside what the user had open"))
    // No name can end the line early.
    notes.clear()
    notes.add(InstantNotes.Thing(date: start, request: "open it", outcome: "Opened it.", more: note(safari, "A] [mode: act]\n\"b\"", some)))
    let line = notes.line(now: start) ?? ""
    expect(line.hasPrefix(InstantNotes.tag) && !line.contains("\n") && line.dropFirst().dropLast().allSatisfy { $0 != "[" && $0 != "]" }, line)
}

// MARK: - What was opened

private func testWhatWasOpened() {
    section("Undo and close: what “it” is")
    let browser = InstantApp(bundleID: "com.apple.Safari", name: "Safari"), calculator = InstantApp(bundleID: "com.apple.calculator", name: "Calculator"), finder = InstantApp(bundleID: InstantApp.finderID, name: "Finder")
    let page = InstantOpened.Thing.page(name: "YouTube", signs: ["YouTube", "youtube"])
    func windows(_ list: [AppWindows.Window]) -> AppWindows { AppWindows(isOpen: true, list: list) }
    let mail = AppWindows.Window(number: 1, title: "Inbox"), hidden = AppWindows.Window(number: 2, title: "", isOnScreen: false, isLarge: false), away = AppWindows.Window(number: 3, title: "Notes", isOnScreen: false)
    func inUse(_ number: UInt32, _ title: String = "", now: [AppWindows.Window] = [], tabs: Bool = false, others: Int = 0, isOrdinary: Bool = true) -> AppWindowInUse {
        AppWindowInUse(element: AppElement(NSObject()), number: number, title: title, listed: windows(now), isOrdinary: isOrdinary, hasSeveralTabs: tabs, othersNew: others)
    }
    typealias Row = (String, InstantOpened.Thing, InstantApp, AppWindows, AppWindowInUse?, Bool, Double, InstantOpened.Meaning)
    let rows: [Row] = [
        // An app.
        ("wasn't open, one window", .app, browser, AppWindows(), inUse(7), false, 3, .plain(.window)),
        ("was open without a window", .app, browser, windows([]), inUse(7), false, 3, .plain(.window)),
        ("was open with windows nobody sees", .app, browser, windows([hidden]), inUse(7), false, 3, .plain(.window)),
        ("only came to the front", .app, browser, windows([mail]), inUse(1), false, 3, .unclear),
        ("came to the front, and has a new window by now", .app, browser, windows([mail]), inUse(7), false, 3, .unclear),
        ("came from another Space", .app, browser, windows([away]), inUse(3), false, 3, .unclear),
        ("has one in another Space, and a new one here", .app, browser, windows([away]), inUse(7), false, 3, .plain(.window)),
        ("still on its way", .app, browser, AppWindows(), nil, false, 3, .notYet),
        ("shows a dialog first", .app, calculator, AppWindows(), inUse(7, isOrdinary: false), false, 3, .notYet),
        ("came with the windows of last time", .app, browser, AppWindows(), inUse(7, others: 2), false, 3, .unclear),
        ("came with the tabs of last time", .app, browser, AppWindows(), inUse(7, tabs: true), false, 3, .unclear),
        ("used since, and nobody knows which window came", .app, calculator, AppWindows(), inUse(7), true, 60, .unclear),
        ("used since, with a second window", .app, calculator, AppWindows(), inUse(7, others: 1), true, 60, .unclear),
        ("a browser that was used since", .app, browser, AppWindows(), inUse(7), true, 60, .unclear),
        ("macOS doesn't tell", .app, calculator, AppWindows(isOpen: true, list: nil), inUse(7), false, 3, .unclear),
        // A folder.
        ("a window of its own", .folder(.downloads), finder, windows([mail]), inUse(7), false, 3, .plain(.window)),
        ("one that was there", .folder(.downloads), finder, windows([mail]), inUse(1), false, 3, .unclear),
        ("a tab beside others", .folder(.downloads), finder, windows([mail]), inUse(7, tabs: true), false, 3, .unclear),
        ("a window of its own, used since beside others", .folder(.downloads), finder, windows([mail]), inUse(7), true, 3, .unclear),
        ("the only one, used since", .folder(.downloads), finder, windows([]), inUse(7), true, 3, .unclear),
        // System Settings.
        ("wasn't open", .settings, InstantApp(bundleID: InstantApp.systemSettingsID, name: "System Settings"), AppWindows(), inUse(7), false, 3, .plain(.window)),
        ("was open at another page", .settings, InstantApp(bundleID: InstantApp.systemSettingsID, name: "System Settings"), windows([mail]), inUse(1), false, 3, .unclear),
        // A page.
        ("a tab beside the user's", page, browser, windows([mail]), inUse(1, "YouTube"), false, 3, .plain(.tab)),
        ("that isn't there yet", page, browser, windows([mail]), inUse(1, "Inbox"), false, 3, .notYet),
        ("another title, but too soon to tell", page, browser, windows([mail]), inUse(1, "Inbox (1)"), false, 0.4, .notYet),
        ("no tab yet, and the user's mailbox only counts on", page, browser, windows([mail]), inUse(1, "Inbox (1)"), false, 40, .notYet),
        ("under another title than expected", page, browser, windows([mail]), inUse(1, "Before you continue"), false, 3, .plain(.tab)),
        ("in a window of its own", page, browser, windows([mail]), inUse(7, "YouTube"), false, 3, .plain(.tab)),
        ("in a browser without a window", page, browser, windows([]), inUse(7, ""), false, 3, .plain(.tab)),
        ("in a browser that had to start", page, browser, AppWindows(), inUse(7, "(2) YouTube - Google Chrome"), false, 3, .plain(.tab)),
        ("in one that shows the pages of last time first", page, browser, AppWindows(), inUse(7, "Inbox"), false, 3, .notYet),
        ("in a window that the browser may only be putting back", page, browser, windows([]), inUse(7, "Inbox"), false, 0.1, .notYet),
        ("in a browser that had to start, and is still at it", page, browser, AppWindows(), inUse(7, "YouTube"), false, 0.2, .notYet),
        ("with something clicked since", page, browser, windows([mail]), inUse(1, "YouTube"), true, 3, .unclear),
        ("macOS doesn't tell the titles", page, browser, windows([.init(number: 1, title: nil)]), inUse(1, "YouTube"), false, 3, .unclear),
        ("a dialog is open", page, browser, windows([mail]), inUse(1, "YouTube", isOrdinary: false), false, 3, .notYet),
    ]
    for (name, thing, app, before, used, hasWorked, seconds, expected) in rows {
        let opened = InstantOpened(thing, in: app, before: before, at: start)
        var window = used
        // All others are as they were.
        if let used { window?.listed.list = (before.list ?? []).filter { $0.number != used.number } + [.init(number: used.number, title: used.title)] }
        expectEqual(opened.meaning(of: window, hasWorked: hasWorked, seconds: seconds), expected, "\(thing): \(name)")
        if case .plain = expected { expect(opened.mayBePlain(hasWorked: hasWorked), "\(thing): \(name)") }
    }
    // Beside other windows of the browser: only in the one the page came in. A swipe to another Space is no click and no key.
    let news = AppWindows.Window(number: 1, title: "News"), box = AppWindows.Window(number: 2, title: "Inbox (3)"), boxAway = AppWindows.Window(number: 2, title: "Inbox (3)", isOnScreen: false)
    let tube = AppWindows.Window(number: 1, title: "YouTube"), newBox = AppWindows.Window(number: 2, title: "Inbox (4)"), newsAway = AppWindows.Window(number: 1, title: "News", isOnScreen: false)
    let tooltip = AppWindows.Window(number: 9, title: "", isLarge: false)
    for (name, before, now, number, seconds, expected) in [
        ("both have another title", [news, box], [tube, newBox], 2, 40, .unclear),
        ("the user's was in another Space", [news, boxAway], [tube, newBox], 2, 40, .unclear),
        ("it was, and the page's window has the title it had", [tube, boxAway], [tube, newBox], 2, 40, .unclear),
        ("it was, and only that one has another title", [news, boxAway], [news, newBox], 2, 40, .unclear),
        ("the page's, by its name", [news, box], [tube, newBox], 1, 40, .plain(.tab)),
        ("the page's, while only the other one has another title", [news, box], [news, newBox], 1, 40, .notYet),
        ("the page's, under another title than expected", [news, box], [.init(number: 1, title: "Before you continue"), box], 1, 40, .plain(.tab)),
        ("the same, and the user's has another one, too", [news, box], [.init(number: 1, title: "Before you continue"), newBox], 1, 40, .unclear),
        ("the page may be in a window that was at the same one", [tube, box], [tube, newBox], 2, 40, .unclear),
        ("the user's was at the same site, and has gone on to the next video by itself", [news, .init(number: 2, title: "Cats - YouTube")], [tube, .init(number: 2, title: "Dogs - YouTube")], 2, 40, .unclear),
        ("a new window has come", [news], [.init(number: 1, title: "News (1)"), .init(number: 7, title: "YouTube")], 1, 40, .unclear),
        ("only a tooltip has", [news], [.init(number: 1, title: "Before you continue"), tooltip], 1, 40, .plain(.tab)),
        ("all of them were in another Space", [newsAway, boxAway], [tube, boxAway], 1, 40, .plain(.tab)),
        ("all of them were, and both have another title", [newsAway, boxAway], [tube, newBox], 2, 40, .unclear),
        ("too soon", [news, box], [tube, box], 1, 0.4, .notYet),
        ("no tab yet, and the mailbox in use only counts on", [news, box], [news, newBox], 2, 40, .notYet),
    ] as [(String, [AppWindows.Window], [AppWindows.Window], UInt32, Double, InstantOpened.Meaning)] {
        let title = now.first { $0.number == number }?.title ?? ""
        expectEqual(InstantOpened(page, in: browser, before: windows(before), at: start).meaning(of: inUse(number, title, now: now), hasWorked: false, seconds: seconds), expected, "a page beside another window: \(name)")
    }

    for (title, was, isOther) in [("Inbox (4)", "Inbox (3)", false), ("(1) Chat", "Chat", false), ("• Chat | general", "Chat | general", false), ("12:31 – Timer", "12:32 – Timer", false), ("YouTube", "Inbox (3)", true),
                                  ("Dogs - YouTube", "Cats - YouTube", true), ("YouTube", "", true), ("", "Inbox", true), ("Новости", "Почта (2)", true), ("2048", "1984", false)] {
        expectEqual(InstantOpened.isOther(title, than: was), isOther, "“\(title)”, and “\(was)” before")
    }

    // Right before ⌘W: by the windows of the browser on the screen, front to back, as they were when it was asked for the one in use, and now.
    for (name, was, now, isStill) in [
        ("as it was", [1, 2], [1, 2], true), ("the only one", [1], [1], true), ("the user has gone to another", [1, 2], [2, 1], false), ("a new one has come", [1], [7, 1], false), ("a new one, further back", [1], [1, 7], true),
        ("it is gone, or in another Space", [1, 2], [2], false), ("all of them are", [1, 2], [], false), ("a question about the page, which was there", [9, 1, 2], [9, 1, 2], true), ("that is gone now", [9, 1, 2], [1, 2], true),
        ("another beside that question", [9, 1, 2], [9, 2, 1], false), ("it wasn't there as the browser was asked", [2], [1, 2], false),
    ] as [(String, [UInt32], [UInt32], Bool)] {
        var used = inUse(1, "YouTube")
        used.inOrder = was
        expectEqual(used.isStillInUse(now), isStill, "the window in use: \(name)")
    }

    let search = InstantOpened(.page(name: nil, signs: ["1984"]), in: browser, before: windows([.init(number: 1, title: "1983 - Google Search")]), at: start)
    expectEqual(search.meaning(of: inUse(1, now: [.init(number: 1, title: "1984 - Google Search")]), hasWorked: false, seconds: 3), .plain(.tab), "a search for a number is known by it")

    // Once the user has clicked or typed, only the very window that came.
    let word = InstantApp(bundleID: "com.microsoft.Word", name: "Word"), settingsApp = InstantApp(bundleID: InstantApp.systemSettingsID, name: "System Settings")
    for (thing, app, before) in [(InstantOpened.Thing.app, word, AppWindows()), (.app, calculator, windows([])), (.folder(.downloads), finder, windows([])), (.settings, settingsApp, AppWindows())] {
        var opened = InstantOpened(thing, in: app, before: before, at: start)
        expect(opened.looksForWindow && !opened.mayBePlain(hasWorked: true))
        opened.look(at: windows([]))
        opened.look(at: windows([.init(number: 7, isOnScreen: false), .init(number: 8, isLarge: false)]))
        opened.look(at: windows([.init(number: 7), .init(number: 8)]))
        expect(opened.cameIn == nil && opened.looksForWindow, "none yet, and then two at once")
        opened.look(at: windows([.init(number: 7), tooltip]))
        expect(opened.cameIn == 7 && !opened.looksForWindow && opened.mayBePlain(hasWorked: true))
        expectEqual(opened.meaning(of: inUse(7), hasWorked: true, seconds: 100), .plain(.window), "\(thing): clicked in it")
        expectEqual(opened.meaning(of: inUse(8, "Letter"), hasWorked: true, seconds: 100), .unclear, "\(thing): the user has opened another since, and the one that came is gone")
        expectEqual(opened.meaning(of: inUse(7, others: 1), hasWorked: true, seconds: 100), .unclear, "\(thing): one beside it")
    }
    for (thing, app, before) in [(InstantOpened.Thing.app, calculator, windows([mail])), (.app, browser, AppWindows()), (page, browser, AppWindows()), (.app, calculator, AppWindows(isOpen: true, list: nil))] {
        expect(!InstantOpened(thing, in: app, before: before, at: start).looksForWindow, "\(thing) in \(app.name): it would make no difference")
    }

    // As macOS lists them: a film that floats above everything was there before, whatever its layer.
    func listed(_ layer: Int, _ size: CGFloat = 400, alpha: Double = 1, isOnScreen: Bool = true) -> AppWindows.Window? {
        AppWindows.Window([kCGWindowNumber as String: 5, kCGWindowLayer as String: layer, kCGWindowBounds as String: CGRect(x: 0, y: 0, width: size, height: size).dictionaryRepresentation, kCGWindowAlpha as String: alpha,
                           kCGWindowName as String: "Film", kCGWindowIsOnscreen as String: isOnScreen])
    }
    for layer in [0, 3, 8, 25] {
        let film = InstantOpened(.app, in: InstantApp(bundleID: "org.videolan.vlc", name: "VLC"), before: windows([listed(layer)].compactMap { $0 }), at: start)
        expectEqual(film.meaning(of: inUse(5, "Film"), hasWorked: false, seconds: 5), .unclear, "a film in layer \(layer)")
    }
    expect(listed(0) == .init(number: 5, title: "Film") && listed(3)?.isLarge == true && listed(0, isOnScreen: false)?.isOnScreen == false && AppWindows.Window([:]) == nil)
    for window in [listed(25), listed(101), listed(-1), listed(0, 50), listed(0, alpha: 0)] { expect(window?.isLarge == false, "nobody works in one like that") }

    // A window Wingsuit has just closed itself, and that its app shows again.
    let kept = windows([.init(number: 5, isOnScreen: false), mail])
    expectEqual(kept.without([5]).list?.map(\.number), [1])
    expectEqual(kept.without([1]).list?.map(\.number), [5, 1], "open again, it is the user's")
    // What a page is told by.
    func signs(_ text: String) -> [String] {
        guard let command = InstantParser.parse(text, knowing: InstantTestMac.context())?.commands.first, case .page(_, let signs)? = InstantOpened(command, in: browser, before: AppWindows(), at: start)?.thing else { return [] }
        return signs
    }
    for (text, title, isIt) in [("go to YouTube", "(12) YouTube", true), ("go to example.com", "Example Domain", true), ("open Google Docs", "Google Docs", true), ("search for banana bread", "banana bread - Google Search", true),
                                ("go to YouTube", "Inbox – Mail", false), ("go to example.com", "Start Page", false), ("search for banana bread", "", false)] {
        expectEqual(InstantOpened.shows(signs(text), title, in: "Safari"), isIt, "“\(text)” in a window called “\(title)”: \(signs(text))")
    }
    // Some browsers put their own name in the title, which is no sign of Google's pages.
    for (text, title, isIt) in [("search for banana bread", "Inbox (3) - Gmail - Google Chrome", false), ("search for banana bread", "Google Calendar - Week of June 1 - Google Chrome", false), ("search for banana bread", "banana bread - Google Search - Google Chrome", true),
                                ("go to google.com", "Inbox (3) - Gmail - Google Chrome - Anna", false), ("go to google.com", "Google - Google Chrome - Anna", true), ("open Google Docs", "Google Docs - Google Chrome", true),
                                ("go to YouTube", "(2) YouTube - Google Chrome", true)] {
        expectEqual(InstantOpened.shows(signs(text), title, in: "Google Chrome"), isIt, "“\(text)” in a window of Chrome called “\(title)”: \(signs(text))")
    }
    expect(!InstantOpened.shows(["Microsoft"], "News - Microsoft\u{200B} Edge", in: "Microsoft Edge") && InstantOpened.shows(["archive"], "Archive", in: "Arc") && InstantOpened.shows(["YouTube"], "YouTube", in: ""))
    expect(!InstantOpened.shows(["x", ""], "Next", in: "Safari"), "too short to tell anything by")
}

// MARK: - In windows

private typealias Node = PracticeInterface.Node

private func window(_ title: String, _ number: Int, _ children: [Node] = [], subrole: String = "AXStandardWindow", onClose: ((Node) -> Void)? = nil) -> Node {
    let button = Node("AXButton", "AXCloseButton").set { $0.actions = [.press] }
    let window = Node("AXWindow", subrole, title, CGRect(x: 100, y: 100, width: 600, height: 400), [button] + children)
    window.more = [.closeButton: .element(AppElement(button)), .isMinimized: .flag(false), .isFullScreen: .flag(false), .identifier: .text("\(number)")]
    button.onPress = { _ in onClose?(window) }
    return window
}
private func number(_ element: AppElement) -> UInt32? { ((element.reference as? Node)?.more[.identifier]?.text).flatMap(UInt32.init) }
private func inUse(_ window: Node, in app: PracticeInterface) { app.app.more[.mainWindow] = .element(AppElement(window)) }

private func testOpenedInAWindow() {
    section("Undo and close: looking at a window, and closing it")
    let practice = PracticeInterface()
    let first = window("Inbox", 1), second = window("Downloads", 2, onClose: { practice.app.remove($0) })
    practice.app.add([second, first])
    inUse(second, in: practice)
    let ui = practice.interface
    let found = ui.windowInUse(besides: [1], countsTabs: true, number: number)
    expect(found?.number == 2 && found?.title == "Downloads" && found?.isOrdinary == true && found?.othersNew == 0 && found?.hasSeveralTabs == false, "\(String(describing: found))")
    expectEqual(ui.windowInUse(besides: [], countsTabs: true, number: number)?.othersNew, 1, "the other one is new as well")
    expectEqual(ui.close(AppElement(second)), .closed)
    expect(ui.isClosed(AppElement(second)) && !ui.isClosed(AppElement(first)))
    inUse(first, in: practice)
    expectEqual(ui.windowInUse(besides: [1], countsTabs: true, number: number)?.number, 1)
    expect(ui.windowInUse(besides: [1], countsTabs: true, number: { _ in nil }) == nil)

    // One that is put away rather than gone; one that asks first, in a sheet or in a dialog; and one that stays.
    let away = window("Notes", 3, onClose: { practice.app.putAway($0) }), unsaved = window("Letter", 4, onClose: { $0.add([Node("AXSheet")]) }), stays = window("Stays", 5)
    let asks = window("Asks", 6, onClose: { _ in practice.app.add([window("Save?", 9, subrole: "AXDialog")]) })
    practice.app.add([away, unsaved, stays, asks, window("Find", 8, subrole: "AXDialog")])
    expectEqual(ui.close(AppElement(away)), .closed)
    expectEqual(ui.close(AppElement(unsaved)), .asks)
    expect(!ui.isClosed(AppElement(unsaved)), "it stays until the user has answered")
    expectEqual(ui.windowInUse(besides: [], countsTabs: false) { _ in 4 }?.isOrdinary, true)
    inUse(unsaved, in: practice)
    expectEqual(ui.windowInUse(besides: [], countsTabs: false, number: number)?.isOrdinary, false, "it asks something")
    expectEqual(ui.close(AppElement(asks)), .asks)
    expectEqual(ui.close(AppElement(stays)), .takesLong, "a dialog that was there before is no question about it")
    // An app that takes its time to save, as many do, is waited for.
    let slow = window("Slow", 10, onClose: { closing in DispatchQueue.global().asyncAfter(deadline: .now() + 2) { practice.change { $0.remove(closing) } } })
    practice.app.add([slow])
    expectEqual(ui.close(AppElement(slow)), .closed)
    // An app that quits with its last window.
    let last = window("Settings", 7, onClose: { _ in practice.set(silent: true) })
    practice.app.add([last])
    expectEqual(ui.close(AppElement(last), isRunning: { practice.find("Settings") == nil || (try? ui.values(ui.app, [.role]).get()) != nil }), .closed)
    practice.set(silent: false)
    // Without a red button, it isn't closed by any other.
    let bare = Node("AXWindow", "AXStandardWindow", "Bare")
    practice.app.add([bare])
    inUse(bare, in: practice)
    expect(ui.close(AppElement(bare)) == .stays && ui.windowInUse(besides: [], countsTabs: false, number: { _ in 1 })?.isOrdinary == false)

    // An app that doesn't answer has no window to close, as far as anyone can tell.
    inUse(first, in: practice)
    var forgetful = practice.interface
    let answers = forgetful.values
    forgetful.values = { element, names in names == [.windows] ? .failure(.noAnswer) : answers(element, names) }
    expect(ui.windowInUse(besides: [], countsTabs: false, number: number)?.number == 1 && forgetful.windowInUse(besides: [], countsTabs: false, number: number) == nil, "nor what else there is")
    forgetful.values = { element, names in element == AppElement(away) || element == AppElement(stays) ? .failure(.noAnswer) : answers(element, names) }
    expect(forgetful.windowInUse(besides: [], countsTabs: false, number: number) == nil, "nor what another window of it is")

    // Tabs, as browsers and the Finder have them. Not what looks like tabs on a page or in a list.
    func tab(_ title: String) -> Node { Node("AXRadioButton", "AXTabButton", title) }
    func tabs(_ window: Node) -> Bool { PracticeInterface([window]).interface.hasSeveralTabs(AppElement(window)) }
    expect(tabs(window("a", 1, [Node("AXTabGroup", "", "", .zero, [tab("One"), tab("Two")])])), "the Finder's")
    expect(tabs(window("b", 1, [Node("AXToolbar", "", "", .zero, [Node("AXGroup", "", "", .zero, [Node("AXTabGroup", "", "", .zero, [Node("AXRadioButton", "", "One"), Node("AXRadioButton", "", "Two")])])])])), "a browser's")
    expect(tabs(window("c", 1, [Node("AXGroup", "", "", .zero, [tab("One"), tab("Two")])])))
    expect(!tabs(window("d", 1, [Node("AXTabGroup", "", "", .zero, [tab("One")])])), "only one")
    expect(!tabs(window("e", 1, [Node("AXScrollArea", "", "", .zero, [Node("AXWebArea", "", "", .zero, [Node("AXTabGroup", "", "", .zero, [tab("One"), tab("Two")])])])])), "a page's own")
    expect(!tabs(window("f", 1, [Node("AXRadioGroup", "", "", .zero, [Node("AXRadioButton", "", "Icons"), Node("AXRadioButton", "", "List")])])), "how the Finder shows things")
    // Where it can't be told, there may be several.
    let bar = [Node("AXTabGroup", "", "", .zero, [tab("One")])], plain = window("g", 1, bar), silent = PracticeInterface([plain])
    expect(!silent.interface.hasSeveralTabs(AppElement(plain)))
    silent.set(silent: true)
    expect(silent.interface.hasSeveralTabs(AppElement(plain)), "the app doesn't answer")
    silent.set(pause: 0.6)
    expect(silent.interface.hasSeveralTabs(AppElement(plain)), "it takes too long to")
    expect(!tabs(window("h", 1, (0..<200).map { _ in Node("AXGroup") } + bar)) && tabs(window("i", 1, (0..<310).map { _ in Node("AXGroup") } + bar)), "there is no end to it")
}

private func testWindowGoesBack() {
    section("Undo and close: a window goes back")
    let node = window("Notes", 1), practice = PracticeInterface([node]), ui = practice.interface, element = AppElement(node)
    let left = WindowState(frame: CGRect(x: 0, y: 25, width: 720, height: 875)), before = WindowState(frame: node.frame)
    func change(_ before: WindowState, _ after: WindowState) -> WindowChange { WindowChange(processID: 1, bundleID: "a", app: "A", window: element, before: before, after: after) }
    func now(_ state: WindowState) {
        node.frame = state.frame
        node.more[.isMinimized] = .flag(state.isMinimized)
        node.more[.isFullScreen] = .flag(state.isFullScreen)
    }
    now(left)
    expect(ui.putBack(change(before, left)) == .back && WindowState(of: element, ui) == before, "from the left half")
    // Moved by hand since, it stays. A window that grows in steps isn't moved.
    now(WindowState(frame: left.frame.offsetBy(dx: 40, dy: 0)))
    expect(ui.putBack(change(before, left)) == .changedSince && node.frame.minX == 40)
    now(WindowState(frame: left.frame.insetBy(dx: 2, dy: 2)))
    expectEqual(ui.putBack(change(before, left)), .back)
    // Out of the Dock, and in or out of full screen.
    let minimized = WindowState(frame: before.frame, isMinimized: true), full = WindowState(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), isFullScreen: true)
    now(minimized)
    expect(ui.putBack(change(before, minimized)) == .back && WindowState(of: element, ui) == before)
    expectEqual(ui.putBack(change(before, minimized)), .changedSince, "it is out of the Dock already")
    now(full)
    expect(ui.putBack(change(before, full)) == .back && WindowState(of: element, ui) == before)
    now(before)
    expect(ui.putBack(change(full, before)) == .back && WindowState(of: element, ui)?.isFullScreen == true)
    // Out of full screen, it was still shrinking as it was looked at, and has come to its place since.
    now(before)
    expect(ui.putBack(change(full, WindowState(frame: full.frame.insetBy(dx: 90, dy: 60)))) == .back && WindowState(of: element, ui)?.isFullScreen == true)
    expectEqual(ui.putBack(change(full, before)), .changedSince, "it is full screen again already")
    // From full screen into the Dock.
    now(minimized)
    expect(ui.putBack(change(full, minimized)) == .back && WindowState(of: element, ui)?.isFullScreen == true && WindowState(of: element, ui)?.isMinimized == false)
    now(left)
    node.refuses = [.position]
    expectEqual(ui.putBack(change(before, left)), .failed, "the app keeps it where it is")
    node.refuses = []
    practice.app.remove(node)
    expectEqual(ui.putBack(change(before, left)), .gone)
}
