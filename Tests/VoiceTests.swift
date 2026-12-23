import CoreGraphics
import Foundation

// Unit tests for talking to Wingsuit: telling speech-like sound from the room, when
// listening ends by itself, what a press of the shortcut does, and where the dot goes.
// What counts as an “umm”, with made-up sound, is in VoiceSoundsTests.swift.

func runVoiceTests() {
    section("Speech-like sound")
    do {
        var room = VoiceActivity()
        expect(!room.hear(-60, at: 0), "the first sound only tells how loud the room is")
        expectEqual(room.background, -60)
        expectEqual(room.lastSpeechAt, nil)
        expect(room.hear(-45, at: 0.05), "well above the room, and loud enough, is speech-like")
        expectEqual(room.lastSpeechAt, 0.05)
        expect(!room.hear(-52, at: 0.1), "a little above the room is not")
        expectEqual(room.lastSpeechAt, 0.05, "and leaves the last speech where it was")

        var edge = VoiceActivity()
        edge.hear(-60, at: 0)
        expect(edge.hear(-50, at: 0.01), "exactly ten decibels above the room counts")
        var below = VoiceActivity()
        below.hear(-60, at: 0)
        expect(!below.hear(-50.01, at: 0.01), "just under ten does not")

        var quietRoom = VoiceActivity()
        quietRoom.hear(-90, at: 0)
        expect(!quietRoom.hear(-56, at: 0.05), "in a very quiet room, sound that is still quiet in itself is not speech")
        expect(quietRoom.hear(-55, at: 0.1), "from -55 dBFS on, it can be")
    }

    section("The room's level")
    do {
        var room = VoiceActivity()
        room.hear(-60, at: 0)
        room.hear(-75, at: 0.05)
        expectEqual(room.background, -75, "a quieter moment lowers it at once")
        room.hear(-40, at: 2.05)
        expectEqual(room.background ?? 0, -73, "louder sound raises it by about a decibel a second")
        room.hear(-72.5, at: 4.05)
        expectEqual(room.background, -72.5, "never past the sound itself")

        // Someone who keeps talking is not taken for the room, until the sound has gone on for a long time.
        var talker = VoiceActivity()
        talker.hear(-80, at: 0)
        var heardAt5 = false, heardAt40 = false
        var time = 0.1
        while time <= 40.0001 {
            let speechLike = talker.hear(-40, at: time)
            if abs(time - 5) < 0.001 { heardAt5 = speechLike }
            if abs(time - 40) < 0.001 { heardAt40 = speechLike }
            time = (time * 10 + 1).rounded() / 10
        }
        expect(heardAt5, "five seconds of steady talking still counts as speech")
        expect(!heardAt40, "a sound that goes on and on becomes part of the room: \(talker.background ?? 0)")
        expect(abs((talker.background ?? 0) - -40) < 0.001, "which rises no further than the sound")

        var backwards = VoiceActivity()
        backwards.hear(-60, at: 5)
        backwards.hear(-45, at: 5.5)
        backwards.hear(-45, at: 4)
        expectEqual(backwards.lastSpeechAt, 5.5, "a clock that seems to go back does not undo anything")
        expect((backwards.background ?? 0) <= -59.5 + 0.0001, "nor raises the level of the room by itself: \(backwards.background ?? 0)")
    }

    section("Sound that is passed over")
    do {
        var settling = VoiceActivity(ignoringUntil: 0.3)
        expect(!settling.hear(-30, at: 0.1), "while the microphone settles, nothing counts")
        expectEqual(settling.background, nil, "not even for the room's level")
        settling.hear(-60, at: 0.35)
        expectEqual(settling.background, -60)
        expect(settling.hear(-30, at: 0.4), "afterwards it does")

        settling.ignore(until: 1.0)
        expect(!settling.hear(-30, at: 0.8), "a sound of Wingsuit's own is passed over too")
        settling.ignore(until: 0.5)
        expectEqual(settling.ignoredUntil, 1.0, "and a shorter wait does not cut that short")
        expect(settling.hear(-30, at: 1.0), "from then on sound counts again")

        var nothing = VoiceActivity()
        expect(!nothing.hear(-100, at: 0), "a microphone that delivers nothing says nothing about the room")
        expect(!nothing.hear(-.infinity, at: 0.1))
        expect(!nothing.hear(.nan, at: 0.2))
        expectEqual(nothing.background, nil)
        nothing.hear(-70, at: 0.3)
        expect(nothing.hear(-99, at: 0.35) == false && nothing.background == -99, "just above that, it is the room")
        var loud = VoiceActivity()
        loud.hear(-5, at: 0)
        loud.hear(6, at: 100)
        expectEqual(loud.background, 0, "sound louder than full scale is taken as full scale")

        var moved = VoiceActivity()
        moved.hear(-70, at: 0)
        moved.hear(-40, at: 0.1)
        moved.forgetBackground()
        expectEqual(moved.background, nil, "another microphone: the room is learnt anew")
        expectEqual(moved.lastSpeechAt, 0.1, "but the last speech is kept")
        expect(!moved.hear(-40, at: 0.2), "the new microphone's first sound tells how loud the room is")
        expectEqual(moved.background, -40)
    }

    section("When listening ends")
    do {
        let button = ListeningTimings.microphoneButton
        expect(button.firstWords == 7 && button.longestWithoutWords == 7 && button.quiet == 2 && button.longest == nil
               && button.hearsSound,
               "the chat's microphone button waits 7 seconds for words and ends after 2 quiet seconds, as before; an “umm” counts there too")
        let press = ListeningTimings.pressOnce
        expect(press.firstWords == 3 && press.quiet == 3 && press.longestWithoutWords == 8 && press.longest == 60
               && press.hearsSound && press.speechLingers == 0.6, "a single press: 3 seconds, up to 8 for someone saying “ummm”, at most a minute")

        // The microphone button.
        expectEqual(button.verdict(startedAt: 100, now: 106.9, lastWordsAt: nil, lastFillerAt: nil), .listen(until: 107))
        expectEqual(button.verdict(startedAt: 100, now: 107, lastWordsAt: nil, lastFillerAt: 106.9), .nothingSaid,
                    "before any words it waits 7 seconds, “umm” or not")
        expectEqual(button.verdict(startedAt: 100, now: 102.9, lastWordsAt: 101, lastFillerAt: nil), .listen(until: 103))
        expectEqual(button.verdict(startedAt: 100, now: 103, lastWordsAt: 101, lastFillerAt: nil), .done)
        expectEqual(button.verdict(startedAt: 100, now: 103, lastWordsAt: 101, lastFillerAt: 102.5), .listen(until: 104.5),
                    "after words, the quiet counts from the end of an “umm”, as for a single press")
        expectEqual(button.verdict(startedAt: 100, now: 107, lastWordsAt: 101, lastFillerAt: 106), .done,
                    "for 4 seconds after the words at most")
        expectEqual(button.verdict(startedAt: 0, now: 600, lastWordsAt: 599, lastFillerAt: nil), .listen(until: 601),
                    "and has no limit of its own")

        // A single press, with nothing said.
        expectEqual(press.verdict(startedAt: 0, now: 0, lastWordsAt: nil, lastFillerAt: nil), .listen(until: 3))
        expectEqual(press.verdict(startedAt: 0, now: 2.99, lastWordsAt: nil, lastFillerAt: nil), .listen(until: 3))
        expectEqual(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: nil), .nothingSaid)
        expectEqual(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: 1.0), .nothingSaid,
                    "an “umm” some time ago does not keep it going")
        expectEqual(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: 2.3), .nothingSaid)
        expectEqual(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: 2.5), .listen(until: 3.1),
                    "someone saying “ummm”, with no words made out yet, is given longer")
        expectEqual(press.verdict(startedAt: 0, now: 3.1, lastWordsAt: nil, lastFillerAt: 2.5), .nothingSaid)
        expectEqual(press.verdict(startedAt: 0, now: 6, lastWordsAt: nil, lastFillerAt: 5.9), .listen(until: 6.5))
        expectEqual(press.verdict(startedAt: 0, now: 7.95, lastWordsAt: nil, lastFillerAt: 7.9), .listen(until: 8))
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: nil, lastFillerAt: 7.99), .nothingSaid,
                    "but no more than 8 seconds in all without words")

        // After words.
        expectEqual(press.verdict(startedAt: 0, now: 3.5, lastWordsAt: 1, lastFillerAt: nil), .listen(until: 4))
        expectEqual(press.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil), .done)
        expectEqual(press.verdict(startedAt: 0, now: 5.4, lastWordsAt: 1, lastFillerAt: 2.5), .listen(until: 5.5),
                    "the quiet counts from the end of an “umm” if that came after the words")
        expectEqual(press.verdict(startedAt: 0, now: 5.5, lastWordsAt: 1, lastFillerAt: 2.5), .done)
        expectEqual(press.verdict(startedAt: 0, now: 6.9, lastWordsAt: 4, lastFillerAt: 2), .listen(until: 7),
                    "or from the words, if they came last")
        expectEqual(press.verdict(startedAt: 0, now: 7, lastWordsAt: 4, lastFillerAt: 2), .done)
        expectEqual(press.soundWithoutNewWords, 4)
        expectEqual(press.verdict(startedAt: 0, now: 7.9, lastWordsAt: 1, lastFillerAt: 7.5), .listen(until: 8),
                    "an “umm” that goes on without new words counts for 4 seconds after them at most")
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: 1, lastFillerAt: 7.9), .done,
                    "a television talking in the room does not keep it listening")
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: 1, lastFillerAt: 5), .done)
        expectEqual(press.verdict(startedAt: 0, now: 7.99, lastWordsAt: 1, lastFillerAt: 5), .listen(until: 8))

        // The longest it may go on.
        expectEqual(press.verdict(startedAt: 0, now: 59.5, lastWordsAt: 59, lastFillerAt: 59.4), .listen(until: 60))
        expectEqual(press.verdict(startedAt: 0, now: 60, lastWordsAt: 59.9, lastFillerAt: 59.95), .tooLong)
        expectEqual(press.verdict(startedAt: 10, now: 69.99, lastWordsAt: 69, lastFillerAt: nil), .listen(until: 70))
        var short = ListeningTimings(firstWords: 1, longestWithoutWords: 4, quiet: 1, longest: 2.5, hearsSound: true)
        expectEqual(short.verdict(startedAt: 0, now: 2.5, lastWordsAt: nil, lastFillerAt: 2.4), .tooLong,
                    "the limit comes first, also before any words")
        short.longestWithoutWords = 0.5
        expectEqual(short.verdict(startedAt: 0, now: 0.9, lastWordsAt: nil, lastFillerAt: 0.85), .listen(until: 1),
                    "a wait for words shorter than the first one is the first one")
        var wordsOnly = press
        wordsOnly.hearsSound = false
        expectEqual(wordsOnly.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: 2.9), .nothingSaid,
                    "without listening for “umm”, only words count")
        expectEqual(wordsOnly.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: 3.9), .done)

        // A voice just as listening would end, other than an “umm”, may be more words that recognition has not made out
        // yet: it is given a moment, until 0.6 seconds after it, and a second past the end at most.
        func expectListening(_ verdict: ListeningTimings.Verdict, until expected: Double, _ message: String = "", line: UInt = #line) {
            if case .listen(let until) = verdict, abs(until - expected) < 1e-9 { return expect(true, line: line) }
            expect(false, "\(message)\n       got: \(verdict)\n  expected: listen(until: \(expected))", line: line)
        }
        expect(ListeningTimings.voiceLingers == 0.6 && ListeningTimings.longestWaitForWords == 1,
               "a voice counts for 0.6 seconds after it, and a second past the end at most")
        expectEqual(press.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 3.3), .done,
                    "a voice a while before the end changes nothing")
        expectListening(press.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 3.7), until: 4.3,
                        "one just before it is given a moment")
        expectEqual(press.verdict(startedAt: 0, now: 4.31, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 3.7), .done,
                    "after which listening ends, with no words made out")
        expectListening(press.verdict(startedAt: 0, now: 4.5, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 4.45), until: 5,
                        "a voice that goes on, such as a laugh, is given a second past the end at most")
        expectEqual(press.verdict(startedAt: 0, now: 5, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 4.95), .done)
        expectListening(press.verdict(startedAt: 0, now: 4.3, lastWordsAt: 4.2, lastFillerAt: nil, lastVoiceAt: 4.25), until: 7.2,
                        "words made out meanwhile: the usual quiet counts from them")
        expectListening(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: nil, lastVoiceAt: 2.8), until: 3.4,
                        "before any words too")
        expectEqual(press.verdict(startedAt: 0, now: 3.41, lastWordsAt: nil, lastFillerAt: nil, lastVoiceAt: 2.8), .nothingSaid)
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: nil, lastFillerAt: 7.4, lastVoiceAt: 7.9), .nothingSaid,
                    "but never past the longest wait without words")
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: 1, lastFillerAt: 7.9, lastVoiceAt: 7.9), .done,
                    "an “umm” that goes on and on counts by itself, as long as it may, and is given no more")
        expectListening(press.verdict(startedAt: 0, now: 8, lastWordsAt: 1, lastFillerAt: 6, lastVoiceAt: 7.75), until: 8.35,
                        "but a voice after it is")
        expectEqual(press.verdict(startedAt: 0, now: 60, lastWordsAt: 58, lastFillerAt: nil, lastVoiceAt: 59.9), .tooLong,
                    "nor past the limit")
        expectEqual(wordsOnly.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 3.9), .done,
                    "without listening for “umm”, only words count")
        // Voiced sound that has only just begun as listening would end is given the moment it takes to tell whether it is a
        // voice: the microphone's sound comes in pieces.
        expectListening(press.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil, voicedSince: 3.95), until: 4.155,
                        "voiced sound just begun is given a moment")
        expectEqual(press.verdict(startedAt: 0, now: 4.16, lastWordsAt: 1, lastFillerAt: nil, voicedSince: 3.95), .done,
                    "and no more, if it was no voice")
        expectEqual(press.verdict(startedAt: 0, now: 4.05, lastWordsAt: 1, lastFillerAt: nil, voicedSince: 4.02), .done,
                    "voiced sound that began after the end has no say")
        expectListening(press.verdict(startedAt: 0, now: 3, lastWordsAt: nil, lastFillerAt: nil, voicedSince: 2.9), until: 3.105,
                        "before any words too")
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: nil, lastFillerAt: 7.4, voicedSince: 7.95), .nothingSaid,
                    "but never past the longest wait without words")
        expectEqual(wordsOnly.verdict(startedAt: 0, now: 4, lastWordsAt: 1, lastFillerAt: nil, voicedSince: 3.95), .done)

        // Whether a request cut off at the limit, or ended by quiet, may be missing its end.
        expectEqual(ListeningTimings.fillerGoesOn, 0.5)
        expect(press.mayStillBeTalking(now: 60, lastWordsAt: 59.5, lastFillerAt: nil), "new words a moment ago: perhaps")
        expect(!press.mayStillBeTalking(now: 60, lastWordsAt: 58.9, lastFillerAt: nil), "over a second since the words: no")
        expect(!press.mayStillBeTalking(now: 60, lastWordsAt: 59, lastFillerAt: nil), "exactly a second: no")
        expect(press.mayStillBeTalking(now: 60, lastWordsAt: 50, lastFillerAt: 59.9),
               "an “umm” going on long after the last words no longer keeps listening going, but it may still be the user")
        expect(!press.mayStillBeTalking(now: 60, lastWordsAt: 50, lastFillerAt: 59.5), "one that ended half a second ago: no")
        expect(!wordsOnly.mayStillBeTalking(now: 60, lastWordsAt: 57, lastFillerAt: 59.9), "without listening for “umm”, only words count")
        expect(!press.mayStillBeTalking(now: 60, lastWordsAt: nil, lastFillerAt: nil))
        expect(press.mayStillBeTalking(now: 60, lastWordsAt: nil, lastFillerAt: 59.8), "before any words, an “umm” is all there is to go by")
        // Where listening ends after quiet, the words are always a while ago, so only an “umm” going on can say so.
        expectEqual(press.verdict(startedAt: 0, now: 8, lastWordsAt: 1, lastFillerAt: 7.9, lastVoiceAt: 7.9), .done)
        expect(press.mayStillBeTalking(now: 8, lastWordsAt: 1, lastFillerAt: 7.9),
               "ended with an “umm” still going on: what was heard is checked by the user, not sent")
        expectEqual(press.verdict(startedAt: 0, now: 5.5, lastWordsAt: 1, lastFillerAt: 2.5, lastVoiceAt: 2.5), .done)
        expect(!press.mayStillBeTalking(now: 5.5, lastWordsAt: 1, lastFillerAt: 2.5), "ended after real quiet: sent")
        expect(press.verdict(startedAt: 0, now: 4.31, lastWordsAt: 1, lastFillerAt: nil, lastVoiceAt: 3.7) == .done
               && !press.mayStillBeTalking(now: 4.31, lastWordsAt: 1, lastFillerAt: nil),
               "a grunt or a voiced cough just before the end holds it up a moment at most, and what was said goes")
        expectEqual(button.verdict(startedAt: 0, now: 3, lastWordsAt: 1, lastFillerAt: nil), .done)
        expect(!button.mayStillBeTalking(now: 3, lastWordsAt: 1, lastFillerAt: nil), "the microphone button by the same rules")
    }

    section("A press of the shortcut")
    do {
        func act(_ since: Double?, within interval: Double = 0.4, listening: Bool = false, finishing: Bool = false,
                 busy: Bool = false) -> ShortcutPress {
            ShortcutPress.action(sinceStartingPress: since, doublePressInterval: interval, isListening: listening,
                                 isFinishing: finishing, isBusy: busy)
        }
        expectEqual(act(nil), .startListening, "with nothing going on, a press starts listening")
        expectEqual(act(nil, listening: true), .finishListening, "while listening, it sends what was heard")
        expectEqual(act(0.1, listening: true), .doublePress, "soon after the press that started listening, it is a double press")
        expectEqual(act(0.39, listening: true), .doublePress)
        expectEqual(act(0.4, listening: true), .finishListening, "from 0.4 seconds on it is not")
        expectEqual(act(0.2), .doublePress, "also when listening could not start, so the chat can still be opened or put away")
        expectEqual(act(-0.1, listening: true), .finishListening, "a clock that seems to go back makes no double press")
        expectEqual(act(nil, finishing: true), .asWithSwitchOff, "while the last words are worked out, as with the switch off")
        expectEqual(act(nil, busy: true), .asWithSwitchOff, "and while Claude is stopping")
        expectEqual(act(5, busy: true), .asWithSwitchOff)
        expectEqual(act(nil, listening: true, busy: true), .finishListening)
        expectEqual(act(0.6, within: 0.7, listening: true), .doublePress, "with a slower double-click speed, a slower double press")
        expectEqual(act(0.7, within: 0.7, listening: true), .finishListening)

        // What was said has just gone by itself, and the press was meant to send it.
        func late(_ since: Double?, finishing: Bool = false) -> Bool { ShortcutPress.comesTooLateToSend(sinceEndedByItself: since, isFinishing: finishing) }
        expect(late(0) && late(0.1) && late(0.39), "right after listening has ended by itself, a press does nothing: what was said is on its way")
        expect(late(0.1, finishing: true) && late(1.5, finishing: true), "nor does it while the last words are worked out")
        expect(!late(0.4) && !late(1) && !late(60), "whoever has heard the stop sound and presses it has more to say")
        expect(!late(nil) && !late(nil, finishing: true), "when the user had ended it, or nothing was said, a press does what it always did")
        expect(!late(-0.1, finishing: true), "and so with a clock that seems to go back")

        // How close together two presses must be: as for a double click at the speed set on this Mac, within limits.
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: 0.5), 0.5, "macOS's usual double-click speed")
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: 0.65), 0.65)
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: 0.15), 0.4, "pressing keys twice takes longer than clicking twice")
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: 5), 0.8, "and a very slow speed would hold everything up")
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: 0), 0.4)
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: -1), 0.4)
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: .nan), 0.4)
        expectEqual(ShortcutPress.doublePressInterval(doubleClick: .infinity), 0.4)
    }

    section("The listening dot")
    do {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        expectEqual(ListeningDotPlacement.center(screen: screen, menuBarHeight: 30, notchHeight: 0, dotDiameter: 10),
                    CGPoint(x: 720, y: 885), "at the top middle, in the middle of the menu bar")
        expectEqual(ListeningDotPlacement.center(screen: screen, menuBarHeight: 24, notchHeight: 0, dotDiameter: 10),
                    CGPoint(x: 720, y: 888))
        expectEqual(ListeningDotPlacement.center(screen: screen, menuBarHeight: 0, notchHeight: 0, dotDiameter: 10, fallbackMenuBarHeight: 22),
                    CGPoint(x: 720, y: 889), "where the menu bar would be, while it is hidden")
        expectEqual(ListeningDotPlacement.center(screen: screen, menuBarHeight: 4, notchHeight: 0, dotDiameter: 10, fallbackMenuBarHeight: 24),
                    CGPoint(x: 720, y: 888), "a sliver is not a menu bar")
        expectEqual(ListeningDotPlacement.center(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), menuBarHeight: 37,
                                                 notchHeight: 32, dotDiameter: 10),
                    CGPoint(x: 756, y: 982 - 32 - 4 - 5), "just below a notch, where it can be seen")
        expectEqual(ListeningDotPlacement.center(screen: CGRect(x: -1920, y: 200, width: 1920, height: 1080), menuBarHeight: 30,
                                                 notchHeight: 0, dotDiameter: 10),
                    CGPoint(x: -960, y: 1265), "on a screen anywhere")

        expectEqual(ListeningDotPlacement.screensWithDot(count: 1, separateSpaces: true), 0..<1)
        expectEqual(ListeningDotPlacement.screensWithDot(count: 3, separateSpaces: false), 0..<1,
                    "one dot, on the screen with the menu bar")
        expectEqual(ListeningDotPlacement.screensWithDot(count: 3, separateSpaces: true), 0..<3,
                    "with Spaces of their own, every display has a menu bar, and a dot")
        expectEqual(ListeningDotPlacement.screensWithDot(count: 0, separateSpaces: false), 0..<0, "no screen, no dot")
        expectEqual(ListeningDotPlacement.screensWithDot(count: 0, separateSpaces: true), 0..<0)
    }
}
