import Foundation

// Unit tests for “Focus on the closest voice” around `NearVoice` itself: what recognition gets of the microphone's sound, when the user was last heard, and
// how the words of a recognition that hears it all once more take the place of those before.

func runFocusTests() {
    testFocusedSound()
    testOwnSoundAtFirst()
    testHearingItOnceMore()
    testWaitingForTheName()
    testSomebodyElseAtTheMac()
    testFocusOnThreads()
    testWhenTheUserWasHeard()
    testCatchingUp()
    testWordsHeardAnew()
    testNameThatIsGoneAgain()
    testUsualLoudness()
}

// MARK: - The sound recognition gets

/// A piece of made-up sound that knows where it is from.
private struct Bit {
    var samples: ArraySlice<Float>
    var start: Int { samples.startIndex }
    /// Silence in its place, or louder or fading.
    var isSilent = false, gain = SoundGain()
}

/// Plays made-up sound to a `FocusedRelay` as a microphone would, and notes what each recognition gets, as a listener starts them.
private final class Listener {
    let relay: FocusedRelay<Bit>
    let sound: MadeUpSound
    let piece: Double
    /// What each recognition was given, and when it was started.
    private(set) var given: [(at: Double, bits: [Bit])] = []
    private(set) var now = 0.0
    private(set) var report = NearReport()
    private var place = 0

    init(_ sound: MadeUpSound, piece: Double = 0.1, usual: Double? = nil, isWaiting: Bool = false, most: Double = .infinity) {
        self.sound = sound
        self.piece = piece
        let rate = sound.rate
        relay = FocusedRelay(cutting: SoundCutting(
            count: { $0.samples.count }, rate: { _ in rate }, hear: { piece, near in near.take(Array(piece.samples)) },
            part: { piece, range, gain in Bit(samples: piece.samples[(piece.start + range.lowerBound)..<(piece.start + range.upperBound)], gain: gain) },
            silence: { piece, range in Bit(samples: piece.samples[(piece.start + range.lowerBound)..<(piece.start + range.upperBound)], isSilent: true) },
            most: { _ in most }), usualLoudness: usual, isWaitingForName: isWaiting)
    }

    func start(from beginning: FocusedRelay<Bit>.Beginning = .all) {
        let number = given.count
        given.append((now, []))
        relay.send(to: { [unowned self] in given[number].bits.append($0) }, from: beginning)
    }

    /// Plays until a moment, and starts another recognition whenever one is needed.
    func play(until end: Double, _ look: (Listener) -> Void = { _ in }) {
        let size = max(1, Int(piece * sound.rate))
        while place < sound.samples.count, Double(min(sound.samples.count, place + size)) / sound.rate <= end + 0.0001 {
            let next = min(sound.samples.count, place + size), (report, needsAnother) = relay.take(Bit(samples: sound.samples[place..<next]))
            place = next
            now = Double(place) / sound.rate
            self.report = report
            if needsAnother {
                expect(relay.needsAnother, "it waits for that")
                start()
                expect(!relay.needsAnother)
            }
            look(self)
        }
    }

    /// Ends the recognition going on as a listener does; another if it has to be.
    func finish() {
        if !relay.finish() { start() }
        relay.stopSending()
    }

    private var last: [Bit] { given[given.count - 1].bits }
    /// Where in the microphone's sound the last recognition's begins, and where it ends; nil if a moment is missing or comes twice.
    var span: (from: Double, to: Double)? {
        guard let first = last.first, zip(last, last.dropFirst()).allSatisfy({ $0.samples.endIndex == $1.start }) else { return nil }
        return (Double(first.start) / sound.rate, Double(last[last.count - 1].samples.endIndex) / sound.rate)
    }
    func begins(at time: Double, within: Double = 0.01) -> Bool { span.map { abs($0.from - time) <= within } ?? false }
    /// Every piece came as the microphone delivered it.
    var isUntouched: Bool { span != nil && last.allSatisfy { !$0.isSilent && $0.gain == SoundGain() } }
    /// Whether the last recognition got sound, rather than silence, at a moment.
    func heard(_ time: Double) -> Bool { last.contains { !$0.isSilent && $0.samples.indices.contains(Int(time * sound.rate)) } }
    var louder: Double { last.map(\.gain.decibels).max() ?? 0 }
}

