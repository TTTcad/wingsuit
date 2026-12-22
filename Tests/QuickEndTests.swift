import Foundation

/// Drives `QuickEnd` as a listener does: looks at it whenever something is heard, and when it said to look again.
private struct Listening {
    enum Event {
        /// A tenth of a second of voice, of other speech-like sound, or of a keyboard, ends now.
        case voice, noise, typing
        /// New words came in: what they are as a command, if they are one.
        case words(CommandQuiet?)
        case umm
        /// Recognition says its last word, after which this is what was said as a command.
        case answer(CommandQuiet?)
    }
    var quickEnd = QuickEnd()
    var facts = QuickEnd.Facts()
    /// What it did, and when: “ask 1.35”, “go 1.41”.
    var log: [String] = []
    var steps: [(step: QuickEnd.Step, at: Double)] = []
    var wentAt: Double?
    private var looksAt: Double?
    /// The room is quiet before anybody talks.
    private var activity: VoiceActivity = {
        var activity = VoiceActivity()
        activity.hear(-60, at: -0.5)
        return activity
    }()

    mutating func look(_ now: Double) {
        guard wentAt == nil else { return }
        let step = quickEnd.next(facts, now: now)
        looksAt = nil
        switch step {
        case .none: break
        case .wait(let until):
            expect(until > now, "waits for a later moment: \(until) at \(now)")
            looksAt = until
        case .ask, .goOn:
            note(step, now)
            look(now)
        case .go:
            note(step, now)
            wentAt = now
        }
    }

    private mutating func note(_ step: QuickEnd.Step, _ now: Double) {
        steps.append((step, now))
        log.append("\(step) \(String(format: "%.2f", now))")
    }

    /// Plays what happens, in order, and then `quiet` seconds of nothing. `answersAfter`: how soon recognition says its last word
    /// once it is asked, with what was heard so far; nil: never.
    mutating func play(_ events: [(at: Double, event: Event)], answersAfter: Double? = 0.06, quiet: Double = 6) {
        var events = events.sorted { $0.at < $1.at }
        let end = (events.last?.at ?? 0) + quiet
        var now = 0.0
        while now < end, wentAt == nil {
            let next = min(events.first?.at ?? .infinity, looksAt ?? .infinity, end)
            now = next
            while let event = events.first, event.at <= now {
                events.removeFirst()
                switch event.event {
                case .voice: activity.hear(-25, voicedFor: 0.1, stillVoicedFor: 0, at: event.at)
                case .noise: activity.hear(-25, at: event.at)
                case .typing: activity.hear(-48, at: event.at)
                case .umm: activity.hear(-25, voicedFor: 0.6, stillVoicedFor: 0, at: event.at)
                case .words(let command):
                    facts.command = command
                    facts.lastWordsAt = event.at
                case .answer(let command):
                    if quickEnd.awaitsAnswer {
                        if command != facts.command { facts.lastWordsAt = event.at }
                        facts.command = command
                        quickEnd.answered(at: event.at)
                    }
                }
            }
            let asked = steps.filter { $0.step == .ask }.count
            facts.lastVoiceAt = activity.lastVoiceAt
            facts.voiceEndedAt = activity.voiceEndedAt
            facts.lastSoundAt = activity.lastUserSoundAt
            facts.lastFillerAt = activity.lastFillerAt
            look(now)
            // It answers by itself with what was heard, unless the case has an answer of its own.
            if steps.filter({ $0.step == .ask }).count > asked, let answersAfter, !events.contains(where: { if case .answer = $0.event { return true } else { return false } }) {
                events.append((now + answersAfter, .answer(facts.command)))
                events.sort { $0.at < $1.at }
            }
        }
    }
}

