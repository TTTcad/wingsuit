import Accelerate
import Foundation

// Unit tests for what keeps Wingsuit listening: words, and an “umm” held while thinking; not a grunt, a cough, a laugh,
// a clap or a click, though a voice just as listening would end is given a moment, as it may be more words. The sounds
// are made up here, as numbers: steady tones with the harmonics of a voice, a rough voice, someone talking, bursts of
// noise, silence, over the quiet hiss of a room.

func runVoiceSoundsTests() {
    section("Steady voiced sound")
    do {
        let rate = SoundMaker.rate
        func longest(_ sound: [Float], rate: Double = SoundMaker.rate, frames: Int = 4800) -> Double {
            SoundMaker.longestVoice(in: SoundMaker.inRoom(sound, rate: rate), rate: rate, frames: frames)
        }
        let umm = longest(SoundMaker.tone(0.6, f0: 120))
        expect(umm >= VoiceActivity.shortestFiller && umm <= 0.6, "a steady “ummm” of 0.6 seconds counts: \(umm)")
        let long = longest(SoundMaker.tone(2, f0: 120))
        expect(long >= 1.9 && long <= 2, "for as long as it goes on: \(long)")
        expect(longest(SoundMaker.tone(1, f0: 220)) >= 0.9, "in a higher voice too")
        expect(longest(SoundMaker.tone(0.8, f0: 110, harmonics: 6, tilt: 2)) >= 0.7, "and with the mouth closed, “hmmm”")
        expect(longest(SoundMaker.tone(1, f0: 140, endF0: 110)) >= 0.9, "its pitch may slide down slowly")
        expect(longest(SoundMaker.tone(0.8, f0: 120, endF0: 200)) >= 0.7, "or up, as in “hmm?”")
        expect(longest(SoundMaker.tone(1, f0: 130, level: -48)) >= 0.9, "it may be soft")
        expect(longest(SoundMaker.mix(SoundMaker.tone(1, f0: 120), SoundMaker.noise(1, level: -40, seed: 3))) >= 0.9,
               "and the room may be noisy")
        // A rough or tired voice: each period of its “uhhh” is longer or shorter than the one before, by 2% and more.
        let rough = (1...8 as ClosedRange<UInt64>).map { longest(SoundMaker.uhhh(1, f0: 110, jitter: 0.02, seed: $0)) }
        expect(rough.allSatisfy { $0 >= 0.9 }, "a rough “uhhh” counts too, from start to end: \(rough)")
        let rougher = (1...6 as ClosedRange<UInt64>).map { longest(SoundMaker.uhhh(1, f0: 110, jitter: 0.025, seed: $0)) }
        expect(rougher.allSatisfy { $0 >= 0.9 }, "even a rougher one: \(rougher)")
        let higher = (1...4 as ClosedRange<UInt64>).map { longest(SoundMaker.uhhh(1, f0: 200, jitter: 0.025, seed: $0)) }
        expect(higher.allSatisfy { $0 >= 0.9 }, "in a higher voice too: \(higher)")

        let grunt = longest(SoundMaker.tone(0.3, f0: 110, endF0: 90, level: -24))
        expect(grunt > 0 && grunt < VoiceActivity.shortestFiller, "a grunt is voiced, but too short: \(grunt)")
        expect(longest(SoundMaker.tone(0.45, f0: 130, level: -24)) < VoiceActivity.shortestFiller, "even a long one")
        expect(longest(SoundMaker.coughs(3)) < VoiceActivity.shortestVoice, "coughs have no pitch")
        expect(longest(SoundMaker.laugh()) < VoiceActivity.shortestFiller, "a laugh keeps breaking off")
        expect(longest(SoundMaker.laugh(on: 0.2, gap: 0.06, samePitch: true)) < VoiceActivity.shortestFiller,
               "also at the same pitch, with short gaps")
        expect(longest(SoundMaker.clicks(15)) < VoiceActivity.shortestVoice, "keyboard clicks have no pitch")
        expect(longest(SoundMaker.claps(8)) < VoiceActivity.shortestVoice, "nor do claps")
        expect(longest(SoundMaker.noise(1, level: -40, seed: 18, lowpass: 1200)) == 0, "nor a breath")
        expect(longest(SoundMaker.mix(SoundMaker.noise(1.2, level: -35, seed: 19, lowpass: 2000),
                                      SoundMaker.tone(1.2, f0: 160, endF0: 110, level: -44))) < VoiceActivity.shortestVoice,
               "a breathy sigh is mostly breath")
        let thump = longest(SoundMaker.thump())
        expect(thump < 0.15, "a thump rings for a moment only: \(thump)")
        let knock = longest(SoundMaker.thump(ringing: 0.02))
        expect(knock < VoiceActivity.shortestVoice, "a knock is over before it could be a voice: \(knock)")
        expect(longest(SoundMaker.tone(1, f0: 1200, harmonics: 1)) == 0, "a whistle is too high for a voice")
        expect(longest(SoundMaker.tone(2, f0: 50, harmonics: 4, vibrato: 0, jitter: 0, level: -40)) == 0, "the hum of mains power, too low")
        expect(longest(SoundMaker.silence(2)) == 0, "silence has none")

        // However the microphone delivers its sound.
        for (otherRate, frames) in [(44_100.0, 4410), (44_100.0, 2048), (16_000.0, 256), (8000.0, 800), (96_000.0, 9600)] {
            let steady = longest(SoundMaker.tone(0.8, f0: 120, rate: otherRate), rate: otherRate, frames: frames)
            let short = longest(SoundMaker.tone(0.3, f0: 120, rate: otherRate), rate: otherRate, frames: frames)
            let noisy = longest(SoundMaker.coughs(2, rate: otherRate), rate: otherRate, frames: frames)
            expect(steady >= 0.7 && short < VoiceActivity.shortestFiller && noisy < VoiceActivity.shortestVoice,
                   "the same at \(Int(otherRate)) samples a second, \(frames) at a time: \(steady), \(short), \(noisy)")
        }
        expect(longest(SoundMaker.tone(0.8, f0: 120), frames: 37) >= 0.7, "also in tiny pieces")

        // Two channels side by side: only the first is listened to.
        let mono = SoundMaker.inRoom(SoundMaker.tone(0.8, f0: 120))
        var stereo = [Float](repeating: 0, count: mono.count * 2)
        for index in mono.indices { stereo[index * 2] = mono[index] }
        var interleaved = VoicedSound()
        let fromStereo = stereo.withUnsafeBufferPointer { interleaved.take($0.baseAddress!, count: mono.count, stride: 2, sampleRate: rate) }
        expect(fromStereo >= 0.7, "with the channels interleaved: \(fromStereo)")

        // Sound that makes no sense is passed over.
        var broken = VoicedSound()
        _ = broken.take([Float](repeating: .nan, count: 4800) + [Float](repeating: .infinity, count: 100), sampleRate: rate)
        expect(broken.take(SoundMaker.tone(1, f0: 120), sampleRate: rate) >= 0.9, "after samples that are not numbers, it goes on as usual")
        var nowhere = VoicedSound()
        expectEqual(nowhere.take([0.1, 0.2], sampleRate: 0), 0, "without a sample rate, nothing")
        expectEqual(nowhere.take([], sampleRate: rate), 0)
        expectEqual(nowhere.take(SoundMaker.tone(1, f0: 120), sampleRate: .nan), 0)

        // The pitch itself.
        var pitched = VoicedSound()
        _ = pitched.take(SoundMaker.tone(0.5, f0: 150, vibrato: 0, jitter: 0), sampleRate: rate)
        expect(abs(pitched.pitch - 150) < 3, "it makes out the pitch: \(pitched.pitch)")
    }

    section("An “umm”, a voice, and other sounds")
    do {
        var room = VoiceActivity()
        room.hear(-70, at: 0)
        room.hear(-30, voicedFor: 0.05, at: 0.1)
        expect(room.lastSpeechAt == 0.1 && room.lastVoiceAt == nil && room.lastFillerAt == nil,
               "loud sound with a moment of pitch is speech-like, and no more")
        room.hear(-30, voicedFor: 0.06, at: 0.2)
        expect(room.lastVoiceAt == 0.2 && room.lastFillerAt == nil, "from 6 steps of `VoicedSound` on, it may be a voice")
        room.hear(-30, voicedFor: 0.3, at: 0.3)
        expect(room.lastVoiceAt == 0.3 && room.lastFillerAt == nil, "a little longer, it may be a voice, but no “umm”")
        room.hear(-30, voicedFor: 0.49, at: 0.5)
        expectEqual(room.lastFillerAt, nil)
        room.hear(-30, voicedFor: 0.5, at: 0.6)
        expect(room.lastFillerAt == 0.6 && room.lastVoiceAt == 0.6, "from half a second on, it is an “umm”")
        room.hear(-30, voicedFor: 1.2, at: 1.3)
        expectEqual(room.lastFillerAt, 1.3, "which goes on as long as it does")
        room.hear(-30, at: 1.4)
        room.hear(-70, at: 1.5)
        expect(room.lastFillerAt == 1.3 && room.lastVoiceAt == 1.3 && room.lastSpeechAt == 1.4,
               "after it, other sound is only speech-like")

        var quiet = VoiceActivity()
        quiet.hear(-70, at: 0)
        quiet.hear(-65, voicedFor: 2, at: 0.1)
        expect(quiet.lastFillerAt == nil && quiet.lastVoiceAt == nil, "a voice too quiet to be speech-like is no “umm”")
        var steady = VoiceActivity()
        steady.hear(-40, at: 0)
        steady.hear(-40, voicedFor: 2, at: 0.1)
        expect(steady.lastFillerAt == nil, "nor is voiced sound that is no louder than the room")
        var odd = VoiceActivity()
        odd.hear(-70, at: 0)
        odd.hear(-30, voicedFor: .nan, at: 0.1)
        odd.hear(-30, voicedFor: -1, at: 0.2)
        expect(odd.lastFillerAt == nil && odd.lastVoiceAt == nil && odd.lastSpeechAt == 0.2, "nonsense counts for nothing")

        // Wingsuit's own sound, and the microphone settling, are passed over: only what comes after them counts.
        var settling = VoiceActivity(ignoringUntil: 1.0)
        settling.hear(-30, voicedFor: 0.9, at: 0.9)
        settling.hear(-70, at: 1.0)
        settling.hear(-30, voicedFor: 1.3, at: 1.3)
        expectEqual(settling.lastFillerAt, nil, "an “umm” that began while sound was passed over counts from where that ended")
        expectEqual(settling.lastVoiceAt, 1.3)
        settling.hear(-30, voicedFor: 1.5, at: 1.5)
        expectEqual(settling.lastFillerAt, 1.5, "half a second after it")
        settling.forgetBackground()
        expect(settling.lastFillerAt == 1.5 && settling.lastVoiceAt == 1.5, "another microphone: when they were heard is kept")
        var backwards = VoiceActivity()
        backwards.hear(-70, at: 0)
        backwards.hear(-30, voicedFor: 1, at: 5)
        backwards.hear(-30, voicedFor: 1, at: 4)
        expect(backwards.lastFillerAt == 5 && backwards.lastVoiceAt == 5, "and a clock that seems to go back undoes nothing")

        // Voiced sound going on just now, perhaps too short yet to tell whether it is a voice: when it began.
        var going = VoiceActivity()
        going.hear(-70, at: 0)
        expectEqual(going.voicedSince, nil)
        going.hear(-30, voicedFor: 0.25, at: 1)
        expectEqual(going.voicedSince, 0.75, "voiced sound going on at the end of a piece began that long before it")
        going.hear(-30, voicedFor: 0.5, stillVoicedFor: 0, at: 1.25)
        expect(going.voicedSince == nil && going.lastFillerAt == 1.25, "one that ended in the piece was heard, and is over")
        going.hear(-30, voicedFor: 0.5, stillVoicedFor: 0.125, at: 1.5)
        expectEqual(going.voicedSince, 1.375, "another one began since")
        going.hear(-30, voicedFor: 0.75, stillVoicedFor: 0.375, at: 1.25)
        expect(going.voicedSince == 1.375 && going.lastFillerAt == 1.5, "a piece that comes in late changes nothing")
        going.hear(-30, voicedFor: 0.25, stillVoicedFor: -1, at: 1.625)
        expectEqual(going.voicedSince, nil, "nonsense is none")
        going.hear(-30, voicedFor: 0.25, at: 1.75)
        going.hear(-70, voicedFor: 0.5, at: 2)
        expectEqual(going.voicedSince, nil, "voiced sound no louder than the room is not the user's")
        going.hear(-30, voicedFor: 0.25, at: 2.25)
        going.hear(.nan, at: 2.5)
        expectEqual(going.voicedSince, nil, "sound that makes no sense ends it")
        going.hear(-30, voicedFor: 0.25, at: 2.75)
        going.ignore(until: 3)
        expectEqual(going.voicedSince, nil, "so does sound that is passed over")
        going.hear(-30, voicedFor: 1, at: 3.25)
        expectEqual(going.voicedSince, 3, "voiced sound counts again from where that ended")
        going.forgetBackground()
        expectEqual(going.voicedSince, nil, "another microphone hears it anew")

        var gate = WakeGate()
        _ = gate.hear(-70, at: 0)
        expectEqual(gate.hear(-30, voicedFor: 0.6, at: 0.1), .start, "“Hey Wingsuit” starts recognition with any speech-like sound, as before")
        expect(gate.lastFillerAt == 0.1 && gate.lastVoiceAt == 0.1 && gate.lastSpeechAt == 0.1, "and tells when an “umm” was heard")
        expectEqual(gate.voicedSince, 0.1 - 0.6, "and when voiced sound going on began")
        expectEqual(gate.hear(-30, at: 0.2), .none)
        expect(gate.lastFillerAt == 0.1 && gate.lastSpeechAt == 0.2 && gate.voicedSince == nil)
    }

    section("Only words and “umm” keep it listening")
    do {
        let press = ListeningTimings.pressOnce
        let moment = ListeningTimings.longestWaitForWords
        func near(_ value: Double, _ expected: Double) -> Bool { abs(value - expected) <= 0.11 }
        let quietRoom = SoundMaker.room(10)

        // Nothing at all: 3 seconds.
        var heard = SoundMaker.listen(to: quietRoom)
        expect(near(heard.endedAt, 3) && heard.verdict == .nothingSaid, "with nothing said, listening ends after 3 seconds: \(heard)")

        // Sounds that are not words, before any: still 3 seconds.
        var sounds = quietRoom
        SoundMaker.put(SoundMaker.tone(0.35, f0: 110, endF0: 90, level: -24), at: 0.2, in: &sounds)    // a grunt
        SoundMaker.put(SoundMaker.laugh(), at: 0.6, in: &sounds)
        SoundMaker.put(SoundMaker.coughs(2), at: 2.2, in: &sounds)
        SoundMaker.put(SoundMaker.clicks(6), at: 2.5, in: &sounds)
        heard = SoundMaker.listen(to: sounds)
        expect(near(heard.endedAt, 3) && heard.verdict == .nothingSaid,
               "grunts, coughs, laughs and clicks don't keep it waiting for words: \(heard)")
        // One just as listening would end may be the start of words, which speech recognition makes out a moment
        // later: it is given that moment.
        var lateGrunt = quietRoom
        SoundMaker.put(SoundMaker.tone(0.3, f0: 110, endF0: 90, level: -24), at: 2.6, in: &lateGrunt)
        heard = SoundMaker.listen(to: lateGrunt)
        expect(heard.endedAt > 3.2 && heard.endedAt < 3 + moment && heard.verdict == .nothingSaid,
               "a grunt just before it would end holds it up a moment: \(heard)")
        var laughing = quietRoom
        SoundMaker.put(SoundMaker.laugh() + SoundMaker.laugh() + SoundMaker.laugh(), at: 1, in: &laughing)
        heard = SoundMaker.listen(to: laughing)
        expect(near(heard.endedAt, 3 + moment) && heard.verdict == .nothingSaid, "laughing on and on, a second at most: \(heard)")

        // “Ummm” before any words: it waits for them, until a moment after the “ummm”.
        var thinking = quietRoom
        SoundMaker.put(SoundMaker.tone(2, f0: 120), at: 2, in: &thinking)
        heard = SoundMaker.listen(to: thinking)
        expect(near(heard.endedAt, 4 + press.speechLingers) && heard.verdict == .nothingSaid,
               "an “ummm” before any words keeps it waiting for them: \(heard)")
        var twice = quietRoom
        SoundMaker.put(SoundMaker.tone(1.5, f0: 120), at: 1, in: &twice)
        SoundMaker.put(SoundMaker.tone(1.5, f0: 115), at: 2.8, in: &twice)
        heard = SoundMaker.listen(to: twice)
        expect(near(heard.endedAt, 4.3 + press.speechLingers) && heard.verdict == .nothingSaid,
               "so do two in a row, with a breath between them: \(heard)")
        var lateUmm = quietRoom
        SoundMaker.put(SoundMaker.tone(1.5, f0: 120), at: 2.6, in: &lateUmm)
        heard = SoundMaker.listen(to: lateUmm)
        expect(near(heard.endedAt, 4.1 + press.speechLingers) && heard.verdict == .nothingSaid,
               "and one that begins just before it would end: \(heard)")
        var onAndOn = quietRoom
        SoundMaker.put(SoundMaker.tone(8.5, f0: 120), at: 1, in: &onAndOn)
        heard = SoundMaker.listen(to: onAndOn)
        expect(near(heard.endedAt, press.longestWithoutWords) && heard.verdict == .nothingSaid,
               "but no longer than 8 seconds in all: \(heard)")

        // Someone who starts talking just before it would end: recognition makes out their first words a moment later.
        var starting = quietRoom
        SoundMaker.put(SoundMaker.talking(1.6), at: 2.6, in: &starting)
        heard = SoundMaker.listen(to: starting, wordsAt: [3.2, 4.2])
        expect(near(heard.endedAt, 4.2 + press.quiet) && heard.verdict == .done && !heard.cutShort,
               "someone who starts talking just before it would end is heard out: \(heard)")

        // After words: the quiet counts from them, whatever other sounds come after them.
        heard = SoundMaker.listen(to: quietRoom, wordsAt: [1])
        expect(near(heard.endedAt, 4) && heard.verdict == .done && !heard.cutShort, "3 seconds after the words, they go: \(heard)")
        var noisy = quietRoom
        SoundMaker.put(SoundMaker.coughs(1), at: 1.1, in: &noisy)
        SoundMaker.put(SoundMaker.tone(0.35, f0: 130, level: -24), at: 1.3, in: &noisy)    // a grunt
        SoundMaker.put(SoundMaker.laugh(), at: 1.6, in: &noisy)
        SoundMaker.put(SoundMaker.claps(2), at: 3.6, in: &noisy)
        heard = SoundMaker.listen(to: noisy, wordsAt: [1])
        expect(near(heard.endedAt, 4) && heard.verdict == .done && !heard.cutShort,
               "grunts, coughs, laughs and claps after the words don't hold them up: \(heard)")
        heard = SoundMaker.listen(to: quietRoom, wordsAt: [1, 3.5])
        expect(near(heard.endedAt, 6.5) && heard.verdict == .done, "more words: the quiet counts from them: \(heard)")
        // Talking again just before the quiet is over: recognition makes out the new words a moment later.
        var again = quietRoom
        SoundMaker.put(SoundMaker.talking(1), at: 3.7, in: &again)
        heard = SoundMaker.listen(to: again, wordsAt: [1, 4.3])
        expect(near(heard.endedAt, 4.3 + press.quiet) && heard.verdict == .done && !heard.cutShort,
               "someone who goes on talking just before the quiet is over is heard out: \(heard)")

        // “Ummm” after the words: the quiet counts from its end.
        var pause = quietRoom
        SoundMaker.put(SoundMaker.tone(2, f0: 120), at: 2, in: &pause)
        heard = SoundMaker.listen(to: pause, wordsAt: [1])
        expect(near(heard.endedAt, 4 + press.quiet) && heard.verdict == .done && !heard.cutShort,
               "after the words, the quiet counts from the end of an “ummm”: \(heard)")
        var latePause = quietRoom
        SoundMaker.put(SoundMaker.tone(1, f0: 120), at: 3.6, in: &latePause)
        heard = SoundMaker.listen(to: latePause, wordsAt: [1])
        expect(near(heard.endedAt, 4.6 + press.quiet) && heard.verdict == .done && !heard.cutShort,
               "also from one that begins just before the quiet is over: \(heard)")
        var lastMoment = quietRoom
        SoundMaker.put(SoundMaker.tone(1, f0: 120), at: 3.85, in: &lastMoment)
        heard = SoundMaker.listen(to: lastMoment, wordsAt: [1])
        expect(near(heard.endedAt, 4.85 + press.quiet) && heard.verdict == .done && !heard.cutShort,
               "or only a moment before: \(heard)")
        var endless = quietRoom
        SoundMaker.put(SoundMaker.tone(7.5, f0: 120), at: 2, in: &endless)
        heard = SoundMaker.listen(to: endless, wordsAt: [1])
        expect(near(heard.endedAt, 1 + press.soundWithoutNewWords + press.quiet) && heard.verdict == .done,
               "an “ummm” that goes on and on keeps it listening for 4 seconds after the words at most: \(heard)")
        expect(heard.cutShort, "and as it may still be the user, what was heard is not sent by itself")

        // A voice just as listening would end may be the user starting to say more: it is given a moment. Then what was
        // said goes: a grunt is no reason to hold it back.
        var late = quietRoom
        SoundMaker.put(SoundMaker.tone(0.3, f0: 130, level: -26), at: 3.7, in: &late)
        heard = SoundMaker.listen(to: late, wordsAt: [1])
        expect(heard.endedAt > 4.2 && heard.endedAt < 4 + moment && heard.verdict == .done && !heard.cutShort,
               "a grunt at the very end holds it up a moment, then what was said goes: \(heard)")
        var cough = quietRoom
        SoundMaker.put(SoundMaker.coughs(1), at: 3.7, in: &cough)
        heard = SoundMaker.listen(to: cough, wordsAt: [1])
        expect(near(heard.endedAt, 4) && heard.verdict == .done && !heard.cutShort,
               "a cough there is no voice: what was heard goes at once: \(heard)")
        var laughingOn = quietRoom
        SoundMaker.put(SoundMaker.laugh() + SoundMaker.laugh(), at: 3.5, in: &laughingOn)
        heard = SoundMaker.listen(to: laughingOn, wordsAt: [1])
        expect(near(heard.endedAt, 4 + moment) && heard.verdict == .done && !heard.cutShort,
               "laughing on and on holds it up a second at most: \(heard)")

        // However the microphone delivers its sound.
        for frames in [1024, 2048] {
            heard = SoundMaker.listen(to: lateUmm, frames: frames)
            expect(near(heard.endedAt, 4.1 + press.speechLingers) && heard.verdict == .nothingSaid,
                   "\(frames) samples at a time: an “ummm” that begins just before it would end: \(heard)")
            heard = SoundMaker.listen(to: again, wordsAt: [1, 4.3], frames: frames)
            expect(near(heard.endedAt, 4.3 + press.quiet) && heard.verdict == .done && !heard.cutShort,
                   "\(frames) samples at a time: talking again just before the quiet is over: \(heard)")
            heard = SoundMaker.listen(to: late, wordsAt: [1], frames: frames)
            expect(heard.endedAt > 4.2 && heard.endedAt < 4 + moment && heard.verdict == .done && !heard.cutShort,
                   "\(frames) samples at a time: a grunt at the very end: \(heard)")
            heard = SoundMaker.listen(to: noisy, wordsAt: [1], frames: frames)
            expect(near(heard.endedAt, 4) && heard.verdict == .done && !heard.cutShort,
                   "\(frames) samples at a time: grunts, coughs, laughs and claps after the words: \(heard)")
        }

        // The chat's microphone button, by the same rules.
        heard = SoundMaker.listen(to: quietRoom, wordsAt: [1], timings: .microphoneButton)
        expect(near(heard.endedAt, 3) && heard.verdict == .done, "the microphone button ends 2 seconds after the words: \(heard)")
        var buttonPause = quietRoom
        SoundMaker.put(SoundMaker.tone(1.5, f0: 120), at: 2, in: &buttonPause)
        heard = SoundMaker.listen(to: buttonPause, wordsAt: [1], timings: .microphoneButton)
        expect(near(heard.endedAt, 5.5) && heard.verdict == .done, "or 2 seconds after an “ummm”: \(heard)")
        heard = SoundMaker.listen(to: sounds, timings: .microphoneButton)
        expect(near(heard.endedAt, 7) && heard.verdict == .nothingSaid, "with nothing said, it waits 7 seconds, as before: \(heard)")
    }
}