private func testFocusedSound() {
    section("What recognition gets: nobody else there")
    for piece in [0.1, 0.0427, 0.256] {
        var alone = MadeUpSound(seconds: 7)
        alone.talk(at: 0.8, for: 1.6, level: -25)
        alone.talk(at: 3, for: 1.4, level: -27)
        let one = Listener(alone, piece: piece)
        one.play(until: 0.5)
        one.start()
        one.play(until: 6) { one in
            expect(one.begins(at: 0) && one.span.map { abs($0.to - one.now) < 0.0001 } == true, "every piece goes on at once, those from before it was there, too")
        }
        expect(one.given.count == 1 && one.isUntouched, "as the microphone hears it")
        expect(!one.report.othersAreThere && one.report.loudness.map { abs($0 + 25) < 4 } == true, "nobody else is there: \(one.report)")
        expect(one.relay.finish(), "and at the end nothing is missing")
        expectEqual(one.given.count, 1)
    }

    section("What recognition gets: a television on")
    for (index, piece) in [0.1, 0.1, 0.0427, 0.256, 0.02].enumerated() {
        var sound = MadeUpSound(seconds: 9, seed: UInt64(index + 1))
        sound.talk(at: 0, for: 9, level: -41)
        sound.talk(at: 2, for: 1.8, level: -24)
        sound.talk(at: 4.6, for: 1.4, level: -26)
        let one = Listener(sound, piece: piece)
        one.start()
        one.play(until: 1.9)
        expect(one.given.count == 1 && one.heard(1), "until somebody closer talks, it is heard")
        one.play(until: 4.2)
        expect(one.given.count >= 2 && one.given[1].at < 3.3, "another takes over soon after they begin: \(one.given.map(\.at))")
        expect(one.begins(at: 0), "it hears every moment once, or silence in its place")
        expect(!one.heard(0.5) && !one.heard(1.4) && one.heard(2.3) && one.heard(3.4), "without the television, and with all the user said")
        one.play(until: 8.5)
        expect(one.report.othersAreThere && one.report.isSomebodyElse, "others are known to be there, and only they can be heard now")
        expect(one.report.heardAgo.map { abs($0 - 2.5) < 0.35 } == true && one.report.keptAgo.map { abs($0 - 2.5) < 0.35 } == true, "the user was last heard at 6: \(one.report)")
        one.finish()
        expect(one.begins(at: 0) && !one.heard(7) && !one.heard(8.4) && one.heard(5) && one.heard(5.8), "to the end")
        expect(one.given.count <= 5, "with few recognitions: \(one.given.count)")
        let summary = one.relay.summary
        expect(summary.recognitions == one.given.count && summary.leftOut > 4 && summary.leftOut < 6.5, "which it can tell: \(summary)")
    }

    section("What recognition gets: a soft voice")
    var soft = MadeUpSound(seconds: 6, floor: -74)
    soft.talk(at: 0.8, for: 3, level: -46)
    var one = Listener(soft)
    one.start()
    one.play(until: 5)
    expect(one.given.count == 2 && one.relay.heardNow.map { $0.loudness < -42 } == true, "another hears it louder: \(one.given.map(\.at)), \(one.relay.heardNow?.loudness ?? 0)")
    expect(one.begins(at: 0) && one.louder >= Rehearing.leastLouder && one.louder <= Rehearing.mostLouder, "by \(one.louder) dB, from the start")
    one = Listener(soft, usual: -42)
    one.start()
    one.play(until: 5)
    expect(one.given.count == 1 && one.louder == 22, "whoever is always soft is louder from the first word on: \(one.louder)")
    // Across the room, whoever talks after the shortcut is heard as the microphone does. Whoever has called Wingsuit is heard louder, each time.
    var far = MadeUpSound(seconds: 15, floor: -66)
    for start in [1.0, 8] { far.voice(at: start, for: 0.9, level: -38); far.voice(at: start + 1.4, for: 2.4, level: -38) }
    one = Listener(far)
    one.start()
    one.play(until: 5)
    one.finish()
    expect(one.given.count == 1 && one.louder == 0, "no louder by \(one.louder) dB, \(one.given.map(\.at))")
    one = Listener(far, isWaiting: true)
    for start in [1.0, 8] {
        one.play(until: start + 0.2)
        one.start(from: .last(WakeGate.soundBefore))
        one.play(until: start + 1.1)
        one.relay.requestBegins()
        one.play(until: start + 4.5)
        one.finish()
        expect(one.louder > 12 && one.louder < 22 && one.begins(at: start - NearVoice.before, within: 0.3), "called at \(start): louder by \(one.louder) dB, from \(one.span?.from ?? -1) on")
        one.relay.waitForName()
    }
    // “Hey” is only written once the user has gone on after a pause: the name, and what was asked before the pause, are heard again all the same.
    for beganWithIt in [false, true] {
        var late = MadeUpSound(seconds: 9, floor: -66)
        late.voice(at: 1, for: 0.9, level: -38); late.voice(at: 1.95, for: 1.1, level: -38); late.voice(at: 4.4, for: 1.4, level: -38)
        one = Listener(late, isWaiting: true)
        one.play(until: 1.2)
        one.start(from: .last(WakeGate.soundBefore))
        one.play(until: 5.2)
        one.relay.requestBegins(beganWithIt: beganWithIt)
        one.play(until: 6.4)
        one.finish()
        expect(one.louder > 12 && (beganWithIt ? (one.span?.from ?? 9) <= 1 : one.begins(at: 4.4 - NearVoice.before, within: 0.3)), "called late, \(beganWithIt): from \(one.span?.from ?? -1) on")
    }
    // Somebody whose usual loudness is just where it begins to matter: a little more or less is no reason to hear it all again.
    for (usual, now) in [(-42.5, -41.0), (-41.5, -41.0), (-49, -42), (-44, -34), (-34, -26)] {
        var rehearing = Rehearing(usualLoudness: usual)
        for tenth in 1...50 { expect(!rehearing.next(leftOut: [], loudness: now + (tenth % 20 < 10 ? 0.4 : -0.4), now: Double(tenth) / 10).contains(.startOver), "usually \(usual), now \(now)") }
        expect(!rehearing.finish(leftOut: [], loudness: now, now: 5).contains(.startOver))
    }
    var loud = Rehearing(usualLoudness: -44)
    expect(loud.finish(leftOut: [], loudness: -18, now: 3).first == .startOver && loud.louder == 0, "but somebody who is much louder than usual is heard as they are")
}

private func testOwnSoundAtFirst() {
    section("The start sound, before the microphone has delivered anything")
    // It plays as soon as the microphone is on. The user is softer than usual, as across the room.
    for (usual, isTold) in [(-27.0, true), (-27, false)] {
        var sound = MadeUpSound(seconds: 5, floor: -62)
        sound.voice(at: 0.05, for: 0.2, level: -38, pitch: 480)
        sound.voice(at: 1, for: 1.4, level: -39)
        let one = Listener(sound, usual: usual)
        one.start()
        if isTold { one.relay.ignoreOwnSound(for: 0.3) }
        one.play(until: 2.6)
        expect(one.report.mayBeNear == isTold && (one.report.loudness != nil) == isTold, "\(isTold ? "told of it, nobody takes it for the room, and the user is there" : "that is what makes the difference"): \(one.report)")
    }
}

private func testSomebodyElseAtTheMac() {
    section("“Hey Wingsuit” from across the room, and somebody at the Mac")
    for (what, television) in [("a sentence", nil as Double?), ("a sentence", -51), ("a cup", nil), ("a cup", -51)] {
        var sound = MadeUpSound(seconds: 13, floor: television == nil ? -52 : -66)
        if let television { sound.voice(at: 0, for: 13, level: television, pitch: 210) }
        sound.voice(at: 5, for: 0.8, level: -38)    // “Hey Wingsuit”
        sound.voice(at: 6.4, for: 1.4, level: -38)
        sound.voice(at: 8.6, for: 1.2, level: -38)
        if what == "a cup" { sound.bang(at: 6, level: -13) } else { sound.voice(at: 6, for: 1.3, level: -15, pitch: 170) }
        let one = Listener(sound, isWaiting: true)
        one.play(until: 5.1)
        one.start(from: .last(WakeGate.soundBefore))
        one.play(until: 6.3)
        one.relay.requestBegins()
        one.start()
        expect(one.heard(5.2) && one.heard(5.7), "\(what): whoever hears it again hears the call")
        one.play(until: 12)
        one.finish()
        one.start()
        expect(one.begins(at: 4.75, within: 0.3), "\(what), television \(television ?? 0): from the call on: \(one.span?.from ?? -1)")
        expect([5.1, 5.7, 6.5, 7.7, 8.7, 9.7].allSatisfy(one.heard), "and all that was asked: \([5.1, 5.7, 6.5, 7.7, 8.7, 9.7].map(one.heard))")
        expect(television == nil || !one.heard(11), "without the television")
        expect(one.report.heardAgo.map { abs($0 - 2.2) < 0.5 } == true, "whoever called was last heard at 9.8: \(one.report)")
    }
}