func runQuickEndTests() {
    let volume = CommandQuiet(seconds: 0.5, goesAtOnce: true), safari = CommandQuiet(seconds: 0.75)
    /// A voice from `start` to `end`, a tenth of a second at a time.
    func voice(_ start: Double, _ end: Double) -> [(at: Double, event: Listening.Event)] {
        stride(from: start + 0.1, through: end + 0.001, by: 0.1).map { ($0, .voice) }
    }
    func played(_ events: [(at: Double, event: Listening.Event)], answersAfter: Double? = 0.06) -> [String] {
        var listening = Listening()
        listening.play(events, answersAfter: answersAfter)
        return listening.log
    }

    // Letting go of the shortcut: recognition's last word tells, but it isn't waited for without end.
    let quick = QuickEnd()
    func stopped(_ at: Double, wordsAt: Double = 10, voiceEndedAt: Double? = nil) -> Double {
        quick.endWithoutAnswer(volume, QuickEnd.Facts(command: volume, lastWordsAt: wordsAt, lastVoiceAt: voiceEndedAt, voiceEndedAt: voiceEndedAt), stoppedAt: at, now: at)
    }
    expectEqual(stopped(10.1), 11.1, "right after the words")
    expectEqual(stopped(12), 13, "well after them")
    expectEqual(stopped(10.2, voiceEndedAt: 10.15), 11.2, "something was said just now")

    section("The quick end of a command")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume))]), ["ask 1.35", "go 1.41"], "“volume up”: asked 0.35 s after the voice, and it goes with the answer")
    expectEqual(played(voice(0, 1) + [(1.7, .words(volume))]), ["ask 1.70", "go 1.76"], "words that come late: asked at once, as it has been quiet for long enough")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.42, .answer(volume))]), ["ask 1.35", "go 1.42"])
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.4, .answer(CommandQuiet(seconds: 0.6, goesAtOnce: true)))]), ["ask 1.35", "go 1.40"],
                "“volume up” that turns out as “volume up to 30” goes as that")
    expectEqual(played(voice(0, 1) + [(0.9, .words(nil))]), [], "what isn't a command is left alone")

    section("Commands that may go on")
    expectEqual(played(voice(0, 1) + [(1.2, .words(safari))]), ["ask 1.35", "go 1.75"],
                "“open Safari” is certain, but has its own quiet to wait for: from the voice, not from when the words came in")
    expectEqual(played(voice(0, 1) + [(0.9, .words(safari))] + voice(1.2, 2.5) + [(1.9, .words(nil))]), [], "a pause of 0.2 s: nobody is asked")
    for pause in [0.3, 0.4, 0.5, 0.6] {
        let log = played(voice(0, 1) + [(1.2, .words(safari))] + voice(1 + pause, 2.5) + [(2.2, .words(nil))])
        expect(log.first == "ask 1.35" && log.last?.hasPrefix("goOn") == true && log.count == 2, "a pause of \(pause) s: it was asked, and listening goes on: \(log)")
    }

    section("The user goes on after all")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.42, .answer(nil))]), ["ask 1.35", "goOn 1.42"], "the answer is no command: “volume up and”")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.38, .voice), (1.41, .answer(volume))] + voice(1.4, 2) + [(1.9, .words(nil))]), ["ask 1.35", "goOn 1.41"],
                "a voice before the answer")
    var late = Listening()
    late.play(voice(0, 1) + [(1.2, .words(safari)), (1.5, .voice)] + voice(1.5, 2) + [(1.9, .words(nil))])
    expectEqual(late.log, ["ask 1.35", "goOn 1.50"], "a voice while its own quiet is waited for")
    // Again and again.
    var many: [(at: Double, event: Listening.Event)] = []
    for turn in 0..<6 { many += voice(Double(turn) * 1.0, Double(turn) * 1.0 + 0.5) + [(Double(turn) + 0.7, .words(safari))] }
    var often = Listening()
    often.play(many)
    expectEqual(often.steps.filter { $0.step == .ask }.count, QuickEnd.mostTimes, "it isn't asked for ever")
    expect(often.wentAt.map { $0 > 6 } == true, "and after that it waits as without it: \(often.log)")

    section("Sounds that may be a voice")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.38, .noise)]), ["ask 1.35", "go 1.48"], "a click: a moment to tell, then it goes")
    var noisy = Listening()
    noisy.play(voice(0, 1) + [(0.9, .words(volume))] + stride(from: 1.36, to: 5, by: 0.1).map { ($0, .noise) })
    expect(noisy.wentAt.map { $0 > 1.41 && $0 < 1.95 } == true, "a room that doesn't get quiet doesn't hold it for long: \(noisy.log)")
    var typing = Listening()
    typing.play(voice(0, 1) + [(0.9, .words(volume))] + stride(from: 1.1, to: 5, by: 0.1).map { ($0, .typing) })
    expectEqual(typing.log, ["ask 1.35", "go 1.41"], "somebody types: much softer than the voice, it doesn't hold it at all")
    typing = Listening()
    typing.play(voice(0, 1) + [(0.9, .words(safari))] + stride(from: 1.1, to: 5, by: 0.1).map { ($0, .typing) })
    expectEqual(typing.log, ["ask 1.35", "go 1.75"])
    var beginning = Listening()
    beginning.play(voice(0, 1) + [(0.9, .words(volume)), (1.38, .noise), (1.46, .voice)] + voice(1.5, 2) + [(1.9, .words(nil))])
    expectEqual(beginning.log, ["ask 1.35", "goOn 1.46"], "an “s” that turns out as a word")
    var voiced = QuickEnd(), facts = QuickEnd.Facts(command: volume, lastWordsAt: 0.9, lastVoiceAt: 1, voiceEndedAt: 1, voicedSince: 1.33)
    expectEqual(voiced.next(facts, now: 1.35), .wait(until: 1.35 + QuickEnd.momentToTell), "voiced sound too short to tell is waited for, too")
    facts.voicedSince = nil
    expectEqual(voiced.next(facts, now: 1.45), .ask)
    let umm = played(voice(0, 1) + [(0.9, .words(volume)), (1.2, .umm)])
    expect(umm.first == "ask 1.55" && umm.last == "go 2.00", "after an “umm” it isn't as quick: \(umm)")
    expectEqual(played(voice(0, 0.7) + [(0.8, .umm), (0.9, .umm), (1.3, .words(volume))]), ["ask 1.30", "go 1.36"], "“window”, said with a steady voice, is none")
    // An “s” at the end has no voice, but counts; the noise of a room counts no longer than that.
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume)), (1.1, .noise), (1.2, .noise)]), ["ask 1.55", "go 1.61"], "“close the tabs”")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume))] + stride(from: 1.1, to: 1.55, by: 0.1).map { ($0, .noise) }), ["ask 1.85", "go 1.91"],
                "a voice that creaks as it fades is still heard to its end")

    section("Recognition that doesn't answer")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume))], answersAfter: nil), ["ask 1.35", "go 1.85"], "half a second at most, and 0.8 s after the voice at least")
    expectEqual(played(voice(0, 1) + [(0.9, .words(volume))], answersAfter: 0.7), ["ask 1.35", "go 1.85"], "an answer that comes too late changes nothing")

    section("A voice that can't be told, and one that doesn't stop")
    expectEqual(played([(1.0, .words(volume))]), ["go 1.50"], "whispered: nobody can say when it has been quiet, so it goes by the words")
    expectEqual(played([(0.2, .voice), (1.6, .words(volume))]), ["go 2.10"], "a voice from long before the words wasn't theirs")
    expectEqual(played(voice(0, 9) + [(1.0, .words(volume))]), ["go 2.50"], "a television")

    section("The user takes over")
    var taken = QuickEnd(), known = QuickEnd.Facts(command: volume, lastWordsAt: 0.9, lastVoiceAt: 1, voiceEndedAt: 1)
    expectEqual(taken.next(known, now: 1.4), .ask)
    taken.goOn()
    expectEqual(taken.next(known, now: 1.42), .wait(until: 1.4 + QuickEnd.longestWaitToGoOn), "what was made out before that is waited for")
    taken.answered(at: 1.45)
    expectEqual(taken.next(known, now: 1.45), .goOn, "and then listening goes on, though it is a whole command")
    (known.lastVoiceAt, known.voiceEndedAt) = (2, 2)
    known.lastWordsAt = 2.2
    expectEqual(taken.next(known, now: 2.4), .ask, "after that, all is as before")
    taken = QuickEnd()
    taken.goOn()
    expectEqual(taken.next(known, now: 2.4), .ask, "with nobody asked, there is nothing to it")

    section("While Wingsuit's own start sound plays")
    var deaf = QuickEnd(), before = QuickEnd.Facts(command: volume, lastWordsAt: 1.1, lastVoiceAt: 0.7, voiceEndedAt: 0.7, ignoredUntil: 1.05)
    expectEqual(deaf.next(before, now: 1.1), .wait(until: 1.05 + QuickEnd.clearAfterSound), "nobody knows whether the user talked meanwhile")
    (before.lastVoiceAt, before.voiceEndedAt) = (1.2, 1.2)
    expectEqual(deaf.next(before, now: 1.25), .wait(until: 1.2 + QuickEnd.quietBeforeAsking), "they did")
    (before.lastVoiceAt, before.voiceEndedAt) = (0.7, 0.7)
    expectEqual(deaf.next(before, now: 1.25), .ask, "they didn't")
    before.ignoredUntil = 0.5
    deaf = QuickEnd()
    expectEqual(deaf.next(before, now: 1.1), .ask, "a sound from before the voice doesn't matter")

    section("What was only kept")
    var kept = QuickEnd()
    facts = QuickEnd.Facts(command: volume, lastWordsAt: 0.9, lastVoiceAt: 1, voiceEndedAt: 1)
    expect(!kept.isAsking && !kept.hasKeptVoice(facts))
    expectEqual(kept.next(facts, now: 1.4), .ask)
    expect(kept.isAsking && kept.awaitsAnswer && !kept.hasKeptVoice(facts), "nothing yet")
    facts.lastVoiceAt = 1.5
    expect(kept.hasKeptVoice(facts), "somebody talked since: that has to be listened to")
    kept.answered(at: 1.5)
    expect(kept.isAsking && !kept.awaitsAnswer && kept.hasKeptVoice(facts))
    kept.startOver()
    expect(!kept.isAsking && !kept.hasKeptVoice(facts), "another microphone begins anew")

    testEndOfAVoice()
    testSentencesThatGoOn()
    testRandomListening(voice: voice)
    testHeldSound()
    testLettingGo()
}

