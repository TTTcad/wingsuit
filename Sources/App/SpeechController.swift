import AVFoundation
import Speech

/// Which language to listen for.
enum VoiceLanguage: String, CaseIterable, Identifiable {
    case system, english, french, spanish, german, italian, portuguese, dutch, japanese, korean, chinese

    var id: String { rawValue }

    /// Each language in its own words, so it can be found by those who speak it.
    var title: String {
        switch self {
        case .system: return "Same as this Mac"
        case .english: return "English"
        case .french: return "Français"
        case .spanish: return "Español"
        case .german: return "Deutsch"
        case .italian: return "Italiano"
        case .portuguese: return "Português"
        case .dutch: return "Nederlands"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .chinese: return "中文"
        }
    }

    /// The language's name in English, as a sentence in Settings names it: “French”, not “Français”.
    var nameInEnglish: String {
        let code = codes?.language ?? Locale.current.language.languageCode?.identifier ?? "en"
        return Locale(identifier: "en_US").localizedString(forLanguageCode: code) ?? title
    }

    /// The language as an identifier such as “fr”; for this Mac's own, with its script if it says, as in “sr-Latn”.
    var identifier: String {
        codes?.language ?? Locale.current.language.maximalIdentifier
    }

    /// The language, and where it is spoken when the user's own region does not speak it.
    private var codes: (language: String, fallback: String)? {
        switch self {
        case .system: return nil
        case .english: return ("en", "en-US")
        case .french: return ("fr", "fr-FR")
        case .spanish: return ("es", "es-ES")
        case .german: return ("de", "de-DE")
        case .italian: return ("it", "it-IT")
        case .portuguese: return ("pt", "pt-BR")
        case .dutch: return ("nl", "nl-NL")
        case .japanese: return ("ja", "ja-JP")
        case .korean: return ("ko", "ko-KR")
        case .chinese: return ("zh", "zh-CN")
        }
    }

    /// The speech recognition locale to use, preferring the user's own region.
    func locale() -> Locale {
        guard let codes else { return Locale.current }
        let languageCode = codes.language
        let supported = SFSpeechRecognizer.supportedLocales()
        let region = Locale.current.region?.identifier ?? "US"
        let preferred = ["\(languageCode)-\(region)", codes.fallback]
        for identifier in preferred {
            if let match = supported.first(where: { $0.identifier.replacingOccurrences(of: "_", with: "-") == identifier }) {
                return match
            }
        }
        return supported.first { $0.language.languageCode?.identifier == languageCode } ?? Locale(identifier: preferred[1])
    }
}

/// Turns speech into text using Apple's built-in speech recognition.
@MainActor
final class SpeechController {
    /// The microphone is on.
    var onStarted: (() -> Void)?
    /// Text heard so far; called repeatedly while the user speaks.
    var onPartial: ((String) -> Void)?
    /// The microphone is off again. The last words are still being worked out.
    var onFinishing: (() -> Void)?
    /// Listening ended. The text is empty if nothing was understood. It is not
    /// complete if the user may have said more than this.
    var onFinished: ((_ text: String, _ isComplete: Bool) -> Void)?
    /// Listening could not start or broke down. The message is for the user;
    /// the remedy says where in System Settings it can be fixed, if it can.
    var onFailure: ((_ message: String, _ remedy: Hint.Action?) -> Void)?
    /// Loudness from 0 to 1, for the microphone animation.
    var onLevel: ((Float) -> Void)?
    /// When what was heard so far is a whole command that is done at once, such as “volume up”, how long a quiet after it
    /// is enough; nil for everything else. Asked after `onPartial`. See `InstantQuiet`.
    var quietForCommand: (() -> CommandQuiet?)?
    /// Whether it is none yet, but may be the beginning of one that goes at once, such as “volume”. See `InstantBeginnings`.
    var mayBecomeCommand: (() -> Bool)?

    /// With “Focus on the closest voice” on, how loud the user usually is; nil while it is off. Asked whenever a microphone is turned on.
    var closestVoice: () -> UsualLoudness? = { nil }
    /// Which microphone to listen with: see `MicrophoneChoice`. Asked whenever one is turned on.
    var chooseMicrophone: @MainActor () -> MicrophoneChoice = { .usual }
    /// What that is called, by a name that only tells it from others.
    var microphoneName: @MainActor (MicrophoneChoice) -> String? = { SafeMode.isOn ? "self-test" : Microphones.nameNow($0) }
    /// This one delivers no sound: another is to be picked from now on.
    var noteMicrophone: @MainActor (Microphones.Finding, MicrophoneChoice) -> Void = { if !SafeMode.isOn { Microphones.note($0, about: $1) } }
    /// What was known of the closest voice in the listening going on, or in the last. Nil: nobody near was heard, or it was off.
    private(set) var voiceHeard: VoiceHeard?
    /// Nobody asked for this listening: only what somebody near says counts, not a television. Set after `start`.
    var countsOnlySomebodyNear = false
    /// With that, what was known of the voice in the request before. Whoever goes on is about as loud. Set after `start`.
    var voiceBefore: VoiceHeard?

    /// Makes another recognition that hears the same sound, if there is one for the language: see `HeardTwice`. What it has made out is reported once.
    var hearsToo: @MainActor (Locale, @escaping @Sendable (String?) -> Void) -> SecondHearing? = NewerRecognition.start
    /// Whether these words mean something to Wingsuit itself, such as “yes” to a question, or “never mind”. Those count as they were heard first.
    var meansSomethingItself: ((String) -> Bool)?
    /// Whether these words would allow what Claude asks for: the one thing that both have to agree on, so the newer recognition is waited for.
    var allowsSomething: ((String) -> Bool)?
    /// Another reading of what was heard last, if the two differ. Claude is told.
    private(set) var otherReading: String?
    private(set) var isDisputed = false
    /// The one that shows the words has said its last.
    private var isLiveOver = false

    /// Why speech recognition gave up.
    enum Trouble: Equatable, Sendable {
        /// macOS only recognises speech for apps while Dictation or Siri is on.
        case dictationIsOff
        case nothingHeard
        case other(String)

        init(_ error: Error) {
            let error = error as NSError
            if error.domain == "kLSRErrorDomain", error.code == 201 {
                self = .dictationIsOff
            } else if error.domain == "kAFAssistantErrorDomain", error.code == 1110 {
                self = .nothingHeard
            } else {
                self = .other("\(error.domain) \(error.code): \(error.localizedDescription)")
            }
        }
    }

    private enum Stage {
        case idle
        /// Asking for permission and starting the microphone.
        case starting
        case listening
        /// The microphone is off and the last words are being worked out.
        case finishing
    }