private func testHearingItOnceMore() {
    section("Asked for its last word, and going on after that")
    var sound = MadeUpSound(seconds: 12)
    sound.talk(at: 0, for: 12, level: -42)
    sound.talk(at: 1.2, for: 0.8, level: -22)
    sound.talk(at: 4, for: 1.5, level: -23)
    let one = Listener(sound)
    one.start()
    one.play(until: 2.5)
    one.finish()
    let asked = one.given.count
    expect(one.heard(1.5) && !one.heard(0.4), "it says its last word on the command alone")
    one.play(until: 3.4)
    expectEqual(one.given.count, asked, "after that, sound is only kept")
    expect(one.span.map { abs($0.to - 2.5) < 0.0001 } == true, "and nobody gets it")
    one.start()
    expect(one.begins(at: 0) && one.heard(1.5) && !one.heard(3), "the next one hears it all again")
    one.play(until: 6)
    expect(one.begins(at: 0) && one.heard(4.3) && one.heard(5.3), "and goes on")
    one.finish()

    // Only what was kept, for a sentence that is too long to hear again.
    one.play(until: 7)
    one.start(from: .sinceStopped(before: 0.2))
    expect(one.begins(at: 5.8), "what came since it was asked, and a moment before: \(one.span?.from ?? -1)")
    one.play(until: 8)
    expect(one.begins(at: 5.8))

    section("Until another has caught up, no other takes over")
    var early = MadeUpSound(seconds: 6)
    early.talk(at: 0, for: 6, level: -42)
    early.talk(at: 1.2, for: 1.6, level: -23)
    let busy = Listener(early)
    busy.start()
    busy.relay.catchesUp(true)
    busy.play(until: 3)
    expectEqual(busy.given.count, 1, "the one that is there has yet to say what it hears")
    busy.relay.catchesUp(false)
    busy.play(until: 3.3)
    expect(busy.given.count == 2 && busy.begins(at: 0) && !busy.heard(0.5), "then the next one hears it all as it is known by then")
    busy.relay.catchesUp(true)
    busy.play(until: 5)
    let before = busy.given.count
    busy.finish()
    expect(busy.given.count - before <= 1 && !busy.heard(4.5) && busy.heard(2) && busy.begins(at: 0), "at the end, the last word is right in any case")

    section("When it is over and done with")
    one.relay.forgetRecent()
    one.start()
    one.play(until: 9)
    expect(one.begins(at: 8), "nobody hears again what was said until then: \(one.span?.from ?? -1)")
    one.relay.forgetRecent(keeping: 0.3)
    one.start(from: .last(5))
    one.play(until: 10)
    expect(one.begins(at: 8.7), "nor more than a moment of it: \(one.span?.from ?? -1)")

    section("A voice that says nothing")
    // Somebody drops a pan, and talks with a television on, much softer than that.
    var pan = MadeUpSound(seconds: 8)
    pan.talk(at: 0, for: 8, level: -44)
    pan.talk(at: 0.8, for: 0.7, level: -8)
    pan.talk(at: 2.2, for: 2, level: -37)
    let given = Listener(pan)
    given.start()
    given.play(until: 6)
    expect(!given.heard(3), "it takes that for the voice, and what is said for somebody else's")
    given.relay.giveUp()
    given.start()
    given.play(until: 7)
    expect(given.begins(at: 0) && given.heard(0.3) && given.heard(3) && given.heard(6.8), "once it gives up, all is as the microphone hears it")
    expect(given.report == NearReport() && given.relay.heardNow == nil, "and it says nothing about anybody: \(given.report)")
    expect(given.relay.finish())

    section("More than can be kept")
    let long = Listener(sound, most: 3)
    long.start()
    long.play(until: 9)
    expect(!long.relay.canHearAgain, "the beginning isn't there any more")
    let recognitions = long.given.count
    expect(long.relay.finish() && long.given.count == recognitions, "so the one that is there goes on, whatever comes")
    long.relay.stopSending()
    long.play(until: 10)
    long.start(from: .sinceStopped(before: 0.2))
    expect(long.begins(at: 8.8), "and the next goes on from there: \(long.span?.from ?? -1)")
}