/// Whatever happens in whatever order: a command never goes over somebody who talks again, never gets stuck, and is never asked about
/// too often.
private func testRandomListening(voice: (Double, Double) -> [(at: Double, event: Listening.Event)]) {
    section("Whatever happens in whatever order")
    var random = SystemRandomNumberGenerator()
    let kinds: [CommandQuiet?] = [CommandQuiet(seconds: 0.5, goesAtOnce: true), CommandQuiet(seconds: 0.75), CommandQuiet(seconds: 1.2), nil]
    var wrong: [String] = []
    for round in 0..<4_000 {
        var events: [(at: Double, event: Listening.Event)] = [], time = 0.0
        for _ in 0..<Int.random(in: 1...5, using: &random) {
            let length = Double.random(in: 0.2...1.2, using: &random)
            events += voice(time, time + length)
            time += length
            events.append((time + Double.random(in: -0.2...0.9, using: &random), .words(kinds.randomElement(using: &random)!)))
            if Int.random(in: 0..<4, using: &random) == 0 { events.append((time + Double.random(in: 0...0.6, using: &random), .noise)) }
            if Int.random(in: 0..<6, using: &random) == 0 { events.append((time + Double.random(in: 0...0.4, using: &random), .umm)) }
            time += Double.random(in: 0.1...1.6, using: &random)
        }
        events = events.map { (max(0, $0.at), $0.event) }
        // It ends with a command, and quiet.
        let last = Double(Int(time * 10)) / 10 + 0.5
        events += voice(last, last + 0.5) + [(last + 0.7, .words(kinds[Int.random(in: 0..<3, using: &random)]))]
        var listening = Listening()
        listening.play(events, answersAfter: Bool.random(using: &random) ? Double.random(in: 0.01...0.7, using: &random) : nil)
        let steps = listening.steps
        func complain(_ what: String) { wrong.append("round \(round), \(what): \(listening.log)") }
        guard let went = listening.wentAt else { complain("it never goes"); continue }
        if steps.filter({ $0.step == .ask }).count > QuickEnd.mostTimes { complain("asked too often") }
        // Every time it is asked, it goes or goes on.
        for (index, step) in steps.enumerated() where step.step == .ask {
            guard index + 1 < steps.count, steps[index + 1].step != .ask else { complain("asked, and then nothing"); break }
            // A voice since then, up to the moment it goes.
            if steps[index + 1].step == .go, events.contains(where: { if case .voice = $0.event { return $0.at > step.at && $0.at <= steps[index + 1].at } else { return false } }) {
                complain("goes although somebody talks again")
            }
        }
        if went > last + 0.7 + 1.2 + 4.0 { complain("much too late") }
    }
    expect(wrong.isEmpty, "\(wrong.count) of 4000: \(wrong.prefix(3))")
}

