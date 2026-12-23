import Foundation

// What came of two ways of hearing “Hey Wingsuit” out: that of 1.4, and that of “Focus on the closest voice”.

func runNear15Tests() {
    testWhatIsLeftOfTheName()
    testNothingIsTakenForTheName()
    testSaidAgainAfterAPause()
    testAnotherRecognitionWithoutTheName()
    testPlayForHey()
    testLastReportWithoutTheName()
    testFirstWordsHeardAnew()
    testTakenBackAtTheEnd()
    testLongDictationAlone()
    testClosestVoiceHoldsCommandBack()
    testHalfWrittenWords()
}

private func testHalfWrittenWords() {
    section("The closest voice in 1.5: words that are only half written")
    for (half, whole) in [("foot", "footage from last summer"), ("on the", "on the big screen"), ("videos", "videos on YouTube")] {
        expectEqual(requests("Play Wingsuit", "Play Wingsuit \(half)", "Play Wingsuit \(whole)").last, "Play Wingsuit \(whole)", "something to play, all of it")
    }
    expectEqual(requests("Hey Wingsuit open", "Open Sa", "Open Safari and go to YouTube").last, "Open Safari and go to YouTube", "the name dropped, and the last word half written")
    expectEqual(requests("Hey Wingsuit open", "Open Safari").last, "Open Safari")
    expectEqual(requests("Hey Wingsuit open the letter*", "Open the", "Open the window").last, "open the letter Open the window", "after a pause, it is said besides")
}

/// The request after each report, once Wingsuit was called with the first. “*” at the end: marked as the end of a phrase. “anew”: another recognition hears all of it, as with
/// “Focus on the closest voice” on, and what it makes out takes the place of what was made out before.
private func requests(_ first: String, _ reports: String...) -> [String] {
    func words(_ report: String) -> String { report.replacingOccurrences(of: "*", with: "") }
    guard var transcript = WakeTranscript(heard: words(first), endsPhrase: first.hasSuffix("*")) else { return ["not called"] }
    return reports.map { report in
        if report == "anew" { transcript = transcript.heardAnew } else { transcript.update(words(report), endsPhrase: report.hasSuffix("*")) }
        return transcript.request
    }
}

private func testWhatIsLeftOfTheName() {
    section("The closest voice in 1.5: what is left of “Hey Wingsuit”")
    // As in the recording in which it was seen: it holds for whoever hears it all once more, too.
    expectEqual(requests("Hey Wingsuit the", "anew", "Hey", "Hey Siri, what's the weather", "Hey Siri, what's the weather tomorrow?").last, "what's the weather tomorrow?")
    expectEqual(requests("Hey Wingsuit the", "Hey, what's the the weather", "Hey, what's what's the weather", "Hey Siri, what's the weather tomorrow?").last, "what's the weather tomorrow?")
    expectEqual(requests("Hey Wingsuit the weather", "anew", "Hey, what's the weather").last, "what's the weather", "a word before what was made out first is no part of the name")
    expectEqual(requests("Hey Wingsuit weather", "anew", "Hey Winston, what's the weather").last, "what's the weather", "nor are two, where the name is known")
    for (report, request) in [("Hey Siri, volume up", "volume up"), ("Hey Winston volume up", "volume up"), ("Um hey wind soup volume up", "volume up"), ("A wind suit volume up", "volume up"), ("Winston, volume up", "volume up"),
                              ("Human soup volume up", "volume up"), ("Play Vincent, volume up", "volume up"), ("Hey, volume up", "volume up"), ("A wingsuit volume up", "volume up"), ("Wingsuit volume up", "volume up")] {
        expectEqual(requests("Hey Wingsuit", "anew", report).last, request, report)
        expectEqual(requests("Hey Wingsuit volume", "anew", report).last, request, "\(report), after “volume”")
    }
    // The first report of whoever hears it once more can be no more than a beginning.
    expectEqual(requests("Hey Wingsuit", "anew", "A", "Hey when suit open Safari").last, "open Safari")
    expectEqual(requests("Hey Wingsuit volume", "anew", "Volume op", "Volume up").last, "Volume up")
    // What was said right before the name, in the same breath, is heard once more, too.
    let before = "Yeah, I'll send you that by noon"
    expectEqual(requests("\(before). Hey Wingsuit open the letter", "anew", "\(before) hey Winston open the letter to Anna").last, "open the letter to Anna")
    expectEqual(requests("\(before). Hey Wingsuit open the letter", "anew", "\(before)", "\(before). Hey Wingsuit open the letter to Anna").last, "open the letter to Anna")
}

