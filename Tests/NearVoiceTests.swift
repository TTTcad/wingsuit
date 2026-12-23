import Foundation

// Unit tests for telling the closest voice from everybody else's, and for what recognition hears again because of it. The sound is made up here:
// noise that comes in syllables, as a whisper does, or a tone that does, as a voice does; or that goes on steadily, as a fan does.

/// Made-up sound, and `NearVoice` listening to it a tenth of a second at a time, as from a microphone.
struct MadeUpSound {
    let rate: Double
    var samples: [Float]
    private var seed: UInt64

    /// A quiet room for so many seconds, `floor` in dBFS.
    init(seconds: Double, floor: Double = -68, rate: Double = 8000, seed: UInt64 = 1) {
        self.rate = rate
        self.seed = seed
        samples = [Float](repeating: 0, count: Int(seconds * rate))
        add(at: 0, for: seconds, level: floor) { _ in 1 }
    }

    private mutating func uniform() -> Double {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(seed >> 11) / Double(1 << 53)
    }

    private mutating func add(at start: Double, for seconds: Double, level: Double, shape: (Double) -> Double) {
        let gain = pow(10, level / 20) * 3.0.squareRoot()
        for index in Int(start * rate)..<min(samples.count, Int((start + seconds) * rate)) {
            samples[index] += Float((uniform() * 2 - 1) * gain * shape(Double(index) / rate - start))
        }
    }

    /// Somebody talks: four and a half syllables a second, each a little louder or softer, with a quiet between them.
    mutating func talk(at start: Double, for seconds: Double, level: Double) {
        let syllables = (0...Int(seconds * 4.5) + 1).map { _ in pow(10, (uniform() * 6 - 4) / 20) }
        add(at: start, for: seconds, level: level + 2) { time in
            let place = time * 4.5, part = place - place.rounded(.down)
            return syllables[Int(place)] * (0.05 + 0.95 * pow(sin(.pi * part), 2))
        }
    }
    /// The same with a tone in it: a voice, rather than a whisper.
    mutating func voice(at start: Double, for seconds: Double, level: Double, pitch: Double = 130) {
        let syllables = (0...Int(seconds * 4.5) + 1).map { _ in (loud: pow(10, (uniform() * 6 - 4) / 20), pitch: pitch * (0.95 + uniform() * 0.1)) }, gain = pow(10, (level + 1.5) / 20)
        for index in Int(start * rate)..<min(samples.count, Int((start + seconds) * rate)) {
            let time = Double(index) / rate - start, place = time * 4.5, part = place - place.rounded(.down), one = syllables[Int(place)]
            let tone = (1...6).reduce(0.0) { $0 + sin(2 * .pi * one.pitch * Double($1) * time) / Double($1) }
            samples[index] += Float(tone * gain * one.loud * (0.05 + 0.95 * pow(sin(.pi * part), 2)))
        }
    }
    /// A door, or something that falls down: loud at once, then dying away.
    mutating func bang(at start: Double, for seconds: Double = 0.4, level: Double) { add(at: start, for: seconds, level: level + 4) { exp(-2.5 * $0 / seconds) } }
    /// A dog: loud and short, more than once, and with a tone of its own.
    mutating func dog(at start: Double, level: Double) { for number in 0..<3 { voice(at: start + Double(number) * 0.33, for: 0.21, level: level, pitch: 380) } }
    /// Noise that goes on evenly.
    mutating func fan(level: Double) { add(at: 0, for: Double(samples.count) / rate, level: level) { 1 + 0.08 * sin(2 * .pi * 0.5 * $0) } }

    /// What it says after each piece.
    func heard(piece: Double = 0.1, usual: Double? = nil, _ change: (inout NearVoice, Double) -> Void = { _, _ in }) -> [(now: Double, voice: NearVoice)] {
        var voice = NearVoice(sampleRate: rate, usualLoudness: usual), out: [(Double, NearVoice)] = []
        let size = max(1, Int(piece * rate))
        for start in stride(from: 0, to: samples.count, by: size) {
            let end = min(samples.count, start + size)
            voice.take(Array(samples[start..<end]))
            change(&voice, Double(end) / rate)
            out.append((Double(end) / rate, voice))
        }
        return out
    }
}

private func covers(_ ranges: [ClosedRange<Double>], _ time: Double) -> Bool { ranges.contains { $0.contains(time) } }
private func text(_ ranges: [ClosedRange<Double>]) -> String { ranges.map { String(format: "%.2f–%.2f", $0.lowerBound, $0.upperBound) }.joined(separator: " ") }