private func testEndOfAVoice() {
    section("Where a voice ends")
    /// The end of the voice, after pieces of a tenth of a second each: a voice, other speech-like sound, or quiet.
    func end(_ pieces: String) -> Double? {
        var activity = VoiceActivity()
        activity.hear(-60, at: 0)
        for (index, piece) in pieces.enumerated() {
            let time = Double(index + 1) / 10
            switch piece {
            case "v": activity.hear(-25, voicedFor: 0.1, stillVoicedFor: 0, at: time)
            case "s": activity.hear(-35, at: time)
            case "k": activity.hear(-48, at: time)
            default: activity.hear(-60, at: time)
            }
        }
        return activity.voiceEndedAt.map { ($0 * 10).rounded() / 10 }
    }
    expectEqual(end("ssss"), nil, "sound without a voice")
    expectEqual(end("vvv."), 0.3)
    expectEqual(end("vvvss.."), 0.5, "the “s” of “tabs”")
    expectEqual(end("vvv.s.."), 0.5, "the “t” of “right”, after the stop before it")
    expectEqual(end("vvv..s."), 0.3, "a click after a pause isn't the user")
    expectEqual(end("vvvsssss..."), 0.8, "a voice that creaks as it fades")
    expectEqual(end("vvvsssssssssssss"), 1.0, "a noise that goes on counts for so long only")
    expectEqual(end("vvvsssssssssvs"), 1.4, "until there is a voice again")
    expectEqual(end("vv...vv."), 0.7)
    expectEqual(end("vvvkkkk"), 0.3, "a keyboard is much softer than the voice")
    expectEqual(end("vvvsskkk"), 0.5)
    // Whose sound it may be.
    func lastSound(_ pieces: [(level: Double, voiced: Bool)]) -> Double? {
        var activity = VoiceActivity()
        activity.hear(-65, at: 0)
        for (index, piece) in pieces.enumerated() { activity.hear(piece.level, voicedFor: piece.voiced ? 0.1 : 0, stillVoicedFor: 0, at: Double(index + 1) / 10) }
        return activity.lastUserSoundAt.map { ($0 * 10).rounded() / 10 }
    }
    expectEqual(lastSound([(-48, false), (-48, false)]), 0.2, "before anybody has talked, any sound may be a whisper")
    expectEqual(lastSound([(-20, true), (-48, false)]), 0.1)
    expectEqual(lastSound([(-20, true), (-40, false)]), 0.2)
    expectEqual(lastSound([(-20, true), (-30, true), (-48, false)]), 0.2, "it is the loudest moment that counts")
    expectEqual(lastSound(Array(repeating: (-64, false), count: 5) + [(-20, true)] + Array(repeating: (-64, false), count: 12) + [(-40, true), (-50, false)]), 2.0,
                "but only of the last second")

    // Wingsuit's own start sound plays, and nobody can tell what goes on meanwhile.
    func end(voiceUntil: Double, soundFrom: Double, creaksUntil: Double? = nil) -> Double? {
        var activity = VoiceActivity()
        activity.hear(-60, at: 0)
        for index in 1...30 {
            let time = Double(index) / 10
            if abs(time - soundFrom) < 0.01 { activity.ignore(until: time + 0.3) }
            if time <= voiceUntil + 0.01 { activity.hear(-25, voicedFor: 0.1, stillVoicedFor: 0, at: time) }
            else if let creaksUntil, time <= creaksUntil + 0.01 { activity.hear(-35, at: time) }
            else { activity.hear(-60, at: time) }
        }
        return activity.voiceEndedAt.map { ($0 * 10).rounded() / 10 }
    }
    expectEqual(end(voiceUntil: 0.6, soundFrom: 0.5), 0.8, "whoever talks when it begins is taken to talk until it is over")
    expectEqual(end(voiceUntil: 1.2, soundFrom: 0.5), 1.2)
    expectEqual(end(voiceUntil: 0.6, soundFrom: 0.5, creaksUntil: 1.1), 1.1, "and what comes right after it is still theirs")
    expectEqual(end(voiceUntil: 0.6, soundFrom: 1.5), 0.6, "a sound long after the voice changes nothing")
}

