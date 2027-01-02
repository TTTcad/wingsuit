import AppKit
import AVFoundation

extension SelfTest {
    // MARK: - The microphone that is picked, and the newer recognition that hears the same sound

    /// Stands in for the newer recognition: says what the test has it say, when that wants it to.
    private final class MadeUpHearing: SecondHearing, @unchecked Sendable {
        private let report: @Sendable (String?) -> Void
        private(set) var isOver = false, isCancelled = false
        init(_ report: @escaping @Sendable (String?) -> Void) { self.report = report }
        func take(_ piece: AVAudioPCMBuffer) {}
        func end() { isOver = true }
        func cancel() { isCancelled = true }
        func say(_ words: String?) { report(words) }
    }

    /// Listening didn't even begin: there is nothing more to try.
    private func cannot(_ name: String, _ detail: String = "") { check(name, false, detail) }

    func testHearing() async {
        guard SafeMode.isOn else { return skip("hearing twice", "rehearsed in safe mode only") }
        testPiecesOfSound()
        guard let harness = await sharedHarness() else { return }
        let state = harness.state, speech = state.speech
        guard let hands = state.instant.hands as? InstantStandIn else { return cannot("in safe mode a stand-in takes the place of the Mac") }
        state.instant.catalog.use([InstantApp(bundleID: "com.apple.Notes", name: "Notes")])
        let hearsTooBefore = speech.hearsToo, soundsBefore = state.playsListeningSounds, opensBarBefore = state.opensBarWhileTalking
        let pressOnceBefore = state.pressOnceToTalk, languageBefore = state.voiceLanguage, timingsBefore = state.pressOnceTimings, waitBefore = speech.longestWait
        var hearings: [MadeUpHearing] = []
        speech.hearsToo = { _, report in
            hearings.append(MadeUpHearing(report))
            return hearings.last
        }
        state.setPlaysListeningSounds(false)
        state.setOpensBarWhileTalking(false)
        state.setPressOnceToTalk(true)
        state.setVoiceLanguage(.english)
        state.pressOnceTimings = .pressOnce
        state.mode = .act
        state.draft = ""
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        _ = await waitUntil(10) { state.phase == .idle }
        state.startNewConversation()
        state.hidePanel()
        defer {
            state.cancelVoice()
            speech.hearsToo = hearsTooBefore
            speech.longestWait = waitBefore
            speech.hearsAgainForTesting = false
            speech.chooseMicrophone = { .usual }
            state.setPlaysListeningSounds(soundsBefore)
            state.setOpensBarWhileTalking(opensBarBefore)
            state.setPressOnceToTalk(pressOnceBefore)
            state.setVoiceLanguage(languageBefore)
            state.setDoesSimpleThingsInstantly(false)
            state.pressOnceTimings = timingsBefore
            state.instant.pill.hide()
            state.draft = ""
        }

        func begin() async -> Bool {
            _ = await waitUntil(10) { state.phase == .idle && state.voiceState == .off }
            await snooze(state.doublePressInterval)    // two presses in quick succession open the chat
            state.hidePanel()
            hearings = []
            state.hotKeyDown()
            state.hotKeyUp()
            guard await waitUntil(3, { state.voiceState == .listening }) else { return false }
            await snooze(0.15)    // the microphone settles
            return hearings.count == 1
        }
        /// What Claude was asked, tags and all, since there were so many requests.
        func asked(since count: Int) async -> String? { await waitUntil(8) { harness.received.count > count } ? harness.received.last : nil }
        func isSilent(since count: Int) async -> Bool {
            await snooze(0.3)
            return harness.received.count == count
        }

        // The newer one comes first, as it does most of the time.
        var count = harness.received.count
        guard await begin() else { return cannot("listening starts, and both hear it", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(soundLevel: -25)
        speech.rehearse(hearing: "Open notion and added task for Friday")
        check("while the user talks, the words show as they come", state.draft == "Open notion and added task for Friday", otherwise: state.draft)
        speech.finish()
        check("with the microphone off, the newer one is told that this was all", hearings[0].isOver && state.voiceState == .finishing, otherwise: "\(state.voiceState)")
        hearings[0].say("Open Notion and add a task for Friday.")
        var message = await asked(since: count)
        check("its words go to Claude at once, without waiting for the other’s last", message?.hasSuffix("\nOpen Notion and add a task for Friday.") == true, otherwise: message ?? "nothing")
        check("with the other reading beside them", message?.contains(" [spoken, or perhaps: “Open notion and added task for Friday”]\n") == true, otherwise: message ?? "nothing")
        check("and the chat shows them", state.items.contains { if case .user("Open Notion and add a task for Friday.") = $0.kind { return true } else { return false } })

        // It comes last.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts again", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(soundLevel: -25)
        speech.rehearse(hearing: "Cause the music")
        speech.finish(cutShort: true)
        speech.rehearse(hearing: "Cause the music.", isFinal: true)
        check("the other’s last word alone isn’t all: the newer one is waited for", state.voiceState == .finishing, otherwise: "\(state.voiceState)")
        speech.rehearse(hearing: "Cause the music.", isFinal: true)    // once more changes nothing
        hearings[0].say("Pause the music.")
        check("what was cut short waits in the text field, in its words", await waitUntil(3) { state.voiceState == .off && state.draft == "Pause the music." },
              "\(state.voiceState), “\(state.draft)”")
        check("and nothing went to Claude", await isSilent(since: count))
        state.draft = ""
        state.hidePanel()

        // It never comes, or breaks down.
        for breaksDown in [false, true] {
            count = harness.received.count
            guard await begin() else { return cannot("listening starts once more", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
            speech.rehearse(hearing: "Write a poem about the sea")
            speech.finish()
            speech.rehearse(hearing: "Write a poem about the sea.", isFinal: true)
            let since = SpeechController.clock()
            if breaksDown { hearings[0].say(nil) }
            _ = await waitUntil(5) { state.voiceState == .off }
            let waited = SpeechController.clock() - since
            check("if the newer one \(breaksDown ? "breaks down" : "says nothing"), it isn’t waited for \(breaksDown ? "at all" : "for long")",
                  breaksDown ? waited < 0.5 : waited > HeardTwice.longestWait - 0.1 && waited < HeardTwice.longestWait + 1.5, String(format: "%.2f s", waited))
            message = await asked(since: count)
            check("and the other’s words go", message?.hasSuffix(" [spoken]\nWrite a poem about the sea.") == true, otherwise: message ?? "nothing")
            if !breaksDown { check("the late one is told to stop", hearings[0].isCancelled) }
        }

        // The same words, only written another way.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for the same words", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Put them side by side")
        speech.finish()
        hearings[0].say("Put them side-by-side.")
        message = await asked(since: count)
        check("the same words need no second reading", message?.hasSuffix(" [spoken]\nPut them side by side") == true, otherwise: message ?? "nothing")

        // Only the newer one has made anything out.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for soft words", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(soundLevel: -60)    // the room
        for _ in 0..<6 {
            speech.rehearse(soundLevel: -24, voicedFor: 0.1)
            await snooze(0.1)
        }
        speech.finish()
        speech.rehearse(hearing: nil, isFinal: true)
        hearings[0].say("Open the calendar for next week.")
        message = await asked(since: count)
        check("what only the newer one made out counts, if somebody was heard talking", message?.hasSuffix(" [spoken]\nOpen the calendar for next week.") == true, otherwise: message ?? "nothing")
        count = harness.received.count
        guard await begin() else { return cannot("listening starts in a quiet room", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.finish()
        speech.rehearse(hearing: nil, isFinal: true)
        hearings[0].say("Thank you for watching.")
        _ = await waitUntil(3) { state.voiceState == .off }
        check("but not in a quiet room", await isSilent(since: count) && state.draft.isEmpty, otherwise: state.draft)

        // A command goes as it was heard, and at once.
        state.setDoesSimpleThingsInstantly(true)
        hands.forget()
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for a command", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Volume up")
        let since = SpeechController.clock()
        speech.finish()
        speech.rehearse(hearing: "Volume up.", isFinal: true)
        check("a command waits for nobody", await waitUntil(2) { hands.done.count == 1 && state.voiceState == .off }, "\(hands.done)")
        check("not even a moment", SpeechController.clock() - since < HeardTwice.longestWait, String(format: "%.2f s", SpeechController.clock() - since))
        hands.forget()
        guard await begin() else { return cannot("listening starts for a misheard command", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Volume cup")
        speech.finish()
        hearings[0].say("Volume up.")
        check("one that only the newer one got right is done, too", await waitUntil(3) { hands.done.count == 1 && state.voiceState == .off }, "\(hands.done)")
        check("and neither went to Claude", await isSilent(since: count))
        state.setDoesSimpleThingsInstantly(false)

        // “Never mind” is understood as it is.
        check("what is for Wingsuit itself is known", state.isForWingsuitItself("Never mind.") && !state.isForWingsuitItself("Open the calendar") && !state.isForWingsuitItself("Yes"))
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for “never mind”", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Never mind")
        speech.finish()
        speech.rehearse(hearing: "Never mind.", isFinal: true)
        check("“never mind” counts as it was heard", await waitUntil(2) { state.voiceState == .off }, "\(state.voiceState)")
        hearings[0].say("Never mine")
        check("and a late reading of it changes nothing", await isSilent(since: count) && state.draft.isEmpty, otherwise: state.draft)

        // The newer one is there first, with nothing that counts by itself: a voice too soft to stand out.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for a whisper") }
        speech.finish()
        hearings[0].say("Open my notes.")
        check("words that don’t count alone end nothing: the other may still have some", state.voiceState == .finishing, otherwise: "\(state.voiceState)")
        speech.rehearse(hearing: "Open my boats", isFinal: true)
        message = await asked(since: count)
        check("and then they do", message?.contains(" [spoken, or perhaps: “Open my boats”]\n") == true && message?.hasSuffix("\nOpen my notes.") == true, otherwise: message ?? "nothing")

        // The other hasn't come to the end yet.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for an unfinished reading") }
        speech.rehearse(hearing: "Send the report to Sam")
        speech.finish()
        hearings[0].say("Send the report to Sam and Alex.")
        message = await asked(since: count)
        check("the beginning of the same words is no other reading", message?.hasSuffix(" [spoken]\nSend the report to Sam and Alex.") == true, otherwise: message ?? "nothing")

        // The older one ends by itself, as it does after a minute.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for a minute") }
        speech.rehearse(hearing: "Write a long letter")
        speech.rehearse(hearing: "Write a long letter", isFinal: true)
        check("once it ends by itself, the microphone is off, and the chat says so", state.voiceState == .finishing && hearings[0].isOver, otherwise: "\(state.voiceState)")
        hearings[0].say("Write a long ladder.")
        check("and its words go or wait as before", await waitUntil(3) { state.voiceState == .off })
        if harness.received.count == count { _ = await waitUntil(1) { harness.received.count > count } }
        state.draft = ""

        // A “yes” to Claude's question: one that only one of the two heard allows nothing, whichever heard it, and whichever is done first.
        for (first, second, comesFirst, allows) in [("Yeah", "No.", true, false), ("Yeah", "Nah", false, false), ("Yes", "Yes.", true, true), ("Yes", "Yes.", false, true), ("Yes", "Yeah.", true, true), ("Yes", nil, true, true)]
            as [(String, String?, Bool, Bool)] {
            _ = await waitUntil(10) { state.phase == .idle && state.voiceState == .off }
            let steps: JSONValue = [["tool": "screenshot"], ["tool": "request_approval", "args": ["action": "Send it"], "echo": true]]
            let name = "“\(first)” and “\(second ?? "nothing")”"
            guard state.sendWithChatClosed(TestHarness.request("Send it", steps), mode: .act), await waitUntil(6, { state.approval != nil && state.approvalCanBeAllowed })
            else { return cannot("Claude asks before \(name)", "\(state.phase)") }
            await snooze(state.doublePressInterval)
            hearings = []
            state.hotKeyDown()
            state.hotKeyUp()
            guard await waitUntil(3, { state.voiceState == .listening && hearings.count == 1 }) else { return cannot("listening starts for \(name)", "\(state.voiceState), \(hearings.count)") }
            await snooze(0.15)
            speech.rehearse(soundLevel: -25)
            speech.rehearse(hearing: first)
            speech.finish()
            if comesFirst, let second { hearings[0].say(second) }
            speech.rehearse(hearing: first, isFinal: true)
            if !comesFirst, let second { hearings[0].say(second) }
            _ = await waitUntil(3) { state.voiceState == .off }
            check("\(name)\(comesFirst ? "" : ", said last,") \(allows ? "allows it" : "allows nothing")", allows ? await waitUntil(5) { state.phase == .idle } && state.approval == nil
                  : state.approval != nil && state.hint?.text == AppState.sayItAgainHint, "\(state.approval == nil ? "no question" : "still asked"), \(state.hint?.text ?? "no remark")")
            if state.phase != .idle { state.stop() }
        }

        // What waits in the text field is still known to be spoken, until it has gone.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts for words that wait") }
        speech.rehearse(hearing: "Cause the music")
        speech.finish(cutShort: true)
        speech.rehearse(hearing: "Cause the music", isFinal: true)
        hearings[0].say("Pause the music.")
        _ = await waitUntil(3) { state.voiceState == .off && state.draft == "Pause the music." }
        state.editDraft("Pause the music. And close the door")
        state.submitDraft()
        message = await asked(since: count)
        check("words that waited in the text field go as spoken, with their other reading", message?.contains(" [spoken, or perhaps: “Cause the music”]\n") == true
              && message?.hasSuffix("\nPause the music. And close the door") == true, otherwise: message ?? "nothing")
        _ = await waitUntil(10) { state.phase == .idle }
        count = harness.received.count
        state.showPanel(focus: false)
        state.editDraft("Pause the music. It is too loud")
        state.submitDraft()
        message = await asked(since: count)
        check("and words typed later go as typed", message?.contains("[spoken") == false, otherwise: message ?? "nothing")

        // “No” answers a question, and what was typed before stays typed, though it begins with the same word.
        let asks: JSONValue = [["tool": "screenshot"], ["tool": "request_approval", "args": ["action": "Send it"], "echo": true], ["say": "Right."]]
        _ = await waitUntil(10) { state.phase == .idle && state.voiceState == .off }
        guard state.sendWithChatClosed(TestHarness.request("Send it", asks), mode: .act), await waitUntil(6, { state.approval != nil }) else { return cannot("Claude asks again") }
        await snooze(state.doublePressInterval)
        state.editDraft("No, use the other folder")
        hearings = []
        state.hotKeyDown()
        state.hotKeyUp()
        guard await waitUntil(3, { state.voiceState == .listening && hearings.count == 1 }) else { return cannot("listening starts for “No”", "\(state.voiceState), \(hearings.count)") }
        await snooze(0.15)
        speech.rehearse(soundLevel: -25)
        speech.rehearse(hearing: "No")
        speech.finish()
        speech.rehearse(hearing: "No", isFinal: true)
        check("what was typed before stays, and isn’t taken for spoken", await waitUntil(3) { state.voiceState == .off && state.approval == nil }
              && state.draft == "No, use the other folder" && state.spokenWords(in: state.draft) == nil, otherwise: "“\(state.draft)”, \(state.approval == nil ? "answered" : "still asked")")
        state.editDraft("")
        _ = await waitUntil(10) { state.phase == .idle }

        // Given up while it is waited for.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts, to be given up", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Delete the folder")
        speech.finish()
        speech.rehearse(hearing: "Delete the folder.", isFinal: true)
        state.cancelVoice()
        check("given up meanwhile, the newer one is told to stop", hearings[0].isCancelled)
        hearings[0].say("Delete the folder.")
        check("and nothing comes of it", await isSilent(since: count) && state.voiceState == .off)

        // Another microphone takes over in the middle.
        count = harness.received.count
        guard await begin() else { return cannot("listening starts, and a microphone goes", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        speech.rehearse(hearing: "Write an email to Sam")
        speech.rehearseAnotherMicrophone()
        check("another microphone takes over, and the newer one begins again with it", await waitUntil(3) { hearings.count == 2 } && hearings[0].isCancelled, "\(hearings.count)")
        speech.rehearse(hearing: "about a school trip")
        speech.finish()
        hearings[0].say("Nobody hears this")
        hearings[1].say("about the school trip.")
        message = await asked(since: count)
        check("what was said before stays in front of its words", message?.hasSuffix("\nWrite an email to Sam about the school trip.") == true, otherwise: message ?? "nothing")

        // One that delivers nothing.
        var silent: [MicrophoneChoice] = []
        speech.chooseMicrophone = { silent.isEmpty ? .instead(7) : .usual }
        speech.noteMicrophone = { finding, choice in if finding == .heard(.silent) { silent.append(choice) } }
        count = harness.received.count
        guard await begin() else { return cannot("listening starts with a microphone that is off", "\(state.voiceState), \(hearings.count) hear it, \(state.phase), chat open: \(state.panel?.isVisible == true)") }
        for _ in 0..<8 {
            speech.rehearse(soundLevel: -100)
            await snooze(0.1)
        }
        check("a microphone that delivers nothing is left", silent == [.instead(7)], otherwise: "\(silent)")
        check("for another, at once", await waitUntil(2) { hearings.count == 2 } && state.voiceState == .listening, "\(hearings.count), \(state.voiceState)")
        for _ in 0..<8 {
            speech.rehearse(soundLevel: -100)
            await snooze(0.1)
        }
        check("with no other, it stays", hearings.count == 2 && state.voiceState == .listening, otherwise: "\(hearings.count), \(state.voiceState)")
        state.cancelVoice()

        // One that only hisses, as a dock can with nothing plugged into it.
        for (level, expected) in [(-80.0, [Microphones.Finding.nobodyHeard]), (-50, [.heard(.works)])] {
            var found: [Microphones.Finding] = []
            speech.noteMicrophone = { finding, _ in found.append(finding) }
            guard await begin() else { return cannot("listening starts with a hiss") }
            for _ in 0..<3 { speech.rehearse(soundLevel: level) }
            speech.finish()
            speech.rehearse(hearing: nil, isFinal: true)
            hearings[0].say("")
            _ = await waitUntil(3) { state.voiceState == .off }
            check("nobody heard, and nothing louder than \(Int(level)) dB: \(expected == [.nobodyHeard] ? "nothing may be plugged in" : "the microphone works")", found == expected, otherwise: "\(found)")
        }
        speech.noteMicrophone = { _, _ in }
        speech.chooseMicrophone = { .usual }

        testMicrophoneSetting(state)
    }

    private func testMicrophoneSetting(_ state: AppState) {
        let before = state.wantedMicrophone
        defer { state.setWantedMicrophone(before) }
        check("at first, the microphone is picked by itself", before == .automatic)
        let plugged = MicrophoneChoice.Wanted.one(identifier: "plugged", name: "USB Microphone"), devices = MicrophoneRow.madeUp
        state.setWantedMicrophone(plugged)
        check("another is remembered", AppState(defaults: state.defaults).wantedMicrophone == plugged)
        check("Settings lists what is connected", MicrophoneRow.choices(devices, wanted: .automatic) == [.one(identifier: "own", name: "MacBook Air Microphone"), plugged])
        let gone = MicrophoneChoice.Wanted.one(identifier: "gone", name: "Old One")
        check("and the one picked, while it isn’t", MicrophoneRow.choices(devices, wanted: gone).last == gone && MicrophoneRow.name(gone, devices) == "Old One (not connected)")
        let renamed = MicrophoneChoice.Wanted.one(identifier: "plugged", name: "Its old name")
        check("one that is called something else by now is still picked", MicrophoneRow.choices(devices, wanted: renamed)[1] == renamed && MicrophoneRow.name(renamed, devices) == "USB Microphone")
        check("the line below says which is used", MicrophoneRow.footnote(.automatic, inUse: "USB Microphone", devices: devices) == "One you’ve plugged in, or else your Mac’s own. Now: USB Microphone."
              && MicrophoneRow.footnote(.automatic, inUse: nil, devices: []).hasSuffix("None is connected.")
              && MicrophoneRow.footnote(gone, inUse: "USB Microphone", devices: devices) == "Until it’s connected, Wingsuit picks one. Now: USB Microphone.")
    }

    /// The sound of a certain device, as it is put together for recognition.
    private func testPiecesOfSound() {
        guard let pieces = SoundPieces(sampleRate: 48_000) else { return cannot("sound of 48,000 samples a second can be heard") }
        check("sound at no rate at all can’t", SoundPieces(sampleRate: 0) == nil)
        // A device’s short pieces: two buffers, one with two channels side by side and one with one. Only the second channel is in use.
        var heard: [AVAudioPCMBuffer] = [], sent = 0
        for _ in 0..<30 {
            var pair = [Float](repeating: 0, count: 1024), single = [Float](repeating: 0, count: 512)
            for frame in 0..<512 { pair[frame * 2 + 1] = Float(sent + frame) / 100_000 }
            sent += 512
            pair.withUnsafeMutableBytes { pair in
                single.withUnsafeMutableBytes { single in
                    let list = AudioBufferList.allocate(maximumBuffers: 2)
                    defer { free(list.unsafeMutablePointer) }
                    list[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(pair.count), mData: pair.baseAddress)
                    list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(single.count), mData: single.baseAddress)
                    if let copy = SoundPieces.copied(list.unsafePointer) { pieces.take(copy) { heard.append($0) } }
                }
            }
        }
        check("it comes in pieces of a tenth of a second", heard.count == sent / 4800 && heard.allSatisfy { $0.frameLength == 4800 && $0.format.channelCount == 1 && $0.format.sampleRate == 48_000 },
              otherwise: "\(heard.count) pieces")
        let samples = heard.flatMap { piece in (0..<4800).map { piece.floatChannelData![0][$0] } }
        check("nothing is lost, and the channels not in use don’t weaken it", samples.enumerated().allSatisfy { abs($0.element - Float($0.offset) / 100_000) < 0.000_01 })
        let nothing = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(nothing.unsafeMutablePointer) }
        nothing[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
        check("a piece without sound is none", SoundPieces.copied(nothing.unsafePointer) == nil)

        // Eight inputs, with a voice in the third, and a little hiss in the others.
        var channels = OneChannel(), voice: [Float] = [], mixed: [Float] = []
        for piece in 0..<20 {
            var all = [[Float]](repeating: [Float](repeating: 0, count: 480), count: 8)
            for frame in 0..<480 {
                for channel in 0..<8 { all[channel][frame] = Float((frame * 7919 + channel * 31) % 100 - 50) / 5_000_000 }
                all[2][frame] = piece < 5 ? 0 : 0.2 * Float(sin(Double(piece * 480 + frame) * 0.05))
            }
            voice += all[2]
            mixed += channels.mixed(all)
        }
        check("the hiss of empty inputs doesn’t make the voice weaker", zip(voice, mixed).dropFirst(5 * 480).allSatisfy { abs($0 - $1) < 0.000_1 })
        // A cable is plugged into the second input, with a bang.
        var inputs = OneChannel(), after: [Float] = []
        for piece in 0..<60 {
            let voice = (0..<480).map { 0.02 * Float(sin(Double(piece * 480 + $0) * 0.05)) }
            let other = [Float](repeating: piece == 10 ? 1 : 0, count: 480)
            let mixed = inputs.mixed([voice, other])
            if piece > 10 { after += zip(voice, mixed).map { abs($0 - $1) } }
        }
        check("a bang in another input doesn’t shut the voice out", after.allSatisfy { $0 < 0.000_1 }, "\(after.max() ?? 0)")
        let two = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!, frameCapacity: 441)!
        two.frameLength = 441
        for index in 0..<441 { (two.floatChannelData![0][index], two.floatChannelData![1][index]) = (0, Float(index) / 1000) }
        let one = OneChannelTap().mixed(two)
        check("the same with the microphone macOS uses, in its second input", one?.format.channelCount == 1 && one?.frameLength == 441 && one?.floatChannelData?[0][440] == 0.44
              && SpeechController.decibels(of: one!) > -20)
        check("one channel stays as it is", OneChannelTap().mixed(one!) == nil)
    }
}