private func testWaitingForTheName() {
    section("Waiting for “Hey Wingsuit” with a television on")
    for (index, softer) in [13.0, 15, 18, 24].enumerated() {
        var sound = MadeUpSound(seconds: 24, seed: UInt64(index + 3))
        sound.talk(at: 0, for: 24, level: -24 - softer)
        sound.talk(at: 14, for: 0.9, level: -24)
        sound.talk(at: 15.2, for: 1.2, level: -25)
        let one = Listener(sound, isWaiting: true)
        one.play(until: 0.5)
        one.start(from: .last(WakeGate.soundBefore))
        one.play(until: 14)
        expectEqual(one.given.count, 1, "a television is no reason to begin again")
        one.play(until: 16)
        expect(one.given.count >= 2 && one.given[1].at > 14.3 && one.given[1].at < 15.4, "somebody closer is, within a second or so, \(softer) dB: \(one.given.map(\.at))")
        expect(one.begins(at: 13.75, within: 0.26), "recognition begins with their first word: \(one.span?.from ?? -1)")
        expect(one.relay.talkHasBeginning, "and that is known to be one")
        // It is a request now, and goes on as one.
        one.relay.requestBegins()
        one.play(until: 20)
        expect(one.begins(at: 13.75, within: 0.26) && one.heard(14.4) && one.heard(15.8) && !one.heard(18), "what follows is heard, and the television isn't, \(softer) dB: \(one.given.map(\.at)), \(one.span?.from ?? -1), \([14.4, 15.8, 18].map(one.heard)), \(one.report)")
        expect(one.report.heardAgo.map { abs($0 - 3.6) < 0.35 } == true, "they were last heard at 16.4: \(one.report)")
        expect(one.relay.canHearAgain && one.relay.canHearAgainQuickly && one.relay.secondsToHearAgain < 6.6, "all of it could be heard again")
        one.finish()
        one.start()
        expect(one.begins(at: 13.75, within: 0.26), "with the name, but nothing from before: \(one.span?.from ?? -1)")
        // It is over: nothing of it is heard again.
        one.relay.waitForName()
        one.play(until: 21)
        one.start(from: .last(WakeGate.soundBefore))
        expect(one.begins(at: 20), "after the request, the next begins with what came since: \(one.span?.from ?? -1)")
        one.play(until: 24)
        expect(one.relay.secondsToHearAgain < 4.1)
    }

    section("Called again, after nobody came")
    var twice = MadeUpSound(seconds: 24)
    twice.talk(at: 0, for: 24, level: -44)
    twice.talk(at: 14, for: 1.6, level: -23)    // “Hey Wingsuit, next song”
    twice.talk(at: 17.2, for: 0.9, level: -23)    // “Hey Wingsuit”
    let called = Listener(twice, isWaiting: true)
    called.play(until: 0.5)
    called.start(from: .last(WakeGate.soundBefore))
    called.play(until: 18.4)
    called.relay.requestBegins()
    called.play(until: 19)
    called.finish()
    called.start()
    expect(called.begins(at: 16.95, within: 0.2), "only what was said since the last pause belongs to it: \(called.span?.from ?? -1)")
    // “Hey”, a pause, “Wingsuit”: the pause isn't one before it.
    var slow = MadeUpSound(seconds: 12)
    slow.talk(at: 4, for: 0.3, level: -23)
    slow.talk(at: 5, for: 0.6, level: -23)
    let hesitant = Listener(slow, isWaiting: true)
    hesitant.play(until: 4.2)
    hesitant.start(from: .last(WakeGate.soundBefore))
    hesitant.play(until: 5.9)
    hesitant.relay.requestBegins()
    hesitant.start()
    expect(hesitant.begins(at: 3.75, within: 0.2), "all of the name is heard again: \(hesitant.span?.from ?? -1)")

    section("Waiting in a quiet room")
    var quiet = MadeUpSound(seconds: 40)
    quiet.talk(at: 3, for: 2, level: -26)
    quiet.talk(at: 5.8, for: 2, level: -30)
    quiet.talk(at: 30, for: 0.9, level: -44)
    let one = Listener(quiet, isWaiting: true)
    one.play(until: 3.2)
    one.start(from: .last(WakeGate.soundBefore))
    expect(one.begins(at: 1.7), "as without it, recognition hears the last moments first: \(one.span?.from ?? -1)")
    one.play(until: 32)
    expect(one.given.count == 1 && one.begins(at: 1.7), "and every moment as the microphone hears it, also of somebody across the room: \(one.given.map(\.at))")
    expect(one.heard(30.3) && one.heard(6) && one.heard(20))
    one.relay.requestBegins()
    expect(one.report.loudness == nil || !one.report.othersAreThere)
    expect(one.relay.secondsToHearAgain < 3, "“Hey Wingsuit” is all there is to hear again: \(one.relay.secondsToHearAgain)")
    one.play(until: 33)
    expect(one.report.loudness.map { abs($0 + 44) < 5 } == true, "whoever has called counts, however softly: \(one.report.loudness ?? 0)")

    section("Waiting for long")
    // An hour of sound, without making it up.
    let day = Listener(MadeUpSound(seconds: 1, rate: 1000), isWaiting: true)
    for _ in 0..<360 { _ = day.relay.take(Bit(samples: [Float](repeating: 0.0001, count: 10_000)[...])) }
    var call = MadeUpSound(seconds: 14, rate: 1000)
    call.talk(at: 0, for: 14, level: -40)
    call.talk(at: 12, for: 1.2, level: -22)
    var got = 0, another: Double?
    day.relay.send(to: { got += $0.samples.count }, from: .last(1.5))
    for start in stride(from: 0, to: call.samples.count, by: 100) {
        if day.relay.take(Bit(samples: call.samples[start..<start + 100])).needsAnother {
            another = Double(start + 100) / 1000
            got = 0
            day.relay.send(to: { got += $0.samples.count })
        }
    }
    expect(another.map { $0 > 12.4 && $0 < 13.6 } == true && got < 2400, "however long it has waited, it is as quick: \(another ?? -1), \(got) ms")
}

private func testFocusOnThreads() {
    section("While the microphone goes on")
    // Whoever takes over gets every moment once, in order, whatever the listener does meanwhile.
    let rate = 1000.0
    let relay = FocusedRelay<[Float]>(cutting: SoundCutting(count: { $0.count }, rate: { _ in rate }, hear: { _, _ in }, part: { piece, range, _ in Array(piece[range]) },
                                                            silence: { [Float](repeating: 0, count: $1.count) }))
    let given = SharedValue([[Float]]()), pieces = 4_000, finished = DispatchSemaphore(value: 0)
    func start() {
        let number = given.withValue { $0.append([]); return $0.count - 1 }
        relay.send(to: { piece in given.withValue { $0[number] += piece } })
    }
    start()
    Thread.detachNewThread {
        for piece in 0..<pieces {
            _ = relay.take((0..<10).map { Float(piece * 10 + $0 + 1) })
            if piece % 50 == 0 { usleep(300) }
        }
        finished.signal()
    }
    while finished.wait(timeout: .now() + .microseconds(400)) == .timedOut {
        relay.stopSending()
        usleep(100)
        start()
    }
    let all = given.withValue { $0 }
    expect(all.count > 1 && all.allSatisfy { one in zip(one, one.dropFirst()).allSatisfy { $1 == $0 + 1 } }, "\(all.count) recognitions, each in order and without a gap")
    expect(all.allSatisfy { $0.first == nil || $0.first == 1 }, "and from the first moment on")
    expectEqual(all.last?.count, pieces * 10)
}

// MARK: - When the user was heard