private func testSentencesThatGoOn() {
    section("One sentence, heard by two recognitions")
    func text(_ pieces: String...) -> String {
        var spoken = SpokenText()
        for (index, piece) in pieces.enumerated() {
            if index > 0 { spoken.goOn() }
            // Recognition begins with the first word, and ends the sentence last.
            spoken.update(String(piece.prefix(while: { $0 != " " })))
            spoken.update(piece)
        }
        return spoken.text
    }
    expectEqual(text("Turn the volume up.", "To 30."), "Turn the volume up to 30.")
    expectEqual(text("Open Safari.", "And find a recipe for banana bread"), "Open Safari and find a recipe for banana bread")
    expectEqual(text("What time is it?", "In Tokyo?"), "What time is it in Tokyo?")
    expectEqual(text("Open Safari.", "And Notes.", "And turn the volume up"), "Open Safari and Notes and turn the volume up")
    expectEqual(text("Ouvre Safari.", "Et monte le son"), "Ouvre Safari et monte le son")
    expectEqual(text("Mets le son.", "À 30"), "Mets le son à 30")
    expectEqual(text("Monte le son", "Jusqu’à 30"), "Monte le son jusqu’à 30")
    expectEqual(text("Stop.", "The music."), "Stop the music.")
    expectEqual(text("Pause.", "La musique"), "Pause la musique")
    // What begins a sentence of its own stays one.
    expectEqual(text("Copy.", "Open Notes and paste it"), "Copy. Open Notes and paste it")
    expectEqual(text("Open Safari.", "The page I need is"), "Open Safari. The page I need is")
    expectEqual(text("Open Safari.", "What’s the weather?"), "Open Safari. What’s the weather?")
    expectEqual(text("Open Safari.", "I want a recipe"), "Open Safari. I want a recipe")
    expectEqual(text("Open Safari.", "Andrew’s page"), "Open Safari. Andrew’s page")
    expectEqual(text("Set a timer", "10 minutes"), "Set a timer 10 minutes")
    expectEqual(text("Open Safari."), "Open Safari.", "with nothing after it")
    var spoken = SpokenText()
    spoken.update("Open Safari.", endsPhrase: true)
    spoken.goOn()
    expectEqual(spoken.text, "Open Safari.", "until something comes")
    spoken.update("And find a recipe.", endsPhrase: true)
    spoken.update("To")
    expectEqual(spoken.text, "Open Safari and find a recipe. To", "after a real pause, all is as usual")
    spoken = SpokenText()
    spoken.goOn()
    spoken.update("And now")
    expectEqual(spoken.text, "And now", "with nothing before it")

    var transcript = WakeTranscript(heard: "Hey Wingsuit, turn the volume up.")
    transcript?.goOn()
    expectEqual(transcript?.request, "turn the volume up.")
    transcript?.update("To 30.")
    expectEqual(transcript?.request, "turn the volume up to 30.")
    transcript?.goOn()
    transcript?.update("And open Safari")
    expectEqual(transcript?.request, "turn the volume up to 30 and open Safari")
    transcript?.update("And open Safari. Hey Wingsuit, stop")
    expectEqual(transcript?.afterLast, "stop")
    transcript = WakeTranscript(heard: "Hey Wingsuit, pause.")
    transcript?.goOn()
    transcript?.update("The music")
    expectEqual(transcript?.request, "pause the music")
    // After a pause of the usual kind, what is said goes after what came before.
    transcript = WakeTranscript(heard: "Hey Wingsuit, open Safari")
    transcript?.update("Hey Wingsuit, open Safari.", endsPhrase: true)
    transcript?.update("And Notes.")
    let before = transcript?.request
    transcript?.goOn()
    transcript?.update("And turn the volume up")
    expectEqual(transcript?.request, (before.map { String($0.dropLast()) } ?? "") + " and turn the volume up")
}