private func testNothingIsTakenForTheName() {
    section("The closest voice in 1.5: no word is taken for the name")
    // Heard once more without it, and with nothing made out before: all of it was asked.
    for request in ["Tell him hi from me", "Say hi to Anna", "Find soup recipes", "Wednesday at noon remind me to call", "Is he coming tomorrow", "Order wings for tonight", "Find wingsuit videos", "He is late, tell Anna",
                    "Et demain", "Play some music", "Buy suits for the wedding", "What's the weather", "The weather in Paris", "OK, open the letter", "Tell her hey Vincent is here"] {
        expectEqual(requests("Hey Wingsuit", "anew", request).last, request)
    }
    // Called with what was heard as “play”, too.
    expectEqual(requests("Play Wingsuit", "anew", "Play some music").last, "Play some music")
    expectEqual(requests("Play Wingsuit", "Play some music").last, "Play some music")
    expectEqual(requests("Hey Wingsuit", "He is late, tell Anna").last, "He is late, tell Anna")
}

private func testSaidAgainAfterAPause() {
    section("The closest voice in 1.5: said again after a pause")
    // Where macOS doesn't mark a pause, what is said next begins as before, or has all of it in it.
    expectEqual(requests("Hey Wingsuit open the door", "Don't open the door of the garage").last, "open the door Don't open the door of the garage")
    expectEqual(requests("Hey Wingsuit open the door of the garage", "Open the window").last, "open the door of the garage Open the window")
    expectEqual(requests("Hey Wingsuit open the door of the garage", "Hey, open the window").last, "open the door of the garage Hey, open the window")
    expectEqual(requests("Hey Wingsuit open the door", "Open the window of the garage please").last, "open the door Open the window of the garage please")
    // The same once another recognition has heard it all, and written no name, whether the pause is marked or not.
    for mark in ["*", ""] {
        expectEqual(requests("Hey Wingsuit open the door", "anew", "Open the door" + mark, "Don't", "Don't open", "Don't open the door", "Don't open the door of the garage").last, "Open the door Don't open the door of the garage")
    }
    expectEqual(requests("Hey Wingsuit open", "anew", "Open Mail*", "Open Safari").last, "Open Mail Open Safari")
    expectEqual(requests("Hey Wingsuit what's the weather in Paris", "anew", "What's the weather in Paris*", "What's", "What's the", "What's the weather", "What's the weather in", "What's the weather in Rome").last,
                "What's the weather in Paris What's the weather in Rome")
    expectEqual(requests("Hey Wingsuit what's the time", "anew", "What's the time*", "What's", "What's the", "What's the time", "What's the time in", "What's the time in Tokyo").last, "What's the time in Tokyo",
                "with all of it in it, once is enough")
}

