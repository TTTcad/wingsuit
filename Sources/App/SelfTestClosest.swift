import AppKit
import AVFoundation

/// A room, made up: somebody near the Mac and a television, as loud as the test wants them, and what a microphone delivers of both, a tenth of a second
/// at a time. The sound is made of what a voice is made of, in syllables, so that everything that listens takes it for one. And a fan, and the Mac's own sounds.
private final class MadeUpRoom: @unchecked Sendable {
    static let rate = 24_000.0
    /// How loud each is while they talk, in dBFS; nil: they are silent.
    private let levels = Locked<(near: Double?, television: Double?)>((nil, nil))
    var near: Double? { get { levels.withValue { $0.near } } set { levels.withValue { $0.near = newValue } } }
    var television: Double? { get { levels.withValue { $0.television } } set { levels.withValue { $0.television = newValue } } }
    /// How loud a fan is, and something that isn't a voice: a door, say, until it is nil again.
    private let noises = Locked<(fan: Double?, door: Double?)>((nil, nil))
    var fan: Double? { get { noises.withValue { $0.fan } } set { noises.withValue { $0.fan = newValue } } }
    var door: Double? { get { noises.withValue { $0.door } } set { noises.withValue { $0.door = newValue } } }
    /// Until when, on the listeners' clock, the Mac's own start sound can be heard, and how loud.
    private let own = Locked<(until: Double, level: Double)>((0, 0))
    func startSound(_ level: Double) { own.withValue { $0 = (SpeechController.clock() + 0.25, level) } }

    private let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    /// Which microphone is on: one that was turned off delivers nothing more.
    private let microphone = Locked(0)
    /// What each recognition was given, by its number.
    private let given = Locked<[Int: [Float]]>([:])

    /// Takes a microphone's place: hands its pieces to `tap` until another does.
    func play(into tap: @escaping AVAudioNodeTapBlock) {
        let number = microphone.withValue { $0 += 1; return $0 }
        Thread.detachNewThread { [self] in
            var place = 0, dice = UInt64(number)
            let started = SpeechController.clock(), size = Int(Self.rate / 10)
            while microphone.withValue({ $0 }) == number {
                let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size))!
                piece.frameLength = AVAudioFrameCount(size)
                let levels = levels.withValue { $0 }, noises = noises.withValue { $0 }, own = own.withValue { $0 }
                // Evenly spread, so its loudness is a little more than a quarter of its height.
                let noise = 0.001 + [noises.fan, noises.door].compactMap { $0 }.reduce(0) { $0 + 12.0.squareRoot() * pow(10, $1 / 20) }
                for index in 0..<size {
                    dice = dice &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let time = Double(place + index) / Self.rate, hiss = Double(dice >> 40) / Double(1 << 24) - 0.5
                    var sample = hiss * noise + Self.voice(time, pitch: 130, levels.near) + Self.voice(time + 0.07, pitch: 205, levels.television)
                    if started + time < own.until { sample += sin(2 * .pi * 620 * time) * pow(10, (own.level + 3) / 20) }
                    piece.floatChannelData![0][index] = Float(sample)
                }
                place += size
                Thread.sleep(forTimeInterval: max(0, started + Double(place) / Self.rate - SpeechController.clock()))
                if microphone.withValue({ $0 }) == number { tap(piece, AVAudioTime(hostTime: mach_absolute_time())) }
            }
        }
    }

    func stop() { microphone.withValue { $0 += 1 } }

    private static func voice(_ time: Double, pitch: Double, _ level: Double?) -> Double {
        guard let level else { return 0 }
        let syllable = time * 4.5, envelope = 0.06 + 0.94 * pow(sin(.pi * (syllable - syllable.rounded(.down))), 2)
        let tone = (1...6).reduce(0.0) { $0 + sin(2 * .pi * pitch * Double($1) * time) / Double($1) }
        return tone * envelope * pow(10, (level + 1) / 20)
    }

    /// For `soundRecognizedForTesting`.
    var takes: @Sendable (_ recognition: Int, _ piece: AVAudioPCMBuffer) -> Void {
        { [given] recognition, piece in
            let sound = Array(UnsafeBufferPointer(start: piece.floatChannelData![0], count: Int(piece.frameLength)))
            given.withValue { $0[recognition, default: []] += sound }
        }
    }
    func forget() { given.withValue { $0 = [:] } }
    func seconds(_ recognition: Int) -> Double { Double(given.withValue { $0[recognition]?.count ?? 0 }) / Self.rate }
    /// Whether a recognition got sound, rather than silence, in a tenth of a second; counted from its beginning, or, if negative, from its end.
    func heard(_ recognition: Int, at time: Double) -> Bool {
        given.withValue { all in
            guard let sound = all[recognition] else { return false }
            let start = (time < 0 ? sound.count : 0) + Int(time * Self.rate)
            guard start >= 0, start < sound.count else { return false }
            return sound[start..<min(sound.count, start + Int(Self.rate / 10))].contains { $0 != 0 }
        }
    }
}

extension SelfTest {
    // MARK: - Focus on the closest voice

    /// Everything is as it is for real, from the microphone's pieces of sound to what recognition is given: only the sound is made up, and
    /// recognition's words come from the test.
    func testClosestVoice() async {
        guard SafeMode.isOn else {
            skip("the closest voice", "rehearsed in safe mode only; the real one is heard in live-listening")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state, speech = state.speech, listener = state.wakeListener
        guard let hands = state.instant.hands as? InstantStandIn else {
            check("in safe mode a stand-in takes the place of the Mac", false)
            return
        }
        state.instant.catalog.use([InstantApp(bundleID: "com.apple.Safari", name: "Safari"), InstantApp(bundleID: "com.apple.Notes", name: "Notes")])
        let room = MadeUpRoom()
        let timingsBefore = state.pressOnceTimings, pressOnceBefore = state.pressOnceToTalk, languageBefore = state.voiceLanguage
        let opensBarBefore = state.opensBarWhileTalking, soundsBefore = state.playListeningSound
        state.playListeningSound = { _ in }
        state.setDoesSimpleThingsInstantly(true)
        state.setOpensBarWhileTalking(false)
        state.setPressOnceToTalk(true)
        state.pressOnceTimings = .pressOnce
        state.setVoiceLanguage(.english)
        state.setFocusesOnClosestVoice(true)
        state.usualLoudness = UsualLoudness()
        state.mode = .act
        state.draft = ""
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] {
            state.presence.center.post(name: name, object: nil)
        }
        _ = await waitUntil(10) { state.phase == .idle }
        state.startNewConversation()
        state.hidePanel()
        speech.soundSourceForTesting = room.play
        speech.soundRecognizedForTesting = room.takes
        speech.soundIsMadeUpForTesting = true
        listener.soundSourceForTesting = room.play
        listener.soundRecognizedForTesting = room.takes
        listener.soundIsMadeUpForTesting = true
        defer {
            room.stop()
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            (speech.soundSourceForTesting, speech.soundRecognizedForTesting, speech.soundIsMadeUpForTesting) = (nil, nil, false)
            (listener.soundSourceForTesting, listener.soundRecognizedForTesting, listener.soundIsMadeUpForTesting) = (nil, nil, false)
            state.playListeningSound = soundsBefore
            state.setDoesSimpleThingsInstantly(false)
            state.setOpensBarWhileTalking(opensBarBefore)
            state.setPressOnceToTalk(pressOnceBefore)
            state.pressOnceTimings = timingsBefore
            state.setVoiceLanguage(languageBefore)
            state.setFocusesOnClosestVoice(true)
            state.usualLoudness = UsualLoudness()
            state.instant.pill.hide()
            state.draft = ""
            state.updateWakeListening()
        }

        testClosestVoiceSettings()
        testCuttingSound()
        await testPausesAlone(harness, hands, room)
        await testCallingAlone(harness, hands, room)
        await testTalkingOnWhileHeardAnew(harness, hands, room)
        await testTelevisionBeforeCommand(harness, hands, room)
        await testTalkingOnWithTelevision(harness, hands, room)
        await testTelevisionAfterRequest(harness, room)
        await testClosestVoiceSaysNothing(harness, room)
        await testClosestVoiceAfterReply(harness, room)
        await testSoftVoiceAfterReply(harness, room)
        await testAddingToAQuestion(harness, room)
        await testLoudSoundsAlone(harness, room)
        await testLettingGoWithTelevision(harness, hands, room)
        await testAnotherMicrophoneWithTelevision(harness, room)
        await testCallingWithTelevision(harness, hands, room)
        await testCallingFromAfar(harness, room)
        await testClosestVoiceOff(harness, room)
    }