private func testHeldSound() {
    section("Sound that is held for the next recognition")
    let relay = SoundRelay<Int>(keeping: 0.5)
    var first: [Int] = [], second: [Int] = []
    relay.send(to: { first.append($0) })
    for piece in 1...10 { relay.take(piece, seconds: 0.1) }
    relay.hold(keeping: 0.3)
    for piece in 11...40 { relay.take(piece, seconds: 0.1) }
    expectEqual(first, Array(1...10), "whoever got it before hears no more")
    relay.send(to: { second.append($0) })
    relay.take(41, seconds: 0.1)
    expectEqual(second, Array(8...41), "the next one hears all since then, however long it was, with the last moments before")
    for piece in 42...60 { relay.take(piece, seconds: 0.1) }
    expect(relay.secondsKept < 0.65, "after that, only as much is kept as before: \(relay.secondsKept)")
    relay.hold(keeping: 0)
    relay.forgetRecent()
    for piece in 61...90 { relay.take(piece, seconds: 0.1) }
    expect(relay.secondsKept < 0.65, "nor when it is let go: \(relay.secondsKept)")
    relay.hold(keeping: 0)
    for piece in 0..<200 { relay.take(piece, seconds: 0.1) }
    expect(relay.secondsKept <= SoundRelay<Int>.longestHeld + 0.15, "never without end: \(relay.secondsKept)")

    // The audio thread goes on meanwhile: whoever comes next misses nothing, and nothing comes twice.
    let busy = SoundRelay<Int>(keeping: 0.5), count = 20_000, finished = DispatchSemaphore(value: 0)
    let receivers = SharedValue([[Int]]())
    receivers.withValue { $0.append([]) }
    busy.send(to: { piece in receivers.withValue { $0[0].append(piece) } })
    Thread.detachNewThread {
        for piece in 1...count {
            busy.take(piece, seconds: 0.0001)
            if piece % 200 == 0 { usleep(100) }
        }
        finished.signal()
    }
    while finished.wait(timeout: .now() + .microseconds(200)) == .timedOut {
        busy.hold(keeping: 0)
        usleep(200)
        let index = receivers.withValue { $0.append([]); return $0.count - 1 }
        busy.send(to: { piece in receivers.withValue { $0[index].append(piece) } })
    }
    let all = receivers.withValue { $0 }.flatMap { $0 }
    expectEqual(all.count, count, "every piece was heard once")
    expect(zip(all, all.dropFirst()).allSatisfy { $1 == $0 + 1 }, "in order")
}