private func testWhenTheUserWasHeard() {
    section("When the user was last heard, with others there")
    var activity = VoiceActivity()
    activity.hear(-60, at: 0)
    func near(_ heardAgo: Double?, kept: Double? = nil, others: Bool = true, isElse: Bool = true, loudness: Double? = -25) -> NearReport {
        NearReport(othersAreThere: others, heardAgo: heardAgo, keptAgo: kept ?? heardAgo, isSomebodyElse: isElse, loudness: loudness, mayBeNear: loudness != nil)
    }
    for tenth in 1...10 { activity.hear(-25, voicedFor: 0.1, near: near(0, others: false, isElse: false), at: Double(tenth) / 10) }
    expect(activity.lastVoiceAt == 1 && activity.voiceEndedAt == 1 && activity.voicedSince != nil, "as long as nobody else is there, any voice is the user's")
    // A television goes on, and is known to be one a second later.
    for tenth in 11...20 { activity.hear(-35, voicedFor: 0.3, near: near(0, others: false, isElse: false), at: Double(tenth) / 10) }
    expectEqual(activity.lastVoiceAt, 2)
    activity.hear(-35, voicedFor: 0.6, near: near(1.08, kept: 1.08), at: 2.1)
    expect(activity.lastVoiceAt.map { abs($0 - 1.02) < 0.001 } == true && activity.voiceEndedAt.map { abs($0 - 1.02) < 0.001 } == true && activity.lastUserSoundAt.map { abs($0 - 1.02) < 0.001 } == true,
           "from then on, the user was last heard when they were")
    expect(activity.voicedSince == nil && activity.lastFillerAt == nil, "and what goes on now is no “umm” of theirs")
    expect(activity.lastSpeechAt == 2.1 && activity.lastUserSpeechAt.map { abs($0 - 1.02) < 0.001 } == true, "though there is speech")
    expectEqual(activity.whenSaid(2.05), 2.05, "at first, nobody relies on that")
    for tenth in 22...26 { activity.hear(-35, voicedFor: 0.6, near: near(Double(tenth) / 10 - 1.02), at: Double(tenth) / 10) }
    expect(abs(activity.whenSaid(2.55) - 2.02) < 0.001 && activity.whenSaid(1.4) == 1.4, "words that come in much later aren't theirs")
    // It is learnt bit by bit: first the last part of it was somebody else's, then all of it.
    var bitByBit = activity
    for (tenth, kept) in [(27, 2.7), (28, 2.2), (29, 1.7), (30, 1.02)] { bitByBit.hear(-35, voicedFor: 0.6, near: near(Double(tenth) / 10 - 1.02, kept: Double(tenth) / 10 - kept), at: Double(tenth) / 10) }
    expect(abs(bitByBit.whenSaid(9) - 3.7) < 0.001, "until that is over, it is as if they had been heard: \(bitByBit.whenSaid(9))")
    for tenth in 31...34 { bitByBit.hear(-35, voicedFor: 0.6, near: near(Double(tenth) / 10 - 1.02), at: Double(tenth) / 10) }
    expect(abs(bitByBit.whenSaid(9) - 2.02) < 0.001, "\(bitByBit.whenSaid(9))")
    // Somebody who can't be told from the user.
    activity.hear(-29, voicedFor: 0.1, near: near(1.68, kept: 0.05, isElse: false), at: 2.7)
    expect(activity.lastUserSoundAt.map { abs($0 - 2.65) < 0.001 } == true && activity.lastVoiceAt.map { abs($0 - 1.02) < 0.001 } == true && activity.whenSaid(3.4) == 3.4, "whose words stay in counts as sound")
    // An “umm” of the user's, and then the television.
    activity = VoiceActivity()
    activity.hear(-60, near: near(nil, others: false, loudness: nil), at: 0)
    activity.hear(-25, voicedFor: 0.6, near: near(0), at: 1)
    activity.hear(-25, voicedFor: 0.7, near: near(0), at: 1.1)
    for tenth in 12...30 { activity.hear(-38, voicedFor: 0.9, near: near(Double(tenth) / 10 - 1.1), at: Double(tenth) / 10) }
    expect(activity.lastFillerAt.map { $0 >= 1.1 && $0 <= 1.2 } == true, "an “umm” is told from the hum of a television that comes after it: \(activity.lastFillerAt ?? -1)")
    activity = VoiceActivity()
    activity.hear(-60, near: near(nil, others: false, loudness: nil), at: 0)
    activity.hear(-25, voicedFor: 0.2, near: near(0), at: 1)
    activity.hear(-33, voicedFor: 0.6, near: near(0.8, kept: 0), at: 1.8)
    expectEqual(activity.lastFillerAt, 1.8, "a soft “umm” that may be the user's counts")
    // Nobody near: only a television.
    activity = VoiceActivity()
    activity.hear(-60, near: near(nil, others: false, loudness: nil), at: 0)
    activity.hear(-40, voicedFor: 0.2, near: near(nil, others: false, loudness: nil), at: 1)
    expect(activity.lastSpeechAt == 1 && activity.lastUserSpeechAt == nil && activity.lastVoiceAt == 1, "nobody near has said anything, but all else is as without telling voices apart")
    activity.hear(-40, voicedFor: 0.2, at: 1.1)
    expectEqual(activity.lastUserSpeechAt, 1.1, "with nobody telling them apart, it is as before")

    section("Words that another recognition writes anew")
    activity = VoiceActivity()
    expectEqual(activity.whenHeardAnew(before: 3, now: 9), 9, "where nobody knows when anything was said, they are new")
    activity.hear(-60, at: 0)
    activity.hear(-36, voicedFor: 0.1, at: 5)
    expect(activity.whenHeardAnew(before: 5.2, now: 6.4) == 5.2 && activity.whenHeardAnew(before: 5.9, now: 6.4) == 5.9, "the quiet after them goes on, as nobody has said anything since")
    expect(abs(activity.whenHeardAnew(before: 4.6, now: 6.4) - 5.3) < 0.001 && abs(activity.whenHeardAnew(before: nil, now: 6.4) - 5.3) < 0.001, "but words since then count as words do")
    expect(activity.whenHeardAnew(before: 4, now: 5.1) == 5.1, "while somebody talks, it begins anew")

    section("What shows that somebody is heard")
    activity = VoiceActivity()
    for tenth in 0...20 { activity.hear(-46 + Double(tenth % 3), at: Double(tenth) / 10) }
    expect(activity.standsOut(-44) == 0 && activity.standsOut(-43.5) < 0.1, "not a fan")
    expect(activity.standsOut(-38) > 0.9 && activity.standsOut(-20) == 1, "but a soft voice in its noise")
    expect(activity.standsOut(-57) == 0 && VoiceActivity().standsOut(-20) == 0 && activity.standsOut(.nan) == 0, "and nothing that can hardly be heard, nor nonsense")

    section("While Wingsuit's own sound plays, with others there")
    activity = VoiceActivity()
    activity.hear(-60, at: 0)
    activity.hear(-25, voicedFor: 0.1, near: near(0, isElse: false), at: 1)
    activity.ignore(until: 1.35)
    activity.hear(-25, voicedFor: 0.1, near: near(0.1, isElse: false), at: 1.1)
    expectEqual(activity.voiceEndedAt, 1.35, "whoever talked when it began is taken to talk until it is over")
    activity.hear(-38, voicedFor: 0.1, near: near(0.5), at: 1.5)
    expectEqual(activity.voiceEndedAt, 1.35)
    activity.hear(-25, voicedFor: 0.1, near: near(0, isElse: false), at: 1.7)
    expectEqual(activity.voiceEndedAt, 1.7)
    activity.ignore(until: 3.3)
    activity.hear(-38, voicedFor: 0.1, near: near(1.8), at: 3.5)
    expectEqual(activity.voiceEndedAt, 3.3)
    activity = VoiceActivity()
    activity.hear(-60, at: 0)
    activity.hear(-38, voicedFor: 0.1, near: near(1), at: 2)
    activity.ignore(until: 2.3)
    activity.hear(-38, voicedFor: 0.1, near: near(1.4), at: 2.4)
    expect(activity.voiceEndedAt.map { abs($0 - 1) < 0.001 } == true, "but not somebody who had stopped long before, while a television talks: \(activity.voiceEndedAt ?? -1)")

    section("Another microphone, with others there")
    activity.forgetBackground()
    expect(activity.voiceEndedAt.map { abs($0 - 1) < 0.001 } == true && activity.lastVoiceAt.map { abs($0 - 1) < 0.001 } == true, "what is known of the user stays")
    activity.hear(-60, near: near(nil, others: false, loudness: nil), at: 3)
    expect(activity.lastVoiceAt.map { abs($0 - 1) < 0.001 } == true && activity.background == -60)

    section("Listening ends when the user has been quiet, whatever a television does")
    let timings = ListeningTimings.pressOnce
    activity = VoiceActivity()
    activity.hear(-60, at: 0)
    var ended: Double?
    // The user talks until 2; a television goes on, and its words come in until 6, when they are known to be nobody's.
    for tenth in 1...120 where ended == nil {
        let now = Double(tenth) / 10
        activity.hear(now <= 2 ? -25 : -36, voicedFor: 0.7, near: now <= 6 ? near(0, others: false, isElse: false) : near(now - 2), at: now)
        let words = activity.whenSaid(min(now, 6))
        if case .listen = timings.verdict(startedAt: 0, now: now, lastWordsAt: now < 0.5 ? nil : words, lastFillerAt: activity.lastFillerAt, lastVoiceAt: activity.lastVoiceAt, voicedSince: activity.voicedSince) { continue }
        ended = now
    }
    expect(ended.map { $0 > 6.3 && $0 <= 6.6 } == true, "as soon as that is certain, as they have been quiet for long enough: \(ended ?? -1)")

    section("A whole command goes when the user has stopped, whatever a television does")
    var quick = QuickEnd()
    let volume = CommandQuiet(seconds: 0.5, goesAtOnce: true)
    activity = VoiceActivity()
    activity.hear(-60, at: 0)
    var askedAt: Double?, wentAt: Double?
    for tenth in 1...60 where wentAt == nil {
        let now = Double(tenth) / 10
        activity.hear(now <= 2 ? -25 : -36, voicedFor: 0.2, near: near(max(0, now - 2), isElse: now > 2.3), at: now)
        let facts = QuickEnd.Facts(command: now >= 2.2 ? volume : nil, lastWordsAt: now < 2.2 ? 1.8 : activity.whenSaid(2.2), lastVoiceAt: activity.lastVoiceAt, voiceEndedAt: activity.voiceEndedAt,
                                   lastSoundAt: activity.lastUserSoundAt, lastFillerAt: activity.lastFillerAt, voicedSince: activity.voicedSince, ignoredUntil: activity.ignoredUntil)
        switch quick.next(facts, now: now) {
        case .ask: askedAt = now
        case .go: wentAt = now
        default: break
        }
        if let askedAt, now >= askedAt + 0.1 { quick.answered(at: askedAt + 0.1) }
    }
    expect(askedAt.map { $0 >= 2.35 && $0 <= 2.45 } == true && wentAt.map { $0 <= 2.65 } == true, "asked \(askedAt ?? -1), gone \(wentAt ?? -1)")
    // An answer that takes longer, as it is all heard once more.
    quick = QuickEnd()
    var facts = QuickEnd.Facts(command: volume, lastWordsAt: 0.9, lastVoiceAt: 1, voiceEndedAt: 1)
    expectEqual(quick.next(facts, now: 1.4), .ask)
    quick.takesLonger(by: 0.6)
    expectEqual(quick.next(facts, now: 1.5), .wait(until: 1.4 + QuickEnd.usualWait + 0.6))
    facts.command = nil
    expectEqual(quick.next(facts, now: 1.5), .wait(until: 1.4 + QuickEnd.longestWaitToGoOn + 0.6))
    facts.command = volume
    quick.answered(at: 1.7)
    expectEqual(quick.next(facts, now: 1.7), .go, "but no longer than it does")
    // It turns out late that others were talking. Another recognition writes what was said long ago, and has only begun to.
    quick = QuickEnd()
    facts.mayHaveMore = true
    expectEqual(quick.next(facts, now: 6), .ask, "“open Safari” may be the beginning of “open Safari and go to YouTube”, so it is asked for its last word")
    facts.mayHaveMore = false
    quick.answered(at: 6.2)
    expectEqual(quick.next(facts, now: 6.2), .go)
    quick = QuickEnd()
    expectEqual(quick.next(facts, now: 6), .go, "as ever, whoever wrote it as it was said isn't")
    quick = QuickEnd()
    expectEqual(quick.next(facts, now: 1.4), .ask)
    expectEqual(quick.next(facts, now: 1.5), .wait(until: 1.4 + QuickEnd.usualWait), "the next time, it is as usual")
}