    private func testClosestVoiceSettings() {
        let suite = NSTemporaryDirectory() + "wingsuit-closest-settings-\(getpid())"
        guard let fresh = UserDefaults(suiteName: suite) else { return }
        let first = AppState(defaults: fresh)
        check("at first, Wingsuit focuses on the closest voice, and knows nothing about how loud the user is", first.focusesOnClosestVoice && first.usualLoudness == UsualLoudness())
        first.setFocusesOnClosestVoice(false)
        first.usualLoudness.learn(-31.26, microphone: "x")
        let reread = AppState(defaults: fresh)
        check("the switch is remembered, and a number for the microphone", !reread.focusesOnClosestVoice && reread.usualLoudness["x"] == -31.3, otherwise: "\(reread.usualLoudness.saved)")
        fresh.removePersistentDomain(forName: suite)
    }

    /// Parts of a microphone's pieces of sound, louder ones and fading ones, and silence in their place: whatever that microphone delivers.
    private func testCuttingSound() {
        let cutting = SoundCutting<AVAudioPCMBuffer>.microphone, count = 1000
        for (rate, channels, isInterleaved) in [(48_000, 1, false), (16_000, 1, true), (44_100, 2, false), (48_000, 2, true), (24_000, 4, false)] as [(Double, Int, Bool)] {
            let name = "sound with \(channels) channel\(channels == 1 ? "" : "s") at \(Int(rate)) Hz\(isInterleaved ? ", one after the other," : "") is cut as it should be"
            guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels)),
                  let piece = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: isInterleaved, channelLayout: layout),
                                               frameCapacity: AVAudioFrameCount(count)) else { cannot(name); continue }
            piece.frameLength = AVAudioFrameCount(count)
            func at(_ sound: AVAudioPCMBuffer?, _ index: Int, _ channel: Int) -> Float { sound?.floatChannelData.map { $0[channel][index * sound!.stride] } ?? .nan }
            for channel in 0..<channels { for index in 0..<count { piece.floatChannelData![channel][index * piece.stride] = 0.1 + Float(index) / 4000 + Float(channel) / 100 } }
            let part = cutting.part(piece, 100..<900, SoundGain()), louder = cutting.part(piece, 100..<900, SoundGain(decibels: 20 * log10(2)))
            let fading = cutting.part(piece, 100..<900, SoundGain(from: 0, to: 1)), silence = cutting.silence(piece, 100..<900)
            var isRight = [part, louder, fading, silence].allSatisfy { $0?.frameLength == 800 && $0?.format == piece.format } && cutting.count(piece) == count && cutting.rate(piece) == rate
            for channel in 0..<channels {
                for index in stride(from: 0, to: 800, by: 57) {
                    let sample = at(piece, 100 + index, channel)
                    isRight = isRight && at(part, index, channel) == sample && abs(at(louder, index, channel) - min(sample * 2, 1)) < 0.001
                        && abs(at(fading, index, channel) - sample * Float(index) / 800) < 0.002 && at(silence, index, channel) == 0
                }
            }
            var near = NearVoice(sampleRate: rate)
            cutting.hear(piece, &near)
            check(name, isRight && abs(near.seconds - Double(count) / rate) < 0.000_1 && cutting.most(piece) > 60, otherwise: "\(near.seconds) s, \(cutting.most(piece)) s")
        }
    }

    /// It didn't even get that far: there is nothing more to try.
    private func cannot(_ name: String) { check(name, false) }

    /// Recognition makes out these words. Whichever takes over meanwhile hears it all again, and makes them out once more.
    private func makesOut(_ words: String, _ says: (String) -> Void, until isShown: () -> Bool) async -> Bool {
        for _ in 0..<15 {
            says(words)
            if await waitUntil(0.2, isShown) { return true }
        }
        return isShown()
    }

    /// Presses the shortcut once, and waits until Wingsuit listens.
    private func listens(_ state: AppState) async -> Bool {
        state.hotKeyDown()
        state.hotKeyUp()
        return await waitUntil(3) { state.voiceState == .listening }
    }

    /// In a quiet room, a whole command, what comes after it, and the shortcut pressed meanwhile are as they are without telling voices apart. Only that
    /// another recognition can always hear all of it again.
    private func testPausesAlone(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, asked = harness.received.count
        waitLonger(state)
        defer { waitLonger(state, false) }
        hands.forget()
        room.forget()
        (room.near, room.television) = (nil, nil)
        guard await listens(state) else { return cannot("listening starts, in a quiet room") }
        let first = speech.recognitionForTesting
        await snooze(0.5)
        room.near = -25
        await snooze(0.9)
        room.near = nil
        speech.rehearse(hearing: "Open Safari")
        guard await waitUntil(2, { speech.isAskingForTesting }) else { return cannot("alone, too, recognition is asked for its last word on a whole command") }
        check("alone, one recognition hears it all", speech.recognitionForTesting == first && room.heard(first, at: 0.8) && room.seconds(first) > 1.4, otherwise: "\(room.seconds(first)) s")
        // The user goes on, just before the answer is there.
        room.near = -25
        await snooze(0.4)
        speech.rehearse(hearing: "Open Safari.", isFinal: true)
        check("who goes on after a pause is heard by another, from the first word on", await waitUntil(2) { speech.recognitionForTesting == first + 1 && room.seconds(first + 1) > 2 }
              && room.heard(first + 1, at: 0.8) && state.draft.hasPrefix("Open Safari") && hands.done.isEmpty, otherwise: "\(speech.recognitionForTesting - first) more, \(room.seconds(first + 1)) s, “\(state.draft)”")
        await snooze(0.5)
        room.near = nil
        check("so that it is one sentence", await makesOut("Open Safari and write to Anna", { speech.rehearse(hearing: $0) }) { state.draft == "Open Safari and write to Anna" }, otherwise: "“\(state.draft)”")
        let isOver = await waitUntil(6) { state.voiceState == .finishing }
        speech.rehearse(hearing: "Open Safari and write to Anna.", isFinal: true)
        check("and that goes to Claude", await waitUntil(3) { harness.received.count > asked } && isOver && harness.received.last?.contains("Open Safari and write to Anna") == true
              && hands.done.isEmpty && speech.recognitionForTesting <= first + 3, otherwise: "“\(harness.received.last?.prefix(80) ?? "")”, \(hands.done), \(speech.recognitionForTesting - first) more")
        _ = await waitUntil(8) { state.phase == .idle }

        // The shortcut ends it, while recognition was asked, and more was said since.
        hands.forget()
        guard await listens(state) else { return cannot("listening starts again, in a quiet room") }
        await snooze(0.5)
        room.near = -25
        await snooze(0.9)
        room.near = nil
        speech.rehearse(hearing: "Open Safari")
        guard await waitUntil(2, { speech.isAskingForTesting }) else { return cannot("recognition is asked once more") }
        let second = speech.recognitionForTesting
        room.near = -25
        await snooze(0.8)
        room.near = nil
        await snooze(0.3)
        state.hotKeyDown()
        state.hotKeyUp()
        guard await waitUntil(2, { state.voiceState == .finishing }) else { return cannot("a press of the shortcut ends it") }
        speech.rehearse(hearing: "Open Safari.", isFinal: true)
        let hearsAll = await waitUntil(2) { speech.recognitionForTesting == second + 1 } && room.seconds(second + 1) > 2.4 && room.heard(second + 1, at: 0.8)
        check("what was said since is heard, with all that came before", hearsAll && hands.done.isEmpty, otherwise: "\(speech.recognitionForTesting - second) more, \(room.seconds(second + 1)) s, \(hands.done)")
        speech.rehearse(hearing: "Open Safari and open Notes.", isFinal: true)
        check("and both are done, once", await waitUntil(3) { state.voiceState == .off && hands.done == ["open Safari", "open Notes"] }, otherwise: "\(hands.done), \(state.voiceState)")
        state.cancelVoice()
    }

    private func testCallingAlone(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, listener = state.wakeListener
        var sounds: [ListeningSound] = []
        let playBefore = state.playListeningSound, playsBefore = state.playsListeningSounds
        state.playListeningSound = { sounds.append($0) }
        state.setPlaysListeningSounds(true)
        defer {
            state.playListeningSound = playBefore
            state.setPlaysListeningSounds(playsBefore)
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.updateWakeListening()
            room.near = nil
        }
        waitLonger(state)
        defer { waitLonger(state, false) }
        hands.forget()
        room.forget()
        (room.near, room.television) = (nil, nil)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        guard await waitUntil(3, { listener.isListening }) else { return cannot("Wingsuit listens for “Hey Wingsuit” in a quiet room") }
        enum After { case nothing, pressed, goesOn }
        for after in [After.nothing, .pressed, .goesOn] {
            hands.forget()
            sounds = []
            await snooze(1)
            room.near = -25
            guard await waitUntil(3, { listener.isRecognizing }) else { return cannot("a voice starts recognition") }
            let first = listener.recognitionForTesting
            await snooze(1.1)
            listener.rehearse(hearing: "Hey Wingsuit, open Safari")
            let called = state.voiceState == .listening && state.voiceSource == .wakeWord
            room.near = nil
            guard await waitUntil(2, { listener.isAskingForTesting }) else { return cannot("called alone, recognition is asked for its last word") }
            check("alone, the recognition that heard “Hey Wingsuit” hears the rest", called && listener.recognitionForTesting == first && sounds.isEmpty && room.seconds(first) > 1.6,
                  otherwise: "\(listener.recognitionForTesting - first) more, \(sounds.map(\.rawValue)), \(room.seconds(first)) s")
            if after != .nothing {
                room.near = -25
                await snooze(after == .pressed ? 0.8 : 0.4)
            }
            if after == .pressed {
                room.near = nil
                await snooze(0.3)
                state.hotKeyDown()
                state.hotKeyUp()
                _ = await waitUntil(2) { state.voiceState == .finishing }
            }
            listener.rehearse(hearing: "Hey Wingsuit, open Safari.", isFinal: true)
            if after == .nothing {
                check("and a command said in one breath with it is done, without a start sound", await waitUntil(3) { hands.done == ["open Safari"] && state.voiceState == .off } && sounds == [.stop],
                      otherwise: "\(hands.done), \(sounds.map(\.rawValue))")
                continue
            }
            if after == .pressed {
                let hearsAll = await waitUntil(2) { listener.recognitionForTesting == first + 1 } && room.seconds(first + 1) > 2.4 && room.heard(first + 1, at: 0.6)
                listener.rehearse(hearing: "Hey Wingsuit, open Safari and open Notes.", isFinal: true)
                let isDone = await waitUntil(3) { hands.done == ["open Safari", "open Notes"] && state.voiceState == .off }
                check("the shortcut pressed while it was asked, what was said since is heard with all that came before, and done", hearsAll && isDone,
                      otherwise: "\(room.seconds(first + 1)) s, \(hands.done), \(state.voiceState)")
                continue
            }
            check("who goes on is heard by another, from “Hey Wingsuit” on", await waitUntil(2) { listener.recognitionForTesting == first + 1 && room.seconds(first + 1) > 2 }
                  && room.heard(first + 1, at: 0.6) && hands.done.isEmpty, otherwise: "\(listener.recognitionForTesting - first) more, \(room.seconds(first + 1)) s, \(hands.done)")
            await snooze(0.4)
            room.near = nil
            check("and it is one sentence here, too", await makesOut("Hey Wingsuit, open Safari and write to Anna", { listener.rehearse(hearing: $0) }) { state.draft == "Open Safari and write to Anna" },
                  otherwise: "“\(state.draft)”")
        }
        state.cancelVoice()

        // What the user said to somebody else, a pause, then the name: whoever hears it once more begins after the pause.
        await snooze(1.5)
        room.near = -25
        guard await waitUntil(3, { listener.isRecognizing }) else { return cannot("a voice starts recognition once more") }
        await snooze(1.2)
        room.near = nil
        listener.rehearse(hearing: "Yeah, I'll send you that by noon", endsPhrase: true)
        await snooze(1.8)
        room.near = -25
        await snooze(1.2)
        listener.rehearse(hearing: "Hey Wingsuit, open Safari")
        room.near = nil
        let last = listener.recognitionForTesting, hadHeard = room.seconds(last)
        guard await waitUntil(2, { listener.isAskingForTesting }) else { return cannot("called after saying something to somebody else, recognition is asked for its last word") }
        room.near = -25
        await snooze(0.4)
        listener.rehearse(hearing: "Hey Wingsuit, open Safari.", isFinal: true)
        let isAnother = await waitUntil(2) { listener.recognitionForTesting > last && room.seconds(listener.recognitionForTesting) > 1 }, hears = room.seconds(listener.recognitionForTesting)
        room.near = nil
        check("what was said to somebody else before a pause and “Hey Wingsuit” isn’t heard again", isAnother && hadHeard > 3.5 && hears < 3 && state.draft == "Open Safari.",
              otherwise: "\(hadHeard) s, then \(hears) s, “\(state.draft)”")
        state.cancelVoice()

        // From across the room: “Hey” is only written once the user has gone on after a pause. What was asked before the pause is heard again all the same.
        await snooze(1.5)
        room.near = -25
        guard await waitUntil(3, { listener.isRecognizing }) else { return cannot("a voice starts recognition again") }
        await snooze(1.2)
        room.near = nil
        listener.rehearse(hearing: "Wingsuit open Safari")
        await snooze(1.5)
        room.near = -25
        await snooze(1.2)
        listener.rehearse(hearing: "Hey Wingsuit, open Safari and open Notes")
        room.near = nil
        let late = listener.recognitionForTesting, lateHadHeard = room.seconds(late)
        guard await waitUntil(2, { listener.isAskingForTesting }) else { return cannot("called late, recognition is asked for its last word") }
        room.near = -25
        await snooze(0.4)
        listener.rehearse(hearing: "Hey Wingsuit, open Safari and open Notes.", isFinal: true)
        let another = await waitUntil(2) { listener.recognitionForTesting > late && room.seconds(listener.recognitionForTesting) > 1 }, all = room.seconds(listener.recognitionForTesting)
        room.near = nil
        check("a request whose “Hey” is only written after a pause is heard again from its beginning", another && lateHadHeard > 3.5 && all > 3.5, otherwise: "\(lateHadHeard) s, then \(all) s")
    }

    private func testTelevisionBeforeCommand(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        hands.forget()
        room.forget()
        (room.near, room.television) = (nil, -44)
        guard await listens(state) else { return cannot("listening starts, with a television on") }
        let first = speech.recognitionForTesting
        await snooze(1.4)
        speech.rehearse(hearing: "The council met")
        check("as long as only a television talks, its words show, as ever", state.draft == "The council met" && speech.recognitionForTesting == first, otherwise: "“\(state.draft)”")
        check("and recognition gets every piece at once", room.seconds(first) > 1.1 && room.heard(first, at: 0.3))
        room.near = -22
        let began = SpeechController.clock()
        let tookOver = await waitUntil(3) { speech.recognitionForTesting > first }
        check("soon after somebody close begins to talk, another recognition takes over", tookOver, String(format: "after %.2f s", SpeechController.clock() - began))
        check("what was made out so far stands meanwhile", state.draft == "The council met" && speech.isCatchingUpForTesting, otherwise: "“\(state.draft)”")
        speech.rehearse(hearing: "Open")
        _ = await waitUntil(1.5) { SpeechController.clock() - began > 1.2 }
        room.near = nil
        check("once it has caught up, only what it makes out counts", await makesOut("Open Safari", { speech.rehearse(hearing: $0) }) { state.draft == "Open Safari" }, otherwise: "“\(state.draft)”")
        let asked = await waitUntil(2) { speech.isAskingForTesting }
        check("the command is over when the user is, though the television goes on", asked && state.voiceState == .listening, otherwise: "\(state.voiceState), \(room.television ?? 0)")
        let last = speech.recognitionForTesting
        check("recognition was given silence in the television’s place, and all the user said", !room.heard(last, at: 0.2) && !room.heard(last, at: 0.6) && room.heard(last, at: room.seconds(last) - 0.9),
              otherwise: "\(room.seconds(last)) s")
        speech.rehearse(hearing: "Open Safari.", isFinal: true)
        check("and it is done, while the television still goes on", await waitUntil(3) { hands.done == ["open Safari"] && state.voiceState == .off }, otherwise: "\(hands.done), \(state.voiceState)")
        check("Wingsuit has learnt how loud the user is", state.usualLoudness["self-test"].map { abs($0 + 22) < 7 } == true, otherwise: "\(state.usualLoudness.saved)")
        room.television = nil
    }

    /// While another recognition hears it all once more, nothing is written of what the user says meanwhile. It may take longer than the quiet that ends listening.
    private func testTalkingOnWhileHeardAnew(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, listener = state.wakeListener, timingsBefore = state.pressOnceTimings
        waitLonger(state)
        state.pressOnceTimings.quiet = 1.1
        state.draft = ""
        defer {
            waitLonger(state, false)
            state.pressOnceTimings = timingsBefore
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.updateWakeListening()
            room.near = nil
        }
        (room.near, room.television) = (nil, nil)
        for isCalled in [false, true] {
            let how = isCalled ? "after “Hey Wingsuit”" : "after a press of the shortcut", asked = harness.received.count
            func hears(_ words: String, isFinal: Bool = false) { isCalled ? listener.rehearse(hearing: "Hey Wingsuit, " + words, isFinal: isFinal) : speech.rehearse(hearing: words, isFinal: isFinal) }
            var isAsking: Bool { isCalled ? listener.isAskingForTesting : speech.isAskingForTesting }
            var isCatchingUp: Bool { isCalled ? listener.isCatchingUpForTesting : speech.isCatchingUpForTesting }
            hands.forget()
            if isCalled {
                listener.rehearses = true
                state.setListensForWakeWord(true)
                state.updateWakeListening()
                guard await waitUntil(3, { listener.isListening }) else { return cannot("Wingsuit listens for “Hey Wingsuit”, and the user will talk on") }
                await snooze(1)
            } else {
                guard await listens(state) else { return cannot("listening starts, and the user will talk on") }
                await snooze(0.5)
            }
            room.near = -25
            await snooze(1.1)
            hears("open Safari")
            let said = SpeechController.clock()
            room.near = nil
            guard await waitUntil(2, { isAsking }) else { return cannot("\(how), recognition is asked for its last word, and the user talks on") }
            room.near = -25
            await snooze(max(0, said + 1.5 - SpeechController.clock()))
            hears("open Safari", isFinal: true)    // nothing new, so the quiet counts from the words before
            let isHeardAnew = await waitUntil(1) { isCatchingUp }
            await snooze(max(0, said + 2.6 - SpeechController.clock()))
            check("\(how), listening goes on while the user does, though nothing is written of it yet", isHeardAnew && isCatchingUp && state.voiceState == .listening && hands.done.isEmpty,
                  otherwise: "heard anew: \(isHeardAnew), \(state.voiceState), \(hands.done)")
            hears("open Safari and write to Anna")
            let isShown = await waitUntil(1) { state.draft.lowercased() == "open safari and write to anna" }
            room.near = nil
            let isOver = await waitUntil(3) { state.voiceState == .finishing }
            hears("open Safari and write to Anna.", isFinal: true)
            check("and ends once they are silent, with all of it", await waitUntil(3) { harness.received.count > asked } && isShown && isOver && harness.received.last?.contains("pen Safari and write to Anna") == true && hands.done.isEmpty,
                  otherwise: "“\(harness.received.last?.prefix(80) ?? "")”, shown \(isShown), over \(isOver), \(hands.done)")
            _ = await waitUntil(8) { state.phase == .idle }
        }
    }

    /// “Open Safari… and find a recipe”: recognition can write nothing for almost two seconds. With a television on, the closest voice is the user's all the same.
    private func testTalkingOnWithTelevision(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, listener = state.wakeListener
        defer {
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.updateWakeListening()
            (room.near, room.television) = (nil, nil)
        }
        for isCalled in [false, true] {
            let how = isCalled ? "after “Hey Wingsuit”" : "after a press of the shortcut"
            hands.forget()
            (room.near, room.television) = (nil, -44)
            if isCalled {
                listener.rehearses = true
                state.setListensForWakeWord(true)
                state.updateWakeListening()
                guard await waitUntil(3, { listener.isRecognizing }) else { return cannot("a television starts recognition, before the user calls") }
                await snooze(3)
            } else {
                guard await listens(state) else { return cannot("listening starts, with a television on") }
                await snooze(1.2)
            }
            func recognition() -> Int { isCalled ? listener.recognitionForTesting : speech.recognitionForTesting }
            let first = recognition()
            room.near = -22
            guard await waitUntil(3, { recognition() > first }) else { return cannot("\(how), somebody close is told from a television") }
            await snooze(0.6)
            if isCalled { listener.rehearse(hearing: "Hey Wingsuit") }
            let isShown = await makesOut("open Safari", { isCalled ? listener.rehearse(hearing: "Hey Wingsuit, " + $0) : speech.rehearse(hearing: $0) }) { state.draft.lowercased() == "open safari" }
            await snooze(2.6)
            check("\(how), a command waits as long as the closest voice goes on, with a television on", isShown && state.voiceState == .listening && hands.done.isEmpty, otherwise: "“\(state.draft)”, \(state.voiceState), \(hands.done)")
            state.cancelVoice()
        }
    }

    private func testTelevisionAfterRequest(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, asked = harness.received.count
        (room.near, room.television) = (-22, -44)
        guard await listens(state) else { return cannot("listening starts, and the user talks at once") }
        await snooze(1.8)
        speech.rehearse(hearing: "Write to the plumber")
        room.near = nil
        let ended = SpeechController.clock()
        // Until it is known whose they are, the television's words may come in.
        speech.rehearse(hearing: "Write to the plumber that Tuesday works")
        await snooze(1.2)
        speech.rehearse(hearing: "Write to the plumber that Tuesday works. The council")
        check("nothing moves for a television", await waitUntil(1) { state.voiceLevel == 0 } && state.voiceState == .listening, otherwise: "\(state.voiceLevel)")
        // Whoever takes over makes out only what the user said.
        if speech.isCatchingUpForTesting { speech.rehearse(hearing: "Write to the plumber that Tuesday works") }
        let isOver = await waitUntil(5) { state.voiceState == .finishing }, waited = SpeechController.clock() - ended
        check("listening ends when the user has been quiet for 3 seconds, and a television talks on", isOver && waited > 2.8 && waited < 4.9, String(format: "%.1f s after them", waited))
        speech.rehearse(hearing: "Write to the plumber that Tuesday works.", isFinal: true)
        check("and what they said goes", await waitUntil(3) { harness.received.count > asked } && harness.received.last?.contains("Write to the plumber that Tuesday works") == true
              && harness.received.last?.contains("council") == false, otherwise: "“\(harness.received.last?.prefix(80) ?? "")”")
        room.television = nil
        _ = await waitUntil(8) { state.phase == .idle }
    }

    private func testClosestVoiceSaysNothing(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        (room.near, room.television) = (nil, -40)
        guard await listens(state) else { return cannot("listening starts, and something falls down") }
        await snooze(1.2)
        speech.rehearse(hearing: "Read it to me")
        let first = speech.recognitionForTesting
        room.near = -6
        await snooze(0.8)
        room.near = nil
        guard await waitUntil(2, { speech.recognitionForTesting > first }) else { return cannot("something loud is followed") }
        // Recognition makes nothing of it.
        let all = await waitUntil(4) { state.speech.recognitionForTesting > first + 1 && room.heard(speech.recognitionForTesting, at: 0.3) }
        check("when nothing can be made out of what is loudest, everything is listened to again", all && state.voiceState == .listening, otherwise: "\(speech.recognitionForTesting - first) more")
        check("and nothing that was made out is lost", state.draft == "Read it to me", otherwise: "“\(state.draft)”")
        speech.rehearse(hearing: "Read it to me please")
        check("it goes on from there", await waitUntil(1) { state.draft == "Read it to me please" }, otherwise: "“\(state.draft)”")
        state.cancelVoice()
        room.television = nil
    }

    private func testClosestVoiceAfterReply(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, asked = harness.received.count
        state.usualLoudness = UsualLoudness()
        (room.near, room.television) = (nil, -46)
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on after a reply") }
        await snooze(1)
        speech.rehearse(hearing: "The council met on Tuesday")
        check("while it listens on after a reply, a television isn’t taken for the user", state.draft.isEmpty, otherwise: "“\(state.draft)”")
        check("and it ends by itself, quietly", await waitUntil(5) { state.voiceState != .listening }, otherwise: "\(state.voiceState)")
        speech.rehearse(hearing: "The council met on Tuesday.", isFinal: true)
        check("with nothing sent, and nothing said about it", await waitUntil(3) { state.voiceState == .off } && harness.received.count == asked && state.hint == nil && state.draft.isEmpty,
              otherwise: "\(harness.received.count - asked) sent, “\(state.hint?.text ?? "")”")

        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("it listens on again") }
        await snooze(0.8)
        speech.rehearse(hearing: "The council")
        room.near = -24
        let first = speech.recognitionForTesting
        await snooze(1.2)
        _ = await waitUntil(2) { speech.recognitionForTesting > first }
        check("somebody close is", await makesOut("Make it shorter", { speech.rehearse(hearing: $0) }) { state.draft == "Make it shorter" }, otherwise: "“\(state.draft)”")
        state.cancelVoice()

        // The shortcut takes over. What a television said before that isn't the user's.
        room.near = nil
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("it listens on once more") }
        await snooze(1.5)
        speech.rehearse(hearing: "The council met")
        let before = speech.recognitionForTesting
        state.hotKeyDown()
        state.hotKeyUp()
        check("a press of the shortcut takes over without a television’s words", state.voiceSource == .pressOnce && speech.recognitionForTesting == before + 1 && state.draft.isEmpty
              && room.seconds(before + 1) < 1.3, otherwise: "“\(state.draft)”, \(room.seconds(before + 1)) s")
        speech.rehearse(hearing: "Next page")
        check("and from then on, whatever is said counts", await waitUntil(1) { state.draft == "Next page" }, otherwise: "“\(state.draft)”")
        state.cancelVoice()
        room.television = nil
    }

    /// Whoever goes on after a reply from across the room is far softer than at their Mac. The microphone hears the start sound, too.
    private func testSoftVoiceAfterReply(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, playBefore = state.playListeningSound, playsBefore = state.playsListeningSounds, alertBefore = state.playAlertSound
        state.setPlaysListeningSounds(true)
        state.playListeningSound = { if $0 == .start { room.startSound(-38) } }
        defer {
            state.cancelVoice()
            state.playListeningSound = playBefore
            state.setPlaysListeningSounds(playsBefore)
            state.playAlertSound = alertBefore
            state.usualLoudness = UsualLoudness()
            state.voiceHeardLast = nil
            (room.near, room.television, room.fan) = (nil, nil, nil)
        }
        (room.near, room.television, room.fan) = (nil, nil, nil)
        state.usualLoudness = UsualLoudness(saved: ["self-test=-27"])
        state.voiceHeardLast = nil
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on, and the start sound can be heard") }
        await snooze(0.8)
        room.near = -39
        await snooze(1)
        check("somebody across the room is heard after the start sound", await makesOut("And tomorrow", { speech.rehearse(hearing: $0) }) { state.draft == "And tomorrow" }, otherwise: "“\(state.draft)”")
        check("and the dot moves for them", await waitUntil(1) { state.voiceLevel > 0 }, otherwise: "\(state.voiceLevel)")
        state.cancelVoice()
        room.near = nil

        // The done sound instead, right before that.
        state.setPlaysListeningSounds(false)
        state.playAlertSound = { if $0 == .done { room.startSound(-36) } }
        state.playDoneSound()
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on after the done sound") }
        await snooze(1.2)
        room.near = -40
        await snooze(0.8)
        check("or after the done sound", await makesOut("And tomorrow", { speech.rehearse(hearing: $0) }) { state.draft == "And tomorrow" }, otherwise: "“\(state.draft)”, \(state.voiceState), \(speech.nearForTesting.map { "\($0)" } ?? "nothing known")")
        state.cancelVoice()

        // They talk already when it begins: nobody can tell that from a television, until they fall silent.
        room.near = -39
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on, and somebody talks at once") }
        await snooze(1.6)
        speech.rehearse(hearing: "What about Friday")
        let atOnce = state.draft
        room.near = nil
        check("a soft voice from the first moment on counts once it falls silent", await waitUntil(3.5) { state.draft == "What about Friday" } && atOnce.isEmpty && state.voiceState == .listening,
              otherwise: "“\(atOnce)”, “\(state.draft)”, \(state.voiceState)")
        state.cancelVoice()
        // The shortcut takes over before that: what they said stays.
        room.near = -39
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("and once more") }
        await snooze(1.2)
        speech.rehearse(hearing: "What about Friday")
        room.near = nil
        await snooze(1.5)
        let before = speech.recognitionForTesting
        state.hotKeyDown()
        state.hotKeyUp()
        check("a press of the shortcut doesn’t throw away what the user has said", state.voiceSource == .pressOnce && speech.recognitionForTesting == before && state.draft == "What about Friday",
              otherwise: "“\(state.draft)”, \(speech.recognitionForTesting - before) more")
        state.cancelVoice()
        // Where the request before was as soft, they are there from their first word on.
        state.voiceHeardLast = VoiceHeard(microphone: "self-test", loudness: -39)
        room.near = -39
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("and after a request from across the room") }
        await snooze(1)
        let asked = harness.received.count
        check("whoever has just said something as softly counts at once", await makesOut("What about Friday", { speech.rehearse(hearing: $0) }) { state.draft == "What about Friday" }, otherwise: "“\(state.draft)”")
        room.near = nil
        _ = await waitUntil(5) { state.voiceState == .finishing }
        speech.rehearse(hearing: "What about Friday?", isFinal: true)
        check("and how loud they are at their Mac stays as it was", await waitUntil(3) { harness.received.count > asked } && state.voiceHeardLast.map { $0.loudness < -33 } == true && state.usualLoudness["self-test"] == -27,
              otherwise: "\(harness.received.count - asked) sent, \(state.voiceHeardLast?.loudness ?? 0), \(state.usualLoudness.saved)")
        _ = await waitUntil(8) { state.phase == .idle }
    }

    /// The user presses the shortcut to add to a question. It is heard once more then, and written without its question mark, but that is nothing they have said since.
    private func testAddingToAQuestion(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech, asked = harness.received.count, timingsBefore = state.pressOnceTimings
        waitLonger(state)
        // Only what goes as a command goes soon.
        state.pressOnceTimings.quiet = 12
        defer {
            waitLonger(state, false)
            state.pressOnceTimings = timingsBefore
            state.cancelVoice()
            (room.near, room.television) = (nil, nil)
        }
        func press() { state.hotKeyDown(); state.hotKeyUp() }
        /// Whether it goes, or recognition is asked for its last word on it.
        func isTaken() async -> Bool { await waitUntil(0.6) { state.voiceState != .listening || speech.isAskingForTesting } }
        (room.near, room.television) = (nil, nil)
        // While recognition was asked for its last word.
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on, and the user asks something") }
        await snooze(0.5)
        room.near = -25
        await snooze(0.9)
        speech.rehearse(hearing: "What time is it?")
        room.near = nil
        let isAsked = await waitUntil(2) { speech.isAskingForTesting }, first = speech.recognitionForTesting
        press()
        speech.rehearse(hearing: "What time is it?", isFinal: true)
        guard await waitUntil(2, { speech.recognitionForTesting > first }) else { return cannot("a press of the shortcut goes on with all of it") }
        waitLonger(state, false)
        _ = await makesOut("What time is it", { speech.rehearse(hearing: $0) }) { state.draft == "What time is it" }
        let isTakenOnceAsked = await isTaken()
        check("a question the user has more to say to waits for that, though it is written anew", isAsked && !isTakenOnceAsked && state.draft == "What time is it", otherwise: "asked \(isAsked), \(state.voiceState), “\(state.draft)”")
        speech.rehearse(hearing: "What time is it in the town where Anna lives")
        check("and goes with it", state.draft == "What time is it in the town where Anna lives" && state.voiceState == .listening && harness.received.count == asked, otherwise: "“\(state.draft)”, \(state.voiceState)")
        state.cancelVoice()

        // Before that, and it is only heard once more because a television has come on since.
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on once more") }
        await snooze(0.5)
        room.near = -22
        await snooze(1)
        speech.rehearse(hearing: "What time is it?")
        let second = speech.recognitionForTesting, wasAsked = speech.isAskingForTesting
        press()
        (room.near, room.television) = (nil, -42)
        guard await waitUntil(3, { speech.recognitionForTesting > second }) else { return cannot("a television comes on, and another recognition hears it all once more") }
        _ = await makesOut("What time is it", { speech.rehearse(hearing: $0) }) { state.draft == "What time is it" }
        let isTakenAnew = await isTaken()
        check("also when another recognition takes over for a television’s sake", !wasAsked && !isTakenAnew && state.draft == "What time is it", otherwise: "asked \(wasAsked), \(state.voiceState), “\(state.draft)”")
    }

    /// Somebody alone, in the hum of a fan, and something far louder that isn't a voice.
    private func testLoudSoundsAlone(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        defer { state.cancelVoice(); (room.near, room.fan, room.door) = (nil, nil, nil) }
        room.forget()
        (room.near, room.television, room.fan) = (nil, nil, -50)
        guard await listens(state) else { return cannot("listening starts, in the hum of a fan") }
        let first = speech.recognitionForTesting
        await snooze(0.9)
        check("a fan moves nothing", state.voiceLevel < 0.02, otherwise: "\(state.voiceLevel)")
        room.near = -34
        await snooze(1.2)
        speech.rehearse(hearing: "Remind me to")
        check("a voice does, though it isn’t far louder", await waitUntil(1) { state.voiceLevel > 0.1 }, otherwise: "\(state.voiceLevel)")
        room.door = -10
        await snooze(0.3)
        room.door = nil
        await snooze(1.5)
        speech.rehearse(hearing: "Remind me to call the garage")
        room.near = nil
        await snooze(1.2)
        let last = speech.recognitionForTesting, seconds = room.seconds(last)
        check("a door slams, and nothing the user says is left out", state.draft == "Remind me to call the garage" && [1.2, 1.8, 3.0, 3.6].allSatisfy { room.heard(last, at: $0) } && seconds > 4,
              otherwise: "“\(state.draft)”, \([1.2, 1.8, 3.0, 3.6].map { room.heard(last, at: $0) }), \(last - first) more, \(seconds) s")
    }

    /// “Hey Wingsuit” from across the room, while somebody at the Mac says something. And nothing is lost, whatever the next recognition makes of it.
    private func testCallingFromAfar(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, listener = state.wakeListener, timingsBefore = state.pressOnceTimings
        room.forget()
        (room.near, room.television, room.fan) = (nil, nil, -56)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        defer {
            state.pressOnceTimings = timingsBefore
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.updateWakeListening()
            (room.near, room.television, room.fan, room.door) = (nil, nil, nil, nil)
        }
        guard await waitUntil(3, { listener.isListening }) else { return cannot("Wingsuit listens for “Hey Wingsuit” from across the room") }
        await snooze(1.5)
        room.near = -38
        await snooze(0.9)
        listener.rehearse(hearing: "Hey Wingsuit")
        guard await waitUntil(2, { state.voiceState == .listening && state.voiceSource == .wakeWord }) else { return cannot("it is called from across the room") }
        await snooze(0.5)
        listener.rehearse(hearing: "Hey Wingsuit write to")
        // Somebody at the Mac, for a moment. The room's other voice is louder now.
        room.television = -14
        await snooze(1)
        room.television = nil
        await snooze(1.5)
        _ = await makesOut("Hey Wingsuit write to the plumber", { listener.rehearse(hearing: $0) }) { state.draft == "Write to the plumber" }
        let last = listener.recognitionForTesting, seconds = room.seconds(last), heard = stride(from: 0.4, to: seconds - 0.3, by: 0.3).filter { !room.heard(last, at: $0) }
        check("whoever called is the one who counts, not somebody at the Mac", state.draft == "Write to the plumber" && heard.isEmpty && seconds > 3, otherwise: "“\(state.draft)”, silent at \(heard) of \(seconds) s")
        state.cancelVoice()

        // A television comes on after it, so another recognition hears it all once more, and makes nothing of it.
        state.pressOnceTimings.quiet = 8
        (room.near, room.television) = (nil, nil)
        await snooze(3)
        room.near = -23
        await snooze(0.9)
        listener.rehearse(hearing: "Hey Wingsuit")
        guard await waitUntil(2, { state.voiceState == .listening && state.voiceSource == .wakeWord }) else { return cannot("it is called before a television comes on") }
        await snooze(0.6)
        listener.rehearse(hearing: "Hey Wingsuit write to Anna")
        (room.near, room.television) = (nil, -44)
        guard await waitUntil(3, { listener.isCatchingUpForTesting }) else { return cannot("another recognition hears it all once more") }
        let second = listener.recognitionForTesting
        let everything = await waitUntil(4) { listener.recognitionForTesting > second && room.seconds(listener.recognitionForTesting) > 1 && room.heard(listener.recognitionForTesting, at: -0.3) }
        check("when nothing can be made out of the closest voice, everything is listened to again, here, too", everything && state.voiceState == .listening, otherwise: "\(listener.recognitionForTesting - second) more, \(state.voiceState)")
        check("and nothing that was made out is lost", state.draft == "Write to Anna", otherwise: "“\(state.draft)”")
    }

    private func testLettingGoWithTelevision(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        state.setPressOnceToTalk(false)
        defer { state.setPressOnceToTalk(true) }
        hands.forget()
        room.forget()
        (room.near, room.television) = (nil, -43)
        state.hotKeyDown()
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("holding the shortcut talks") }
        await snooze(1.2)
        room.near = -22
        await snooze(1.0)
        room.near = nil
        speech.rehearse(hearing: "The council turn the volume up")
        state.hotKeyUp()
        let letGo = SpeechController.clock()
        check("let go, listening ends with the user’s voice, not with the television’s", await waitUntil(2) { state.voiceState == .finishing } && SpeechController.clock() - letGo < 0.6,
              otherwise: String(format: "after %.2f s", SpeechController.clock() - letGo))
        let last = speech.recognitionForTesting, seconds = room.seconds(last)
        check("recognition has all of it once more, without the television", seconds > 2 && !room.heard(last, at: 0.3) && room.heard(last, at: seconds - 0.7),
              otherwise: "\(seconds) s, heard \((0..<Int(seconds * 10)).map { room.heard(last, at: Double($0) / 10) ? "s" : "-" }.joined())")
        speech.rehearse(hearing: "Turn the volume up.", isFinal: true)
        check("and its last word is what counts", await waitUntil(3) { hands.done.count == 1 && state.voiceState == .off }, otherwise: "\(hands.done), “\(state.draft)”")
        room.television = nil
    }

    private func testAnotherMicrophoneWithTelevision(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        (room.near, room.television) = (-23, -45)
        guard await listens(state) else { return cannot("listening starts, before the microphone changes") }
        await snooze(1)
        speech.rehearse(hearing: "Write to Anna")
        speech.rehearseAnotherMicrophone()
        let before = speech.recognitionForTesting
        guard await waitUntil(3, { speech.recognitionForTesting > before }) else { return cannot("another microphone takes over") }
        room.near = nil
        await snooze(1.5)
        speech.rehearse(hearing: "The council")
        check("another microphone begins anew, after what was heard before", state.draft == "Write to Anna The council", otherwise: "“\(state.draft)”")
        let first = speech.recognitionForTesting
        room.near = -23
        guard await waitUntil(3, { speech.recognitionForTesting > first }) else { return cannot("and tells voices apart, too") }
        await snooze(0.5)
        check("only what it heard itself is heard once more", await makesOut("That I am late", { speech.rehearse(hearing: $0) }) { state.draft == "Write to Anna That I am late" }, otherwise: "“\(state.draft)”")
        state.cancelVoice()
        (room.near, room.television) = (nil, nil)
    }

    private func testCallingWithTelevision(_ harness: TestHarness, _ hands: InstantStandIn, _ room: MadeUpRoom) async {
        let state = harness.state, listener = state.wakeListener
        hands.forget()
        room.forget()
        (room.near, room.television) = (nil, nil)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        guard await waitUntil(3, { listener.isListening }) else { return cannot("Wingsuit listens for “Hey Wingsuit”") }
        await snooze(0.6)
        room.television = -45
        guard await waitUntil(3, { listener.isRecognizing }) else { return cannot("a television starts recognition") }
        await snooze(3)
        listener.rehearse(hearing: "The council met on Tuesday")
        let first = listener.recognitionForTesting
        room.near = -23
        let began = SpeechController.clock(), tookOver = await waitUntil(3) { listener.recognitionForTesting > first }
        check("when somebody close begins to talk, another recognition begins with them", tookOver && state.voiceState == .off, String(format: "after %.2f s", SpeechController.clock() - began))
        var second = listener.recognitionForTesting
        await snooze(0.3)
        check("it hears hardly anything from before", room.seconds(second) < SpeechController.clock() - began + 1.3 && room.heard(second, at: -0.2), otherwise: "\(room.seconds(second)) s")
        listener.rehearse(hearing: "Hey Wingsuit")
        check("so “Hey Wingsuit” begins what is said, and calls Wingsuit", await waitUntil(2) { state.voiceState == .listening && state.voiceSource == .wakeWord }, otherwise: "\(state.voiceState)")
        await snooze(max(0, 1.4 - (SpeechController.clock() - began)))
        room.near = nil
        listener.rehearse(hearing: "Hey Wingsuit, open Safari")
        check("the command after it is over when the user is", await waitUntil(3) { listener.isAskingForTesting }, otherwise: "\(state.voiceState)")
        second = listener.recognitionForTesting
        check("and whoever is asked for its last word has heard the name, too", room.heard(second, at: 0.5) && room.seconds(second) > 1.4 && room.seconds(second) < 3.5, otherwise: "\(room.seconds(second)) s")
        listener.rehearse(hearing: "Hey Wingsuit, open Safari.", isFinal: true)
        check("and it is done", await waitUntil(3) { hands.done == ["open Safari"] && state.voiceState == .off }, otherwise: "\(hands.done), “\(state.draft)”")
        check("Wingsuit goes on listening for “Hey Wingsuit”", listener.isListening && !listener.isTakingDownRequest)

        // Called again right after that. For the television, the next recognition has begun by then: too late to have heard much of it, or another takes over.
        await snooze(0.5)
        let again = listener.recognitionForTesting, hadHeard = room.seconds(again)
        room.near = -23
        await snooze(1)
        check("called again right after that, recognition has heard hardly anything from before", listener.recognitionForTesting > again || hadHeard < 0.5, otherwise: "\(hadHeard) s")
        listener.rehearse(hearing: "Hey Wingsuit")
        check("and Wingsuit listens once more", await waitUntil(2) { state.voiceState == .listening && state.voiceSource == .wakeWord }, otherwise: "\(state.voiceState)")
        state.cancelVoice()
        room.near = nil
        await snooze(3)

        // The words a television says itself, in the middle of others and as soft as they are.
        let before = listener.recognitionForTesting
        listener.rehearse(hearing: "And then he said hey Wingsuit show me the way")
        await snooze(0.5)
        check("a television that says it calls nobody", state.voiceState == .off && listener.recognitionForTesting == before, otherwise: "\(state.voiceState)")

        // Its words after the name, until it is known whose they are.
        room.near = -23
        _ = await waitUntil(3) { listener.recognitionForTesting > before }
        await snooze(0.6)
        listener.rehearse(hearing: "Hey Wingsuit")
        guard await waitUntil(2, { state.voiceState == .listening }) else { return cannot("“Hey Wingsuit” calls Wingsuit again") }
        room.near = nil
        listener.rehearse(hearing: "Hey Wingsuit the council")
        await snooze(0.3)
        let shown = state.draft
        room.near = -23
        await snooze(0.7)
        check("a television’s words after the name make way for the user’s",
              await makesOut("Hey Wingsuit volume up", { listener.rehearse(hearing: $0) }) { state.draft == "Volume up" }, otherwise: "“\(shown)”, then “\(state.draft)”")
        state.cancelVoice()
        room.near = nil

        // The switch, while it listens.
        let microphones = listener.recognitionsStarted
        state.setFocusesOnClosestVoice(false)
        check("switched off, the microphone is turned on anew, without telling voices apart", await waitUntil(3) { listener.isListening && listener.recognitionsStarted > microphones }, otherwise: "\(listener.isListening)")
        let off = listener.recognitionForTesting
        room.near = -23
        await snooze(1.6)
        check("then nobody takes over for whoever is close", listener.recognitionForTesting == off, otherwise: "\(listener.recognitionForTesting - off) more")
        state.setFocusesOnClosestVoice(true)
        check("and switched on, somebody does again", await waitUntil(3) { listener.isListening && listener.recognitionForTesting > off })
        state.setListensForWakeWord(false)
        listener.rehearses = false
        state.updateWakeListening()
        (room.near, room.television) = (nil, nil)
    }

    private func testClosestVoiceOff(_ harness: TestHarness, _ room: MadeUpRoom) async {
        let state = harness.state, speech = state.speech
        state.setFocusesOnClosestVoice(false)
        defer { state.setFocusesOnClosestVoice(true) }
        room.forget()
        (room.near, room.television) = (nil, -42)
        guard await listens(state) else { return cannot("listening starts with the switch off") }
        let first = speech.recognitionForTesting
        await snooze(1.2)
        room.near = -22
        speech.rehearse(hearing: "The council")
        await snooze(1.5)
        room.near = nil
        speech.rehearse(hearing: "The council open Safari")
        await snooze(1)
        check("with the switch off, recognition hears everything, and nobody takes over", speech.recognitionForTesting == first && state.draft == "The council open Safari"
              && room.heard(first, at: 0.3) && room.heard(first, at: 1.8) && room.heard(first, at: room.seconds(first) - 0.2), otherwise: "“\(state.draft)”, \(speech.recognitionForTesting - first) more")
        check("and the sound of a television moves the animation, as before", state.voiceLevel > 0 || room.television == nil, otherwise: "\(state.voiceLevel)")
        state.cancelVoice()
        room.television = nil
    }
}