    private var stage: Stage = .idle
    /// Changes whenever a listening session starts or ends; stale callbacks are ignored.
    private var sessionID = 0
    /// Changes as well when another microphone takes over during a session...
    private var microphoneID = 0
    /// ...and when another recognition does.
    private var recognitionID = 0
    private var finishRequestedWhileStarting = false
    private var open: OpenMicrophone?
    /// Which one that is, or was last, and whether it has delivered anything but silence.
    private var choice = MicrophoneChoice.usual
    private var silence = SilentMicrophone()
    private var firstSoundTimer: Task<Void, Never>?
    /// The microphone's sound goes to recognition through this, and nowhere else.
    private var relay: SoundRelay<AVAudioPCMBuffer>?
    /// Or through this, with “Focus on the closest voice” on.
    private var focus: FocusedMicrophone?
    /// Another recognition is hearing all of it once more, and this is what it has made out so far. `spoken` stands until it has caught up.
    private var again: (spoken: SpokenText, progress: CatchingUp)?
    private var catchUpTimer: Task<Void, Never>?
    /// By then, the recognition going on has heard what there was before it, if it began with that: see `CatchingUp.latest`.
    private var hearsAgainUntil = 0.0
    /// What was known of the closest voice after the last piece of sound.
    private var near: NearReport?
    /// Somebody near has been heard since listening began, or perhaps. That stands, also if a television turns out to talk for longer than they did.
    private var somebodyWasNear = false
    /// When words came in last that don't count, as nobody can tell yet whose they are: see `countsWords`.
    private var undecidedWordsAt: Double?
    /// A television goes on and on. Whoever says something and is silent after that for so long, in seconds, is the user, however softly they were heard...
    private static let silentLikeUser = 2.0
    /// ...and most probably is after so long, when listening ends before that, or when they press the shortcut meanwhile.
    private static let silentAtTheEnd = 1.5
    private static let silentWhenPressed = 1.0
    /// The microphone it listens with, by a name that only tells it from others.
    private var microphone: String?
    /// What the recognition going on gets of it.
    private var sound: RecognitionSound?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    /// Hears what `task` does, from the same moment on.
    private var second: SecondHearing?
    /// What it has made out, once it has said so.
    private var secondWords: String?
    /// What was said before any of the sound it hears, as with another microphone.
    private var beforeSecond = ""
    /// Only its words are still waited for. By then, it was certain whether that is all the user said.
    private var awaitsSecond: (isComplete: Bool, timer: Task<Void, Never>)?
    private var locale = Locale.current
    /// False for the moment between one microphone and the next.
    private var isHearing = false
    private var microphoneChanges = 0
    private static let maximumMicrophoneChanges = 5
    private var spoken = SpokenText()
    /// When listening started, and when there were last new words; on `Self.clock`.
    private var startedAt = 0.0
    private var lastWordsAt: Double?
    /// When the words last said more, and weren't only written another way: an “umm” after that is somebody thinking.
    private var newWordsAt: Double?
    /// Tells someone talking from the sound of the room, from the microphone's level.
    private var activity = VoiceActivity()
    /// Listening ended although the user may still have been talking.
    private var wasCutShort = false
    /// The last words can take this long to be worked out, in seconds...
    var longestWait = 4.0
    /// ...but a whole command doesn't wait for recognition's last word any longer than this.
    var longestWaitForCommand = QuickEnd.usualWait
    /// When listening ends by itself. Nil: only when `finish()` is called.
    private var timings: ListeningTimings?
    /// After what was heard so far, a quiet of this many seconds ends listening, if it ends by itself. Nil: as `timings`
    /// have it. The app sets it whenever new words come in.
    var quietThatEnds: Double?
    /// Whether what was heard so far sounds finished; see `VoiceInput`.
    var soundsFinished: Bool?
    private var silenceTimer: Task<Void, Never>?
    private var finishTimer: Task<Void, Never>?
    /// `quietForCommand` for what was heard last, when it goes, and the wait for that once the microphone is off, which was at
    /// `stoppedAt`.
    private var command: CommandQuiet?
    private var quickEnd = QuickEnd()
    /// The user has said that there is more to come, so what was heard before that is no command. When it is all heard again, that
    /// holds until there are more words than these.
    private var hasMoreToSay = false
    private var wordsBeforeMore = 0
    /// How many words there were when somebody took over what was being listened to, and when that was: see `takeOver`.
    private var wordsTakenOver = 0
    private var takenOverAt: Double?
    private var commandTimer: Task<Void, Never>?
    private var stoppedAt = 0.0
    /// The microphone is off, and recognition has yet to hear what was only kept since it was asked for its last word.
    private var keptSoundIsUnheard = false
    /// When the user let go of the shortcut, or ended listening in another way, while their voice may still be going on: see `LettingGo`.
    private var letGoAt: Double?
    /// When the microphone last delivered a piece of sound.
    private var lastPieceAt: Double?
    /// The first moments of sound from a microphone that has just been turned on are passed over, in seconds.
    private static let settling = 0.1
    /// Whoever takes over may have begun to talk just before, in seconds: see `takeOver`.
    private static let keptWhenTakenOver = 1.0

    /// Seconds on a clock that only goes forward.
    nonisolated static func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    var isActive: Bool { stage != .idle }
    /// Listening was asked to end before the microphone was even on: it ends as soon as it is.
    var finishesAsSoonAsStarted: Bool { finishRequestedWhileStarting }
    /// The microphone picked up speech-like sound while listening went on, or the last time it did,
    /// apart from Wingsuit's own sounds. Together with no words, someone probably talked and was not understood.
    var heardSpeechLikeSound: Bool { activity.lastUserSpeechAt != nil }

    // MARK: Control

    /// Starts listening. With `stopsOnSilence`, listening ends by itself shortly
    /// after the user stops talking, as it does for the chat's microphone button;
    /// otherwise call `finish()`.
    func start(language: VoiceLanguage, stopsOnSilence: Bool) {
        start(language: language, timings: stopsOnSilence ? .microphoneButton : nil)
    }

    /// Starts listening. With `timings`, listening ends by itself when they say so;
    /// without, only when `finish()` is called.
    func start(language: VoiceLanguage, timings: ListeningTimings?) {
        guard stage == .idle else { return }
        stage = .starting
        sessionID += 1
        spoken = SpokenText()
        startedAt = Self.clock()
        lastWordsAt = nil
        newWordsAt = nil
        command = nil
        quickEnd = QuickEnd(longestWait: longestWaitForCommand)
        hasMoreToSay = false
        wordsTakenOver = 0
        takenOverAt = nil
        letGoAt = nil
        lastPieceAt = nil
        activity = VoiceActivity()
        voiceHeard = nil
        countsOnlySomebodyNear = false
        voiceBefore = nil
        somebodyWasNear = false
        undecidedWordsAt = nil
        microphoneChanges = 0
        wasCutShort = false
        (otherReading, isDisputed) = (nil, false)
        beforeSecond = ""
        finishRequestedWhileStarting = false
        self.timings = timings
        quietThatEnds = nil
        soundsFinished = nil
        let id = sessionID
        Task { await self.begin(language: language, id: id) }
    }

    /// Sound picked up during the next `seconds` is not taken for the user talking,
    /// for example while a sound of Wingsuit's own plays.
    func ignoreSound(for seconds: Double) {
        guard stage == .listening else { return }
        let now = Self.clock()
        activity.ignore(until: now + seconds)
        // What has been heard since the last piece of sound comes on top of that.
        ignoreOwnSound(for: seconds + min(max(0, now - (lastPieceAt ?? now)), 0.3))
    }
    /// The same, but only for telling voices apart: for a sound that is over soon, and that somebody may talk through.
    func ignoreOwnSound(for seconds: Double) {
        guard stage == .listening else { return }
        focus?.ignoreOwnSound(for: seconds)
    }