// MARK: - What it makes out

private func testCatchingUp() {
    section("When another recognition has caught up")
    var progress = CatchingUp(startedAt: 10, seconds: 4)
    func isDone(_ at: Double, _ before: String, _ text: String) -> Bool { progress.isDone(at: at, before: before, text: text) }
    expect(!isDone(10.05, "The council open", "") && !isDone(20, "The council open", ""), "not before it has said anything")
    expect(!progress.saysNothing(at: 11.5) && progress.saysNothing(at: 11.61), "which it is given time for")
    expectEqual(progress.looksAgainAt, progress.latest + CatchingUp.longestSilence)
    progress.reported()
    expect(!progress.saysNothing(at: 99))
    expect(!isDone(10.1, "The council met on Tuesday open", "Open the") && isDone(10.41, "The council met on Tuesday open", "Open the"), "once it has had the time, whatever it says counts")
    expect(isDone(10.1, "The council open Safari", "Open Safari"), "or once its last words are the same")
    expect(!isDone(10.1, "Open the letter that came from the", "Open the") && !isDone(10.1, "The council met. Mute", "Mute"), "a single one says little")
    expect(isDone(10.1, "The council open Safari", "Open safari."), "however it is written")
    expect(isDone(10.1, "Open", "Open the letter"), "or once it has got further")
    expect(!isDone(10.1, "Open Safari the council met", "Open Safari"), "somebody else has the last word: that takes until then")
    expectEqual(progress.looksAgainAt, progress.latest)
    expect(CatchingUp(startedAt: 0, seconds: -3).seconds == 0 && abs(CatchingUp(startedAt: 0, seconds: 40).latest - 2.2) < 0.001)
}

