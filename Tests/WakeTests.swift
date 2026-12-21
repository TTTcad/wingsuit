import Foundation

// Unit tests for “Hey Wingsuit”: finding the words and what follows them, “Hey Wingsuit, stop”,
// when speech recognition runs, and passing sound on from the audio thread.

func runWakeTests() {
    func request(_ text: String) -> String? { WakePhrase.request(in: text) }

    section("“Hey Wingsuit”")
    do {
        expectEqual(request("Hey Wingsuit"), "", "the words alone: nothing said after them yet")
        expectEqual(request("Hey Wingsuit open Safari"), "open Safari", "what follows them, in one breath")
        expectEqual(request("Hey Wingsuit, open Safari."), "open Safari.", "without the comma, with the full stop")
        expectEqual(request("hey wingsuit... open Safari"), "open Safari")
        expectEqual(request("HEY WINGSUIT open mail"), "open mail", "capitals do not matter")
        expectEqual(request("Hey, Wingsuit! What time is it?"), "What time is it?", "punctuation between the words does not matter")
        expectEqual(request("Hey Wingsuit - open Notes"), "open Notes", "nor a dash after them")
        expectEqual(request("  Hey   Wingsuit   open Notes  "), "open Notes", "nor spaces")
        expectEqual(request("Um, hey Wingsuit, open Notes"), "open Notes", "something said before them is not part of the request")

        for name in ["wing suit", "Wing Suit", "wing-suit", "wings suit", "wingsuits", "wing suite", "wing suits", "Wingsuite"] {
            expectEqual(request("Hey \(name), open Safari"), "open Safari", "the name written as “\(name)”")
        }
        for greeting in ["hay", "hi", "he", "Hé", "eh", "ey", "Et", "OK", "Okay", "Oye", "Hallo", "Hej", "Ehi"] {
            expectEqual(request("\(greeting) Wingsuit, open Safari"), "open Safari", "with “\(greeting)” before it")
        }
        expectEqual(request("Hé Wingsuit, ouvre Safari"), "ouvre Safari", "in French")
        expectEqual(request("Et Wingsuit, ouvre Safari"), "ouvre Safari", "in French, as recognition may hear it")
        expectEqual(request("Oye Wingsuit, ¿qué hora es?"), "¿qué hora es?", "in Spanish, with the mark that opens a question")
        expectEqual(request("Hallo Wingsuit, öffne Safari"), "öffne Safari", "in German")

        expectEqual(request("Wingsuit"), nil, "the name alone does not count")
        expectEqual(request("Wingsuit, open Safari"), nil, "nor the name without the greeting")
        expectEqual(request("I love my wingsuit"), nil, "nor in a sentence")
        expectEqual(request("they wingsuit"), nil, "a greeting must be a word of its own: not “they”")
        expectEqual(request("hey wingsuiting"), nil, "nor the name inside another word")
        expectEqual(request("hey swingsuit"), nil)
        expectEqual(request("heywingsuit"), nil, "nor the two run together")
        expectEqual(request("Hey Wings"), nil, "nor another word that starts the same")
        expectEqual(request("hey wing"), nil, "half the name: not yet")
        expectEqual(request("hey suit"), nil)
        expectEqual(request("Hey"), nil, "the greeting alone: not yet")
        expectEqual(request("Hey there Wingsuit"), nil, "the name must follow the greeting straight away")
        expectEqual(request(""), nil)

        expectEqual(request("Hey Wingsuit, hey Wingsuit, open Safari"), "open Safari", "said twice in a row: what follows the second")
        expectEqual(request("Hey Wingsuit tell them to say hey Wingsuit"), "tell them to say hey Wingsuit",
                    "said again further on, it is part of the request")
        expectEqual(WakePhrase.requestAfterLast(in: "Hey Wingsuit what's the weather hey Wingsuit stop"), "stop", "after the last time")
        expectEqual(WakePhrase.requestAfterLast(in: "open Safari"), nil)

        let text = "So, hey wing suit, open Safari"
        let match = WakePhrase.firstMatch(in: text)
        expectEqual(match.map { String(text[$0.range]) }, "hey wing suit", "where the words are in the text")
        expectEqual(match?.firstWord, 1)
        expectEqual(match?.wordAfter, 4)
        expectEqual(WakePhrase.matches(in: "hey wingsuit one hey wingsuit two").count, 2, "every time they were said")
        expectEqual(WakePhrase.words(in: "What's up, l'ami? Don’t").map(\.key), ["what's", "up", "l'ami", "don’t"],
                    "apostrophes belong to their words")
        expectEqual(WakePhrase.words(in: "'quoted'").map(\.key), ["quoted"], "but not quotation marks around one")
        expectEqual(WakePhrase.words(in: "Arrête, ÉCOUTE").map(\.key), ["arrete", "ecoute"], "accents and capitals do not count")
    }

    section("How a request is shown")
    do {
        expectEqual(WakePhrase.tidied("open Safari."), "Open Safari.", "it starts with a capital, as a sentence does")
        expectEqual(WakePhrase.tidied("Open Safari"), "Open Safari")
        expectEqual(WakePhrase.tidied("iPhone settings"), "iPhone settings", "unless the word has capitals of its own")
        expectEqual(WakePhrase.tidied("¿qué hora es?"), "¿Qué hora es?", "after a mark that opens a question too")
        expectEqual(WakePhrase.tidied("3 apples"), "3 apples")
        expectEqual(WakePhrase.tidied(""), "")
        expectEqual(WakePhrase.tidied("évite ça"), "Évite ça")
    }

    section("“Hey Wingsuit, stop”")
    do {
        func intent(_ text: String) -> WakePhrase.StopIntent { WakePhrase.stopIntent(of: text) }
        for words in ["stop", "Stop.", "stop it", "Stop, that's wrong", "cancel", "cancel that", "quit", "wait", "Wait!",
                      "never mind", "Nevermind", "halt", "please stop", "OK stop", "no, stop", "can you stop", "could you please stop",
                      "stop stop", "arrête", "Arrete", "annule", "para", "basta", "detente", "stopp", "fermati"] {
            expectEqual(intent(words), .stop, "“\(words)” stops Claude")
        }
        for words in ["", "please", "can you", "OK", "never"] {
            expectEqual(intent(words), .undecided, "“\(words)” does not tell yet")
        }
        for words in ["don't stop", "please don't stop", "open Safari", "what's the weather", "never again", "keep going",
                      "the stop button", "ok ok ok ok ok stop"] {
            expectEqual(intent(words), .other, "“\(words)” does not stop Claude")
        }
        expectEqual(intent(WakePhrase.requestAfterLast(in: "Hey Wingsuit, stop") ?? ""), .stop, "said after the words")

        // Said when nothing is going on, only “stop” and the like have nothing to ask Claude.
        for words in ["stop", "Stop.", "stop it", "Cancel that.", "never mind", "Nevermind!", "no, stop", "please stop",
                      "OK, never mind", "wait", "stop stop", "Arrête", "arrête ça", "annule ça"] {
            expect(WakePhrase.isOnlyStop(words), "“\(words)” only says to stop")
        }
        for words in ["", "please", "stop the music", "Stop playing music", "cancel my 3 pm meeting", "quit Safari",
                      "wait for the download", "never", "open Safari", "don't stop", "never again", "para la música",
                      "please please please please stop it now"] {
            expect(!WakePhrase.isOnlyStop(words), "“\(words)” asks for something, or does not say to stop")
        }
    }

    section("When speech recognition runs")
    do {
        var gate = WakeGate()
        expectEqual(gate.hear(-60, at: 0), .none, "the first sound only tells how loud the room is")
        expectEqual(gate.hear(-62, at: 0.1), .none, "the room's own sound starts nothing")
        expect(!gate.isRecognizing)
        expectEqual(gate.hear(-35, at: 0.2), .start, "speech-like sound starts recognition, with the sound from before it")
        expect(gate.isRecognizing)
        expectEqual(gate.recognizingSince, 0.2)
        expectEqual(gate.hear(-30, at: 0.3), .none, "and talking keeps it going")
        expectEqual(gate.hear(-62, at: 2.7), .none, "a pause of less than \(WakeGate.quietBeforeEnding) seconds changes nothing")
        expectEqual(gate.hear(-62, at: 2.8), .end, "after that long without speech-like sound, it ends")
        expect(!gate.isRecognizing)
        expectEqual(gate.hear(-62, at: 3), .none, "and it stays ended in the quiet")
        expectEqual(gate.hear(-34, at: 3.1), .start, "the next speech-like sound starts it again")

        // Someone who talks on and on: it starts over every 30 seconds, which keeps the sound from before.
        var talker = WakeGate()
        _ = talker.hear(-70, at: 0)
        var decisions: [(Double, WakeGate.Decision)] = []
        var time = 0.05
        while time < 65 {
            // Words, with short pauses between them, so the room's level stays where it is.
            let level = Int((time * 20).rounded()) % 4 == 0 ? -70.0 : -30.0
            let decision = talker.hear(level, at: time)
            if decision != .none { decisions.append((time, decision)) }
            time = ((time + 0.05) * 100).rounded() / 100
        }
        expectEqual(decisions.map(\.1), [.start, .startOver, .startOver], "talking for a minute: started, then started over twice")
        if decisions.count == 3 {
            expect(abs(decisions[1].0 - (decisions[0].0 + WakeGate.longestRecognition)) < 0.06, "the first time after 30 seconds")
            expect(abs(decisions[2].0 - (decisions[1].0 + WakeGate.longestRecognition)) < 0.06, "and 30 seconds after that")
        }

        // Held while words are awaited after “Hey Wingsuit”.
        var held = WakeGate()
        _ = held.hear(-60, at: 0)
        _ = held.hear(-30, at: 0.1)
        held.isHeld = true
        expectEqual(held.hear(-60, at: 10), .none, "held, quiet does not end it")
        expectEqual(held.hear(-30, at: 40), .none, "nor does it start over, however long it lasts")
        held.recognitionEnded()
        expect(!held.isRecognizing && !held.isHeld, "once it has ended, the gate is let go")
        expectEqual(held.hear(-60, at: 40.05), .none)
        expectEqual(held.hear(-30, at: 40.1), .start, "and new speech starts a new recognition")

        // Wingsuit's own sounds, and words without sound.
        var own = WakeGate()
        _ = own.hear(-60, at: 0)
        own.ignoreSound(until: 0.5)
        expectEqual(own.hear(-30, at: 0.2), .none, "the sounds Wingsuit plays itself start nothing")
        expectEqual(own.hear(-30, at: 0.6), .start, "sound after them does")
        var supplied = WakeGate()
        supplied.recognitionStarted(at: 5)
        expect(supplied.isRecognizing, "recognition can be started without sound, as in the self-test")
        _ = supplied.hear(-60, at: 5.1)
        expectEqual(supplied.hear(-60, at: 7.5), .end, "and ends after the quiet, counted from when it started")
    }

    section("Passing sound on")
    do {
        let relay = SoundRelay<Int>(keeping: 1.5)
        for piece in 1...10 { relay.take(piece, seconds: 0.25) }
        expectEqual(relay.secondsKept, 1.5, "the last second and a half is kept")
        var first: [Int] = []
        relay.send(to: { first.append($0) })
        expectEqual(first, [5, 6, 7, 8, 9, 10], "recognition starts with the sound kept")
        relay.take(11, seconds: 0.25)
        relay.take(12, seconds: 0.25)
        expectEqual(first, [5, 6, 7, 8, 9, 10, 11, 12], "then gets each piece as it comes")
        var second: [Int] = []
        relay.send(to: { second.append($0) })
        relay.take(13, seconds: 0.25)
        expectEqual(second, [7, 8, 9, 10, 11, 12, 13], "starting over, the new one hears the last moments again")
        expectEqual(first.last, 12, "and the old one hears nothing more")
        relay.stopSending()
        relay.take(14, seconds: 0.25)
        expectEqual(second.last, 13, "once sound goes nowhere, nobody gets it")
        relay.forgetRecent()
        expectEqual(relay.secondsKept, 0)
        var third: [Int] = []
        relay.send(to: { third.append($0) })
        relay.take(15, seconds: 0.25)
        expectEqual(third, [15], "after forgetting, recognition starts with what comes next")

        let uneven = SoundRelay<Int>(keeping: 1.5)
        uneven.take(1, seconds: 1.0)
        uneven.take(2, seconds: 1.0)
        expectEqual(uneven.secondsKept, 2.0, "never less than a second and a half, when there is that much")
        uneven.take(3, seconds: 0.5)
        expectEqual(uneven.secondsKept, 1.5)

        // The audio thread keeps going while recognitions start: none misses a piece, or gets one twice.
        let busy = SoundRelay<Int>(keeping: 0.5)
        let count = 20_000
        let finished = DispatchSemaphore(value: 0)
        let receivers = SharedValue([[Int]]())
        Thread.detachNewThread {
            for piece in 1...count {
                busy.take(piece, seconds: 0.01)
                if piece % 500 == 0 { usleep(100) }    // so that recognitions start while it goes on
            }
            finished.signal()
        }
        var started = 0
        while finished.wait(timeout: .now() + .microseconds(150)) == .timedOut {
            let index = started
            receivers.withValue { $0.append([]) }
            busy.send(to: { piece in receivers.withValue { $0[index].append(piece) } })
            started += 1
        }
        busy.stopSending()
        let received = receivers.withValue { $0 }
        let inOrder = received.allSatisfy { list in zip(list, list.dropFirst()).allSatisfy { $1 == $0 + 1 } }
        expect(started > 3, "recognitions started while sound came: \(started)")
        expect(inOrder, "each got every piece from where it started, in order, none twice")
        let handOvers = zip(received, received.dropFirst()).allSatisfy { old, new in
            guard let lastOld = old.last, let firstNew = new.first else { return true }
            // The new one starts with the half second kept, and goes on from where the old one stopped.
            return firstNew <= lastOld + 1 && (new.last ?? 0) >= lastOld
        }
        expect(handOvers, "and each new one went on from where the one before stopped")
        expectEqual(received.last(where: { !$0.isEmpty })?.last, count, "until the very last piece")
    }

    section("What follows the words, across pauses")
    do {
        // "|": another recognition takes over, after the one that heard the words ended by itself.
        func heard(_ first: String, _ reports: String...) -> WakeTranscript? {
            guard var transcript = WakeTranscript(heard: first) else { return nil }
            for report in reports {
                if report == "|" { transcript.startOver() } else { transcript.update(report) }
            }
            return transcript
        }
        expect(WakeTranscript(heard: "open Safari") == nil, "nothing to go on without the words")
        expectEqual(heard("Hey Wingsuit")?.request, "", "the words alone: nothing said after them yet")
        expectEqual(heard("Hey Wingsuit", "Hey Wingsuit open", "Hey Wingsuit open Safari")?.request, "open Safari",
                    "every report holds everything since the words")
        expectEqual(heard("Hey Wingsuit open", "")?.request, "open", "an empty report changes nothing")

        // Recognition that begins again from nothing after a pause.
        expectEqual(heard("Hey Wingsuit", "Open", "Open Safari")?.request, "Open Safari",
                    "a pause right after the words: what is reported then follows them")
        expectEqual(heard("Hey Wingsuit", "Open", "Open Safari")?.text, "Hey Wingsuit Open Safari")
        expectEqual(heard("Hey Wingsuit close all windows", "except the ones in Safari")?.request,
                    "close all windows except the ones in Safari", "a pause in the middle: nothing said before it is lost")
        expectEqual(heard("Hey Wingsuit close all windows", "Except", "Except the ones", "Except the ones in Safari")?.request,
                    "close all windows Except the ones in Safari", "however the words after the pause come in")
        expectEqual(heard("Hey Wingsuit open Safari and look for", "a recipe", "a recipe for banana bread", "then", "then print it")?.request,
                    "open Safari and look for a recipe for banana bread then print it", "more than one pause")
        expectEqual(heard("Hey Wingsuit open", "Safari", "Hey Wingsuit, open Safari please.")?.request, "open Safari please.",
                    "a report that holds everything again replaces what was put together")

        // Recognition changes its mind about how it began.
        expectEqual(heard("um hey Wingsuit", "Uh, hey Wingsuit, open Mail")?.request, "open Mail", "about the words before")
        expectEqual(heard("hey Wingsuit", "Oh, hey Wingsuit, open Mail")?.request, "open Mail", "or a word more before them")
        expectEqual(heard("Hey wing suit", "Hey Wingsuit, open Mail")?.request, "open Mail", "or about how the name is written")

        // The words again, after a pause.
        expectEqual(heard("Hey Wingsuit", "hey Wingsuit open Safari")?.request, "open Safari",
                    "said again by someone not sure they were heard")
        expectEqual(heard("Hey Wingsuit", "tell them to say hey Wingsuit")?.request, "tell them to say hey Wingsuit",
                    "further on in what is said after the pause, they are part of the request")

        // Another recognition after the one that heard the words ended by itself.
        expectEqual(heard("Hey Wingsuit open", "|", "Safari")?.request, "open Safari", "another recognition goes on from there")
        expectEqual(heard("Hey Wingsuit", "|", "hey Wingsuit open Mail")?.request, "open Mail",
                    "the words said again there are not taken for the start")
        expectEqual(heard("Hey Wingsuit close all", "|", "the", "the windows", "|", "in Safari")?.request,
                    "close all the windows in Safari", "and another after that")

        // “Hey Wingsuit, stop”, after a pause.
        expectEqual(heard("Hey Wingsuit", "Stop")?.afterLast, "Stop", "“stop” after a pause follows the words")
        expectEqual(heard("Hey Wingsuit", "|", "stop")?.afterLast, "stop", "also when another recognition hears it")
        expectEqual(heard("Hey Wingsuit what's the weather", "hey Wingsuit stop")?.afterLast, "stop", "after the last time they were said")
    }

    section("Nothing to ask Claude")
    do {
        for words in ["never mind", "Never mind.", "Nevermind!", "Oh, never mind", "No, never mind then", "Actually, forget it",
                      "forget about it", "Forget that.", "No thanks", "no thank you", "OK, never mind", "Laisse tomber",
                      "Oublie ça", "Non merci", "Olvídalo", "Pues, no importa", "Esquece", "Deixa pra lá", "Vergiss es",
                      "Nein danke", "Lascia perdere", "Fa niente", "Laat maar", "Nee, dank je"] {
            expect(WakePhrase.isNeverMind(words), "“\(words)” says never mind")
        }
        for words in ["", "stop", "stop it", "Cancel that.", "wait", "never mind, open Safari", "forget it and open Mail", "no",
                      "thanks", "never", "never again", "forget my password", "no thanks to you", "nothing", "um um um um um never mind"] {
            expect(!WakePhrase.isNeverMind(words), "“\(words)” does not only say never mind")
        }

        func asksNothing(_ words: String, saidWords: Bool, after seconds: Double?) -> Bool {
            WakePhrase.asksNothing(words, saidWords: saidWords, secondsAfterTurn: seconds)
        }
        expect(asksNothing("Never mind", saidWords: false, after: nil), "never mind asks nothing, however listening began")
        expect(asksNothing("never mind", saidWords: true, after: 30))
        expect(!asksNothing("Stop it", saidWords: false, after: 0.5),
               "“stop it” right after a reply, without the words, is about what Claude did: it goes to Claude")
        expect(!asksNothing("Cancel that", saidWords: false, after: 1))
        expect(asksNothing("Stop", saidWords: true, after: 1.5), "“Hey Wingsuit, stop” just after Claude finished came too late to stop it")
        expect(asksNothing("Cancel that.", saidWords: true, after: WakePhrase.stopTooLate - 0.1))
        expect(!asksNothing("Stop", saidWords: true, after: WakePhrase.stopTooLate), "later than that, it goes to Claude")
        expect(!asksNothing("Stop", saidWords: true, after: 60))
        expect(!asksNothing("Stop", saidWords: true, after: nil), "and when Claude has not finished anything yet")
        expect(!asksNothing("Stop the music", saidWords: true, after: 1), "“stop the music” asks for something")
        expect(!asksNothing("Open Safari", saidWords: true, after: 1))

        // “Hey Wingsuit”, said while Wingsuit already listens.
        expectEqual(WakePhrase.afterLeadingWords(in: "Hey Wingsuit, open Mail"), "open Mail", "the words at the start are left out")
        expectEqual(WakePhrase.afterLeadingWords(in: "Um, hey Wingsuit open Mail"), "open Mail", "after a word like “um” too")
        expectEqual(WakePhrase.afterLeadingWords(in: "Hey Wingsuit"), "")
        expectEqual(WakePhrase.afterLeadingWords(in: "Hey Wingsuit, hey Wingsuit, stop"), "stop")
        expectEqual(WakePhrase.afterLeadingWords(in: "open Mail"), nil, "without them, nothing is left out")
        expectEqual(WakePhrase.afterLeadingWords(in: "Tell them hey Wingsuit"), nil, "nor when they are not at the start")
        expectEqual(WakePhrase.afterLeadingWords(in: "so um uh hey Wingsuit open"), nil)
    }

    section("How long “stop” is waited for")
    do {
        func deadline(_ talkingUntil: Double?) -> Double { WakePhrase.stopWordDeadline(heardAt: 10, talkingUntil: talkingUntil) }
        expectEqual(deadline(nil), 13, "3 seconds after the words")
        expectEqual(deadline(12), 13, "also when the user stopped talking before then")
        expectEqual(deadline(13.4), 13.4, "a moment longer while the user is still talking")
        expectEqual(deadline(20), 14, "but a second longer at most")
    }

    section("Languages for “Hey Wingsuit”")
    do {
        for language in ["en", "fr", "es", "de", "it", "pt", "nl", "sv", "pl", "tr", "en-Latn-CA", "sr-Latn", "xx", ""] {
            expect(WakePhrase.canBeHeard(inLanguage: language), "“Hey Wingsuit” can be made out in \(language)")
        }
        for language in ["ja", "ko", "zh", "zh-Hant", "ru", "el", "ar", "he", "hi", "th", "sr"] {
            expect(!WakePhrase.canBeHeard(inLanguage: language), "not in \(language), written in a script of its own")
        }
    }

    section("Listening on after a reply")
    do {
        let followUp = ListeningTimings.pressOnce.forFollowUp
        expectEqual(followUp.longest, ListeningTimings.longestFollowUp, "it goes on for a short while at most")
        var same = followUp
        same.longest = ListeningTimings.pressOnce.longest
        expectEqual(same, ListeningTimings.pressOnce, "otherwise by the same rules as a single press of the shortcut")
        expectEqual(ListeningTimings.microphoneButton.forFollowUp.longest, ListeningTimings.longestFollowUp)
        var short = ListeningTimings.pressOnce
        short.longest = 5
        expectEqual(short.forFollowUp.longest, 5, "never longer than the rules it comes from")

        func key(_ characters: String, _ keyCode: UInt16, command: Bool = false, control: Bool = false,
                 ignoringModifiers: String? = nil) -> KeyWhileListeningOn {
            KeyWhileListeningOn.of(characters: characters, ignoringModifiers: ignoringModifiers ?? characters,
                                   keyCode: keyCode, command: command, control: control)
        }
        expectEqual(key("a", 0), .types, "a letter types, and ends it")
        expectEqual(key("é", 0), .types)
        expectEqual(key("\u{7F}", 51), .deletes, "Delete ends it, and leaves the text as it was")
        expectEqual(key("\u{F728}", 117), .deletes, "so does Forward Delete")
        expectEqual(key("v", 9, command: true), .edits, "pasting ends it, then pastes")
        expectEqual(key("x", 7, command: true), .edits, "so does cutting")
        expectEqual(key("z", 6, command: true), .edits, "and undoing")
        expectEqual(key("Z", 6, command: true, ignoringModifiers: "Z"), .edits, "and redoing")
        expectEqual(key("\u{7F}", 51, command: true), .edits, "and ⌘Delete")
        expectEqual(key("v", 9, command: true, ignoringModifiers: "ω"), .edits, "pasting on a Greek layout")
        expectEqual(key("v", 47, command: true, ignoringModifiers: "k"), .edits, "and on Dvorak – QWERTY ⌘, as the chat takes it")
        expectEqual(key("c", 34, command: true, ignoringModifiers: "j"), .leavesText)
        expectEqual(key("c", 8, command: true), .leavesText, "copying changes nothing: it goes on")
        expectEqual(key("a", 0, command: true), .leavesText, "nor does selecting all")
        expectEqual(key("v", 9, control: true), .leavesText, "nor a key with Control")
        expectEqual(key("\u{F700}", 126), .leavesText, "nor an arrow key")
        expectEqual(key("\r", 36), .leavesText, "nor Return")
        expectEqual(key("\u{1B}", 53), .leavesText, "Esc is dealt with on its own")
        expectEqual(key("\t", 48), .leavesText)
    }

    section("The microphone for “Hey Wingsuit”")
    do {
        let headset = WakeMicrophone.Device(id: 1, kind: .bluetooth)
        let own = WakeMicrophone.Device(id: 2, kind: .builtIn)
        let plugged = WakeMicrophone.Device(id: 3, kind: .wired)
        let madeUp = WakeMicrophone.Device(id: 4, kind: .other)
        func choose(_ usual: WakeMicrophone.Device?, _ all: [WakeMicrophone.Device], lidIsClosed: Bool = false) -> WakeMicrophone {
            WakeMicrophone.choose(usual: usual, all: all, lidIsClosed: lidIsClosed)
        }
        expectEqual(choose(own, [own, headset]), .usual, "the one macOS uses, when it is not a Bluetooth headset's")
        expectEqual(choose(plugged, [own, plugged]), .usual)
        expectEqual(choose(madeUp, [madeUp, own]), .usual)
        expectEqual(choose(nil, []), .usual, "with none at all, listening says so when it starts")
        expectEqual(choose(headset, [headset, own]), .instead(2), "a Bluetooth headset's: the Mac's own instead")
        expectEqual(choose(headset, [plugged, own, headset]), .instead(2), "the Mac's own first")
        expectEqual(choose(headset, [headset, own, plugged], lidIsClosed: true), .instead(3), "lid closed: one plugged in")
        expectEqual(choose(headset, [headset, own], lidIsClosed: true), .none, "lid closed, and none plugged in: none")
        expectEqual(choose(headset, [headset, madeUp]), .none, "nor one made up by an app")
        expectEqual(choose(headset, [headset]), .none)
    }

    section("Trying again after giving up")
    do {
        expectEqual(WakeRetry.delay(afterGivingUp: 0), WakeRetry.first, "five minutes after giving up")
        expectEqual(WakeRetry.delay(afterGivingUp: 1), WakeRetry.first * 2, "then twice as long")
        expectEqual(WakeRetry.delay(afterGivingUp: 2), WakeRetry.first * 4)
        expectEqual(WakeRetry.delay(afterGivingUp: 3), WakeRetry.longest, "up to half an hour")
        expectEqual(WakeRetry.delay(afterGivingUp: 1000), WakeRetry.longest)
        expectEqual(WakeRetry.delay(afterGivingUp: 1, first: 0.5), 1.0, "sooner in the self-test")
    }
}

/// A value shared between threads.
private final class SharedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