private func testAnotherRecognitionWithoutTheName() {
    section("The closest voice in 1.5: pauses after the name")
    expectEqual(requests("Hey Wingsuit write to Anna", "anew", "Hey Winston write to Anna*", "That", "That I'm late*", "See you").last, "write to Anna That I'm late See you")
    expectEqual(requests("Hey Wingsuit write to Anna", "anew", "Hey Wingsuit write to Anna*", "That", "That I'm late", "anew", "Hey Wingsuit write to Anna that I'm late").last, "write to Anna that I'm late")
    expectEqual(requests("Hey Wingsuit open", "Hey Siri, open Safari*", "And", "And go", "Hey Siri, open Safari and go to YouTube").last, "open Safari and go to YouTube", "should it hold everything again, nothing is there twice")
    // Whoever hears it anew after that has the name again, or not.
    expectEqual(requests("Hey Wingsuit volume", "anew", "Hey Winston volume up", "Hey Wingsuit, volume up to thirty").last, "volume up to thirty")
    expectEqual(requests("Hey Wingsuit volume", "anew", "Hey Wingsuit, volume up", "Hey Siri, volume up to thirty").last, "volume up to thirty")
}

private func testPlayForHey() {
    section("The closest voice in 1.5: “Play Wingsuit” for “Hey Wingsuit”")
    // As recorded: somebody calls from across the room while a door shuts, and hasn't got further than the name yet. “Play Wingsuit” is a whole command, and would go.
    expectEqual(requests("Hey Wingsuit", "anew", "Play", "Play win", "Hey Wingsuit win", "Hey Wingsuit", "Play Wingsuit*"), ["", "Play", "", "win", "", ""])
    expectEqual(requests("Hey Wingsuit a", "Play Wingsuit", "Play Wingsuit Landlord"), ["", "Landlord"])
    expectEqual(requests("Hey Wingsuit", "anew", "Play", "Hey Wingsuit make it", "Play make it", "Play make it louder", "Hey Wingsuit make it louder", "Play make it louder*", "Play make it louder*").last, "make it louder", "it wrote that before")
    // Whoever does ask for it gets it, with all of its words.
    expectEqual(requests("Hey Wingsuit open Safari", "Play Wingsuit", "Play Wingsuit videos").last, "open Safari Play Wingsuit videos")
    expectEqual(requests("Hey Wingsuit open Safari*", "Play Wingsuit", "Play Wingsuit videos").last, "open Safari Play Wingsuit videos")
    expectEqual(requests("Hey Wingsuit stop*", "Play Wingsuit", "Play Wingsuit videos").last, "stop Play Wingsuit videos")
    expectEqual(requests("Hey Wingsuit*", "Play", "Play Wingsuit").last, "Play Wingsuit")
    expectEqual(requests("Hey Wingsuit", "Play Wingsuit", "Play Wingsuit videos").last, "Play Wingsuit videos")
    expectEqual(requests("Play Wingsuit", "Play Wingsuit videos", "Play Wingsuit videos on YouTube"), ["Play Wingsuit videos", "Play Wingsuit videos on YouTube"], "with a pause after “Play Wingsuit”")
    expectEqual(requests("Hey Wingsuit", "anew", "Play some", "Hey Wingsuit play some music", "Play some music*", "Play some music*").last, "Play some music")
}