/// Made-up sound, as the microphone would deliver it, for the tests above.
enum SoundMaker {
    static let rate = 48_000.0

    /// The same numbers each time: a small random number generator of its own (SplitMix64).
    struct Numbers {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
        /// Between -1 and 1.
        mutating func uniform() -> Float { Float(next() >> 40) / Float(1 << 24) * 2 - 1 }
        /// White noise with a spread (a root mean square) of 1.
        mutating func hiss() -> Float { uniform() * Float(3).squareRoot() }
        /// Around 0, on a bell curve with a spread (a standard deviation) of 1.
        mutating func bell() -> Double {
            let first = max(Double(uniform() + 1) / 2, 1e-9), second = Double(uniform())
            return (-2 * log(first)).squareRoot() * cos(.pi * second)
        }
    }

    static func amplitude(_ decibels: Double) -> Double { pow(10, decibels / 20) }

    /// A rough or tired voice holding an open “uhhh”, `f0` hertz: each period of it longer or shorter than the one
    /// before by `jitter`, as a part of it (a spread), and louder or softer by `shimmer`. It is the puff of air the vocal
    /// folds let through as they open slowly and shut fast, each period (Rosenberg's pulse), through the resonances of
    /// an open mouth. About `level` dBFS loud, fading in and out over 40 milliseconds.
    static func uhhh(_ seconds: Double, f0: Double, jitter: Double, shimmer: Double = 0.06, level: Double = -30,
                     seed: UInt64 = 1, rate: Double = SoundMaker.rate) -> [Float] {
        let count = Int(seconds * rate)
        var numbers = Numbers(state: seed)
        var sound = [Double](repeating: 0, count: count)
        var start = 0.0, period = 1 / f0, strength = 1.0, airBefore = 0.0
        for index in 0..<count {
            let time = Double(index) / rate
            while time - start >= period {
                start += period
                period = (1 + jitter * numbers.bell()) / f0
                strength = max(0, 1 + shimmer * numbers.bell())
            }
            // Open for 60% of the period: opening for 42%, shutting for 18%.
            let phase = (time - start) / period
            let opening = (1 - cos(.pi * phase / 0.42)) / 2, shutting = cos(.pi * (phase - 0.42) / 0.36)
            let air = strength * (phase < 0.42 ? opening : phase < 0.6 ? shutting : 0)
            sound[index] = air - airBefore    // what is heard is how fast the air changes
            airBefore = air
        }
        for (resonance, width) in [(640.0, 80.0), (1190, 90), (2390, 120), (3300, 150)] where resonance < rate / 2 {
            let radius = exp(-.pi * width / rate)
            let first = 2 * radius * cos(2 * .pi * resonance / rate), second = -radius * radius
            var last = 0.0, beforeLast = 0.0
            for index in sound.indices {
                let out = (1 - first - second) * sound[index] + first * last + second * beforeLast
                beforeLast = last
                last = out
                sound[index] = out
            }
        }
        let meanSquare = sound.reduce(0) { $0 + $1 * $1 } / Double(max(count, 1))
        let scale = meanSquare > 0 ? amplitude(level) / meanSquare.squareRoot() : 0
        return sound.indices.map { index in
            let time = Double(index) / rate
            return Float(sound[index] * scale * max(0, min(1, time / 0.04, (seconds - time) / 0.04)))
        }
    }

