import Foundation

// Unit tests for the fixes to voice: “Hey Wingsuit” only where it begins what is said; the shortcut while
// Wingsuit listens on after a reply, and after “Hey Wingsuit”; the sounds held back for listening on; and
// typing in the chat, which “Hey Wingsuit” never takes over.

func runVoiceFixTests() {
    func request(_ text: String, midway: Bool = false) -> String? { WakePhrase.request(in: text, startsMidway: midway) }

    section("“Hey Wingsuit” only where it begins what is said")
    do {
        // Talk about wingsuit flying.
        for sentence in ["Every summer he wingsuits off the cliffs of Norway",
                         "On fait du parapente et wingsuit dans les Alpes",
                         "parapente et wingsuit dans les Alpes",
                         "Okay, wingsuits are really fast",
                         "He wingsuits off the cliffs every summer",
                         "Hay wingsuits en la tienda",
                         "Hi wing suits are expensive",
                         "Last year she said hey wingsuit flying is safe"] {
            expectEqual(request(sentence), nil, "talk about the sport: “\(sentence)”")
        }
        // Talk about the app.
        for sentence in ["J'ai installé Claude et Wingsuit sur mon Mac",
                         "It's ok, Wingsuit will handle it",
                         "Don't worry, OK, Wingsuit did it",
                         "Yes it worked, ok Wingsuit did it",
                         "I told her ok Wingsuit is great",
                         "The music is loud hey Wingsuit pause it"] {
            expectEqual(request(sentence), nil, "talk about the app, in the middle of a sentence: “\(sentence)”")
        }
        expectEqual(request("so um uh hey Wingsuit open Mail"), nil, "more than two words like “um” before them")

        // Where they begin what is said: at the start, after the end of a sentence, or after a word like “um”.
        expectEqual(request("We're done. OK Wingsuit, open Mail"), "open Mail", "after the end of a sentence")
        expectEqual(request("Thanks! Hey Wingsuit, open Mail"), "open Mail")
        expectEqual(request("Is it on? Hey Wingsuit, open Mail"), "open Mail")
        expectEqual(request("Wait… hey Wingsuit, open Mail"), "open Mail")
        expectEqual(request("The music is loud. Hey Wingsuit, pause it"), "pause it")
        expectEqual(request("C'est bon. Et Wingsuit, ouvre Safari"), "ouvre Safari", "in French")
        expectEqual(request("Gracias ¿Oye Wingsuit, qué hora es?"), "qué hora es?", "after a mark that opens a Spanish question")
        expectEqual(request("Okay, hey Wingsuit, open Mail"), "open Mail", "after “okay”, as one says before calling")
        expectEqual(request("Well, um, hey Wingsuit open Mail"), "open Mail", "after two words like “um”")
        expectEqual(request("Done. So, um, OK Wingsuit, open Mail"), "open Mail", "and after a sentence, then such words")
        expectEqual(request("Euh, et Wingsuit, ouvre Safari"), "ouvre Safari")
        expectEqual(request("Hey wingsuits, open Safari"), "open Safari", "the plural only after “hey”")
        expectEqual(request("Hey wing suits, open Safari"), "open Safari")
        expectEqual(request("Hi wing suit, open Safari"), "open Safari", "the name in two words, after another greeting")

        // A pause, after which recognition began again from nothing: a mark in what was heard.
        let pause = String(SpokenText.pauseMark)
        expectEqual(request("the music is loud and then\(pause)hey Wingsuit pause it"), "pause it", "at the start of what is said after a pause")
        expectEqual(request("the music\(pause)is loud hey Wingsuit pause it"), nil, "not further on in it")
        expectEqual(request("Hey Wingsuit open\(pause)Safari"), "open Safari", "a pause in the request is a space in what is sent")
        expectEqual(request("the music is loud and then\nhey Wingsuit pause it"), "pause it", "nor does a new line go on with the one before")

        // Recognition that started in the middle of what was being said.
        expectEqual(request("Hey Wingsuit open Mail", midway: true), nil, "its first words begin nothing")
        expectEqual(request("et wingsuit dans les Alpes", midway: true), nil)
        expectEqual(request("um hey Wingsuit open Mail", midway: true), nil)
        expectEqual(request("the cliffs. Hey Wingsuit open Mail", midway: true), "open Mail", "after the end of a sentence, they do")
        expectEqual(request("the cliffs\(pause)hey Wingsuit open Mail", midway: true), "open Mail", "and after a pause")

        // Every time they were said, and which of them call Wingsuit.
        let all = WakePhrase.matches(in: "Hey Wingsuit, tell Bob et wingsuit is fun. OK Wingsuit, stop")
        expectEqual(all.map(\.beginsWhatIsSaid), [true, false, true], "every time, and whether each begins what is said")
        expectEqual(WakePhrase.firstMatch(in: "parapente et wingsuit. Hey Wingsuit, open Mail")?.firstWord, 3,
                    "the first that begins what is said, not the first said")
        expectEqual(request("parapente et wingsuit. Hey Wingsuit, open Mail"), "open Mail", "so the request is what follows it")
        expectEqual(WakePhrase.requestAfterLast(in: "Hey Wingsuit what's the weather hey Wingsuit stop"), "stop",
                    "once Wingsuit was called, the words said again further on call it again")
        expectEqual(WakePhrase.requestAfterLast(in: "I said ok wingsuit stop"), nil, "but not before it was called")
        expectEqual(WakePhrase.afterLeadingWords(in: "Okay, hey Wingsuit, open Mail"), "open Mail",
                    "said while Wingsuit listens already, after “okay”, the words are left out too")
        expectEqual(WakePhrase.afterLeadingWords(in: "Open Mail. Hey Wingsuit"), nil, "not after something else")
    }

    section("What follows the words, when recognition started midway")
    do {
        expect(WakeTranscript(heard: "Hey Wingsuit open", startsMidway: true) == nil, "words at the start of it begin nothing")
        var transcript = WakeTranscript(heard: "Ok wingsuit is cool. Hey Wingsuit open", startsMidway: true)
        expectEqual(transcript?.request, "open", "what follows the words that begin what is said")
        transcript?.update("Ok wingsuit is cool. Hey Wingsuit open Mail")
        expectEqual(transcript?.request, "open Mail", "and goes on from there as more is heard")
        expectEqual(transcript?.afterLast, "open Mail")
        var plain = WakeTranscript(heard: "parapente et wingsuit. Hey Wingsuit")
        plain?.update("parapente et wingsuit. Hey Wingsuit, open Mail")
        expectEqual(plain?.request, "open Mail", "talk about the sport before them is not taken for them")
        expect(WakeTranscript(heard: "parapente et wingsuit dans les Alpes") == nil, "nor is it the words on its own")

        // Recognition changes its mind about the punctuation before the words, once they have been heard where they
        // begin what is said: they are still the ones that called Wingsuit.
        var revised = WakeTranscript(heard: "The music is loud. Hey Wingsuit pause")
        revised?.update("The music is loud, hey Wingsuit, pause it")
        expectEqual(revised?.request, "pause it", "a full stop before them that becomes a comma")
        expectEqual(revised?.afterLast, "pause it")
        revised?.update("The music is loud hey Wingsuit pause it now")
        expectEqual(revised?.request, "pause it now", "or goes altogether")
        var nearest = WakeTranscript(heard: "parapente et wingsuit. Hey Wingsuit")
        nearest?.update("parapente et wingsuit hey Wingsuit open Mail")
        expectEqual(nearest?.request, "open Mail", "the words where they were, not talk about the sport before them")
        var twice = WakeTranscript(heard: "So. Hey Wingsuit")
        twice?.update("So, hey Wingsuit, hey Wingsuit, open Mail")
        expectEqual(twice?.request, "open Mail", "said twice in a row: what follows the second")
        var stop = WakeTranscript(heard: "Okay. Hey Wingsuit what's")
        stop?.update("Okay, hey Wingsuit, what's the weather, hey Wingsuit, stop")
        expectEqual(stop?.afterLast, "stop", "and “stop” after the last time")

        var spoken = SpokenText(marksPauses: true)
        for report in ["the music is loud and then", "hey Wingsuit", "hey Wingsuit pause it"] { spoken.update(report) }
        expectEqual(spoken.text, "the music is loud and then\(SpokenText.pauseMark)hey Wingsuit pause it", "a mark where recognition began again")
        expectEqual(WakePhrase.request(in: spoken.text), "pause it", "and the words count there")
        var usual = SpokenText()
        for report in ["the music is loud and then", "hey Wingsuit", "hey Wingsuit pause it"] { usual.update(report) }
        expectEqual(usual.text, "the music is loud and then hey Wingsuit pause it", "otherwise a space, as before")
    }

    section("Line breaks the user says")
    do {
        // Recognition writes a line break for “new line”, and two for “new paragraph”: they are part of the request.
        let list = "add to my note: eggs\nmilk\nbread"
        expectEqual(request("Hey Wingsuit, \(list)"), list, "they stay in a request after “Hey Wingsuit”")
        expectEqual(WakePhrase.requestAfterLast(in: "Hey Wingsuit, hey Wingsuit, \(list)"), list)
        expectEqual(WakePhrase.afterLeadingWords(in: "Hey Wingsuit, \(list)"), list, "and when the words are said while Wingsuit listens already")
        expectEqual(request("Hey Wingsuit, write: Dear Anna,\n\nThank you"), "write: Dear Anna,\n\nThank you", "a new paragraph too")
        expectEqual(request("Hey Wingsuit\n\nopen Mail\n"), "open Mail", "but none before the first word, or after the last")
        expectEqual(WakePhrase.tidied("open Mail\nand Safari"), "Open Mail\nand Safari")

        // "|": another recognition takes over, or another microphone.
        func shortcut(_ reports: String...) -> String {
            var spoken = SpokenText()
            for report in reports { if report == "|" { spoken.startOver() } else { spoken.update(report) } }
            return spoken.text
        }
        func wake(_ reports: String...) -> String? {
            var transcript = WakeTranscript(heard: "Hey Wingsuit")
            for report in reports { if report == "|" { transcript?.startOver() } else { transcript?.update(report) } }
            return transcript?.request
        }
        let note = "add to my note eggs"
        expectEqual(shortcut("\(note)\nmilk"), "\(note)\nmilk", "after the shortcut as well")
        expectEqual(wake("Hey Wingsuit, \(note)\nmilk"), "\(note)\nmilk")
        // Beside a pause after which recognition began again from nothing, the line break takes the place of the space.
        expectEqual(shortcut("\(note)\n", "milk", "milk and bread"), "\(note)\nmilk and bread", "said just before a pause")
        expectEqual(wake("Hey Wingsuit, \(note)\n", "milk", "milk and bread"), "\(note)\nmilk and bread")
        expectEqual(shortcut(note, "\nmilk", "\nmilk and bread"), "\(note)\nmilk and bread", "or just after it")
        expectEqual(wake("Hey Wingsuit, \(note)", "\nmilk", "\nmilk and bread"), "\(note)\nmilk and bread")
        expectEqual(shortcut("\(note)\n\n", "|", "Thank you"), "\(note)\n\nThank you", "or before another recognition takes over")
        expectEqual(wake("Hey Wingsuit, \(note)\n\n", "|", "Thank you"), "\(note)\n\nThank you")
        expectEqual(wake("Hey Wingsuit", "\(note)\n", "milk", "|", "\nbread"), "\(note)\nmilk\nbread", "each time")
        // Nothing hangs on at the end, and a report that holds nothing else changes nothing.
        expectEqual(shortcut("\(note)\n"), note, "at the end of what was said, there is none")
        expectEqual(wake("Hey Wingsuit, \(note)\n"), note)
        expectEqual(shortcut(note, "\n"), note, "nor for a new line with nothing in it")
        expectEqual(wake("Hey Wingsuit, \(note)", "\n"), note)
        // “Hey Wingsuit” on a new line begins what is said there, a pause or not.
        var spoken = SpokenText(marksPauses: true)
        for report in ["the music is loud\n", "hey Wingsuit", "hey Wingsuit pause it\nplease"] { spoken.update(report) }
        expectEqual(spoken.text, "the music is loud\nhey Wingsuit pause it\nplease", "no mark where a line break is")
        expectEqual(request(spoken.text), "pause it\nplease")
        expectEqual(WakePhrase.stopIntent(of: WakePhrase.requestAfterLast(in: "Hey Wingsuit\nstop") ?? ""), .stop, "“stop” counts all the same")
        expect(WakePhrase.isNeverMind("Never\nmind"), "and so does “never mind”")
    }

    section("Recognition that starts in the middle of what is said")
    do {
        var gate = WakeGate()
        _ = gate.hear(-60, at: 0)
        expectEqual(gate.hear(-30, at: 0.1), .start)
        expect(!gate.startsMidway, "where someone starts talking, it starts at the beginning")
        _ = gate.hear(-30, at: 0.2)
        gate.recognitionEnded(cutShort: true)    // the listener cut it short, while they went on talking
        expectEqual(gate.hear(-30, at: 0.3), .start)
        expect(gate.startsMidway, "after one cut short while someone talks on, it starts in the middle")
        gate.recognitionEnded(cutShort: true)
        _ = gate.hear(-62, at: 0.5)
        _ = gate.hear(-62, at: 1.2)
        expectEqual(gate.hear(-30, at: 1.6), .start)
        expect(!gate.startsMidway, "after a pause, it starts at the beginning of what is said next")
        gate.recognitionEnded()    // it ended by itself, at a pause
        expectEqual(gate.hear(-30, at: 1.7), .start)
        expect(!gate.startsMidway, "one that ended by itself heard what was said up to a pause")
        _ = gate.hear(-62, at: 4.3)
        expect(!gate.isRecognizing, "it ended in the quiet")
        expectEqual(gate.hear(-30, at: 4.4), .start)
        expect(!gate.startsMidway, "and the next one starts at the beginning")
        var long = WakeGate()
        _ = long.hear(-70, at: 0)
        var time = 0.05
        var startedOver = false
        while time < 31, !startedOver {
            startedOver = long.hear(Int((time * 20).rounded()) % 4 == 0 ? -70 : -30, at: time) == .startOver
            time = ((time + 0.05) * 100).rounded() / 100
        }
        expect(startedOver && long.startsMidway, "one that starts over after half a minute starts in the middle")
        long.recognitionStarted(at: 40)
        expect(!long.startsMidway, "one started for words supplied without sound does not")

        // After recognition ended by itself, the next one hears only a moment of the sound before.
        let relay = SoundRelay<Int>(keeping: 1.5)
        for piece in 1...6 { relay.take(piece, seconds: 0.25) }
        relay.forgetRecent(keeping: 0.3)
        expectEqual(relay.secondsKept, 0.5, "at least the moment asked for: two pieces of a quarter of a second")
        var heard: [Int] = []
        relay.send(to: { heard.append($0) })
        expectEqual(heard, [5, 6], "the last of it")
        relay.forgetRecent()
        expectEqual(relay.secondsKept, 0, "and none at all when asked for none")
    }

    section("The shortcut while Wingsuit listens on after a reply")
    do {
        expectEqual(PressWhileListeningOn.of(isFinishing: false, pressOnceToTalk: true), .goesOnAsPressOnce,
                    "with “Press once to talk”, it goes on as after a single press")
        expectEqual(PressWhileListeningOn.of(isFinishing: false, pressOnceToTalk: false), .goesOnWhileHeld,
                    "with it off, as while the shortcut is held down")
        expectEqual(PressWhileListeningOn.of(isFinishing: true, pressOnceToTalk: true), .asUsual,
                    "while the last words are worked out, they go, as they would have")
        expectEqual(PressWhileListeningOn.of(isFinishing: true, pressOnceToTalk: false), .asUsual)

        expect(ShortcutPress.followsPressOnceRules(pressOnceToTalk: true, duringWakeRequest: false))
        expect(ShortcutPress.followsPressOnceRules(pressOnceToTalk: false, duringWakeRequest: true),
               "after “Hey Wingsuit”, a press sends, however the shortcut is set to work")
        expect(!ShortcutPress.followsPressOnceRules(pressOnceToTalk: false, duringWakeRequest: false), "otherwise tap and hold")
    }

    section("Sounds held back for listening on")
    do {
        let listensOn = EndOfRequestSounds.at(.done, doneSoundIsOn: true, listensOnWithSound: true)
        let without = EndOfRequestSounds.at(.done, doneSoundIsOn: true, listensOnWithSound: false)
        expect(listensOn != without, "listening on holds back the done sound")
        expectEqual(without, EndOfRequestSounds(doneSound: true, quietNotification: false), "which plays if it can't start")
        let quietOff = EndOfRequestSounds.at(.done, doneSoundIsOn: false, listensOnWithSound: true)
        expectEqual(EndOfRequestSounds.at(.done, doneSoundIsOn: false, listensOnWithSound: false),
                    EndOfRequestSounds(doneSound: false, quietNotification: false), "or the notification's own sound")
        expect(quietOff.quietNotification, "held back from the notification as well")
        let notice = DoneNotice.afterRequest(.done, reply: "Done it.", request: "Tidy up", chatIsSeen: false, isOn: true,
                                             doneSoundPlays: without.doneSound, quiet: without.quietNotification)
        expectEqual(notice?.playsSound, false, "with the done sound, the notification is quiet")
        let ownSound = DoneNotice.afterRequest(.done, reply: "Done it.", request: "Tidy up", chatIsSeen: false, isOn: true,
                                               doneSoundPlays: false, quiet: false)
        expectEqual(ownSound?.playsSound, true, "without it, the notification has its own")
    }

    section("“Hey Wingsuit” and typing in the chat")
    do {
        func of(_ key: Bool, _ text: String, _ seconds: Double?) -> WakeWhileTyping {
            WakeWhileTyping.of(chatHasKeyboard: key, typedText: text, secondsSinceTyping: seconds)
        }
        expectEqual(of(true, "Remind me about the", 0.5), .passesOver, "typing in the chat: the words are passed over")
        expectEqual(of(true, "", 1), .passesOver, "also when what was typed has just been deleted")
        expectEqual(of(true, "Remind me about the", WakeWhileTyping.stillTyping + 0.1), .keepsTypedTextAside,
                    "a while later, what was typed stays aside, unsent")
        expectEqual(of(false, "Remind me about the", 0.5), .keepsTypedTextAside, "with the chat in the background too")
        expectEqual(of(false, "  \n", nil), .listens, "with nothing typed, it listens as usual")
        expectEqual(of(true, "", nil), .listens)
        expectEqual(of(true, "", 10), .listens)
    }
}