    /// The user ends listening, and what was heard is delivered. They may still be saying the last word: the microphone
    /// stays on until their voice is over, half a second at most (see `LettingGo`). Asked again, it goes off at once.
    /// `cutShort` says that the user may not have finished talking; it then goes off at once, too.
    func finish(cutShort: Bool = false) {
        switch stage {
        case .idle, .finishing:
            return
        case .starting:
            finishRequestedWhileStarting = true
        case .listening:
            guard !cutShort, letGoAt == nil, soundIsComing else { return endListening(cutShort: cutShort) }
            letGoAt = Self.clock()
            checkWhetherDone()
        }
    }

    /// The microphone is on, and delivers sound.
    private var soundIsComing: Bool { isHearing && (open != nil || soundIsMadeUpForTesting) }
    /// The self-test makes up the microphone's sound, piece by piece, as the real one would deliver it.
    var soundIsMadeUpForTesting = false
    /// In the self-test, whether a recognition that takes over hears it all again, or only what comes then.
    var hearsAgainForTesting = false

    /// The microphone goes off, and what was heard is delivered once the last words are worked out.
    private func endListening(cutShort: Bool = false) {
        guard stage == .listening else { return }
        stage = .finishing
        wasCutShort = cutShort
        stoppedAt = Self.clock()
        hasMoreToSay = false    // whatever comes now is all there is
        silenceTimer?.cancel()
        // Between two microphones nobody is working on the last words.
        guard isHearing else { return deliver(isComplete: false) }
        stopMicrophone()
        // It gets what was held back. Or it has heard somebody else, and another hears all of it before the last words are worked out.
        if focus?.finish() == false { hearAnew() }
        stopSending()
        onFinishing?()
        guard stage == .finishing else { return }
        // Recognition was asked for its last word on a command, and what came after that was only kept.
        keptSoundIsUnheard = quickEnd.hasKeptVoice(facts)
        if quickEnd.isAsking, !quickEnd.awaitsAnswer {
            guard keptSoundIsUnheard else { return deliver(isComplete: true) }
            hearKeptSound()
        }
        waitForCommand()
        // Recognition normally answers within a second. If it does not, the
        // last words may be missing.
        waitForLastWords()
    }

    private func waitForLastWords() {
        finishTimer?.cancel()
        let id = sessionID, wait = longestWait + timeToHearAgain
        finishTimer = Task { [weak self] in
            await snooze(wait)
            guard let self, !Task.isCancelled, self.sessionID == id else { return }
            self.deliver(isComplete: false)
        }
    }

    /// Another recognition is hearing it all once more, and needs this much longer for its last words, in seconds.
    private var timeToHearAgain: Double { max(0, hearsAgainUntil - Self.clock()) }

    /// The user takes over the listening going on, as with a press of the shortcut while Wingsuit listens on after a
    /// reply: what was heard so far stays, the microphone stays on, and from now on listening ends by `timings`, as if
    /// it had started now. Nil: only when `finish()` is called. Does nothing once the last words are being worked out.
    func takeOver(timings: ListeningTimings?) {
        guard stage == .starting || stage == .listening else { return }
        self.timings = timings
        // Now somebody has asked for it. What was made out before without anybody near was a television's, say, and is let go, as long as that goes on.
        let didNotCount = !countsWords && !spoken.text.isEmpty, hasHeardOthers = didNotCount && !isSilent(for: Self.silentWhenPressed)
        countsOnlySomebodyNear = false
        undecidedWordsAt = nil
        silenceTimer?.cancel()
        silenceTimer = nil
        // While starting, the rules count from when the microphone is on, as always.
        guard stage == .listening else { return }
        let now = Self.clock()
        startedAt = now
        // Words heard before are kept; the quiet after them counts from now, so that there is time to say more. Also
        // when they are a whole command: whoever takes over has something to add. Recognition that was asked for its
        // last word on that says it first.
        if lastWordsAt != nil || (didNotCount && !hasHeardOthers) { lastWordsAt = now }
        command = nil
        // With “Focus on the closest voice” on, all of that may be heard once more for reasons of its own, and written a little differently.
        hasMoreToSay = quickEnd.isAsking || (focus != nil && !hasHeardOthers && !spoken.text.isEmpty)
        wordsBeforeMore = spoken.wordCount
        wordsTakenOver = hasHeardOthers ? 0 : spoken.wordCount
        takenOverAt = now
        quickEnd.goOn()
        letGoAt = nil
        if hasHeardOthers {
            spoken = SpokenText()
            beforeSecond = ""
            focus?.forgetRecent(keeping: Self.keptWhenTakenOver)
            startRecognition()
        } else if didNotCount {
            onPartial?(spoken.text)    // nothing of it has been shown
            guard stage == .listening else { return }
        }
        checkWhetherDone()
    }

    /// Stops listening and delivers nothing.
    func cancel() {
        guard stage != .idle else { return }
        tearDown()
    }

    // MARK: Starting up

    private func begin(language: VoiceLanguage, id: Int) async {
        // Stopped before this had even begun: nothing is asked for, and the microphone stays off.
        guard id == sessionID else { return }
        locale = language.locale()
        // In safe mode the self-test plays the part of the microphone; see `rehearse`.
        if !SafeMode.isOn {
            let speechStatus = await Self.requestSpeechAuthorization()
            guard id == sessionID else { return }
            guard speechStatus == .authorized else {
                fail("Speech Recognition is turned off for Wingsuit.", remedy: .openVoiceSettings)
                return
            }

            let microphoneAllowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard id == sessionID else { return }
            guard microphoneAllowed else {
                fail("The microphone is turned off for Wingsuit.", remedy: .openVoiceSettings)
                return
            }

            guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
                  recognizer.isAvailable else {
                fail("Speech recognition isn’t available right now. Check your internet connection, or try typing.")
                return
            }
            self.recognizer = recognizer
        }

        guard id == sessionID, stage == .starting else { return }
        if let problem = openMicrophone() { return fail(problem) }
        stage = .listening
        startedAt = Self.clock()
        lastWordsAt = nil
        newWordsAt = nil
        activity = VoiceActivity(ignoringUntil: startedAt + Self.settling)
        Log.write("Listening (\(recognizer?.locale.identifier ?? "rehearsal"))")
        onStarted?()
        guard stage == .listening, id == sessionID else { return }    // it may have been stopped meanwhile

        if finishRequestedWhileStarting {
            endListening()
        } else {
            checkWhetherDone()
        }
    }

    // MARK: The microphone