private func testLastReportWithoutTheName() {
    section("The closest voice in 1.5: a last report without the name")
    // macOS says the last phrase once more at the end. One in twenty of the recordings ends without the name.
    for last in ["Next song", "Hey, next song"] {
        let all = requests("Hey Wingsuit", "Hey Wingsuit next song", last + "*", last + "*")
        expect(all.allSatisfy { $0.isEmpty || $0.lowercased() == "next song" }, "\(last): \(all)")
    }
    expectEqual(requests("Hey Wingsuit find a flight", "Find a flight to Paris", "Find a flight to Paris for next Friday", "Find a flight to Paris for next Friday*", "Find a flight to Paris for next Friday*").last, "Find a flight to Paris for next Friday")
    expectEqual(requests("Hey Wingsuit go to inbox", "Go to the inbox*", "Go to the inbox*").last, "Go to the inbox", "with a word more")
    expectEqual(requests("Hey Wingsuit stop the timer", "Hey, stop the timer*", "Hey, stop the timer*").last, "stop the timer")
    expectEqual(requests("Hey Wingsuit mute mute", "Mute mute*", "Mute mute*").last, "Mute mute", "no word goes")
    expectEqual(requests("Hey Wingsuit he", "Hey Siri, hello there", "Hey Siri, hello there*").last, "hello there", "a word, not the beginning of one")
    expectEqual(requests("Hey Wingsuit the", "Then open Mail").last, "Then open Mail", "but it may turn out to be")
    // What is said after that goes behind it, also if it begins as before.
    expectEqual(requests("Hey Wingsuit open the letter", "Open the letter*", "Open", "Open the", "Open the window*").last, "Open the letter Open the window")
    expectEqual(requests("Hey Wingsuit open the letter", "Open the letter*", "Open the", "Open the window*").last, "Open the letter Open the window")
    expectEqual(requests("Hey Wingsuit open the letter", "Open the letter*", "And", "And print it*").last, "Open the letter And print it")
    // The same words heard anew before the name was found say nothing about what comes after it.
    expectEqual(requests("Hey Wingsuit open", "anew", "Open", "Hey Wingsuit open Safari*", "Open", "Open Mail*").last, "open Safari Open Mail")
}

private func testFirstWordsHeardAnew() {
    section("The closest voice in 1.5: the first words, heard anew")
    // As recorded: it writes no name, and changes its mind about the first word.
    expectEqual(requests("Hey Wingsuit skip", "anew", "This", "This this song", "Skip this song"), ["", "This", "This this song", "Skip this song"])
    expectEqual(requests("Hey Wingsuit close the window", "anew", "Hey, the", "Close the", "Close the window", "Hey, close the window").last, "close the window")
    expectEqual(requests("Hey Wingsuit open Safari", "anew", "Wingsuit", "Open", "Open Safari", "Wingsuit open Safari").last, "open Safari")
    expectEqual(requests("Hey Wingsuit find a flight", "anew", "A", "Find a flight to Paris", "Hey, find a flight to Paris for next Friday").last, "find a flight to Paris for next Friday")
    // The name was three words before, and is one now.
    for command in ["mute", "pause", "stop", "play"] { expectEqual(requests("Hey wing suit", "anew", "Hey", "Hey, \(command)", "Hey, \(command)*"), ["", "", command, command]) }
    expectEqual(requests("Hey wing suit", "anew", "Hey", "Hey wing", "Hey wing suit", "Hey wing suit mute"), ["", "", "", "", "mute"], "but as long as it may be the name, it is waited for")
}

/// The text after each report. “*”: marked as the end of a phrase.
private func texts(_ reports: String...) -> [String] {
    var spoken = SpokenText()
    return reports.map { spoken.update($0.replacingOccurrences(of: "*", with: ""), endsPhrase: $0.hasSuffix("*")); return spoken.text }
}

private func testTakenBackAtTheEnd() {
    section("The closest voice in 1.5: what recognition takes back at the end")
    // As recorded, with a television on: it says the last whole phrase once more, instead of what it had only begun.
    expectEqual(texts("Compare my draft*", "With a version from last week*", "Still waiting for", "With a version from last week*", "With a version from last week*").suffix(3),
                ["Compare my draft With a version from last week Still waiting for", "Compare my draft With a version from last week", "Compare my draft With a version from last week"])
    expectEqual(texts("Turn the volume up*", "This morning", "Turn the volume up*").last, "Turn the volume up", "as ever, where that is all there was")
    // Whoever says it twice has said it twice.
    expectEqual(texts("Write to Anna*", "Call me back*", "Call", "Call me", "Call me back*", "Call me back*").last, "Write to Anna Call me back Call me back")
    expectEqual(texts("Write to Anna*", "Call me back*", "Today*", "Call me back*").last, "Write to Anna Call me back Today Call me back", "nor does a whole phrase go")
    expectEqual(texts("Write to Anna*", "Call me back*", "Today", "Today or tomorrow*").last, "Write to Anna Call me back Today or tomorrow")
}