private func testLettingGo() {
    section("Letting go of the shortcut")
    /// When listening ends, with pieces of sound, `long` seconds each, from `first` on, speech-like until `voiceEnds`.
    var heardUntil = 0.0
    func ends(letGoAt: Double = 10, firstPiece: Double?, voiceEnds: Double?, long: Double = 0.1) -> Double {
        var pieces = firstPiece.map { first in Array(stride(from: first - 5 * long, to: first + 3, by: long)) } ?? []
        var lastPiece: Double?, lastSpeech: Double?, now = letGoAt
        func take(_ piece: Double) {
            lastPiece = piece
            heardUntil = piece
            if let voiceEnds, piece - long < voiceEnds { lastSpeech = piece }
        }
        while let piece = pieces.first, piece <= letGoAt { take(pieces.removeFirst()) }
        for _ in 0..<1000 {
            let end = LettingGo.end(letGoAt: letGoAt, lastPieceAt: lastPiece, lastSoundAt: lastSpeech, piece: long)
            if end <= now { return now }
            now = min(end, pieces.first ?? .infinity)
            if let piece = pieces.first, piece <= now { take(pieces.removeFirst()) }
        }
        return .infinity
    }
    func about(_ end: Double, _ least: Double, _ most: Double, _ what: String) { expect(end >= least - 0.001 && end <= most + 0.001, "\(what): \(end - 10) s after it") }
    about(ends(firstPiece: 10.06, voiceEnds: nil), 10.06, 10.06, "nobody talks: only the piece being filled is waited for")
    about(ends(firstPiece: 10.06, voiceEnds: 9.5), 10.06, 10.06, "somebody has stopped a while ago")
    about(ends(firstPiece: nil, voiceEnds: nil), 10.15, 10.15, "a microphone that delivers nothing isn't waited for")
    for early in [0.05, 0.1, 0.2, 0.3] { about(ends(firstPiece: 10.03, voiceEnds: 10 + early), 10 + early, 10 + early + 0.26, "let go \(early) s before the end of the word") }
    about(ends(firstPiece: 10.03, voiceEnds: 13), 10.5, 10.5, "somebody who talks on and on, or a television")
    // Whatever the microphone's pieces are, all of the word gets in: a piece is over by the time it is there.
    for long in [0.01, 0.02, 0.043, 0.1, 0.128, 0.2, 0.256] {
        for phase in stride(from: 0.05, through: 1, by: 0.05) {
            for early in [-0.05, 0.0, 0.05, 0.1, 0.15, 0.2] {
                let end = ends(firstPiece: 10 + phase * long, voiceEnds: 10 + early, long: long)
                expect(heardUntil >= 10 + early - 0.001 && end <= 10 + 0.5 + 0.001,
                       "pieces of \(long) s, let go \(early) s before the end of the word: heard until \(heardUntil - 10 - early) s after it, over after \(end - 10) s")
            }
        }
    }
    let relay = SoundRelay<Int>(keeping: 0.5)
    expect(relay.pieceSeconds == nil)
    relay.take(1, seconds: 0.128)
    expectEqual(relay.pieceSeconds, 0.128)
    // In the middle of “desktop”, it is quiet for less than that.
    expect(LettingGo.end(letGoAt: 10, lastPieceAt: 10.1, lastSoundAt: 10.0) > 10.1, "the pause before a “t” isn't the end")
}