    /// Turns the microphone on and starts working out what it hears. Returns what went wrong, if anything did.
    private func openMicrophone() -> String? {
        microphoneID += 1
        let id = microphoneID
        // Sound is kept from the first moment on, until recognition is there to hear it.
        let usual = closestVoice()
        choice = chooseMicrophone()
        silence = SilentMicrophone()
        microphone = usual == nil ? nil : microphoneName(choice)
        // After a reply, the user is most probably where they were before it: across the room, perhaps.
        let before = voiceBefore.flatMap { $0.microphone == microphone ? $0.loudness : nil }
        let focus = usual.map { usual in FocusedMicrophone(cutting: .microphone, usualLoudness: [microphone.flatMap { usual[$0] }, before].compactMap { $0 }.min()) }
        let relay = focus == nil ? SoundRelay<AVAudioPCMBuffer>(keeping: QuickEnd.soundKept) : nil
        relay?.hold(keeping: 0)
        let tap = Self.makeTap(relay: relay, focus: focus, voicing: VoicedSoundTap()) { [weak self] piece in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.heard(piece, id: id) }
            }
        }
        if SafeMode.isOn {
            isHearing = problemForTesting == nil
            guard isHearing else { return problemForTesting }
            if let soundSourceForTesting {
                (self.relay, self.focus) = (relay, focus)
                soundSourceForTesting(tap)
            }
            startRecognition()
            return nil
        }

        guard recognizer != nil else { return "Speech recognition isn’t available right now." }

        switch OpenMicrophone.open(choice, tap: tap, changed: { [weak self] in
            // It must not be closed from inside its own message.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneChanged(id: id) }
            }
        }) {
        case .success(let opened):
            open = opened
        case .failure(let problem):
            // Another may work. Whatever is wrong with this one, it isn't picked again for a while, unless there is no other.
            Log.write("A microphone couldn’t be used: \(problem.message)")
            noteMicrophone(.didNotStart, choice)
            return choice == chooseMicrophone() ? problem.message : openMicrophone()
        }
        (self.relay, self.focus) = (relay, focus)
        isHearing = true
        waitForFirstSound(id: id)
        startRecognition()
        return nil
    }

    /// Starts a recognition, in place of the one before. It hears the sound kept so far, and then what the microphone hears.
    /// `again`: before that, all the one before heard, too. Whether it does. With `focus`, `beginning` says what it hears.
    @discardableResult
    private func startRecognition(again: Bool = false, from beginning: FocusedMicrophone.Beginning = .all) -> Bool {
        recognitionID += 1
        isLiveOver = false
        let id = recognitionID
        sound?.end()
        sound = nil
        task?.cancel()
        task = nil
        stopCatchingUp()
        hearsAgainUntil = 0
        startSecond(id: id)
        // In the self-test the words come from the test; see `rehearse`.
        guard !SafeMode.isOn else {
            guard soundSourceForTesting != nil else { return again && hearsAgainForTesting }
            let heard = soundRecognizedForTesting
            return send(to: { heard?(id, $0) }, again: again, from: beginning)
        }
        guard let recognizer, relay != nil || focus != nil else { return false }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // Recognition is left to choose between this Mac and Apple's servers.
        // Requiring on-device recognition fails outright on a Mac that has not
        // downloaded the dictation model for the language.
        let sound = RecognitionSound(for: request)
        let second = second
        let hearsAgain = send(to: { piece in
            sound.take(piece)
            second?.take(piece)
        }, again: again, from: beginning)
        self.sound = sound
        task = recognizer.recognitionTask(with: request, resultHandler: Self.makeResultHandler { [weak self] text, endsPhrase, isFinal, trouble in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.recognitionUpdate(id: id, text: text, endsPhrase: endsPhrase, isFinal: isFinal, trouble: trouble)
                }
            }
        })
        return hearsAgain
    }

    /// The microphone's sound goes to another recognition from now on. Whether that hears all again that the one before heard.
    private func send(to destination: @escaping (AVAudioPCMBuffer) -> Void, again: Bool, from beginning: FocusedMicrophone.Beginning) -> Bool {
        if let focus {
            focus.send(to: destination, from: beginning)
            return beginning == .all
        }
        guard let relay else { return false }
        if again, relay.sendAgain(to: destination) { return true }
        relay.send(to: destination)
        return false
    }

    /// Recognition gets no more sound, so that it says all it has made out. The microphone stays on, and what it hears is kept.
    private func askForLastWord() {
        // If it has heard somebody else, too, it isn't asked: another hears all of it as it should be.
        if focus?.finish() == false { hearAnew() }
        quickEnd.takesLonger(by: timeToHearAgain)
        stopSending(holding: true)
    }

    /// Recognition gets no more sound. `holding`: the microphone stays on, and what it hears from now on is for the next.
    private func stopSending(holding: Bool = false) {
        focus?.stopSending()
        if holding { relay?.hold(keeping: QuickEnd.soundKept) } else { relay?.stopSending() }
        sound?.end()
        sound = nil
        second?.end()
    }

    /// Whether another recognition could hear all of it again now. Only then is it asked before there is a whole command.
    private var canHearAgain: Bool {
        if let focus { return focus.canHearAgainQuickly }
        return spoken.canHearAgain && (SafeMode.isOn ? hearsAgainForTesting : relay?.canSendAgain == true)
    }

    /// The user goes on talking after all, or may: another recognition hears it all again, and what comes then, so that it is one
    /// sentence for it, too. If that is too much, it only hears the sound kept, and what was heard before stays in front of it.
    private func goOnListening() {
        if let focus {
            if focus.canHearAgain {
                hearAnew()
                wordsBeforeMore = spoken.wordCount
            } else {
                hasMoreToSay = false
                beforeSecond = wordsSoFar.text
                startRecognition(from: .sinceStopped(before: QuickEnd.soundKept))
                spoken.goOn()
            }
        } else {
            let before = wordsSoFar.text
            if startRecognition(again: spoken.canHearAgain) {
                spoken.hearAgain()
                wordsBeforeMore = spoken.wordCount
            } else {
                hasMoreToSay = false
                beforeSecond = before
                spoken.goOn()
            }
        }
    }

    /// The microphone is off. Another recognition hears what was only kept, and that is all it gets.
    private func hearKeptSound() {
        keptSoundIsUnheard = false
        command = nil    // until it is known what was said there
        goOnListening()
        _ = focus?.finish()    // what was held back, as nothing more comes
        stopSending()
        waitForLastWords()
    }

    // MARK: The newer recognition, which hears it too

    private func startSecond(id: Int) {
        second?.cancel()
        secondWords = nil
        second = hearsToo(locale) { [weak self] words in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.secondHeard(words, id: id) }
            }
        }
    }

    /// It has said all it made out, or broke down. That is the end of it, unless the other may still have a command, or more to hear.
    private func secondHeard(_ words: String?, id: Int) {
        guard id == recognitionID, stage == .listening || stage == .finishing else { return }
        second = nil
        secondWords = words?.trimmed
        if let awaitsSecond { return deliver(isComplete: awaitsSecond.isComplete) }
        guard stage == .finishing, !countsAsHeardFirst, !wasCutShort, !keptSoundIsUnheard, !quickEnd.isAsking, again == nil, let secondWords else { return }
        let all = HeardTwice.joined(beforeSecond, secondWords)
        // Nothing that is for Wingsuit itself, such as a “yes”, goes by this one alone; and where its words wouldn't count by themselves, the other may still
        // have some.
        guard HeardTwice.isSecondTaken(live: spoken.text, second: all), meansSomethingItself?(all) != true, !wordsSoFar.text.trimmed.isEmpty else { return }
        deliver(isComplete: true)
    }

    /// A command goes at once as it was heard, and so does what Wingsuit takes for an answer.
    private var countsAsHeardFirst: Bool { command != nil || (!spoken.text.isEmpty && meansSomethingItself?(spoken.text) == true) }

    /// Whether its words are worth a moment's wait. They come in `secondHeard`.
    private func waitsForSecond(isComplete: Bool) -> Bool {
        guard awaitsSecond == nil else { return second != nil }
        guard second != nil, !countsAsHeardFirst || (command == nil && allowsSomething?(spoken.text) == true) else { return false }
        let endedByItself = stage == .listening
        stage = .finishing
        silenceTimer?.cancel()
        second?.end()
        let id = sessionID
        awaitsSecond = (isComplete, Task { [weak self] in
            await snooze(HeardTwice.longestWait)
            guard let self, !Task.isCancelled, self.sessionID == id else { return }
            self.second?.cancel()
            self.second = nil
            self.deliver(isComplete: isComplete)
        })
        if endedByItself { onFinishing?() }    // the microphone is off
        return true
    }

    /// What was heard, by both. What the newer one alone has made out counts only if somebody was heard talking, and was asked to.
    private var wordsSoFar: HeardTwice.Words {
        let live = spoken.text
        guard command == nil, let secondWords, !secondWords.isEmpty, !live.trimmed.isEmpty || (heardSpeechLikeSound && !countsOnlySomebodyNear)
        else { return HeardTwice.Words(live) }
        let second = HeardTwice.joined(beforeSecond, secondWords)
        var words = HeardTwice.words(live: live, second: second, isLiveOver: isLiveOver)
        // A “yes” or a “no” counts as it was heard first, and it is known if the other heard something else.
        if countsAsHeardFirst, words.isDisputed { words = HeardTwice.Words(live, other: second) }
        // Somebody else's words may still be in there: another recognition was about to leave them out.
        if again != nil { words.other = nil }
        return words
    }

    // MARK: Only the closest voice

    /// Another recognition hears it all once more, as it is known by now whose words are whose (see `FocusedRelay`), and then goes on. What was made out
    /// so far stands until it has caught up.
    private func hearAnew() {
        guard let focus else { return }
        let seconds = focus.secondsToHearAgain
        startRecognition()
        let progress = CatchingUp(startedAt: Self.clock(), seconds: seconds)
        (again, hearsAgainUntil) = ((spoken.heardAnew, progress), progress.latest)
        focus.catchesUp(true)
        watchCatchingUp()
    }

    private func stopCatchingUp() {
        again = nil
        focus?.catchesUp(false)
        catchUpTimer?.cancel()
        catchUpTimer = nil
    }

    /// Looks whether it has caught up once it has had the time.
    private func watchCatchingUp() {
        catchUpTimer?.cancel()
        guard let again else { return }
        let id = recognitionID, wait = again.progress.looksAgainAt - Self.clock()
        catchUpTimer = Task { [weak self] in
            await snooze(max(0, wait))
            guard let self, !Task.isCancelled, self.recognitionID == id, let again = self.again else { return }
            if again.progress.saysNothing(at: Self.clock()) {
                guard self.spoken.text.isEmpty else { return self.hearEverything() }
                self.focus?.catchesUp(false)    // nobody has said anything yet
            }
            self.wordsMayHaveChanged()
        }
    }

    /// The voice it followed says nothing, or recognition of it broke down. Whatever it was, all is as the microphone hears it from now on, and
    /// nothing said so far is lost.
    private func hearEverything() {
        guard let focus else { return }
        Log.write("Nothing could be made out of the closest voice; listening to everything")
        let isOver = !focus.isSending
        focus.giveUp()
        near = nil
        hearAnew()
        guard isOver else { return }
        // Nothing more was to come, or it was asked for its last word.
        _ = focus.finish()
        stopSending(holding: true)
        if stage == .finishing { waitForLastWords() } else { quickEnd.takesLonger(by: timeToHearAgain) }
    }

    /// Whether what was made out counts already: somebody near has been heard, or that isn't asked for. Otherwise it doesn't show, but is kept: once whoever
    /// said it falls silent, it does count.
    private var countsWords: Bool { !countsOnlySomebodyNear || focus == nil || focus?.hasGivenUp == true || somebodyWasNear }
    /// The same when listening is about to end, and nobody can wait any longer to be certain.
    private var wordsCountAtTheEnd: Bool { countsWords || (isSilent(for: Self.silentAtTheEnd) && !aTelevisionWasOn) }
    /// In the request before, somebody else could be heard, and most probably still can.
    private var aTelevisionWasOn: Bool { voiceBefore?.othersWereThere == true }
    /// Somebody has said something, and nothing but steady noise has been heard for so long.
    private func isSilent(for seconds: Double) -> Bool { near.map { $0.silentFor >= seconds } ?? false }

    /// It may deliver nothing at all: another takes over then.
    private func waitForFirstSound(id: Int) {
        firstSoundTimer?.cancel()
        firstSoundTimer = nil
        let openedAt = Self.clock()
        firstSoundTimer = Task { [weak self] in
            await snooze(SilentMicrophone.longestWithoutSound)
            guard let self, !Task.isCancelled, self.microphoneID == id, (self.lastPieceAt ?? 0) < openedAt else { return }
            self.microphoneDeliversNothing(.noSound, id: id)
        }
    }

    /// Nothing is plugged into it, say, or its switch is off. Nothing was heard so far, so nothing is lost by changing to another.
    private func microphoneDeliversNothing(_ finding: Microphones.Finding, id: Int) {
        guard id == microphoneID, stage == .listening else { return }
        noteMicrophone(finding, choice)
        guard chooseMicrophone() != choice else { return }    // it is the only one, or the one the user wants
        microphoneChanged(id: id, because: "The microphone delivers no sound; another takes over", after: 0)
    }

    /// Headphones with a microphone were connected, or one was unplugged. Nothing the user says is heard
    /// by then. Goes on with the microphone to use now, `seconds` later: the new one needs a moment.
    private func microphoneChanged(id: Int, because reason: String = "The microphone changed while listening", after seconds: Double = 0.3) {
        guard id == microphoneID, stage == .listening else { return }
        Log.write(reason)
        microphoneID += 1
        recognitionID += 1    // what the old one still has to say no longer counts
        noteVoice()
        stopAudio()
        stopCatchingUp()
        second?.cancel()
        second = nil
        beforeSecond = spoken.text
        secondWords = nil
        (focus, near) = (nil, nil)
        task?.cancel()
        task = nil
        spoken.startOver()
        quickEnd.startOver()
        microphoneChanges += 1

        let session = sessionID
        Task {
            await snooze(seconds)
            guard self.sessionID == session, self.stage == .listening else { return }
            let problem = self.microphoneChanges > Self.maximumMicrophoneChanges
                ? "The microphone keeps changing. Try again, or type instead." : self.openMicrophone()
            guard let problem else {
                // Another microphone hears another room.
                self.activity.forgetBackground()
                self.activity.ignore(until: Self.clock() + Self.settling)
                self.checkWhetherDone()
                return
            }
            if self.spoken.text.isEmpty { self.fail(problem) } else { self.deliver(isComplete: false) }
        }
    }

    // The system calls the closures below on its own threads, so they are
    // built outside the main actor and hand their results back to it explicitly.

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    /// What is known of a piece of the microphone's sound once it has been heard, at `time`.
    struct HeardPiece: Sendable {
        /// Its level, in dBFS; for how long steady voiced sound had gone on at the most in it, and for how long that still going on at its end
        /// had, in seconds: see `VoicedSound`.
        var decibels: Double, voicedFor: Double, stillVoicedFor: Double
        /// What is known of the closest voice by then; nil with “Focus on the closest voice” off.
        var near: NearReport?
        /// Another recognition is to hear it all again: see `FocusedRelay`.
        var needsAnother = false
        var time: Double
    }

    /// Every piece of the microphone's sound comes through here, for “Hey Wingsuit” as well: it goes on to recognition through
    /// `relay`, or only the closest voice's through `focus`, and what it is like is told to `report`.
    nonisolated static func makeTap(
        relay: SoundRelay<AVAudioPCMBuffer>?, focus: FocusedMicrophone?, voicing: VoicedSoundTap, report: @escaping @Sendable (HeardPiece) -> Void
    ) -> AVAudioNodeTapBlock {
        let channels = OneChannelTap()
        return { buffer, _ in
            // A copy of its own: the moments kept for the next recognition outlive the engine's buffer. From here on it has one channel for everybody, whichever
            // input the microphone is plugged into.
            guard let copy = channels.mixed(buffer) ?? WakeWordListener.copied(buffer) else { return }
            relay?.take(copy, seconds: Double(copy.frameLength) / max(copy.format.sampleRate, 1))
            let near = focus?.take(copy), voiced = voicing.voicing(copy)
            report(HeardPiece(decibels: decibels(of: copy), voicedFor: voiced.longest, stillVoicedFor: voiced.still, near: near?.report,
                              needsAnother: near?.needsAnother ?? false, time: clock()))
        }
    }

    nonisolated private static func makeResultHandler(
        _ report: @escaping @Sendable (_ text: String?, _ endsPhrase: Bool, _ isFinal: Bool, _ trouble: Trouble?) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            report(result?.bestTranscription.formattedString, result?.speechRecognitionMetadata != nil, result?.isFinal ?? false, error.map(Trouble.init))
        }
    }

    // MARK: While listening

    private func heard(_ piece: HeardPiece, id: Int) {
        guard microphoneID == id, stage == .listening else { return }
        lastPieceAt = piece.time
        switch silence.hear(piece.decibels, at: piece.time) {
        case .silent: return microphoneDeliversNothing(.heard(.silent), id: id)
        case .works: noteMicrophone(.heard(.works), choice)
        case .hisses, nil: break
        }
        let countedWords = countsWords
        if focus?.hasGivenUp == false { near = piece.near }
        if near?.mayBeNear == true || (!countedWords && !spoken.text.isEmpty && isSilent(for: Self.silentLikeUser)) { somebodyWasNear = true }
        activity.hear(piece.decibels, voicedFor: piece.voicedFor, stillVoicedFor: piece.stillVoicedFor, near: near, at: piece.time)
        onLevel?(Self.shownLevel(piece.decibels, near: near, activity))
        if piece.needsAnother, focus?.needsAnother == true {
            hearAnew()
        } else if !countedWords, countsWords, !spoken.text.isEmpty {
            wordsCame(at: undecidedWordsAt)    // somebody near is there, and what was made out so far may be theirs
        }
        // Whether the user talks counts at once when a command is about to go, or listening is about to end. And with others there, when they
        // last did may turn out to be longer ago than it seemed.
        if quickEnd.isAsking || letGoAt != nil || near?.othersAreThere == true { checkWhetherDone() }
    }

    private func recognitionUpdate(id: Int, text: String?, endsPhrase: Bool = false, isFinal: Bool, trouble: Trouble?) {
        guard id == recognitionID, stage == .listening || stage == .finishing else { return }
        let isOver = isFinal || trouble != nil
        if isOver { (hearsAgainUntil, isLiveOver) = (0, true) }
        if var again {
            // It hears it all once more, and what the one before had made out stands until it has caught up.
            if let text, !text.trimmed.isEmpty {
                again.spoken.update(text, endsPhrase: endsPhrase)
                again.progress.reported()
                self.again = again
            }
            let brokeDown = trouble != nil && trouble != .nothingHeard
            let isAsFar = again.progress.isDone(at: Self.clock(), before: spoken.text, text: again.spoken.text)
            if isOver, !again.progress.hasReported || (brokeDown && !isAsFar) {
                // It has nothing to say, or broke down before it got as far: what was made out before stands.
                if !spoken.text.isEmpty, focus?.hasGivenUp == false { return hearEverything() }
                stopCatchingUp()
            } else if !wordsMayHaveChanged(isOver: isOver) {
                watchCatchingUp()
            }
        } else if let text {
            let before = spoken.text
            spoken.update(text, endsPhrase: endsPhrase)
            // Where a request goes as soon as it can, one that is only written another way at the end of the phrase doesn't wait all over again.
            let waitsNoLonger = soundsFinished != nil && endsPhrase && !quickEnd.isAsking && SoundsFinished.saysNoMore(spoken.text, than: before)
            if spoken.text != before { wordsCame(at: waitsNoLonger ? lastWordsAt : nil, sayMore: SoundsFinished.saysMore(spoken.text, than: before)) }
        }
        guard isOver, id == recognitionID, stage == .listening || stage == .finishing else { return }

        // It has said its last word on a whole command, and the microphone is still on: the command goes, or listening goes on.
        if stage == .listening, quickEnd.awaitsAnswer {
            quickEnd.answered(at: Self.clock(), isCertain: trouble == nil || trouble == .nothingHeard)
            return checkWhetherDone()
        }
        // The user talked on after that, and has ended listening since.
        if stage == .finishing, keptSoundIsUnheard { return hearKeptSound() }

        let wasListening = stage == .listening
        if wasListening { stopAudio() }
        if spoken.text.isEmpty {
            switch trouble {
            case .dictationIsOff:
                return fail("To talk to Claude, turn on Dictation in your Mac’s Keyboard settings.", remedy: .openDictationSettings)
            case .other(let description):
                Log.write("Speech recognition ended with \(description)")
                // After the microphone is off, this is just one way of saying that nothing was understood.
                if wasListening { return fail("Speech recognition isn’t working right now. Try again, or type instead.") }
            case .nothingHeard, nil:
                break
            }
        }

        var isComplete = trouble == nil || trouble == .nothingHeard
        if wasListening {
            // It ended by itself, which it does after about a minute. That is
            // fine if the user had stopped talking by then.
            isComplete = isComplete && timings.map {
                !$0.mayStillBeTalking(now: Self.clock(), lastWordsAt: lastUsersWordsAt ?? startedAt, lastFillerAt: activity.lastFillerAt)
            } == true
        }
        deliver(isComplete: isComplete)
    }

    /// The recognition that hears it all once more takes the place of the one before if it has caught up, or has said its last word. Whether it has.
    @discardableResult
    private func wordsMayHaveChanged(isOver: Bool = false) -> Bool {
        guard let again, again.progress.hasReported, isOver || again.progress.isDone(at: Self.clock(), before: spoken.text, text: again.spoken.text) else { return false }
        let before = spoken.text
        spoken = again.spoken
        stopCatchingUp()
        // Somebody else's words may be gone from the beginning. While the last are the same, the user has said no more yet.
        if hasMoreToSay, SpokenText.words(before).suffix(2) == SpokenText.words(spoken.text).suffix(2) { wordsBeforeMore = spoken.wordCount }
        if spoken.text != before {
            wordsCame(at: activity.whenHeardAnew(before: lastWordsAt ?? undecidedWordsAt, now: Self.clock()))
        } else {
            checkWhetherDone()    // their voice no longer counts for words that aren't written
        }
        return true
    }

    /// What was made out so far has changed: just now, or at another time. `sayMore`: it says more than before, for certain and since then.
    private func wordsCame(at time: Double? = nil, sayMore: Bool = false) {
        if sayMore || newWordsAt == nil { newWordsAt = time ?? Self.clock() }
        guard countsWords else {
            undecidedWordsAt = time ?? Self.clock()
            return
        }
        undecidedWordsAt = nil
        lastWordsAt = time ?? Self.clock()
        onPartial?(spoken.text)
        if !quickEnd.isAsking, spoken.wordCount > wordsBeforeMore { hasMoreToSay = false }
        command = hasMoreToSay ? nil : quietForCommand?()
        if stage == .listening {
            checkWhetherDone()    // a pause after speaking ends the request
        } else {
            waitForCommand()
        }
    }

    /// When there were last new words, but no later than words of the user's can come in after they were last heard: any others were somebody else's.
    private var lastUsersWordsAt: Double? { lastWordsAt.map(activity.whenSaid) }

    /// The same for when listening ends. While another recognition hears it all once more, nothing is written of what the user says meanwhile: their voice
    /// counts for it.
    private var lastSaidAt: Double? {
        guard let words = lastUsersWordsAt, again != nil, focus?.hasGivenUp == false, let voice = activity.lastVoiceAt else { return lastUsersWordsAt }
        return max(words, voice)
    }

    /// Ends listening if it is time to, or looks again when it may be.
    private func checkWhetherDone() {
        guard stage == .listening else { return }
        let now = Self.clock()
        var until = Double.infinity
        // The user has ended it, and only their voice is waited for.
        if let letGoAt {
            until = LettingGo.end(letGoAt: letGoAt, lastPieceAt: lastPieceAt, lastSoundAt: activity.lastUserSoundAt,
                                  piece: focus?.pieceSeconds ?? relay?.pieceSeconds ?? LettingGo.usualPiece)
            if now >= until { return endListening() }
        }
        // A whole command goes sooner than other words. Once recognition was asked for its last word, that is seen through.
        // Between two microphones, there is nobody to ask.
        if isHearing, quickEnd.isAsking || (timings != nil && letGoAt == nil) {
            switch quickEnd.next(facts, now: now, mayBecomeCommand: { canHearAgain && mayBecomeCommand?() == true }) {
            case .none: break
            case .wait(let latest): until = min(until, latest)
            case .ask:
                askForLastWord()
                return checkWhetherDone()
            case .goOn:
                Log.write("Listening goes on after what was a whole command")
                goOnListening()
                return checkWhetherDone()
            case .go: return deliverCommand()
            }
        }
        if letGoAt == nil, let timings = timings.map(endingSooner) {
            // Words that may be the user's are given the time until that is known, as an “umm” is. Not where a television was on a moment ago.
            let undecided = aTelevisionWasOn ? nil : undecidedWordsAt.map { $0 + Self.silentLikeUser + 0.6 - timings.speechLingers }
            switch timings.verdict(startedAt: startedAt, now: now, lastWordsAt: lastSaidAt, lastFillerAt: [activity.lastFillerAt, undecided].compactMap { $0 }.max(),
                                   lastVoiceAt: activity.lastVoiceAt, voicedSince: activity.voicedSince) {
            case .listen(let latest): until = min(until, latest)
            case .done:
                // An “umm” that goes on and on with no new words is most likely the room. It may be the user, though,
                // with their words not made out yet: then nothing is sent by itself.
                return endListening(cutShort: timings.mayStillBeTalking(now: now, lastWordsAt: lastUsersWordsAt, lastFillerAt: activity.lastFillerAt))
            case .nothingSaid:
                // Unless words came in that nobody could tell for the user's: most probably they are, and that was all.
                if wordsCountAtTheEnd, !countsWords, !spoken.text.isEmpty {
                    somebodyWasNear = true
                    return wordsCame(at: undecidedWordsAt)
                }
                // Words that only come in after this are the start of something the user was still saying.
                return endListening(cutShort: true)
            case .tooLong:
                Log.write("Listened for as long as it may")
                return endListening(cutShort: timings.mayStillBeTalking(now: now, lastWordsAt: lastUsersWordsAt, lastFillerAt: activity.lastFillerAt))
            }
        }
        silenceTimer?.cancel()
        silenceTimer = nil
        guard until < .infinity else { return }
        let id = sessionID
        silenceTimer = Task { [weak self] in
            await snooze(until - now)
            guard let self, !Task.isCancelled, self.sessionID == id, self.stage == .listening else { return }
            self.checkWhetherDone()
        }
    }

    /// The rules for what was heard so far. What sounds finished goes sooner, if the user said it since they took over (see `takeOver`), and if nobody
    /// else is there: then it can turn out late whose words are whose.
    private func endingSooner(_ timings: ListeningTimings) -> ListeningTimings {
        let timings = timings.ending(afterQuiet: quietThatEnds)
        // The number of words alone doesn't tell: the last one said before may only be written after that. See `ListeningTimings.saidAfterTakingOver`.
        guard soundsFinished == true, spoken.wordCount > wordsTakenOver, again == nil, !quickEnd.isAsking, near?.othersAreThere != true else { return timings }
        return timings.endingSooner(facts, mayChangeUntil: hearsAgainUntil + CatchingUp.longestTail)
    }

    /// What is known now of what was heard, for a whole command.
    private var facts: QuickEnd.Facts {
        QuickEnd.Facts(command: command, lastWordsAt: lastUsersWordsAt, lastVoiceAt: activity.lastVoiceAt, voiceEndedAt: activity.voiceEndedAt,
                       lastSoundAt: activity.lastUserSoundAt, lastFillerAt: activity.lastFillerAt, voicedSince: activity.voicedSince,
                       ignoredUntil: activity.ignoredUntil, mayHaveMore: Self.clock() < hearsAgainUntil + CatchingUp.longestTail,
                       isClosestVoice: near?.tellsClosest == true, newWordsAt: newWordsAt.map(activity.whenSaid), takenOverAt: takenOverAt)
    }

    /// A whole command was heard, and nothing more came: it goes at once.
    private func deliverCommand() {
        stage = .finishing
        silenceTimer?.cancel()
        stopAudio()
        onFinishing?()
        deliver(isComplete: true)
    }

    /// The microphone is off, and the last words are being worked out. Should recognition not say when it is done, a whole
    /// command doesn't wait for it as long as other words do. Not when listening was cut short.
    private func waitForCommand() {
        commandTimer?.cancel()
        commandTimer = nil
        guard stage == .finishing, !wasCutShort, !keptSoundIsUnheard, let command else { return }
        let end = quickEnd.endWithoutAnswer(command, facts, stoppedAt: stoppedAt, now: Self.clock()) + timeToHearAgain
        let id = sessionID
        commandTimer = Task { [weak self] in
            await snooze(max(0, end - Self.clock()))
            guard let self, !Task.isCancelled, self.sessionID == id, self.stage == .finishing else { return }
            self.deliver(isComplete: true)
        }
    }

    /// Behaves as if these words had been heard. Works only in the self-test's
    /// safe mode, where the microphone is never used.
    func rehearse(hearing words: String?, endsPhrase: Bool = false, isFinal: Bool = false) {
        guard SafeMode.isOn else { return }
        recognitionUpdate(id: recognitionID, text: words, endsPhrase: endsPhrase, isFinal: isFinal, trouble: nil)
    }

    /// Behaves as if the microphone had picked up sound this loud, in dBFS, in the self-test's safe mode; voiced, and
    /// steady for `voicedFor` seconds by now and still going on, as a held “ummm” is once that is 0.5 or more (see
    /// `VoicedSound`). Sound that is not voiced, such as the room's, ends it.
    func rehearse(soundLevel decibels: Double, voicedFor: Double = 0) {
        guard SafeMode.isOn else { return }
        heard(HeardPiece(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: voicedFor, time: Self.clock()), id: microphoneID)
    }

    /// Made-up sound, or a file's, takes the microphone's place: this gets what takes its pieces. In the self-test's safe mode, `soundRecognizedForTesting`
    /// then gets what each recognition, by its number, would hear; from any thread.
    var soundSourceForTesting: ((@escaping AVAudioNodeTapBlock) -> Void)?
    var soundRecognizedForTesting: (@Sendable (_ recognition: Int, _ piece: AVAudioPCMBuffer) -> Void)?
    /// Another recognition is hearing all of it once more, and hasn't caught up yet; for the self-test.
    var isCatchingUpForTesting: Bool { again != nil }
    /// What is known of the closest voice; for the self-test.
    var nearForTesting: NearReport? { near }

    /// Recognition was asked for its last word, and the microphone's sound is only kept; for the self-test. The other: it has
    /// yet to answer.
    var isAskingForTesting: Bool { quickEnd.isAsking }
    var awaitsAnswerForTesting: Bool { quickEnd.awaitsAnswer }
    /// Goes up with every recognition that is started; for the self-test.
    var recognitionForTesting: Int { recognitionID }

    /// Whether listening ends by itself, and when; for the self-test.
    var timingsForTesting: ListeningTimings? { timings }

    /// For how much longer sound is passed over, in seconds; for the self-test.
    var secondsOfSoundIgnoredForTesting: Double { max(0, activity.ignoredUntil - Self.clock()) }

    /// Behaves as if the microphone had been changed, in the self-test's safe mode.
    func rehearseAnotherMicrophone() {
        guard SafeMode.isOn else { return }
        microphoneChanged(id: microphoneID)
    }

    /// What goes wrong when the microphone is turned on, in the self-test's safe mode.
    var problemForTesting: String?

    /// Behaves as if speech recognition had given up, in the self-test's safe mode.
    func rehearse(trouble: Trouble) {
        guard SafeMode.isOn else { return }
        recognitionUpdate(id: recognitionID, text: nil, isFinal: false, trouble: trouble)
    }

    /// Behaves as if the microphone had not been allowed, in the self-test's safe mode.
    func rehearseRefusal() {
        guard SafeMode.isOn, stage != .idle else { return }
        fail("The microphone is turned off for Wingsuit.", remedy: .openVoiceSettings)
    }

    // MARK: Ending

    private func stopAudio() {
        stopMicrophone()
        stopSending()
    }

    private func stopMicrophone() {
        isHearing = false
        firstSoundTimer?.cancel()
        firstSoundTimer = nil
        open?.close()
        open = nil
    }

    /// What is known of the closest voice, for the app to learn from, should the request work, and for what is said after the reply.
    private func noteVoice() {
        if let microphone, let heard = focus?.heardNow {
            voiceHeard = VoiceHeard(microphone: microphone, loudness: heard.loudness, isUsual: heard.isUsual, othersWereThere: heard.othersWereThere)
        }
    }

    private func deliver(isComplete: Bool) {
        guard stage == .listening || stage == .finishing, !waitsForSecond(isComplete: isComplete) else { return }
        let words = wordsCountAtTheEnd ? wordsSoFar : HeardTwice.Words("")
        let text = words.text.trimmed
        // Most probably nothing is plugged into it, if that happens again. Listening on after a reply tells nothing: nobody has to say anything then.
        if text.isEmpty, !heardSpeechLikeSound, silence.onlyHissed, !countsOnlySomebodyNear { noteMicrophone(.nobodyHeard, choice) }
        let isWhole = isComplete && !wasCutShort
        noteVoice()
        if let summary = focus?.summary, summary.leftOut > 0 {
            Log.write(String(format: "Left out %.1f seconds of other voices, with %d recognitions", summary.leftOut, summary.recognitions))
        }
        tearDown()
        (otherReading, isDisputed) = (words.other, words.isDisputed)
        Log.write(text.isEmpty ? "Heard nothing" : "Heard a request (\(text.count) characters\(isWhole ? "" : ", perhaps not all of it"))")
        onFinished?(text, isWhole)
    }

    private func fail(_ message: String, remedy: Hint.Action? = nil) {
        tearDown()
        Log.write("Voice: \(message)")
        onFailure?(message, remedy)
    }

    private func tearDown() {
        silenceTimer?.cancel()
        finishTimer?.cancel()
        commandTimer?.cancel()
        silenceTimer = nil
        finishTimer = nil
        commandTimer = nil
        awaitsSecond?.timer.cancel()
        awaitsSecond = nil
        second?.cancel()
        second = nil
        secondWords = nil
        beforeSecond = ""
        command = nil
        quickEnd = QuickEnd()
        keptSoundIsUnheard = false
        letGoAt = nil
        lastPieceAt = nil
        stopAudio()
        stopCatchingUp()
        (relay, focus, near, microphone) = (nil, nil, nil, nil)
        countsOnlySomebodyNear = false
        voiceBefore = nil
        undecidedWordsAt = nil
        task?.cancel()
        task = nil
        recognizer = nil
        spoken = SpokenText()
        finishRequestedWhileStarting = false
        stage = .idle
        sessionID += 1
        microphoneID += 1
        recognitionID += 1
        onLevel?(0)
    }

    /// Loudness of a buffer in dBFS: 0 at full scale, -100 for silence.
    nonisolated static func decibels(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return VoiceActivity.silence }
        var sum: Float = 0
        let count = Int(buffer.frameLength)
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = (sum / Float(count)).squareRoot()
        return Double(20 * log10(max(rms, 0.000_01)))
    }

    /// The same with “Focus on the closest voice” on: what somebody else says, or the hum of a fan, moves nothing, and a soft voice does as soon as it stands
    /// out from that.
    nonisolated static func shownLevel(_ decibels: Double, near: NearReport?, _ activity: VoiceActivity) -> Float {
        guard let near else { return shownLevel(decibels) }
        return near.isSomebodyElse ? 0 : shownLevel(decibels) * Float(activity.standsOut(decibels))
    }

    /// Loudness on a 0–1 scale that looks natural in the interface.
    nonisolated static func shownLevel(_ decibels: Double) -> Float {
        guard !decibels.isNaN else { return 0 }
        return Float(min(max((decibels + 50) / 40, 0), 1))
    }
}