/// Somebody who dictates alone, for `seconds`: phrases with a tone, and the soft end of each without one, as an “s”, a breath and the echo of a room are.
private func dictation(_ seconds: Double, seed: UInt64) -> MadeUpSound {
    var sound = MadeUpSound(seconds: seconds, floor: -62, seed: seed), at = 0.8, number = 0
    while at < seconds - 4 {
        sound.voice(at: at, for: 2.6, level: [-26, -28, -25, -27][number % 4])
        sound.talk(at: at + 2.6, for: [0.45, 0.8, 0.3][number % 3], level: [-44, -47, -42][number % 3])
        if number % 2 == 1 { sound.talk(at: at + 4.05, for: 0.3, level: -46) }    // a breath
        (at, number) = (at + 4.35, number + 1)
    }
    return sound
}

private func testLongDictationAlone() {
    section("The closest voice in 1.5: a long dictation, alone")
    for seed in 1...4 as ClosedRange<UInt64> {
        let one = dictation(50, seed: seed).heard()
        expect(one.allSatisfy { $0.voice.leftOut.isEmpty }, "the soft ends of one's own words are nobody else's: \(one.first { !$0.voice.leftOut.isEmpty }.map { "from \($0.now) s on" } ?? "")")
        var both = dictation(50, seed: seed)
        both.voice(at: 0, for: 50, level: -43, pitch: 210)
        let heard = both.heard().last!.voice
        expect(heard.leftOut.contains { $0.contains(0.3) } && heard.leftOut.contains { $0.contains(4.2) }, "a television is, there as well: \(heard.leftOut)")
        // Many people together have no tone of their own.
        var crowd = MadeUpSound(seconds: 12, floor: -62, seed: seed)
        for number in 0..<3 { crowd.talk(at: Double(number) * 0.09, for: 11.7, level: -45) }
        crowd.voice(at: 1.6, for: 1, level: -25)
        let left = crowd.heard().last!.voice.leftOut
        expect(left.contains { $0.contains(0.5) } && left.contains { $0.contains(5) } && !left.contains { $0.contains(2.1) }, "and so is a crowd: \(left)")
    }
}

private func testClosestVoiceHoldsCommandBack() {
    section("The closest voice in 1.5: the user talks on, and nothing is written of it")
    // “Open Safari… and find a recipe”: recognition can write nothing for almost two seconds.
    func goes(isClosest: Bool, voiceUntil end: Double) -> Double? {
        var quick = QuickEnd()
        for hundredth in 100...800 {
            let now = Double(hundredth) / 100, voice = min(now, end)
            let facts = QuickEnd.Facts(command: CommandQuiet(seconds: 0.8), lastWordsAt: 1, lastVoiceAt: voice, voiceEndedAt: voice, isClosestVoice: isClosest)
            switch quick.next(facts, now: now) {
            case .go: return now
            case .ask: quick.answered(at: now)
            case .goOn, .none, .wait: break
            }
        }
        return nil
    }
    func isAbout(_ time: Double?, _ other: Double) -> Bool { time.map { abs($0 - other) < 0.02 } ?? false }
    let television = goes(isClosest: false, voiceUntil: 3), user = goes(isClosest: true, voiceUntil: 3)
    expect(isAbout(television, 2.8), "any voice, for a second: \(television ?? 0)")
    expect(isAbout(user, 3.8), "the closest, for as long as it talks: \(user ?? 0)")
    expect(isAbout(goes(isClosest: true, voiceUntil: 8), 4.8), "though not for ever: \(goes(isClosest: true, voiceUntil: 8) ?? 0)")
    expectEqual(goes(isClosest: true, voiceUntil: 1), goes(isClosest: false, voiceUntil: 1), "and whoever has said it all waits no longer")
}