private func testWordsHeardAnew() {
    section("Words that are heard anew")
    var spoken = SpokenText()
    spoken.update("The council met on Tuesday.", endsPhrase: true)
    spoken.update("Open Safari and")
    expectEqual(spoken.text, "The council met on Tuesday. Open Safari and")
    var anew = spoken.heardAnew
    expectEqual(anew.text, "", "it begins from nothing, also what was said before a pause")
    anew.update("Open")
    anew.update("Open Safari and find", endsPhrase: true)
    anew.update("A recipe")
    expectEqual(anew.text, "Open Safari and find A recipe", "and has pauses of its own")
    // What another microphone heard can't be heard again.
    spoken = SpokenText()
    spoken.update("Write to Anna")
    spoken.startOver()
    spoken.update("The council that I am late", endsPhrase: true)
    spoken.update("And ask her")
    anew = spoken.heardAnew
    expectEqual(anew.text, "Write to Anna")
    anew.update("That I am late")
    expectEqual(anew.text, "Write to Anna That I am late")
    expectEqual(anew.heardAnew.text, "Write to Anna", "however often it is heard")
    // Nor what was too long ago, when the user went on after a short pause.
    spoken = SpokenText()
    spoken.update("Turn the volume up.")
    spoken.goOn()
    spoken.update("The council to 30")
    anew = spoken.heardAnew
    anew.update("To 30")
    expectEqual(anew.text, "Turn the volume up to 30", "and it is still one sentence")
    expectEqual(SpokenText(marksPauses: true).heardAnew.pause, String(SpokenText.pauseMark))

    section("What follows “Hey Wingsuit”, heard anew")
    var transcript = WakeTranscript(heard: "Hey Wingsuit open the council Safari met on")
    expectEqual(transcript?.request, "open the council Safari met on")
    var again = transcript?.heardAnew
    expectEqual(again?.request, "", "nothing yet")
    for report in ["Hey", "Hey Wingsuit", "Hey Wingsuit open"] { again?.update(report) }
    expectEqual(again?.request, "open")
    again?.update("Hey Wingsuit, open Safari.", endsPhrase: true)
    expectEqual(again?.request, "open Safari.", "though it is less than before")
    again?.update("And Notes")
    expectEqual(again?.request, "open Safari. And Notes")
    // The words may be written another way this time. They did call.
    for (written, request) in [("Hey when suit open Safari", "open Safari"), ("A wingsuit open Safari", "open Safari"), ("Hey Winston open Safari", "open Safari"), ("Hey Winston close it", "close it")] {
        again = transcript?.heardAnew
        again?.update(String(written.split(separator: " ")[0]))
        again?.update(written)
        expect(again?.request == request, "“\(written)”: “\(again?.request ?? "")”")
    }
    // What was said before them in the same breath comes first again.
    transcript = WakeTranscript(heard: "Um, hey Wingsuit, volume the council")
    again = transcript?.heardAnew
    again?.update("Um hey Wingsuit volume up")
    expectEqual(again?.request, "volume up")
    // It hears more of what was said before them than the one that heard them did. Until it has got to them, it can't tell what was asked.
    transcript = WakeTranscript(heard: "Hey Wingsuit volume the council")
    again = transcript?.heardAnew
    for report in ["And then", "And then we all went", "And then we all went home, hey"] {
        again?.update(report)
        expect(again?.hasFoundWords == false, "\(report)")
    }
    again?.update("And then we all went home, hey Wingsuit")
    expect(again?.hasFoundWords == true && again?.request == "", "“\(again?.request ?? "")”")
    again?.update("And then we all went home. Hey Wingsuit, volume up")
    expectEqual(again?.request, "volume up")
    expect(transcript?.hasFoundWords == true && transcript?.request == "volume the council")
    // It hasn't heard the words at all, as their sound was lost: nothing of what was asked goes with them.
    for (before, reports, request) in [
        ("Hey Wingsuit open Safari", ["Open", "Open Safari", "Open Safari and go to YouTube"], "Open Safari and go to YouTube"),
        ("Hey Wingsuit volume", ["Volume up"], "Volume up"), ("Hey Wingsuit", ["Volume up"], "Volume up"), ("Hey Wingsuit mute", ["Mute"], "Mute"), ("Hey Wingsuit", ["Mute"], "Mute"),
        ("Hey Wingsuit what is the", ["What", "What is the weather like tomorrow"], "What is the weather like tomorrow"),
        ("Hey Wingsuit", ["What is the weather like tomorrow"], "What is the weather like tomorrow"),
        ("Play Wingsuit play", ["Play some music"], "Play some music"), ("Hey Wingsuit write a", ["Right a short email"], "Right a short email"),
        // And where something is left of them, that goes.
        ("Hey Wingsuit", ["Hey", "Hey when suit", "Hey when suit volume up"], "volume up"), ("Hey Wingsuit", ["A", "A wingsuit volume up"], "volume up"), ("Hey Wingsuit", ["Human soup turn it off"], "turn it off"),
        ("Hey Wingsuit", ["Play Wednesday open Safari"], "open Safari"), ("Hey Wingsuit", ["Play Win Sue, open Safari"], "open Safari"), ("Hey Wingsuit", ["Hey, close the window"], "close the window"),
        ("Hey Wingsuit write a", ["He went to write a short email"], "write a short email"),
        ("Play Wingsuit play music", ["Play when suit play music"], "play music"), ("Hey Wingsuit the", ["Hey Winston the weather"], "the weather"),
    ] {
        transcript = WakeTranscript(heard: before)
        again = transcript?.heardAnew
        for report in reports { again?.update(report) }
        expect(again?.request == request, "“\(before)”, then “\(reports.last!)”: “\(again?.request ?? "")”, not “\(request)”")
    }
    // Nothing is left of what was asked: it was somebody else's, or the user calls once more.
    transcript = WakeTranscript(heard: "Hey Wingsuit the council")
    again = transcript?.heardAnew
    again?.update("Hey Wingsuit")
    expectEqual(again?.request, "")
    transcript?.update("Hey Wingsuit hey Wingsuit")
    expectEqual(transcript?.request, "")
    // Another recognition has gone on since, and heard only what came after the words.
    transcript = WakeTranscript(heard: "Hey Wingsuit, write to Anna")
    transcript?.startOver()
    transcript?.update("The council that I am late")
    again = transcript?.heardAnew
    again?.update("That I am late")
    expectEqual(again?.request, "write to Anna That I am late")
    expectEqual(transcript?.request, "write to Anna The council that I am late", "the one before is as it was")
}