    /// Someone talking, `seconds` long: syllables of a voice, from 0.08 to 0.25 seconds long, each at a pitch of its
    /// own and after the hiss of a consonant, with short gaps between them.
    static func talking(_ seconds: Double, seed: UInt64 = 3) -> [Float] {
        var numbers = Numbers(state: seed)
        var sound: [Float] = []
        while Double(sound.count) < seconds * rate {
            let pitch = 110 + Double(abs(numbers.uniform())) * 30
            sound += noise(0.05, level: -34, seed: numbers.next() % 1000, lowpass: 5000)
            sound += tone(0.08 + Double(abs(numbers.uniform())) * 0.17, f0: pitch, endF0: pitch * 0.95, level: -28)
            sound += silence(0.03 + Double(abs(numbers.uniform())) * 0.07)
        }
        return Array(sound.prefix(Int(seconds * rate)))
    }

    /// A voice holding a sound: `f0` hertz, sliding to `endF0`, with its harmonics, a little vibrato and jitter,
    /// about `level` dBFS loud, fading in and out over 20 milliseconds.
    static func tone(_ seconds: Double, f0: Double, endF0: Double? = nil, harmonics: Int = 10, tilt: Double = 1,
                     vibrato: Double = 0.01, jitter: Double = 0.003, level: Double = -30, rate: Double = SoundMaker.rate) -> [Float] {
        let count = Int(seconds * rate)
        var sound = [Float](repeating: 0, count: count)
        // One period of it, worked out once: the harmonics that stay below half the sample rate.
        let highest = max(f0, endF0 ?? f0) * (1 + vibrato + jitter)
        let kept = (1...harmonics).filter { Double($0) * highest < rate / 2 }
        let weights = kept.map { 1 / pow(Double($0), tilt) }
        let scale = amplitude(level) * 2.squareRoot() / weights.reduce(0) { $0 + $1 * $1 }.squareRoot()
        let size = 2048
        let period: [Double] = (0...size).map { step in
            let angle = 2 * .pi * Double(step) / Double(size)
            return zip(kept, weights).reduce(0) { $0 + sin(Double($1.0) * angle) * $1.1 }
        }
        var numbers = Numbers(state: 1)
        let fade = 0.02
        let slide = ((endF0 ?? f0) - f0) / seconds
        let wobbleEvery = max(1, Int(rate / 200))
        var cycle = 0.0, wobble = 0.0
        for index in 0..<count {
            let time = Double(index) / rate
            if index % wobbleEvery == 0 { wobble = Double(numbers.uniform()) * jitter }
            let pitch = (f0 + slide * time) * (1 + vibrato * sin(2 * .pi * 5 * time) + wobble)
            cycle += pitch / rate
            cycle -= cycle.rounded(.down)
            let position = cycle * Double(size)
            let step = min(Int(position), size - 1)
            let sample = period[step] + (period[step + 1] - period[step]) * (position - Double(step))
            sound[index] = Float(scale * sample * max(0, min(min(1, time / fade), (seconds - time) / fade)))
        }
        return sound
    }