func runNearVoiceTests() {
    section("The main voice")
    do {    // Somebody alone: nothing is ever left out, however they talk.
        for (name, first, second, pause) in [("as loud", -25.0, -26.0, 0.5), ("softer later", -24, -38, 0.4), ("louder later", -40, -26, 0.6), ("a long pause", -28, -30, 2.5), ("softly", -45, -47, 0.5)] {
            for seed in 1...2 as ClosedRange<UInt64> {
                var sound = MadeUpSound(seconds: 9, seed: seed)
                sound.talk(at: 0.8, for: 1.6, level: first)
                sound.talk(at: 2.4 + pause, for: 1.5, level: second)
                let all = sound.heard(), end = 3.9 + pause
                expect(all.allSatisfy { $0.voice.leftOut.isEmpty }, "\(name): nothing is left out of somebody who is alone: \(text(all.last { !$0.voice.leftOut.isEmpty }?.voice.leftOut ?? []))")
                expect(all.last?.voice.lastHeard.map { abs($0 - end) < 0.25 } == true, "\(name): their voice ends at \(end): \(all.last?.voice.lastHeard ?? -1)")
            }
        }
    }
    do {    // With a television all the while: it is left out before and after, and the user's words aren't touched.
        for seed in 1...4 as ClosedRange<UInt64> {
            var sound = MadeUpSound(seconds: 9, seed: seed)
            sound.talk(at: 0, for: 9, level: -41)
            sound.talk(at: 2, for: 1.8, level: -25)
            sound.talk(at: 4.3, for: 1.4, level: -27)
            let all = sound.heard(), last = all.last!.voice
            for time in stride(from: 1.95, to: 3.85, by: 0.05) { expect(!covers(last.leftOut, time), "the user's words stay at \(time): \(text(last.leftOut))") }
            for time in stride(from: 4.25, to: 5.75, by: 0.05) { expect(!covers(last.leftOut, time), "the user's words stay at \(time): \(text(last.leftOut))") }
            for time in [0.3, 1.0, 1.5, 6.5, 7.5, 8.5] { expect(covers(last.leftOut, time), "the television is left out at \(time): \(text(last.leftOut))") }
            expect(last.lastHeard.map { abs($0 - 5.7) < 0.3 } == true, "the voice ends with the user's: \(last.lastHeard ?? -1)")
            let known = all.first { $0.now > 5.75 && $0.voice.lastHeard.map { $0 < 5.95 } == true && $0.now - ($0.voice.lastHeard ?? 0) >= 0.35 }
            expect(known.map { $0.now < 6.7 } == true, "that is known within a second: \(known?.now ?? -1)")
            expect(last.loudness.map { abs($0 + 25) < 4 } == true, "it knows how loud the user is: \(last.loudness ?? 0)")
        }
    }
    do {    // A short command with a television on.
        for seed in 1...4 as ClosedRange<UInt64> {
            var sound = MadeUpSound(seconds: 4, seed: seed)
            sound.talk(at: 0, for: 4, level: -42)
            sound.talk(at: 1.2, for: 0.6, level: -22)
            let last = sound.heard().last!.voice
            expect(covers(last.leftOut, 0.5) && covers(last.leftOut, 3) && !covers(last.leftOut, 1.3) && !covers(last.leftOut, 1.7), "only the command stays: \(text(last.leftOut))")
        }
    }
    do {    // “Mute”, a while after “Hey Wingsuit”, with a television on that isn't far softer.
        for seed in 1...6 as ClosedRange<UInt64> {
            var sound = MadeUpSound(seconds: 7, seed: seed)
            sound.talk(at: 0, for: 7, level: -37)
            sound.talk(at: 2, for: 0.9, level: -25)
            sound.talk(at: 4, for: 0.3, level: -25)
            let last = sound.heard().last!.voice
            expect(!covers(last.leftOut, 2.4) && !covers(last.leftOut, 4.05) && !covers(last.leftOut, 4.25), "a single short word as loud as the others stays in: \(text(last.leftOut))")
            expect(last.lastHeard.map { abs($0 - 4.3) < 0.2 } == true, "they were last heard then: \(last.lastHeard ?? -1)")
        }
    }
    do {    // Somebody about as loud as the user stays in, and so does what is said only once.
        var sound = MadeUpSound(seconds: 9)
        sound.talk(at: 1, for: 1.5, level: -25)
        sound.talk(at: 3, for: 1.5, level: -28)
        sound.talk(at: 5, for: 1.5, level: -26)
        expect(sound.heard().allSatisfy { $0.voice.leftOut.isEmpty }, "in doubt all stays in")
        var once = MadeUpSound(seconds: 9)
        once.talk(at: 1, for: 1.5, level: -25)
        once.talk(at: 3.5, for: 0.6, level: -36)
        once.talk(at: 5, for: 1.5, level: -26)
        expect(once.heard().last!.voice.leftOut.isEmpty, "a soft word said once stays in")
    }
    do {    // Whoever talks for long gets louder and softer: that costs them no sentence, also with somebody else there.
        for seed in 1...2 as ClosedRange<UInt64> {
            var sound = MadeUpSound(seconds: 24, seed: seed)
            sound.talk(at: 0, for: 24, level: -44)
            for (start, level) in [(1.0, -26.0), (4.5, -28), (8, -24), (11.5, -33), (15, -20), (18.5, -27)] { sound.talk(at: start, for: 2.5, level: level) }
            let last = sound.heard().last!.voice
            for start in [1.0, 4.5, 8, 11.5, 15, 18.5] { expect(!covers(last.leftOut, start + 0.3) && !covers(last.leftOut, start + 1.2) && !covers(last.leftOut, start + 2.4), "the sentence at \(start) stays: \(text(last.leftOut))") }
            expect(covers(last.leftOut, 23), "and the other voice is still left out: \(text(last.leftOut))")
        }
    }
    do {    // Noise is nobody.
        var sound = MadeUpSound(seconds: 7)
        sound.fan(level: -40)
        sound.talk(at: 2, for: 1.8, level: -26)
        expect(sound.heard().allSatisfy { $0.voice.leftOut.isEmpty }, "a fan is nobody else")
        var louder = MadeUpSound(seconds: 8)
        louder.fan(level: -30)
        louder.talk(at: 0.6, for: 1.2, level: -16)
        louder.talk(at: 2, for: 1.5, level: -25)
        expect(!covers(louder.heard().last!.voice.leftOut, 2.6), "and a softer voice in it is the user's: \(text(louder.heard().last!.voice.leftOut))")
    }
    do {    // One loud sound that is no voice, while somebody who is alone talks in the hum of a fan: every word of theirs stays, and they are heard to the end.
        for (what, level) in [("a door", -12.0), ("a door", -18), ("a cough", -14), ("a dog", -14)] {
            for (when, time) in [("before the first word", 0.5), ("in the middle of a sentence", 2.4), ("between two", 3.1), ("after the last", 6.2)] {
                for usual in [nil, -34.0] {
                    var sound = MadeUpSound(seconds: 8, floor: -50)
                    sound.voice(at: 1.5, for: 1.5, level: -36)
                    sound.voice(at: 3.7, for: 2.1, level: -36)
                    switch what {
                    case "a dog": sound.dog(at: time, level: level)
                    case "a cough": sound.bang(at: time, for: 0.15, level: level); sound.bang(at: time + 0.28, for: 0.3, level: level)
                    default: sound.bang(at: time, level: level)
                    }
                    let all = sound.heard(usual: usual), last = all.last!.voice
                    let cut = all.first { one in stride(from: 1.55, to: min(one.now, 5.75), by: 0.1).contains { time in !(3.05...3.65).contains(time) && covers(one.voice.leftOut, time) } }
                    expect(cut == nil, "\(what) at \(level), \(when), costs nobody a word, usual \(usual ?? 0): at \(cut?.now ?? 0), \(text(cut?.voice.leftOut ?? []))")
                    expect(last.lastHeard.map { $0 > 5.6 } == true, "\(what), \(when): they talked until 5.8: \(last.lastHeard ?? -1)")
                }
            }
        }
    }
    do {    // The same with a television on: the user's words stay, and the television doesn't.
        for seed in 1...4 as ClosedRange<UInt64> {
            var sound = MadeUpSound(seconds: 9, seed: seed)
            sound.voice(at: 0, for: 9, level: -45, pitch: 210)
            sound.voice(at: 2, for: 1.6, level: -28)
            sound.voice(at: 4.4, for: 1.4, level: -29)
            sound.bang(at: seed % 2 == 0 ? 1.2 : 3.8, level: -10)
            let last = sound.heard().last!.voice
            expect([2.05, 2.8, 3.5, 4.45, 5.7].allSatisfy { !covers(last.leftOut, $0) } && [0.5, 7, 8.5].allSatisfy { covers(last.leftOut, $0) }, "a door isn't the closest voice: \(text(last.leftOut))")
            expect(last.loudness.map { abs($0 + 28) < 4 } == true && last.usualNow == last.loudness, "nor how loud the user is: \(last.loudness ?? 0)")
        }
        // Nobody is far louder than usual. Whoever is as loud as ever stays, and so does a shout.
        var dog = MadeUpSound(seconds: 7)
        dog.voice(at: 0, for: 7, level: -46, pitch: 210)
        dog.dog(at: 1, level: -8)
        dog.voice(at: 3, for: 1.8, level: -29)
        let known = dog.heard(usual: -29).last!.voice
        expect(!covers(known.leftOut, 3.1) && !covers(known.leftOut, 4.7) && covers(known.leftOut, 6) && !covers(known.leftOut, 1.1), "a dog, where it is known how loud the user is: \(text(known.leftOut))")
        expect(known.usualNow == nil, "from which nothing is learnt: \(known.usualNow ?? 0)")
        // Somebody who has always been far away, and is at the Mac now, is as loud as they are.
        var closer = MadeUpSound(seconds: 4)
        closer.voice(at: 0.8, for: 2, level: -20)
        let now = closer.heard(usual: -40).last!.voice
        expect(now.loudness.map { abs($0 + 20) < 4 } == true && now.usualNow == now.loudness, "however soft they usually are: \(now.loudness ?? 0)")
        // A whisper has no tone, nor has a door: the loudest counts, as ever.
        var whisper = MadeUpSound(seconds: 6)
        whisper.talk(at: 0, for: 6, level: -52)
        whisper.talk(at: 2, for: 1.6, level: -34)
        let whispered = whisper.heard().last!.voice
        expect(!covers(whispered.leftOut, 2.1) && !covers(whispered.leftOut, 3.5) && covers(whispered.leftOut, 1) && covers(whispered.leftOut, 5), "whispers: \(text(whispered.leftOut))")
    }
    do {    // Somebody alone who leans back, or walks away, while a fan goes on.
        for (floor, soft) in [(-47.0, -36.0), (-46, -37), (-50, -39)] {
            var sound = MadeUpSound(seconds: 13, floor: floor)
            sound.voice(at: 0.8, for: 1.8, level: -20)
            for start in [3.4, 5.8, 8.2] { sound.voice(at: start, for: 1.6, level: soft) }
            let all = sound.heard()
            expect(all.allSatisfy { one in stride(from: 0.85, to: min(one.now, 9.75), by: 0.1).allSatisfy { !covers(one.voice.leftOut, $0) } }, "\(soft) in a noise of \(floor): all they say stays: \(text(all.last!.voice.leftOut))")
            expect(all.last!.voice.lastHeard.map { $0 > 9.6 } == true, "and they are heard to the end: \(all.last!.voice.lastHeard ?? -1)")
            expect(all.allSatisfy { one in !(3.9...9.7).contains(one.now) || one.voice.lastHeard.map { one.now - $0 < 2 } == true }, "within a moment")
        }
        // Hesitating softly at first is nothing else, as long as the room was quiet when it began.
        var hesitant = MadeUpSound(seconds: 9, floor: -50)
        hesitant.voice(at: 0.7, for: 1.2, level: -38)
        hesitant.voice(at: 2.6, for: 1.2, level: -38)
        hesitant.voice(at: 4.6, for: 2, level: -23)
        expect(hesitant.heard().allSatisfy { one in ![0.8, 1.7, 2.7, 3.6].contains { covers(one.voice.leftOut, $0) } }, "whoever begins softly isn't somebody else, either")
    }
    do {    // Whoever has said “Hey Wingsuit” counts, however far away they are: not a sentence that somebody else says at the Mac, nor a cup.
        for (other, floor, television) in [("a sentence", -52.0, nil as Double?), ("a cup", -52, nil), ("a dog", -52, nil), ("a sentence", -66, -50), ("a cup", -66, -50)] {
            for (at, madeOutAt) in [(5.95, 6.35), (5.95, 6.7), (6.9, 5.95), (6.9, 6.1), (9.4, 6.35), (9.4, 6.9)] {
                var sound = MadeUpSound(seconds: 13, floor: floor)
                if let television { sound.voice(at: 0, for: 13, level: television, pitch: 210) }
                sound.voice(at: 5, for: 0.8, level: -38)    // “Hey Wingsuit”
                sound.voice(at: 6.5, for: 1.4, level: -38)
                sound.voice(at: 8.3, for: 1.6, level: -39)
                switch other {
                case "a sentence": sound.voice(at: at, for: 1.2, level: -15, pitch: 170)
                case "a dog": sound.dog(at: at, level: -13)
                default: sound.bang(at: at, level: -12)
                }
                var isCalled = false, began: Double?
                let last = sound.heard { voice, now in if !isCalled, now >= madeOutAt { isCalled = true; began = voice.callBegan; voice.requestBegins() } }.last!.voice
                let words = Array(stride(from: 5.05, to: 5.8, by: 0.1)) + Array(stride(from: 6.55, to: 7.9, by: 0.1)) + Array(stride(from: 8.35, to: 9.9, by: 0.1)), cut = words.filter { covers(last.leftOut, $0) }
                expect(cut.isEmpty, "\(other) at \(at), television \(television ?? 0), made out at \(madeOutAt): nothing of the call nor the request is left out: \(text(last.leftOut))")
                expect(began.map { abs($0 - 5) < 0.3 } == true, "the call began at 5: \(began ?? -1)")
                if television != nil { expect(covers(last.leftOut, 3) && covers(last.leftOut, 12), "but the television is: \(text(last.leftOut))") }
                expect(last.lastHeard.map { $0 > 9.7 } == true, "and they were heard to the end: \(last.lastHeard ?? -1)")
            }
        }
        // Nearer to the Mac and louder afterwards, with a television on.
        var sound = MadeUpSound(seconds: 11)
        sound.voice(at: 0, for: 11, level: -48, pitch: 210)
        sound.voice(at: 5, for: 0.8, level: -38)
        sound.voice(at: 6.6, for: 1.8, level: -22)
        var isCalled = false
        let last = sound.heard { voice, now in if !isCalled, now >= 6.3 { isCalled = true; voice.requestBegins() } }.last!.voice
        expect(!covers(last.leftOut, 5.2) && !covers(last.leftOut, 5.7) && !covers(last.leftOut, 6.7) && covers(last.leftOut, 3) && covers(last.leftOut, 10), "the call stays in, too: \(text(last.leftOut))")
    }
    do {    // The user comes in after others. What was heard of these before is left out then, not sooner.
        var sound = MadeUpSound(seconds: 8)
        sound.talk(at: 0, for: 8, level: -40)
        sound.talk(at: 4, for: 2, level: -24)
        let all = sound.heard()
        expect(all.allSatisfy { $0.now >= 4 || $0.voice.leftOut.isEmpty }, "as long as only one voice is there it stays in")
        expect(all.allSatisfy { $0.now >= 4 || $0.voice.lastHeard == nil }, "but it isn't somebody near")
        expect(all.contains { $0.now < 5 && covers($0.voice.leftOut, 2) }, "within a second it is known to be somebody else's")
    }
    do {    // Near: loud, or louder than what was there first, or as loud as the user usually is.
        func isNear(_ level: Double, starts: Double, usual: Double? = nil) -> Bool {
            var sound = MadeUpSound(seconds: 5)
            sound.talk(at: starts, for: 3, level: level)
            return sound.heard(usual: usual).last!.voice.loudness != nil
        }
        expect(isNear(-26, starts: 0), "somebody loud is near, also from the first moment on")
        expect(isNear(-46, starts: 1), "somebody soft who wasn't there at first is near")
        expect(!isNear(-42, starts: 0), "what was there at first, and soft, isn't")
        expect(isNear(-42, starts: 0, usual: -41), "unless the user usually is that soft")
        // Talking before the microphone was on, a little softer than usual: nobody can be certain.
        for (level, usual, may) in [(-30.0, -25.0, true), (-40, -25, false), (-25, -25, true)] {
            var sound = MadeUpSound(seconds: 4)
            sound.talk(at: 0, for: 4, level: level)
            let last = sound.heard(usual: usual).last!.voice
            expect(last.mayBeNear == may && (last.loudness != nil) == (level == usual), "\(level) where \(usual) is usual: \(last.mayBeNear), \(last.loudness ?? 0)")
        }
        // A fan is nobody who was there first: whoever talks in it has come since.
        var sound = MadeUpSound(seconds: 6, floor: -46)
        sound.voice(at: 1, for: 1.4, level: -38)
        let inFan = sound.heard(usual: -27).last!.voice
        expect(inFan.loudness != nil && inFan.mayBeNear, "somebody soft in the noise of a fan is near: \(inFan.loudness ?? 0)")
        // Whoever talks from the first moment on can't be told from a television until they fall silent, which that doesn't.
        for (isTelevision, floor) in [(false, -62.0), (false, -48), (true, -62)] {
            var sound = MadeUpSound(seconds: 6, floor: floor)
            sound.voice(at: 0, for: isTelevision ? 6 : 1.5, level: -38)
            let all = sound.heard(usual: -26)
            expect(all.allSatisfy { !$0.voice.mayBeNear }, "nobody can tell at once")
            expect(all.allSatisfy { isTelevision || $0.now < 1.8 ? $0.voice.silentFor < 0.5 : abs($0.voice.silentFor - ($0.now - 1.5)) < 0.55 }, "\(isTelevision ? "a television goes on" : "but they stop"), noise \(floor): \(all.map { String(format: "%.1f", $0.voice.silentFor) })")
        }
        expect(MadeUpSound(seconds: 4).heard().allSatisfy { $0.voice.silentFor == 0 }, "where nobody has said anything, nobody has fallen silent")
        // One word, with a television on.
        for says in [true, false] {
            var sound = MadeUpSound(seconds: 4)
            sound.talk(at: 0, for: 4, level: -41)
            if says { sound.talk(at: 2, for: 0.3, level: -28) }
            expectEqual(sound.heard(usual: -26).last!.voice.mayBeNear, says)
        }
    }
    do {    // The start sound isn't what the room sounds like, and isn't anybody's voice.
        var sound = MadeUpSound(seconds: 7)
        sound.talk(at: 0.02, for: 0.3, level: -22)
        sound.talk(at: 0.6, for: 2, level: -42)
        sound.talk(at: 3, for: 2, level: -43)
        var voice = NearVoice(sampleRate: sound.rate)
        voice.take(sound.samples)
        expect(voice.loudness == nil, "without being told, nobody seems to be near: \(voice.loudness ?? 0)")
        voice = NearVoice(sampleRate: sound.rate)
        voice.ignoreOwnSound(for: 0.4)
        voice.take(sound.samples)
        expect(voice.loudness.map { abs($0 + 42) < 5 } == true && voice.leftOut.isEmpty, "a soft user after it is the main voice: \(voice.loudness ?? 0), \(text(voice.leftOut))")
        // Nor is it silence: a television that was on already is left out as soon as the user has said a word.
        sound = MadeUpSound(seconds: 2.4)
        sound.voice(at: 0, for: 2.4, level: -43, pitch: 210)
        sound.voice(at: 1.3, for: 0.9, level: -22)
        voice = NearVoice(sampleRate: sound.rate)
        voice.ignoreOwnSound(for: 0.4)
        voice.take(sound.samples)
        expect(covers(voice.leftOut, 0.2) && covers(voice.leftOut, 0.9) && !covers(voice.leftOut, 1.4) && !covers(voice.leftOut, 2.1), "that says nothing about the room: \(text(voice.leftOut))")
        // The user doesn't wait for the end of it, and a television is on.
        for begins in [0.55, 0.7] {
            sound = MadeUpSound(seconds: 5)
            sound.talk(at: 0, for: 5, level: -44)
            sound.talk(at: begins, for: 1.1, level: -24)
            voice = NearVoice(sampleRate: sound.rate)
            voice.take(Array(sound.samples[..<Int(0.5 * sound.rate)]))
            voice.ignoreOwnSound(for: 0.4)
            voice.take(Array(sound.samples[Int(0.5 * sound.rate)...]))
            expect(!covers(voice.leftOut, begins + 0.02) && !covers(voice.leftOut, 1.5) && covers(voice.leftOut, 0.2) && covers(voice.leftOut, 4), "their first word stays in: \(text(voice.leftOut))")
        }
    }
    do {    // Somebody softer than others who stop now and then isn't left out: they stand out from the quiet.
        var sound = MadeUpSound(seconds: 10)
        sound.talk(at: 0.3, for: 2, level: -24)
        sound.talk(at: 3.4, for: 2, level: -36)
        sound.talk(at: 6.5, for: 1, level: -24)
        let last = sound.heard().last!.voice
        expect(last.leftOut.isEmpty, "whoever isn't the loudest stays in, too: \(text(last.leftOut))")
    }
    do {    // Any microphone, and pieces of any length.
        for rate in [8000.0, 11_025, 16_000, 24_000, 44_100, 48_000, 96_000] {
            var sound = MadeUpSound(seconds: 6, rate: rate)
            sound.talk(at: 0, for: 6, level: -42)
            sound.talk(at: 2, for: 1.6, level: -24)
            let one = sound.heard().last!.voice.leftOut
            expect(one.count == 2 && covers(one, 1) && covers(one, 5) && !covers(one, 2.8), "at \(rate) samples a second: \(text(one))")
            for piece in [0.005, 0.0427, 0.256] {
                let other = sound.heard(piece: piece).last!.voice.leftOut
                expect(zip(one, other).allSatisfy { abs($0.lowerBound - $1.lowerBound) < 0.5 && abs($0.upperBound - $1.upperBound) < 0.15 } && one.count == other.count, "in pieces of \(piece) s: \(text(other)), not \(text(one))")
            }
        }
    }
    do {    // Nonsense does no harm.
        var voice = NearVoice(sampleRate: .nan)
        voice.take([])
        voice.take([Float](repeating: .nan, count: 60_000))
        voice.take([Float](repeating: .infinity, count: 48_000))
        voice.take([Float](repeating: .greatestFiniteMagnitude, count: 4_800) + [Float](repeating: -.greatestFiniteMagnitude, count: 4_800))
        voice.take([Float](repeating: 0, count: 480_000))
        expect(voice.leftOut.isEmpty && voice.lastHeard == nil, "nothing is heard in nonsense")
        var sound = MadeUpSound(seconds: 6)
        sound.talk(at: 2, for: 1.6, level: -24)
        for index in stride(from: 0, to: sound.samples.count, by: 997) { sound.samples[index] = .nan }
        expect(sound.heard().last!.voice.lastHeard.map { abs($0 - 3.6) < 0.3 } == true, "a voice is heard through it")
        var loud = MadeUpSound(seconds: 4)
        loud.talk(at: 0, for: 4, level: 20)
        expect(loud.heard().last!.voice.lastHeard != nil, "and louder than loud is loud")
    }
    do {    // What is left out is in order, without overlaps, and within what was heard; also with several voices at random.
        for seed in 10..<18 as Range<UInt64> {
            var sound = MadeUpSound(seconds: 12, seed: seed), dice = SystemRandomNumberGenerator()
            for _ in 0..<8 { sound.talk(at: Double.random(in: 0...11, using: &dice), for: Double.random(in: 0.2...3, using: &dice), level: Double.random(in: -52 ... -18, using: &dice)) }
            for (now, voice) in sound.heard() {
                let out = voice.leftOut
                expect(zip(out, out.dropFirst()).allSatisfy { $0.upperBound < $1.lowerBound } && out.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= now + 0.001 }, "in order at \(now): \(text(out))")
                expect(voice.lastHeard.map { $0 <= now + 0.03 && $0 > 0 } ?? true, "heard no later than now: \(voice.lastHeard ?? -1) at \(now)")
            }
        }
    }
    do {    // It ends somewhere: later sound stays in.
        var sound = MadeUpSound(seconds: 100, rate: 8000)
        sound.talk(at: 0, for: 100, level: -42)
        for start in stride(from: 1.0, to: 98, by: 4) { sound.talk(at: start, for: 1.8, level: -24) }
        let all = sound.heard(), last = all.last!.voice
        expect(covers(last.leftOut, 84) && !covers(last.leftOut, 92) && !covers(last.leftOut, 96), "nothing is judged after a minute and a half: \(text(Array(last.leftOut.suffix(2))))")
        expect(last.lastHeard == nil, "and nobody is said to have stopped")
    }

    section("What recognition hears again")
    /// Everything a recognition was given, in tenths of a second: “s” for sound, “-” for silence.
    func given(_ steps: [Rehearing.Step], _ before: String = "") -> String {
        var out = before
        func add(_ mark: String, _ from: Double, _ to: Double) {
            expect(abs(Double(out.count) - from * 10) < 0.6, "it goes on where it was: \(from) after \(out.count)")
            out += String(repeating: mark, count: max(0, Int((to * 10).rounded()) - out.count))
        }
        for step in steps {
            switch step {
            case .startOver: out = ""
            case .sound(let from, let to): add("s", from, to)
            case .silence(let from, let to): add("-", from, to)
            }
        }
        return out
    }
    do {
        var one = Rehearing(), got = ""
        for tenth in 1...30 { got = given(one.next(leftOut: [], loudness: nil, now: Double(tenth) / 10), got) }
        expectEqual(got, String(repeating: "s", count: 30), "with nobody else there, recognition hears it all at once")
        expectEqual(one.recognitions, 1)
        expectEqual(given(one.finish(leftOut: [], loudness: nil, now: 3), got), got, "and there is nothing more at the end")
    }
    do {    // A second of somebody else, then the user: they are heard, and what was before is not.
        var one = Rehearing(), got = "", tookOver: Double?
        for tenth in 1...30 {
            let now = Double(tenth) / 10, out: [ClosedRange<Double>] = tenth < 14 ? [] : [0...0.8]
            let steps = one.next(leftOut: out, loudness: nil, now: now)
            if steps.contains(.startOver) { tookOver = tookOver ?? now }
            got = given(steps, got)
        }
        expectEqual(got, String(repeating: "-", count: 8) + String(repeating: "s", count: 22), "the user's words, with silence before")
        expectEqual(one.recognitions, 2, "another recognition, once")
        expect(tookOver.map { $0 <= 1.65 } == true, "as soon as it was so twice in a row: \(tookOver ?? -1)")
    }
    do {    // What is left out just now is held back: when the user begins, their soft beginning is there, with no recognition anew.
        var one = Rehearing(), got = ""
        for tenth in 1...40 {
            let now = Double(tenth) / 10
            got = given(one.next(leftOut: tenth <= 5 ? [] : tenth <= 20 ? [0.4...now] : [0.4...1.7], loudness: nil, now: now), got)
            if tenth == 20 { expect(got.count <= 17, "a little is held back: \(got)") }
        }
        // What it had heard already is too little for another recognition.
        expectEqual(got, "sssss" + String(repeating: "-", count: 12) + String(repeating: "s", count: 23))
        expectEqual(one.recognitions, 1)
    }
    do {    // A judgement that comes and goes is no reason, but at the end the last one counts.
        var one = Rehearing(), got = ""
        for tenth in 1...20 { got = given(one.next(leftOut: tenth == 12 ? [0...0.9] : [], loudness: nil, now: Double(tenth) / 10), got) }
        expectEqual(one.recognitions, 1, "it was so for a moment only")
        got = given(one.finish(leftOut: [0...0.9], loudness: nil, now: 2), got)
        expectEqual(got, String(repeating: "-", count: 9) + String(repeating: "s", count: 11), "at the end it is heard as it should be")
        expectEqual(one.recognitions, 2)
    }
    do {    // Recognition was asked for its last word, and the user goes on: the next one hears it all, without what is left out.
        var one = Rehearing(), got = ""
        for tenth in 1...20 { got = given(one.next(leftOut: tenth > 9 ? [0...0.5] : [], loudness: nil, now: Double(tenth) / 10), got) }
        got = given(one.finish(leftOut: [0...0.5], loudness: nil, now: 2), got)
        one.tookOver(at: 2.5)
        got = given(one.next(leftOut: [0...0.5], loudness: nil, now: 2.6))
        expectEqual(got, String(repeating: "-", count: 5) + String(repeating: "s", count: 21))
        expectEqual(one.recognitions, 3)
    }
    do {    // The longer it listens, the more time each recognition has to catch up.
        var one = Rehearing(), tookOver: [Double] = []
        for tenth in 1...600 {
            let now = Double(tenth) / 10
            if one.next(leftOut: tenth / 3 % 2 == 0 ? [] : [0...0.5], loudness: nil, now: now).contains(.startOver) { tookOver.append(now) }
        }
        expect(zip(tookOver, tookOver.dropFirst()).allSatisfy { $1 - $0 >= $1 / Rehearing.faster - 0.01 }, "with a judgement that comes and goes: \(tookOver)")
        expect(tookOver.count > 5, "it still thinks again: \(tookOver.count)")
    }
    do {    // The user's words that were kept from recognition are heard after all.
        var one = Rehearing(), got = ""
        for tenth in 1...30 { got = given(one.next(leftOut: tenth > 5 && tenth < 22 ? [0.5...Double(tenth) / 10] : [], loudness: nil, now: Double(tenth) / 10), got) }
        expectEqual(got, String(repeating: "s", count: 30))
        expectEqual(one.recognitions, 2)
    }
    do {    // A soft voice is heard again louder, once it is known to be soft; one of the usual loudness is left as it is.
        func recognitions(isForCalls: Bool = false, _ loudness: @escaping (Double) -> Double?, until end: Double = 5) -> (one: Rehearing, tookOver: [Double]) {
            var one = Rehearing(isForCalls: isForCalls), tookOver: [Double] = []
            for tenth in 1...Int(end * 10) {
                let now = Double(tenth) / 10
                if one.next(leftOut: [], loudness: loudness(now), now: now).contains(.startOver) { tookOver.append(now) }
            }
            return (one, tookOver)
        }
        let usual = recognitions { $0 < 0.5 ? nil : $0 < 0.8 ? -45 : -27 }
        expect(usual.tookOver.isEmpty && usual.one.louder == 0, "a voice that only begins softly: \(usual.tookOver)")
        let soft = recognitions { $0 < 0.5 ? nil : $0 < 2 ? -44 : -41 }
        expect(soft.tookOver.count == 1 && soft.tookOver[0] < 1.65 && soft.one.louder == 24, "a whisper: \(soft.tookOver), \(soft.one.louder)")
        for common in [-41.0, -34, -28] { expect(recognitions({ $0 < 0.5 ? nil : common }).tookOver.isEmpty && Rehearing(usualLoudness: common).louder == 0, "no whisper: at \(common) dBFS, one recognition hears it as it is") }
        let called = recognitions(isForCalls: true) { $0 < 0.5 ? nil : -38 }
        expect(called.tookOver.count == 1 && called.one.louder == 18, "whoever calls from across the room is heard louder, though: \(called.tookOver), \(called.one.louder)")
        expect(recognitions(isForCalls: true) { $0 < 0.5 ? nil : -27 }.tookOver.isEmpty, "but not from the Mac")
        var always = Rehearing(usualLoudness: -45)
        expect(always.louder == 25 && !always.next(leftOut: [], loudness: -44, now: 3).contains(.startOver) && always.recognitions == 1, "whoever is always soft is louder from the start")
        let nobody = recognitions { _ in nil }
        expect(nobody.tookOver.isEmpty && nobody.one.louder == 0, "nobody near")
        let faint = recognitions { _ in -54 }
        expectEqual(faint.one.louder, Rehearing.mostLouder, "there is a limit")
        var short = recognitions({ $0 < 0.6 ? nil : -42 }, until: 1.2).one
        expectEqual(short.louder, 0, "a short whisper isn't known yet")
        expect(short.finish(leftOut: [], loudness: -42, now: 1.3).first == .startOver && short.louder == 22, "but when it ends, it is heard louder")
    }
    do {    // Both together, with a television all the while, and pieces of any length: few recognitions, and in the end the right sound.
        for piece in [0.1, 0.0427, 0.021, 0.256] {
            var sound = MadeUpSound(seconds: 9)
            sound.talk(at: 0, for: 9, level: -41)
            sound.talk(at: 2, for: 1.8, level: -24)
            sound.talk(at: 4.6, for: 1.4, level: -26)
            var one = Rehearing(), silent = 0.0, atSix = 0
            func note(_ steps: [Rehearing.Step]) {
                for step in steps {
                    if case .startOver = step { silent = 0 }
                    if case .silence(let from, let to) = step { silent += to - from }
                }
            }
            let all = sound.heard(piece: piece)
            for (now, voice) in all {
                note(one.next(leftOut: voice.leftOut, loudness: voice.loudness, now: now))
                if now < 6.5 { atSix = one.recognitions }
            }
            note(one.finish(leftOut: all.last!.voice.leftOut, loudness: all.last!.voice.loudness, now: all.last!.now))
            let wanted = all.last!.voice.leftOut.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            expect(abs(silent - wanted) < 0.15, "in pieces of \(piece) s: silence for \(silent) s, not \(wanted)")
            expect(one.recognitions <= 5 && one.recognitions - atSix <= 1, "in pieces of \(piece) s: \(one.recognitions) recognitions, \(atSix) before the end")
        }
    }
    do {    // Whatever is said, the last recognition ends up with what should be heard, and never again and again within a moment.
        var dice = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var one = Rehearing(), got = "", out: [ClosedRange<Double>] = [], tookOver: [Double] = []
            for tenth in 1...60 {
                let now = Double(tenth) / 10
                if Int.random(in: 0..<6, using: &dice) == 0 {
                    var edges = Set((0..<4).map { _ in Double(Int.random(in: 0...tenth, using: &dice)) / 10 }).sorted()
                    if edges.count % 2 == 1 { edges.removeLast() }
                    out = stride(from: 0, to: edges.count, by: 2).map { edges[$0]...edges[$0 + 1] }
                }
                let steps = one.next(leftOut: out, loudness: nil, now: now)
                if steps.contains(.startOver) { tookOver.append(now) }
                got = given(steps, got)
            }
            got = given(one.finish(leftOut: out, loudness: nil, now: 6), got)
            let wanted = (0..<60).map { tenth in out.contains { $0.lowerBound < Double(tenth) / 10 + 0.05 && $0.upperBound > Double(tenth) / 10 + 0.05 } ? "-" : "s" }.joined()
            // What is too little for another recognition may differ.
            expect(zip(got, wanted).filter { $0 == ("-", "s") }.count <= 1 && zip(got, wanted).filter { $0 == ("s", "-") }.count <= 3 && got.count == 60, "in the end it is as it should be:\n\(got)\n\(wanted)")
            expect(zip(tookOver, tookOver.dropFirst()).allSatisfy { $1 - $0 > Rehearing.apart - 0.01 }, "not again and again: \(tookOver)")
        }
    }
}