private func testNameThatIsGoneAgain() {
    section("“Hey Wingsuit” that recognition takes back once more is said")
    /// The request after each report. “*”: marked as the end of a phrase.
    func requests(_ reports: String...) -> [String] {
        var transcript = WakeTranscript(heard: reports[0].replacingOccurrences(of: "*", with: ""))
        return reports.enumerated().map { index, report in
            if index > 0 || report.hasSuffix("*") { transcript?.update(report.replacingOccurrences(of: "*", with: ""), endsPhrase: report.hasSuffix("*")) }
            return transcript?.request ?? "?"
        }
    }
    // As recorded, with made-up voices.
    expectEqual(requests("Hey Wingsuit close the window", "Hey, close the window", "Hey, close the window*").last, "close the window")
    expectEqual(requests("Play Wingsuit print this", "Play print this").last, "print this")
    expectEqual(requests("Hey Wingsuit find a", "Find a flight", "Find a flight to Paris for next Friday"), ["find a", "Find a flight", "Find a flight to Paris for next Friday"])
    expectEqual(requests("Hey Wingsuit turn off the notifications", "Human soup turn off the notifications until the film is over").last, "turn off the notifications until the film is over")
    expectEqual(requests("Hey Wingsuit", "Hey Winston", "Hey Winston show me the map"), ["", "", "show me the map"])
    expectEqual(requests("Hey Wingsuit", "Hey wind soup open Safari").last, "open Safari")
    expectEqual(requests("Hey Wingsuit", "Hey", "Hey, what time is it?").last, "what time is it?", "and where all of the name is gone, nothing else goes with it")
    expectEqual(requests("Hey Wingsuit", "Hey, windows to the left").last, "windows to the left")
    expectEqual(requests("Hey Wingsuit show", "Hey Winston, show me the map", "Hey Wingsuit, show me the map of Paris").last, "show me the map of Paris", "and it may find them again")
    // What is something new goes after what came before, as ever.
    expectEqual(requests("Hey Wingsuit open Safari*", "And Notes").last, "open Safari And Notes")
    expectEqual(requests("Hey Wingsuit open Safari*", "Open Safari again").last, "open Safari Open Safari again", "after a pause, the same words are said twice")
    expectEqual(requests("Hey Wingsuit open Safari", "And Notes").last, "open Safari And Notes", "also where a pause isn't marked")
    expectEqual(requests("Hey Wingsuit", "Open Safari").last, "Open Safari")
    expectEqual(requests("Hey Wingsuit", "Play some music").last, "Play some music")
    expectEqual(requests("Hey Wingsuit open", "Open Safari").last, "Open Safari")
}

// MARK: - How loud the user usually is

private func testUsualLoudness() {
    section("How loud the user usually is")
    var usual = UsualLoudness()
    expect(usual["a"] == nil && usual.saved.isEmpty)
    usual.learn(-30, microphone: "a")
    expectEqual(usual["a"], -30, "the first time tells it")
    usual.learn(-40, microphone: "a")
    expect(usual["a"].map { abs($0 + 35) < 0.001 } == true, "the second counts as much, as the first may have been a shout")
    usual.learn(-29, microphone: "a")
    usual.learn(-32, microphone: "a")
    usual.learn(-42, microphone: "a")
    expect(usual["a"].map { abs($0 + 34) < 0.001 } == true, "after the third, each counts a little: \(usual["a"] ?? 0)")
    usual.learn(-20, microphone: "b")
    expect(usual["b"] == -20 && usual["a"].map { abs($0 + 34) < 0.001 } == true, "every microphone by itself")
    expectEqual(usual.saved, ["a=-34.0", "b=-20.0 1"])
    expectEqual(UsualLoudness(saved: usual.saved), usual)
    usual.learn(-46, microphone: "b", called: true)
    expectEqual(usual["b"], -20, "whoever calls Wingsuit from across the room is no softer for it")
    usual.learn(-22, microphone: "b", called: true)
    expect(usual["b"].map { abs($0 + 21) < 0.001 } == true, "from their Mac, it counts")
    // A first request with a shout in it is forgotten soon.
    var shouted = UsualLoudness()
    for loudness in [-10.0, -28, -28] { shouted.learn(loudness, microphone: "a") }
    expect(shouted["a"].map { $0 < -23 } == true, "two more are enough: \(shouted["a"] ?? 0)")
    usual.learn(-46, microphone: "d", called: true)
    expectEqual(usual["d"], -46, "and it is better than nothing")
    usual.learn(.nan, microphone: "a")
    usual.learn(-200, microphone: "c")
    expect(usual["c"] == UsualLoudness.likely.lowerBound && usual["a"].map { abs($0 + 34) < 0.001 } == true, "nonsense teaches nothing")
    for number in 0..<30 { usual.learn(-25, microphone: "m\(number)") }
    expect(usual.all.count == UsualLoudness.most && usual["a"] == nil && usual["m29"] == -25, "only the last microphones are remembered")
    expect(UsualLoudness(saved: ["", "=", "x", "y=abc", "z=-900", "a=b=-31.5", "c=-30 2", "d=-30 x", "e=-30 900", "f= 3", "g=-30 -4"]).saved == ["a=b=-31.5", "c=-30.0 2", "d=-30.0 1", "e=-30.0", "g=-30.0 1"],
           "whatever has been written there: \(UsualLoudness(saved: ["d=-30 x", "e=-30 900", "f= 3", "g=-30 -4"]).saved)")
    let name = UsualLoudness.name(of: "00-11-22-33-44-55:input")
    expect(name != UsualLoudness.name(of: "00-11-22-33-44-56:input") && name == UsualLoudness.name(of: "00-11-22-33-44-55:input") && !name.contains("11") && name.count <= 13,
           "a microphone's own name isn't kept: \(name)")
}