    /// Hiss `level` dBFS loud; dying away over `decay` seconds, or fading in and out; muffled above `lowpass` hertz.
    static func noise(_ seconds: Double, level: Double, seed: UInt64, decay: Double? = nil, lowpass: Double? = nil,
                      rate: Double = SoundMaker.rate) -> [Float] {
        let count = Int(seconds * rate)
        var numbers = Numbers(state: seed)
        var sound = [Float](repeating: 0, count: count)
        let keep = lowpass.map { Float(exp(-2 * .pi * $0 / rate)) } ?? 0
        let loudness = Float(amplitude(level))
        var muffled: Float = 0
        for index in 0..<count {
            var sample = numbers.hiss() * loudness
            if lowpass != nil {
                muffled = keep * muffled + (1 - keep) * sample
                sample = muffled * 3
            }
            let time = Double(index) / rate
            let envelope = decay.map { exp(-time / $0) * min(1, time / 0.005) } ?? max(0, min(min(1, time / 0.01), (seconds - time) / 0.01))
            sound[index] = sample * Float(envelope)
        }
        return sound
    }

    static func silence(_ seconds: Double, rate: Double = SoundMaker.rate) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * rate))
    }

    static func mix(_ first: [Float], _ second: [Float]) -> [Float] {
        var sound = first
        put(second, at: 0, in: &sound)
        return sound
    }

    /// The quiet hiss of a room, `seconds` long.
    static func room(_ seconds: Double, rate: Double = SoundMaker.rate) -> [Float] {
        let count = Int(seconds * rate)
        guard rate == SoundMaker.rate, count <= roomHiss.count else { return noise(seconds, level: -70, seed: 99, rate: rate) }
        return Array(roomHiss.prefix(count))
    }
    /// Made once, as making it takes a moment.
    private static let roomHiss = noise(10, level: -70, seed: 99)

    /// A sound with a moment of quiet before and after it, in a room.
    static func inRoom(_ sound: [Float], rate: Double = SoundMaker.rate) -> [Float] {
        let padded = silence(0.3, rate: rate) + sound + silence(0.5, rate: rate)
        return mix(padded, room(Double(padded.count) / rate, rate: rate))
    }

    /// Puts a sound into a longer one, from `time` seconds on.
    static func put(_ sound: [Float], at time: Double, in target: inout [Float]) {
        let start = Int(time * rate)
        let count = min(sound.count, target.count - start)
        guard start >= 0, count > 0 else { return }
        sound.withUnsafeBufferPointer { added in
            target.withUnsafeMutableBufferPointer { into in
                vDSP_vadd(into.baseAddress! + start, 1, added.baseAddress!, 1, into.baseAddress! + start, 1, vDSP_Length(count))
            }
        }
    }

    static func coughs(_ count: Int, rate: Double = SoundMaker.rate) -> [Float] {
        (0..<count).flatMap { noise(0.3, level: -20, seed: 11 + UInt64($0), decay: 0.08, rate: rate) }
    }

    /// “Ha-ha-ha”: voiced bursts, each a little higher or lower, with breathy gaps between them.
    static func laugh(on: Double = 0.15, gap: Double = 0.1, samePitch: Bool = false) -> [Float] {
        (0..<6).flatMap { burst -> [Float] in
            let pitch = samePitch ? 200 : 220 + Double(burst % 3) * 25
            let burstSound = tone(on, f0: pitch, endF0: samePitch ? nil : pitch - 20, level: -26)
            return burstSound + (samePitch ? silence(gap) : noise(gap, level: -40, seed: 40 + UInt64(burst)))
        }
    }

    /// The clatter of a keyboard: short clicks, irregularly apart.
    static func clicks(_ count: Int) -> [Float] {
        var numbers = Numbers(state: 5)
        return (0..<count).flatMap { _ in
            noise(0.004, level: -20, seed: numbers.next() % 1000, decay: 0.002) + silence(0.08 + Double(abs(numbers.uniform())) * 0.12)
        }
    }

    static func claps(_ count: Int) -> [Float] {
        (0..<count).flatMap { noise(0.05, level: -12, seed: 91 + UInt64($0), decay: 0.012) + silence(0.2) }
    }

    /// Something knocking against the desk: a low note that dies away at once, mostly within `ringing` seconds.
    static func thump(ringing: Double = 0.05) -> [Float] {
        var sound = tone(0.25, f0: 80, harmonics: 2, level: -18)
        for index in sound.indices { sound[index] *= Float(exp(-Double(index) / rate / ringing)) }
        return sound
    }

    /// The loudness of `count` samples in dBFS, as the speech controller measures it.
    static func decibels(_ samples: UnsafePointer<Float>, count: Int) -> Double {
        guard count > 0 else { return VoiceActivity.silence }
        var meanSquare: Float = 0
        vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(count))
        return Double(20 * log10(max(meanSquare.squareRoot(), 0.000_01)))
    }

    /// The longest steady voiced sound in `sound`, delivered `frames` samples at a time.
    static func longestVoice(in sound: [Float], rate: Double = SoundMaker.rate, frames: Int) -> Double {
        var finder = VoicedSound()
        var longest = 0.0
        sound.withUnsafeBufferPointer { samples in
            var start = 0
            while start < samples.count {
                let end = min(start + frames, samples.count)
                longest = max(longest, finder.take(samples.baseAddress! + start, count: end - start, sampleRate: rate))
                start = end
            }
        }
        return longest
    }

    /// Plays `sound` to listening that starts with it, as the app does. The microphone delivers it `frames` samples at
    /// a time, each piece 5 milliseconds after its last sample; steady voiced sound is looked for, the room is learnt,
    /// and the first tenth of a second is passed over while the microphone settles. Speech recognition makes out new
    /// words at `wordsAt`, in seconds from the start. Whether listening is over is looked at when the app does: as it
    /// starts, when there are new words, and when it last said to look again.
    /// Returns when listening ended and why, and whether the user may have been cut short then.
    static func listen(to sound: [Float], wordsAt: [Double] = [], timings: ListeningTimings = .pressOnce, frames: Int = 4800)
        -> (endedAt: Double, verdict: ListeningTimings.Verdict, cutShort: Bool) {
        var finder = VoicedSound()
        var activity = VoiceActivity(ignoringUntil: 0.1)
        var words = wordsAt.sorted()[...]
        var lastWordsAt: Double?
        var lookAgainAt = 0.0
        return sound.withUnsafeBufferPointer { samples in
            var start = 0
            while true {
                let end = min(start + frames, samples.count)
                let pieceAt = start < samples.count ? Double(end) / rate + 0.005 : .infinity
                let now = min(pieceAt, words.first ?? .infinity, lookAgainAt)
                guard now < .infinity else { break }
                if now == pieceAt {
                    let piece = samples.baseAddress! + start
                    let longest = finder.take(piece, count: end - start, sampleRate: rate)
                    activity.hear(decibels(piece, count: end - start), voicedFor: longest, stillVoicedFor: finder.length, at: now)
                    start = end
                    continue
                }
                if now == words.first {
                    words.removeFirst()
                    lastWordsAt = now
                }
                let verdict = timings.verdict(startedAt: 0, now: now, lastWordsAt: lastWordsAt, lastFillerAt: activity.lastFillerAt,
                                              lastVoiceAt: activity.lastVoiceAt, voicedSince: activity.voicedSince)
                if case .listen(let until) = verdict {
                    lookAgainAt = until
                    continue
                }
                return (now, verdict, verdict == .nothingSaid
                            || timings.mayStillBeTalking(now: now, lastWordsAt: lastWordsAt, lastFillerAt: activity.lastFillerAt))
            }
            return (Double(samples.count) / rate, .listen(until: .infinity), true)
        }
    }
}
