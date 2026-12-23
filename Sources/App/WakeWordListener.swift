import AVFoundation
import Combine
import Speech

/// Listens for “Hey Wingsuit” while that is switched on in Settings, and takes down what the user says
/// after it, as listening begun with the shortcut does, also while Claude works.
///
/// The microphone stays on, but speech recognition runs only while there is speech-like sound (see
/// `WakeGate`), and only on this Mac: nothing it hears goes to Apple's servers. The words are not
/// lost for that: recognition starts with the last moments of sound before it (see `SoundRelay`),
/// and after “Hey Wingsuit” the same recognition goes on, so that a request said in one breath is
/// heard whole.
///
/// With a television on, there is always speech-like sound, and the words would never begin what is said. So with “Focus on the
/// closest voice” on, whoever is closer than all that is heard from their own first word on, by a recognition that hears
/// nobody else (see `FocusedRelay`). Then “Hey Wingsuit” begins what is said, whatever the television says before it.
@MainActor
final class WakeWordListener: ObservableObject {
    /// What to make of what is said after the words.
    enum PhraseUse: Equatable {
        /// Take it down as a request, as listening begun with the shortcut does, ending by these rules.
        case request(ListeningTimings)
        /// Only “stop” and the like count, said within a few seconds, and “cancel” if nothing follows it: Claude is
        /// working, and what else is said can't be taken down, as while the user types in the chat.
        case stopWord
        case ignore
    }

    // MARK: What it tells the app

    /// The words were heard. Returns what to make of what follows them.
    var onPhrase: (() -> PhraseUse)?
    // While a request is taken down, as from the speech controller:
    var onStarted: (() -> Void)?
    var onPartial: ((String) -> Void)?
    var onFinishing: (() -> Void)?
    var onFinished: ((_ text: String, _ isComplete: Bool) -> Void)?
    var onFailure: ((_ message: String, _ remedy: Hint.Action?) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// As the speech controller's: how long a quiet is enough after a whole command, such as “volume up”.
    var quietForCommand: (() -> CommandQuiet?)?
    var mayBecomeCommand: (() -> Bool)?
    /// What “stop” comes to while only that is listened for; nil for words that don't begin with it. Supplied by the app.
    var stopHeard: (_ words: String) -> StopHeard? = { StopHeard.of($0, knowing: nil) }
    /// As the speech controller's: with “Focus on the closest voice” on, how loud the user usually is; which microphone that is; and what was known of the
    /// closest voice in the request taken down last.
    var closestVoice: () -> UsualLoudness? = { nil }
    var microphoneName: (WakeMicrophone) -> String? = { SafeMode.isOn ? "self-test" : Microphones.nameNow($0) }
    private(set) var voiceHeard: VoiceHeard?
    /// “Hey Wingsuit, stop”, while Claude works. `saidAt`: when it was heard, on `clock`: a while ago for “cancel”.
    var onStopWord: ((_ saidAt: Double) -> Void)?
    /// It gave up, or was let try again.
    var onTroubleChanged: (() -> Void)?

    /// What Settings says about it; the app keeps it up to date.
    @Published var status = WakeStatus.off
    /// The words were heard while Claude works, and “stop” may follow: the listening dot shows.
    @Published private(set) var awaitsStopWord = false
    /// Why it gave up, after failing again and again. Until `startAfresh()`, it does not try again.
    @Published private(set) var trouble: WakeProblem?
    /// What went wrong when the switch was turned on, and turned it back off. Settings says it until it is put right.
    var noticeWhileOff: WakeProblem?

    // MARK: Stand-ins for the self-test

    /// Asks macOS about the microphone and Speech Recognition, which shows its prompts the first time,
    /// then calls back. Only when the user turns the switch on, or asks with the button under it.
    var askForVoiceAccess: @MainActor (@escaping @MainActor () -> Void) -> Void = { done in
        guard !SafeMode.isOn else { return done() }
        Task { @MainActor in
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            _ = await WakeWordListener.requestSpeechAuthorization()
            done()
        }
    }
    /// Opens System Settings where a problem is put right.
    var openSettingsPage: @MainActor (Hint.Action) -> Void = { action in
        guard !SafeMode.isOn else { return }
        if action == .openDictationSettings {
            SetupChecker.openKeyboardSettings()
        } else {
            let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            SetupChecker.openPrivacySettings(microphone == .denied || microphone == .restricted
                ? "Privacy_Microphone" : "Privacy_SpeechRecognition")
        }
    }
    /// Whether this Mac recognizes speech in a language without Apple's servers.
    var supportsOnDeviceRecognition: @MainActor (VoiceLanguage) -> Bool = { language in
        guard !SafeMode.isOn else { return true }
        return SFSpeechRecognizer(locale: language.locale())?.supportsOnDeviceRecognition ?? false
    } {
        didSet { onDeviceChecks = [:] }
    }
    /// Which microphone to listen with: see `WakeMicrophone`. Cheap: asked every second.
    var chooseMicrophone: @MainActor () -> WakeMicrophone = {
        SafeMode.isOn ? .usual : Microphones.choiceForWakeWord()
    }
    /// In the self-test's safe mode it runs without a microphone, played by the test: see `rehearse`.
    var rehearses = false
    /// What goes wrong when the microphone is turned on, in the self-test's safe mode.
    var problemForTesting: String?

    // MARK: Inside

    /// What follows the words.
    private enum Following {
        case nothing
        case request(Request)
        case stopWord(StopWord)
    }

    /// “Stop” is awaited.
    private struct StopWord {
        /// When “Hey Wingsuit” was heard; on `clock`.
        var since: Double
        /// What was said after it so far, and when the last of that was heard.
        var words = ""
        var lastWordsAt: Double?
        /// “Stop” was made out, at this time, and it counts soon unless more follows: see `StopHeard`.
        var stopHeardAt: Double?
    }

    private struct Request {
        var timings: ListeningTimings
        /// When the words were heard; on `Self.clock`.
        var startedAt: Double
        var lastWordsAt: Double?
        /// As the speech controller's: when the words last said more, and weren't only written another way.
        var newWordsAt: Double?
        /// What was said after the words, so far.
        var words = ""
        /// Recognition hears no more, and the last words are being worked out.
        var isFinishing = false
        var wasCutShort = false
        /// When that began.
        var stoppedAt = 0.0
        /// `quietForCommand` for what was said so far, and when it goes.
        var command: CommandQuiet?
        var quickEnd = QuickEnd()
        /// When the user pressed the shortcut to send it, or ended it in another way, while their voice may still be going on: see
        /// `LettingGo`.
        var letGoAt: Double?
        /// Nothing more is listened to, and recognition has yet to hear what was only kept since it was asked for its last word.
        var keptSoundIsUnheard = false
        /// Plays the start sound, while it waits: see `holdStartSound`.
        var startSound: (() -> Void)?
    }

    /// While the user talks on, the start sound waits for this long at most, in seconds: short commands are over by then.
    static let startSoundWaits = 2.0
    /// And for this long while none of their words have been made out: it may be others who talk, and the user waits for the sound.
    static let startSoundWaitsForWords = 1.0

    /// The language it listens in; nil while paused.
    private(set) var language: VoiceLanguage?
    /// The microphone is on, or the self-test's stand-in for it.
    private var isOn = false
    private var engine: AVAudioEngine?
    private var engineWatcher: NSObjectProtocol?
    private var relay: SoundRelay<AVAudioPCMBuffer>?
    /// In its place, with “Focus on the closest voice” on. That was so when the microphone was turned on, if `isFocused`.
    private var focus: FocusedMicrophone?
    private var isFocused = false
    /// What was known of the closest voice after the last piece of sound.
    private var near: NearReport?
    /// Another recognition is hearing all of the request once more, and this is what it has made out so far. `transcript` stands until it has caught up.
    private var again: (transcript: WakeTranscript, progress: CatchingUp)?
    private var catchUpTimer: Task<Void, Never>?
    /// By then, the recognition going on has heard what there was before it, if it began with that: see `CatchingUp.latest`.
    private var hearsAgainUntil = 0.0
    private var recognizer: SFSpeechRecognizer?
    /// Goes up whenever the microphone is turned on or off, so that late reports from it are ignored.
    private var microphoneID = 0
    /// When the microphone last delivered a piece of sound.
    private var lastPieceAt: Double?
    private var gate = WakeGate()
    /// Goes up whenever a recognition starts or ends, so that what an old one still has to say is ignored.
    private var recognitionID = 0
    /// After what was heard so far of a request, a quiet of this many seconds ends it. Nil: as its timings have it.
    /// The app sets it whenever new words come in.
    var quietThatEnds: Double?
    /// Whether what was heard so far of a request sounds finished; see `VoiceInput`.
    var soundsFinished: Bool?
    /// What the recognition going on gets of the microphone's sound.
    private var sound: RecognitionSound?
    private var task: SFSpeechRecognitionTask?
    /// What the recognition going on heard. A mark goes where it began again from nothing after a pause, as
    /// someone may start saying something new there: “Hey Wingsuit” counts there as it does at the start.
    private var spoken = SpokenText(marksPauses: true)
    /// The words were heard in the recognition going on, and dealt with: once is enough.
    private var phraseDealtWith = false
    /// Waits for another word after “play Wingsuit”, and what it was heard with: see `lookForPhrase`.
    private var doubt: Task<Void, Never>?
    private var doubted = ""
    private var following = Following.nothing
    /// What was said with the words and after them, while something follows them.
    private var transcript: WakeTranscript?
    /// How many recognitions ended by themselves since the words, each followed by another.
    private var recognitionsGoneOn = 0
    /// At most this many: a recognition that ends at once, again and again, does not go on for ever.
    private static let mostRecognitionsGoneOn = 10
    private var timer: Task<Void, Never>?
    /// The wait for recognition's last word on a whole command, once it hears no more.
    private var commandTimer: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    /// Tries to turn the microphone on that failed, in a row.
    private var startFailures = 0
    /// Recognitions in a row that broke down.
    private var recognitionFailures = 0
    /// Having given up, it tries again by itself later; see `WakeRetry`.
    private var lateRetry: Task<Void, Never>?
    /// How often it gave up since it last heard anything.
    private var timesGivenUp = 0
    /// It is trying again by itself, having given up: one more failure is enough to give up again.
    private var isTryingAgainAfterGivingUp = false
    /// It tries again by itself this long after giving up the first time, in seconds; then longer. See `WakeRetry`.
    var firstRetryAfterGivingUp = WakeRetry.first
    /// The microphone it listens with, while it does.
    private(set) var microphone: WakeMicrophone?
    /// When the microphone changed lately.
    private var microphoneChanges: [Double] = []
    private var onDeviceChecks: [VoiceLanguage: (supported: Bool, at: Double)] = [:]
    /// Whether speech-like sound was heard after the words, for the request taken down last.
    private var lastRequestHeardSpeech = false
    /// The app is being told about the words, and is deciding what to make of what follows them.
    private(set) var isHandlingPhrase = false
    /// The microphone is being changed: it is not turned on again from outside meanwhile.
    private var isChangingMicrophone = false

    /// The last words can take this long to be worked out, in seconds; those of a whole command, only that long.
    var longestWait = 4.0
    var longestWaitForCommand = QuickEnd.usualWait
    /// After the microphone could not be turned on, it is tried again after this long, then twice as long, and so on.
    var firstRetryDelay = 1.0
    /// The microphone's first moments are passed over while it settles, in seconds.
    private static let settling = 0.1
    /// After recognition ended by itself, at a pause, the next one hears this much of the sound before it, in seconds:
    /// enough for the start of a word said just then, too little for what came before the pause.
    static let soundKeptAfterPause = 0.3
    /// “Stop” counts when said this soon after the words, in seconds...
    static let secondsForStopWord = WakePhrase.secondsForStopWord
    /// ...or a little later, while the user is still talking then, as words come in a moment after they are said.
    static let moreSecondsForStopWord = WakePhrase.moreSecondsForStopWord
    private static let mostStartFailures = 5
    private static let mostRecognitionFailures = 5
    /// The microphone may change this often in a minute; after that, it is taken to be broken.
    private static let mostMicrophoneChanges = 5

    /// Seconds on a clock that only goes forward.
    nonisolated static func clock() -> Double { SpeechController.clock() }

    // MARK: Control

    /// Listens in `language`; with nil, pauses: the microphone goes off, and what was going on ends without a word.
    func listen(in language: VoiceLanguage?) {
        guard let language else { return pause() }
        if isOn, self.language == language {
            // Another microphone is to be used, as when a Bluetooth headset has just been connected. It is
            // changed to, though not in the middle of what follows the words. So is “Focus on the closest voice”.
            guard case .nothing = following, !isHandlingPhrase, chooseMicrophone() != microphone || (closestVoice() != nil) != isFocused else { return }
            Log.write("Changing the microphone that listens for “Hey Wingsuit”")
            turnOff()
        } else if isOn {
            turnOff()
        }
        self.language = language
        // Given up; or it is about to try again anyway.
        guard trouble == nil, retry == nil, !isChangingMicrophone else { return }
        turnOn()
    }

    func pause() {
        language = nil
        retry?.cancel()
        retry = nil
        if isOn { turnOff() }
    }

    /// Forgets about failures: the user turned it on again, or picked another language, or the Mac is back.
    func startAfresh() {
        startFailures = 0
        recognitionFailures = 0
        microphoneChanges = []
        timesGivenUp = 0
        isTryingAgainAfterGivingUp = false
        lateRetry?.cancel()
        lateRetry = nil
        guard trouble != nil else { return }
        trouble = nil
        onTroubleChanged?()
    }

    /// Whether this Mac can recognize speech in `language` on its own. Looked up again now and then,
    /// since turning on Dictation can change it.
    func canRecognizeOnDevice(_ language: VoiceLanguage) -> Bool {
        let now = Self.clock()
        if let known = onDeviceChecks[language], now - known.at < (known.supported ? 600 : 20) { return known.supported }
        let supported = supportsOnDeviceRecognition(language)
        onDeviceChecks[language] = (supported, now)
        return supported
    }

    /// Looks it up again next time, as the user has gone to change it.
    func forgetOnDeviceChecks() {
        onDeviceChecks = [:]
    }

    /// The microphone stopped without a word, as it can when the Mac wakes up: it is started again.
    func checkMicrophone() {
        guard isOn, let engine, !engine.isRunning else { return }
        microphoneChanged(id: microphoneID)
    }

    var isListening: Bool { isOn }
    /// Speech recognition is running.
    var isRecognizing: Bool { gate.isRecognizing }
    /// A request is being taken down after the words.
    var isTakingDownRequest: Bool {
        if case .request = following { return true }
        return false
    }
    /// The self-test makes up the microphone's sound, piece by piece, as the real one would deliver it.
    var soundIsMadeUpForTesting = false
    /// In the self-test, whether a recognition that takes over hears it all again, or only what comes then.
    var hearsAgainForTesting = false
    /// How many recognitions were started; for the self-test.
    private(set) var recognitionsStarted = 0
    /// Recognition was asked for its last word on the request, and the microphone's sound is only kept; for the self-test.
    var isAskingForTesting: Bool {
        if case .request(let request) = following { return request.quickEnd.isAsking }
        return false
    }
    /// How the request being taken down ends by itself; for the self-test.
    var timingsForTesting: ListeningTimings? {
        if case .request(let request) = following { return request.timings }
        return nil
    }

    // MARK: Turning the microphone on and off

    private func turnOn() {
        guard let language, !isOn else { return }
        let microphone = chooseMicrophone()
        // The only microphone is a Bluetooth headset's: the app says so, and listening waits.
        guard microphone != .none else { return }
        if let problem = openMicrophone(in: language, with: microphone) {
            startFailures += 1
            Log.write("Could not start listening for “Hey Wingsuit”: \(problem)")
            if isTryingAgainAfterGivingUp || startFailures >= Self.mostStartFailures {
                giveUp(.keepsFailing(problem))
            } else {
                tryAgain(after: firstRetryDelay * pow(2, Double(startFailures - 1)))    // after 1, 2, 4 and 8 seconds
            }
            return
        }
        startFailures = 0
        self.microphone = microphone
        Log.write("Listening for “Hey Wingsuit” (\(recognizer?.locale.identifier ?? "rehearsal")"
                  + "\(microphone == .usual ? "" : ", not with the Bluetooth headset's microphone"))")
    }

    private func tryAgain(after seconds: Double) {
        retry?.cancel()
        retry = Task { [weak self] in
            await snooze(seconds)
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            self.turnOn()
        }
    }

    /// It stops listening, and the line under the switch says why. It tries again by itself later, as what went
    /// wrong may be put right meanwhile; sooner if the user turns the switch off and on, or the Mac comes back.
    private func giveUp(_ problem: WakeProblem) {
        Log.write("Stopped listening for “Hey Wingsuit”: \(problem.logText)")
        pause()
        trouble = problem
        isTryingAgainAfterGivingUp = false
        let delay = WakeRetry.delay(afterGivingUp: timesGivenUp, first: firstRetryAfterGivingUp)
        timesGivenUp += 1
        lateRetry?.cancel()
        lateRetry = Task { [weak self] in
            await snooze(delay)
            guard let self, !Task.isCancelled, self.trouble != nil else { return }
            self.lateRetry = nil
            Log.write("Trying “Hey Wingsuit” again")
            self.startFailures = 0
            self.recognitionFailures = 0
            self.microphoneChanges = []
            self.isTryingAgainAfterGivingUp = true
            self.trouble = nil
            self.onTroubleChanged?()    // the app lets it listen again, if it should
        }
        onTroubleChanged?()
    }

    /// Speech recognition made out words: earlier failures no longer count.
    private func recognitionWorks() {
        recognitionFailures = 0
        timesGivenUp = 0
        isTryingAgainAfterGivingUp = false
    }

    /// Turns the microphone on and starts telling speech-like sound from the room. Returns what went wrong, if anything did.
    private func openMicrophone(in language: VoiceLanguage, with microphone: WakeMicrophone) -> String? {
        microphoneID += 1
        let id = microphoneID
        gate = WakeGate()
        gate.ignoreSound(until: Self.clock() + Self.settling)
        let usual = closestVoice()
        isFocused = usual != nil
        let focus = usual.map { usual in
            FocusedMicrophone(cutting: .microphone, usualLoudness: microphoneName(microphone).flatMap { usual[$0] }, isWaitingForName: true)
        }
        let relay = focus == nil ? SoundRelay<AVAudioPCMBuffer>(keeping: WakeGate.soundBefore) : nil
        let tap = SpeechController.makeTap(relay: relay, focus: focus, voicing: VoicedSoundTap()) { [weak self] piece in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.heard(piece, id: id) }
            }
        }
        if SafeMode.isOn {
            guard rehearses else { return "The self-test leaves the microphone alone." }
            if let problemForTesting { return problemForTesting }
            isOn = true
            if let soundSourceForTesting {
                (self.relay, self.focus) = (relay, focus)
                soundSourceForTesting(tap)
            }
            return nil
        }

        // Never Apple's servers: without speech recognition on this Mac, it does not listen at all.
        guard let recognizer = SFSpeechRecognizer(locale: language.locale()), recognizer.supportsOnDeviceRecognition else {
            return "This Mac can’t recognize speech in \(language.nameInEnglish) on its own."
        }
        guard recognizer.isAvailable else { return "Speech recognition isn’t available right now." }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        // Not a Bluetooth headset's microphone, which would make everything the headset plays sound worse.
        if case .instead(let device) = microphone, !Microphones.use(device, for: inputNode) {
            return "Your Mac’s microphone couldn’t be used instead of your Bluetooth headset’s."
        }
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "No microphone was found." }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            return "The microphone couldn’t be started. \(error.localizedDescription)"
        }

        self.engine = engine
        (self.relay, self.focus) = (relay, focus)
        self.recognizer = recognizer
        isOn = true
        engineWatcher = Self.watch(engine) { [weak self] in
            // The engine must not be taken down from inside its own message.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneChanged(id: id) }
            }
        }
        return nil
    }

    private func turnOff() {
        endFollowing()
        isOn = false
        microphoneID += 1
        if let engineWatcher { NotificationCenter.default.removeObserver(engineWatcher) }
        engineWatcher = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        (relay, focus, near) = (nil, nil, nil)
        recognizer = nil
        microphone = nil
        lastPieceAt = nil
        gate = WakeGate()
        Log.write("Stopped listening for “Hey Wingsuit” for now")
    }

    /// Headphones with a microphone were connected, or one was unplugged, and the engine has stopped.
    /// Goes on with the microphone macOS uses now, unless that happens again and again.
    private func microphoneChanged(id: Int) {
        guard id == microphoneID, isOn else { return }
        Log.write("The microphone changed while listening for “Hey Wingsuit”")
        let now = Self.clock()
        microphoneChanges = microphoneChanges.filter { now - $0 < 60 } + [now]
        // A request being taken down ends with what was heard so far: the user checks it before it goes.
        // That is said once the old microphone is off, and before the new one is on.
        var interrupted: (words: String, heardSpeech: Bool)?
        if case .request(let request) = following {
            interrupted = (request.words.trimmed, speechAfterWords(request, margin: Self.endOfWords) != nil)
        }
        let language = self.language
        turnOff()
        self.language = language
        if let interrupted {
            isChangingMicrophone = true
            lastRequestHeardSpeech = interrupted.heardSpeech
            onLevel?(0)
            Log.write("Heard \(interrupted.words.count) characters after “Hey Wingsuit” before the microphone changed")
            onFinished?(interrupted.words, false)
            isChangingMicrophone = false
        }
        guard self.language != nil else { return }    // paused meanwhile
        guard microphoneChanges.count <= Self.mostMicrophoneChanges else {
            return giveUp(.keepsFailing("The microphone keeps changing."))
        }
        tryAgain(after: 0.3)    // the new one needs a moment
    }

    // MARK: What the microphone hears

    private func heard(_ piece: SpeechController.HeardPiece, id: Int) {
        guard id == microphoneID, isOn else { return }
        lastPieceAt = piece.time
        if focus?.hasGivenUp == false { near = piece.near }
        let decision = gate.hear(piece.decibels, voicedFor: piece.voicedFor, stillVoicedFor: piece.stillVoicedFor, near: near, at: piece.time)
        // It hears somebody else, and another is to take over.
        let needsAnother = piece.needsAnother && focus?.needsAnother == true
        switch decision {
        case .none: if needsAnother { anotherTakesOver() }
        case .startOver where needsAnother: anotherTakesOver()
        case .start, .startOver: startRecognition()
        case .end: endRecognition()
        }
        if case .request(let request) = following, !request.isFinishing {
            onLevel?(SpeechController.shownLevel(piece.decibels, near: near, gate.activity))
            // Whether the user talks counts at once when a command is about to go, or the request is about to end. And with others there, when they
            // last did may turn out to be longer ago than it seemed.
            if request.quickEnd.isAsking || request.letGoAt != nil || near?.othersAreThere == true { checkWhetherDone() }
        }
    }

    /// Starts recognition, with the sound of the last moments first. One going on ends. `again`: all that one heard comes before
    /// that. Whether it does. With `focus`, `beginning` says what it hears.
    @discardableResult
    private func startRecognition(again: Bool = false, from beginning: FocusedMicrophone.Beginning = .last(WakeGate.soundBefore)) -> Bool {
        endRecognition(isHeardAgain: again || focus != nil)
        recognitionsStarted += 1
        let id = recognitionID
        // In the self-test the words come from the test; see `rehearse`.
        guard !SafeMode.isOn else {
            guard soundSourceForTesting != nil else { return again && hearsAgainForTesting }
            let heard = soundRecognizedForTesting
            return send(to: { heard?(id, $0) }, again: again, from: beginning)
        }
        guard let recognizer, relay != nil || focus != nil else { return false }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = ["Wingsuit", "Hey Wingsuit"]
        let sound = RecognitionSound(for: request)
        let hearsAgain = send(to: sound.take, again: again, from: beginning)
        self.sound = sound
        task = recognizer.recognitionTask(with: request, resultHandler: Self.makeResultHandler { [weak self] text, endsPhrase, isFinal, trouble in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.recognized(id: id, text: text, endsPhrase: endsPhrase, isFinal: isFinal, trouble: trouble)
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

    /// Ends recognition: it hears no more, and what it still has to say no longer counts.
    private func endRecognition(isHeardAgain: Bool = false) {
        recognitionID += 1
        if !isHeardAgain { stopSending() }
        sound?.end()
        sound = nil
        task?.cancel()
        task = nil
        stopCatchingUp()
        hearsAgainUntil = 0
        spoken = SpokenText(marksPauses: true)
        phraseDealtWith = false
        doubt?.cancel()
        doubt = nil
    }

    /// Recognition gets no more sound. `holding`: what the microphone hears from now on is for the next.
    private func stopSending(holding: Bool = false) {
        focus?.stopSending()
        if holding { relay?.hold(keeping: QuickEnd.soundKept) } else { relay?.stopSending() }
        sound?.end()
    }

    // MARK: Only the closest voice

    /// The recognition going on has heard somebody else, and another takes over (see `FocusedRelay`): while the words are awaited, it hears whoever is
    /// talking just now from their first word on; after them, all of the request once more.
    private func anotherTakesOver() {
        guard case .nothing = following else {
            hearAnew()
            // What waited for the one before now waits for this one.
            return followingGoesOn()
        }
        let midway = focus?.talkHasBeginning != true
        startRecognition(from: .all)
        gate.anotherTookOver(midway: midway, at: Self.clock())
    }

    /// Another recognition goes on with what follows the words.
    private func followingGoesOn() {
        switch following {
        case .request(let request): if !request.isFinishing { checkWhetherDone() }
        case .stopWord: lookForStopWord()
        case .nothing: break
        }
    }

    /// Another recognition hears it all once more, “Hey Wingsuit” included, and then goes on. What was made out so far stands until it has caught up.
    private func hearAnew() {
        guard let focus, let transcript else { return }
        let seconds = focus.secondsToHearAgain
        startRecognition(from: .all)
        let progress = CatchingUp(startedAt: Self.clock(), seconds: seconds)
        (again, hearsAgainUntil) = ((transcript.heardAnew, progress), progress.latest)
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
                guard self.transcript?.request.isEmpty != false else { return self.hearEverything() }
                self.focus?.catchesUp(false)    // nobody has said anything yet
            }
            if self.hasCaughtUp() { self.followingChanged(isHeardAnew: true) }
        }
    }

    /// As the speech controller's: nothing can be made out of the voice it followed, though something could before. All is as the microphone hears it from
    /// now on, and nothing said so far is lost.
    private func hearEverything() {
        guard let focus else { return }
        Log.write("Nothing could be made out of the closest voice after “Hey Wingsuit”; listening to everything")
        let isOver = !focus.isSending
        focus.giveUp()
        near = nil
        hearAnew()
        if isOver {
            // Nothing more was to come, or it was asked for its last word.
            _ = focus.finish()
            stopSending(holding: true)
            if case .request(let request) = following, request.isFinishing {
                waitForLastWords()
                return waitForCommand()
            }
            updateRequest { $0.quickEnd.takesLonger(by: timeToHearAgain) }
        }
        followingGoesOn()
    }

    /// The recognition that hears it all once more takes the place of the one before if it has caught up, or has said its last word. Whether it has.
    private func hasCaughtUp(isOver: Bool = false) -> Bool {
        guard let again, again.progress.hasReported, isOver || Self.clock() >= again.progress.latest
                || (again.transcript.hasFoundWords && again.progress.isDone(at: Self.clock(), before: transcript?.request ?? "", text: again.transcript.request)) else { return false }
        transcript = again.transcript
        stopCatchingUp()
        return true
    }

    /// Another recognition is hearing the request once more, and needs this much longer for its last words, in seconds.
    private var timeToHearAgain: Double { max(0, hearsAgainUntil - Self.clock()) }

    private func recognized(id: Int, text: String?, endsPhrase: Bool = false, isFinal: Bool, trouble: SpeechController.Trouble?) {
        guard id == recognitionID, isOn else { return }
        let isOver = isFinal || trouble != nil
        if isOver { hearsAgainUntil = 0 }
        if let text {
            spoken.update(text, endsPhrase: endsPhrase)
            if again == nil { transcript?.update(text, endsPhrase: endsPhrase) }
        }
        let wasHearingAgain = again != nil
        if var again {
            // It hears it all once more, and what the one before had made out stands until it has caught up.
            if let text, !text.trimmed.isEmpty {
                again.transcript.update(text, endsPhrase: endsPhrase)
                again.progress.reported()
                self.again = again
            }
            let brokeDown = trouble != nil && trouble != .nothingHeard
            if isOver, !again.progress.hasReported || (brokeDown && !again.progress.isDone(at: Self.clock(), before: transcript?.request ?? "", text: again.transcript.request)) {
                // It has nothing to say, or broke down before it got as far: what was made out before stands.
                if transcript?.request.isEmpty == false, focus?.hasGivenUp == false { return hearEverything() }
                stopCatchingUp()
            } else if !hasCaughtUp(isOver: isOver) {
                watchCatchingUp()
            }
        }
        if !spoken.text.isEmpty { recognitionWorks() }
        if case .nothing = following {
            if !phraseDealtWith { lookForPhrase(nothingMore: isFinal || endsPhrase) }
        } else {
            followingChanged(isHeardAnew: wasHearingAgain, endsPhrase: endsPhrase)
        }
        guard isOver, id == recognitionID else { return }
        recognitionOver(trouble: trouble)
    }

    /// Something more may have been made out of what follows the words. `isHeardAnew`: by a recognition that has just heard all of it once more.
    /// `endsPhrase`: the report is marked as the end of a phrase.
    private func followingChanged(isHeardAnew: Bool = false, endsPhrase: Bool = false) {
        switch following {
        case .nothing: break
        case .request: takeDown(isHeardAnew: isHeardAnew, endsPhrase: endsPhrase)
        case .stopWord: lookForStopWord()
        }
    }

    /// Whether the words have been said. Only where they begin what is said: elsewhere they are talk about wingsuits, or
    /// about the app. “Play Wingsuit” may be how they were heard, or how “play wingsuit videos” begins: another word
    /// tells, or a moment without one. `nothingMore`: that moment is over, or recognition says that nothing followed.
    private func lookForPhrase(nothingMore: Bool) {
        // With a television on, the next recognition begins as soon as a request is over: as a rule long before the user calls again.
        if gate.startsMidway, focus?.talkHasBeginning == true { gate.heardFromTheBeginning() }
        let match = WakePhrase.firstMatch(in: spoken.text, startsMidway: gate.startsMidway, misheard: .unlessPlayed)
        if let seconds = match?.secondsOfDoubt, !nothingMore {
            let words = WakePhrase.words(in: spoken.text).map(\.key).joined(separator: " ")
            guard doubt == nil || words != doubted else { return }
            doubted = words
            doubt?.cancel()
            let id = recognitionID
            doubt = Task { [weak self] in
                await snooze(seconds)
                guard let self, !Task.isCancelled, self.recognitionID == id, self.isOn, case .nothing = self.following, !self.phraseDealtWith else { return }
                self.lookForPhrase(nothingMore: true)
            }
            return
        }
        doubt?.cancel()
        doubt = nil
        guard match != nil else { return }
        phraseDealtWith = true
        phraseHeard()
    }

    private func phraseHeard() {
        Log.write("Heard “Hey Wingsuit”")
        isHandlingPhrase = true
        let use = onPhrase?() ?? .ignore
        isHandlingPhrase = false
        // The app may have paused it meanwhile, or the microphone stopped. A request the app was ready
        // for then ends at once, with nothing heard.
        guard isOn, case .nothing = following else {
            if case .request = use {
                lastRequestHeardSpeech = false
                onFinished?("", false)
            }
            return
        }
        // From here on, what is said after the words is worked out from where they were heard, also should
        // recognition begin again from nothing after a pause.
        transcript = WakeTranscript(heard: spoken.withEnds, startsMidway: gate.startsMidway, endsPhrase: spoken.phraseEnded)
        // From across the room, “Hey” is often only written once the user has gone on after a pause: then all it has heard is the request.
        let beganWithIt = transcript?.request.isEmpty == false
            && WakePhrase.firstMatch(in: spoken.withEnds, startsMidway: gate.startsMidway, misheard: .unlessPlayed)?.firstWord == 0
        focus?.requestBegins(beganWithIt: beganWithIt)
        recognitionsGoneOn = 0
        switch use {
        case .request(let timings):
            gate.isHeld = true
            quietThatEnds = nil
            soundsFinished = nil
            following = .request(Request(timings: timings, startedAt: Self.clock(), quickEnd: QuickEnd(longestWait: longestWaitForCommand)))
            lastRequestHeardSpeech = false
            onStarted?()
            takeDown()    // what was said in the same breath
            checkWhetherDone()
        case .stopWord:
            gate.isHeld = true
            following = .stopWord(StopWord(since: Self.clock()))
            awaitsStopWord = true
            lookForStopWord()
        case .ignore:
            // Nothing comes of it. Recognition starts afresh with what is said next, without these words.
            endFollowing()
        }
    }

    /// Called as listening starts: whether the start sound can wait until it is clear that listening goes on, when `play` is called:
    /// at the first pause, as a rule. A command said in the same breath as “Hey Wingsuit” needs none. While it plays, nobody can
    /// tell whether the user goes on talking, so the command would go half a second later, too.
    func holdStartSound(_ play: @escaping () -> Void) -> Bool {
        guard case .request(let request) = following, !request.isFinishing, request.words.isEmpty, canHearAgain,
              gate.activity.voiceEndedAt.map({ $0 > request.startedAt - QuickEnd.longestForWords }) == true else { return false }
        updateRequest { $0.startSound = play }
        return true
    }

    private func playHeldStartSound() {
        guard case .request(let request) = following, let play = request.startSound else { return }
        updateRequest { $0.startSound = nil }
        play()
    }

    // MARK: Taking down a request

    private func takeDown(isHeardAnew: Bool = false, endsPhrase: Bool = false) {
        guard case .request(var request) = following, let transcript else { return }
        let words = WakePhrase.tidied(transcript.request)
        guard words != request.words else {
            if isHeardAnew, again == nil { checkWhetherDone() }    // their voice no longer counts for words that aren't written
            return
        }
        // Where a request goes as soon as it can, one that is only written another way at the end of the phrase doesn't wait all over again.
        let waitsNoLonger = soundsFinished != nil && endsPhrase && !request.quickEnd.isAsking && SoundsFinished.saysNoMore(words, than: request.words)
        let saysMore = SoundsFinished.saysMore(words, than: request.words)
        request.words = words
        if isHeardAnew {
            request.lastWordsAt = gate.activity.whenHeardAnew(before: request.lastWordsAt, now: Self.clock())
        } else if !waitsNoLonger || request.lastWordsAt == nil {
            request.lastWordsAt = Self.clock()
        }
        if request.newWordsAt == nil || (saysMore && !isHeardAnew) { request.newWordsAt = request.lastWordsAt }
        if words.isEmpty {
            // Nothing is left: all of it was somebody else's. Or the user has said “Hey Wingsuit” once more, and what they want comes now. So the time for
            // the first words counts from when they were last heard.
            request.lastWordsAt = nil
            request.newWordsAt = nil
            request.startedAt = max(request.startedAt, gate.lastVoiceAt ?? request.startedAt)
        }
        following = .request(request)
        onPartial?(words)
        guard case .request(var current) = following else { return }    // cancelled meanwhile
        current.command = quietForCommand?()
        following = .request(current)
        if current.isFinishing { waitForCommand() } else { checkWhetherDone() }
    }

    /// Changes what is known of the request being taken down.
    private func updateRequest(_ change: (inout Request) -> Void) {
        guard case .request(var request) = following else { return }
        change(&request)
        following = .request(request)
    }

    /// What is known now of what was said, for a whole command.
    private func facts(_ request: Request) -> QuickEnd.Facts {
        QuickEnd.Facts(command: request.command, lastWordsAt: lastUsersWordsAt(request) ?? (request.startSound == nil ? nil : request.startedAt), lastVoiceAt: gate.lastVoiceAt,
                       voiceEndedAt: gate.activity.voiceEndedAt, lastSoundAt: gate.activity.lastUserSoundAt, lastFillerAt: fillerAfterWords(request),
                       voicedSince: gate.voicedSince, ignoredUntil: gate.activity.ignoredUntil,
                       isInOneBreath: request.startSound != nil && canHearAgain, mayHaveMore: Self.clock() < hearsAgainUntil + CatchingUp.longestTail,
                       isClosestVoice: near?.tellsClosest == true, newWordsAt: request.newWordsAt.map(gate.activity.whenSaid))
    }

    /// When there were last new words, but no later than words of the user's can come in after they were last heard: any others were somebody else's.
    private func lastUsersWordsAt(_ request: Request) -> Double? { request.lastWordsAt.map(gate.activity.whenSaid) }

    /// Recognition gets no more sound, so that it says all it has made out. What the microphone hears from now on is kept.
    private func askForLastWord() {
        // If it has heard somebody else, too, it isn't asked: another hears all of it as it should be.
        if focus?.finish() == false { hearAnew() }
        updateRequest { $0.quickEnd.takesLonger(by: timeToHearAgain) }
        stopSending(holding: true)
    }

    /// Whether another recognition could hear all of it again now: not once this one has heard the room for long, as while a television
    /// is on. Only then is it asked before there is a whole command, and does the start sound wait for that.
    private var canHearAgain: Bool {
        // What was said to others before “Hey Wingsuit” doesn't come again there: see `FocusedRelay.requestBegins`.
        if let focus { return transcript != nil && focus.canHearAgainQuickly }
        return allCanBeHeardAgain && (SafeMode.isOn ? hearsAgainForTesting : relay?.canSendAgain == true)
    }
    /// Not either once this one has begun again from nothing, be it before “Hey Wingsuit”: what was said to others would come again.
    private var allCanBeHeardAgain: Bool { transcript?.canHearAgain == true && spoken.canHearAgain }

    /// The user goes on talking after all, or may: another recognition hears it all again, “Hey Wingsuit” included, and what comes
    /// then. If that is too much, it only hears the sound kept, and what was heard before stays in front of it.
    private func goOnWithKeptSound() {
        if let focus {
            if focus.canHearAgain { return hearAnew() }
            startRecognition(from: .sinceStopped(before: QuickEnd.soundKept))
            transcript?.goOn()
            return
        }
        if startRecognition(again: allCanBeHeardAgain) { transcript?.hearAgain() } else { transcript?.goOn() }
    }

    /// Nothing more is listened to. Another recognition hears what was only kept, and that is all it gets.
    private func hearKeptSound() {
        updateRequest {
            $0.keptSoundIsUnheard = false
            $0.command = nil    // until it is known what was said there
        }
        goOnWithKeptSound()
        _ = focus?.finish()    // what was held back, as nothing more comes
        stopSending()
        waitForLastWords()
    }

    /// A whole command was said, and nothing more came: it goes at once.
    private func deliverCommand() {
        guard case .request(let request) = following, !request.isFinishing else { return }
        updateRequest { $0.isFinishing = true }
        stopHearing()
        deliver(isComplete: true)
    }

    /// Recognition hears no more, and the last words are being worked out. Should it not say when it is done, a whole command
    /// doesn't wait for that as long as other words do. Not when listening was cut short.
    private func waitForCommand() {
        commandTimer?.cancel()
        commandTimer = nil
        guard case .request(let request) = following, request.isFinishing, !request.wasCutShort, !request.keptSoundIsUnheard,
              let command = request.command else { return }
        let end = request.quickEnd.endWithoutAnswer(command, facts(request), stoppedAt: request.stoppedAt, now: Self.clock()) + timeToHearAgain
        let id = recognitionID
        commandTimer = Task { [weak self] in
            await snooze(max(0, end - Self.clock()))
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.deliver(isComplete: true)
        }
    }

    /// When speech-like sound was last heard after the words, if it was. `margin` passes over the first
    /// moments, which may be the end of the words themselves: they are made out while they are still being said.
    private func speechAfterWords(_ request: Request, margin: Double = 0) -> Double? {
        gate.lastUserSpeechAt.flatMap { $0 >= request.startedAt + margin ? $0 : nil }
    }

    /// When an “umm” was last heard after the words, if one was: only that, besides new words, keeps listening going.
    private func fillerAfterWords(_ request: Request) -> Double? {
        gate.lastFillerAt.flatMap { $0 >= request.startedAt ? $0 : nil }
    }

    /// When a voice was last heard after the words, if one was: just as listening would end, it may be more words.
    private func voiceAfterWords(_ request: Request) -> Double? {
        gate.lastVoiceAt.flatMap { $0 >= request.startedAt ? $0 : nil }
    }

    /// What the request's rules say now.
    private func verdict(_ request: Request, at now: Double) -> ListeningTimings.Verdict {
        endingSooner(request)
            .verdict(startedAt: request.startedAt, now: now, lastWordsAt: lastSaidAt(request),
                     lastFillerAt: fillerAfterWords(request), lastVoiceAt: voiceAfterWords(request),
                     voicedSince: gate.voicedSince)
    }
    /// As the speech controller's: what sounds finished goes sooner.
    private func endingSooner(_ request: Request) -> ListeningTimings {
        let timings = request.timings.ending(afterQuiet: quietThatEnds)
        guard soundsFinished == true, again == nil, !request.quickEnd.isAsking, near?.othersAreThere != true else { return timings }
        return timings.endingSooner(facts(request), mayChangeUntil: hearsAgainUntil + CatchingUp.longestTail)
    }
    /// As the speech controller's: while another recognition hears it all once more, the user's voice counts for the words that aren't written yet.
    private func lastSaidAt(_ request: Request) -> Double? {
        guard let words = lastUsersWordsAt(request), again != nil, focus?.hasGivenUp == false, let voice = voiceAfterWords(request) else { return lastUsersWordsAt(request) }
        return max(words, voice)
    }

    /// How long the end of “Wingsuit” may still be heard after it is made out, in seconds.
    static let endOfWords = 0.4

    /// Ends the request if it is time to, or looks again when it may be.
    private func checkWhetherDone() {
        guard case .request(var request) = following, !request.isFinishing else { return }
        let now = Self.clock()
        var until = Double.infinity
        // The user has ended it, and only their voice is waited for.
        if let letGoAt = request.letGoAt {
            until = LettingGo.end(letGoAt: letGoAt, lastPieceAt: lastPieceAt, lastSoundAt: gate.activity.lastUserSoundAt,
                                  piece: focus?.pieceSeconds ?? relay?.pieceSeconds ?? LettingGo.usualPiece)
            if now >= until { return endRequest() }
        }
        // A whole command goes sooner than other words. Once recognition was asked for its last word, that is seen through.
        var asksLater = true
        if request.quickEnd.isAsking || request.letGoAt == nil {
            let step = request.quickEnd.next(facts(request), now: now, mayBecomeCommand: { canHearAgain && mayBecomeCommand?() == true })
            following = .request(request)
            switch step {
            case .none: asksLater = false
            case .wait(let latest): until = min(until, latest)
            case .ask:
                askForLastWord()
                return checkWhetherDone()
            case .goOn:
                Log.write("Listening goes on after what was a whole command")
                goOnWithKeptSound()
                playHeldStartSound()
                return checkWhetherDone()
            case .go: return deliverCommand()
            }
        }
        if request.startSound != nil, !request.quickEnd.isAsking {
            let latest = request.startedAt + (request.words.isEmpty ? Self.startSoundWaitsForWords : Self.startSoundWaits)
            if now >= latest || !asksLater {
                playHeldStartSound()
                return checkWhetherDone()
            }
            until = min(until, latest)
        }
        if request.letGoAt == nil {
            let mayStillBeTalking = request.timings.mayStillBeTalking(now: now, lastWordsAt: lastUsersWordsAt(request),
                                                                      lastFillerAt: fillerAfterWords(request))
            switch verdict(request, at: now) {
            case .listen(let latest): until = min(until, latest)
            case .done: return endRequest(cutShort: mayStillBeTalking)
            case .nothingSaid: return endRequest(cutShort: true)
            case .tooLong:
                Log.write("Listened after “Hey Wingsuit” for as long as it may")
                return endRequest(cutShort: mayStillBeTalking)
            }
        }
        timer?.cancel()
        guard until < .infinity else { return }
        let id = recognitionID
        timer = Task { [weak self] in
            await snooze(until - now)
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.checkWhetherDone()
        }
    }

    /// The user ends the request, and it is delivered. They may still be saying the last word: listening goes on until their
    /// voice is over, half a second at most (see `LettingGo`). Asked again, or `cutShort`, as they may not have finished, it
    /// ends at once.
    func finish(cutShort: Bool = false) {
        guard case .request(let request) = following, !request.isFinishing else { return }
        let soundIsComing = engine != nil || soundIsMadeUpForTesting
        guard !cutShort, request.letGoAt == nil, soundIsComing else { return endRequest(cutShort: cutShort) }
        updateRequest { $0.letGoAt = Self.clock() }
        checkWhetherDone()
    }

    /// Recognition hears no more of the request, and it is delivered once the last words are worked out.
    /// The microphone stays on, for the next “Hey Wingsuit”.
    private func endRequest(cutShort: Bool = false) {
        guard case .request(var request) = following, !request.isFinishing else { return }
        request.isFinishing = true
        request.wasCutShort = cutShort
        request.stoppedAt = Self.clock()
        // Recognition was asked for its last word on a command, and what came after that was only kept.
        request.keptSoundIsUnheard = request.quickEnd.hasKeptVoice(facts(request))
        following = .request(request)
        // It gets what was held back. Or it has heard somebody else, and another hears all of it before the last words are worked out.
        if focus?.finish() == false { hearAnew() }
        stopHearing()
        guard case .request = following else { return }    // cancelled meanwhile
        if request.quickEnd.isAsking, !request.quickEnd.awaitsAnswer {
            guard request.keptSoundIsUnheard else { return deliver(isComplete: true) }
            hearKeptSound()
        } else {
            waitForLastWords()
        }
        waitForCommand()
    }

    /// Recognition normally answers within a second. If it does not, the last words may be missing.
    private func waitForLastWords() {
        timer?.cancel()
        let id = recognitionID, wait = longestWait + timeToHearAgain
        timer = Task { [weak self] in
            await snooze(wait)
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.deliver(isComplete: false)
        }
    }

    /// Recognition hears no more of the request, and the app is told.
    private func stopHearing() {
        timer?.cancel()
        stopSending()
        // The stop sound is about to play, and the microphone hears it.
        ignoreSound(for: ListeningSound.stop.length + 0.15)
        onLevel?(0)
        onFinishing?()
    }

    /// Ends the request without delivering anything.
    func cancel() {
        guard case .request = following else { return }
        endFollowing()
        onLevel?(0)
    }

    /// Sound picked up during the next `seconds` is not taken for the user talking, such as Wingsuit's own sounds.
    func ignoreSound(for seconds: Double) {
        let now = Self.clock()
        gate.ignoreSound(until: now + seconds)
        // What has been heard since the last piece of sound comes on top of that.
        focus?.ignoreOwnSound(for: seconds + min(max(0, now - (lastPieceAt ?? now)), 0.3))
    }

    /// Speech-like sound was heard after the words, while the request going on, or the last one, was taken down.
    var heardSpeechLikeSound: Bool {
        if case .request(let request) = following { return speechAfterWords(request, margin: Self.endOfWords) != nil }
        return lastRequestHeardSpeech
    }

    /// Always false: when a request starts, the microphone is on already.
    var finishesAsSoonAsStarted: Bool { false }

    private func recognitionOver(trouble: SpeechController.Trouble?) {
        // Without anything going wrong: it was done, or heard nothing for a while.
        let endedByItself = trouble == nil || trouble == .nothingHeard
        switch following {
        case .request(let request):
            if request.isFinishing {
                // The user talked on after it was asked for its last word, and has ended listening since.
                if request.keptSoundIsUnheard { return hearKeptSound() }
                return deliver(isComplete: endedByItself)
            }
            // It has said its last word on a whole command: the command goes, or listening goes on.
            if request.quickEnd.awaitsAnswer {
                updateRequest { $0.quickEnd.answered(at: Self.clock(), isCertain: endedByItself) }
                return checkWhetherDone()
            }
            // It ended by itself, as recognition does on some versions of macOS after a pause. While the request's
            // own rules say to listen on, another recognition goes on from here, as this one would have.
            if endedByItself, keepsListening(request), goOnWithAnotherRecognition() { return }
            if request.words.isEmpty {
                switch trouble {
                case .dictationIsOff:
                    return failRequest("To talk to Claude, turn on Dictation in your Mac’s Keyboard settings.", remedy: .openDictationSettings)
                case .other(let description):
                    Log.write("Recognition after “Hey Wingsuit” ended with \(description)")
                    return failRequest("Speech recognition isn’t working right now. Try again, or type instead.", remedy: nil)
                case .nothingHeard, nil:
                    break
                }
            }
            // It ended by itself, again and again, or broke down. That is fine if the user had stopped talking by then.
            let isComplete = endedByItself
                && !request.timings.mayStillBeTalking(now: Self.clock(), lastWordsAt: lastUsersWordsAt(request),
                                                      lastFillerAt: fillerAfterWords(request))
            deliver(isComplete: isComplete)
        case .stopWord(let stopWord):
            // “Stop” may still come, and another recognition hears it.
            if endedByItself, Self.clock() < deadline(of: stopWord), goOnWithAnotherRecognition() { return }
            endStopWord()
        case .nothing:
            // It gave up by itself, or broke down. The next speech-like sound starts another. Having ended by
            // itself, it heard what was said up to a pause: the next one starts after that, rather than with the
            // last words of it again, so that what it hears first is what is said next.
            endRecognition()
            if endedByItself {
                relay?.forgetRecent(keeping: Self.soundKeptAfterPause)
                focus?.forgetRecent(keeping: Self.soundKeptAfterPause)
            }
            gate.recognitionEnded(cutShort: !endedByItself)
            switch trouble {
            case .dictationIsOff:
                giveUp(.dictationOff)
            case .other(let description):
                recognitionFailures += 1
                Log.write("Recognition for “Hey Wingsuit” ended with \(description)")
                if isTryingAgainAfterGivingUp || recognitionFailures >= Self.mostRecognitionFailures {
                    giveUp(.keepsFailing("Speech recognition keeps failing."))
                }
            case .nothingHeard, nil:
                break
            }
        }
    }

    private func deliver(isComplete: Bool) {
        guard case .request(let request) = following else { return }
        let text = request.words.trimmed
        let isWhole = isComplete && !request.wasCutShort
        lastRequestHeardSpeech = speechAfterWords(request, margin: Self.endOfWords) != nil
        noteVoice()
        if let summary = focus?.summary, summary.leftOut > 0 {
            Log.write(String(format: "Left out %.1f seconds of other voices, with %d recognitions", summary.leftOut, summary.recognitions))
        }
        endFollowing()
        onLevel?(0)
        Log.write(text.isEmpty ? "Heard nothing after “Hey Wingsuit”"
                  : "Heard a request after “Hey Wingsuit” (\(text.count) characters\(isWhole ? "" : ", perhaps not all of it"))")
        onFinished?(text, isWhole)
    }

    /// What is known of the closest voice, for the app to learn from, should the request work, and for what is said after the reply.
    private func noteVoice() {
        voiceHeard = focus?.heardNow.flatMap { heard in
            microphoneName(microphone ?? .usual).map { VoiceHeard(microphone: $0, loudness: heard.loudness, isUsual: heard.isUsual, othersWereThere: heard.othersWereThere) }
        }
    }

    private func failRequest(_ message: String, remedy: Hint.Action?) {
        guard case .request = following else { return }
        endFollowing()
        onLevel?(0)
        Log.write("Voice: \(message)")
        onFailure?(message, remedy)
        if remedy == .openDictationSettings { giveUp(.dictationOff) }
    }

    // MARK: “Hey Wingsuit, stop”

    private func lookForStopWord() {
        guard case .stopWord(var stopWord) = following else { return }
        let now = Self.clock()
        let words = transcript?.afterLast ?? ""
        if words != stopWord.words {
            stopWord.words = words
            stopWord.lastWordsAt = now
        }
        // Not yet, as a rule. It waits a few seconds, and a moment longer while the user is still talking.
        var end = deadline(of: stopWord)
        switch stopHeard(words) {
        case .now?: return stopWordHeard(at: now)
        // “Stop the music”: Claude is left alone. While the user types in the chat, nothing else is taken down.
        case .somethingElse?: return endFollowing()
        case .soon(let seconds)?:
            stopWord.stopHeardAt = stopWord.stopHeardAt ?? now
            end = min(end, (stopWord.stopHeardAt ?? now) + seconds)
        case nil: stopWord.stopHeardAt = nil
        }
        following = .stopWord(stopWord)
        guard now < end else { return endStopWord() }
        timer?.cancel()
        let id = recognitionID
        timer = Task { [weak self] in
            await snooze(end - now)
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.lookForStopWord()
        }
    }

    /// Until when “stop” is waited for: see `WakePhrase.stopWordDeadline`. After “cancel”, which may go on, as in “cancel the
    /// second one”, for as long again.
    private func deadline(of stopWord: StopWord) -> Double {
        let heardAt = SaidWhileWorking.onlyStops(stopWord.words) ? stopWord.lastWordsAt ?? stopWord.since : stopWord.since
        let talkingUntil = gate.lastUserSpeechAt.map { $0 + ListeningTimings.pressOnce.speechLingers }
        return WakePhrase.stopWordDeadline(heardAt: heardAt, talkingUntil: talkingUntil)
    }

    /// Nothing more is waited for. “Stop” or “cancel”, with nothing after it, stops Claude; anything else comes to nothing.
    private func endStopWord() {
        guard case .stopWord(let stopWord) = following,
              stopWord.stopHeardAt != nil || SaidWhileWorking.onlyStops(stopWord.words) else { return endFollowing() }
        stopWordHeard(at: stopWord.lastWordsAt ?? stopWord.since)
    }

    private func stopWordHeard(at time: Double) {
        Log.write("Heard “Hey Wingsuit, stop”")
        endFollowing()
        onStopWord?(time)
    }

    // MARK: Ending

    /// Whether the rules of the request being taken down say to listen on now.
    private func keepsListening(_ request: Request) -> Bool {
        if case .listen = verdict(request, at: Self.clock()) { return true }
        return false
    }

    /// Recognition ended by itself while something follows the words: another goes on from here, so that what
    /// the user says next is heard too, and added to what was heard. It starts without the sound kept from
    /// before, which the one that ended has heard already. Returns false, and does nothing, once that has
    /// happened too often since the words.
    private func goOnWithAnotherRecognition() -> Bool {
        guard recognitionsGoneOn < Self.mostRecognitionsGoneOn else { return false }
        recognitionsGoneOn += 1
        Log.write("Recognition ended by itself after “Hey Wingsuit”; another goes on")
        relay?.forgetRecent()
        focus?.forgetRecent()
        startRecognition(from: .all)
        transcript?.startOver()
        // What was waiting for the one that ended now waits for this one.
        followingGoesOn()
        return true
    }

    /// Whatever followed the words ends, and so does the recognition that heard them: the next one starts
    /// afresh, without the sound kept from before, so that the same words are not heard twice.
    private func endFollowing() {
        following = .nothing
        transcript = nil
        timer?.cancel()
        timer = nil
        commandTimer?.cancel()
        commandTimer = nil
        if awaitsStopWord { awaitsStopWord = false }
        endRecognition()
        relay?.forgetRecent()
        focus?.waitForName()
        // Perhaps in the middle of what someone was saying: the next recognition may start where they are.
        gate.recognitionEnded(cutShort: true)
    }

    // MARK: Rehearsals, for the self-test

    /// Behaves as if the microphone had picked up sound this loud, in dBFS; voiced, and steady for `voicedFor` seconds
    /// by now and still going on, as a held “ummm” is once that is 0.5 or more (see `VoicedSound`). Sound that is not
    /// voiced, such as the room's, ends it. Safe mode only.
    func rehearse(soundLevel decibels: Double, voicedFor: Double = 0) {
        guard SafeMode.isOn else { return }
        heard(SpeechController.HeardPiece(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: voicedFor, time: Self.clock()), id: microphoneID)
    }

    /// As the speech controller's: made-up sound in the microphone's place, and what each recognition would hear of it.
    var soundSourceForTesting: ((@escaping AVAudioNodeTapBlock) -> Void)?
    var soundRecognizedForTesting: (@Sendable (_ recognition: Int, _ piece: AVAudioPCMBuffer) -> Void)?
    var recognitionForTesting: Int { recognitionID }
    /// Another recognition is hearing all of the request once more, and hasn't caught up yet; for the self-test.
    var isCatchingUpForTesting: Bool { again != nil }

    /// Behaves as if recognition had reported these words: normally all of them since it started, but a report
    /// may also hold only what was said since a pause, as on versions of macOS that begin again from nothing.
    /// If no recognition is running, one starts, as speech-like sound would start it. Safe mode only.
    func rehearse(hearing words: String?, endsPhrase: Bool = false, isFinal: Bool = false) {
        guard SafeMode.isOn, isOn else { return }
        if !gate.isRecognizing {
            gate.recognitionStarted(at: Self.clock())
            startRecognition()
        }
        recognized(id: recognitionID, text: words, endsPhrase: endsPhrase, isFinal: isFinal, trouble: nil)
    }

    /// Behaves as if recognition had given up. Safe mode only.
    func rehearse(trouble: SpeechController.Trouble) {
        guard SafeMode.isOn, isOn, gate.isRecognizing else { return }
        recognized(id: recognitionID, text: nil, isFinal: false, trouble: trouble)
    }

    /// Behaves as if the microphone had been changed. Safe mode only.
    func rehearseAnotherMicrophone() {
        guard SafeMode.isOn else { return }
        microphoneChanged(id: microphoneID)
    }

    // The system calls the closures below on its own threads, so they are
    // built outside the main actor and hand their results back to it explicitly.

    nonisolated private static func watch(_ engine: AVAudioEngine, _ report: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
            report()
        }
    }

    nonisolated private static func makeResultHandler(
        _ report: @escaping @Sendable (_ text: String?, _ endsPhrase: Bool, _ isFinal: Bool, _ trouble: SpeechController.Trouble?) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            report(result?.bestTranscription.formattedString, result?.speechRecognitionMetadata != nil, result?.isFinal ?? false,
                   error.map(SpeechController.Trouble.init))
        }
    }

    nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    /// A copy of a piece of sound, with its own memory.
    nonisolated static func copied(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let bytes = from.mData, let space = to.mData else { continue }
            memcpy(space, bytes, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}

// MARK: - What Settings says

/// What Settings says under “Listen for “Hey Wingsuit””.
enum WakeStatus: Equatable {
    /// Switched off, with nothing to say.
    case off
    case listening
    case paused(WakePause)
    case problem(WakeProblem)

    /// The line under the switch.
    var line: String {
        switch self {
        case .off: return ""
        case .listening: return "Listening for “Hey Wingsuit”."
        case .paused(let pause): return pause.line
        case .problem(let problem): return problem.line
        }
    }

    /// The title of the button beside the line, if there is something to press.
    var buttonTitle: String? {
        guard case .problem(let problem) = self else { return nil }
        return problem.buttonTitle
    }
}

/// Why Wingsuit does not listen for “Hey Wingsuit” for now. It goes on by itself afterwards.
enum WakePause: Equatable {
    /// The user is talking to Wingsuit another way: with the shortcut, the microphone button, or right after a reply.
    case talking
    /// The Mac is locked, asleep, or in another user's hands.
    case away
    /// Wingsuit isn't set up yet.
    case setup
    /// The only microphone is a Bluetooth headset's, which would sound worse all the while: see `WakeMicrophone`.
    case bluetooth
    /// The self-test leaves the microphone alone.
    case selfTest
    /// The user is teaching Wingsuit a task.
    case teaching

    var line: String {
        switch self {
        case .talking: return "Paused while you talk to Wingsuit."
        case .away: return "Paused while your Mac is locked or asleep."
        case .setup: return "Paused until Wingsuit is set up."
        case .bluetooth: return "Paused while the only microphone is your Bluetooth headset’s, so it keeps sounding its best."
        case .selfTest: return "Paused during the self-test."
        case .teaching: return "Paused while you teach Wingsuit."
        }
    }
}

/// Why Wingsuit can't listen for “Hey Wingsuit”: something the user can put right.
enum WakeProblem: Equatable {
    /// macOS hasn't asked about the microphone and Speech Recognition yet.
    case notAsked
    /// They are turned off for Wingsuit.
    case notAllowed
    /// This Mac can't recognize speech in the language without Apple's servers.
    case noOnDeviceRecognition(VoiceLanguage)
    /// The words can't be made out in the language, as it isn't written in the Latin alphabet: see `WakePhrase.canBeHeard`.
    case notInLanguage(VoiceLanguage)
    /// macOS recognizes speech for apps only while Dictation is on.
    case dictationOff
    /// The microphone or speech recognition failed again and again; says how.
    case keepsFailing(String)

    var line: String {
        switch self {
        case .notAsked:
            return "Wingsuit needs your OK to use the microphone and Speech Recognition."
        case .notAllowed:
            return "The microphone or Speech Recognition is turned off for Wingsuit, so it can’t listen for “Hey Wingsuit”. "
                + "Turn them on in System Settings."
        case .noOnDeviceRecognition(let language):
            // Asked whether it can, macOS downloads the language, which can take a while. Wingsuit asks again every now and then.
            return "This Mac can’t recognize \(language.nameInEnglish) speech on its own yet. macOS may be downloading what it needs: "
                + "then “Hey Wingsuit” starts working by itself. If it doesn’t, turn on Dictation in Keyboard settings, or pick another voice language."
        case .notInLanguage(let language):
            return "Wingsuit can’t listen for “Hey Wingsuit” in \(language.nameInEnglish) yet. Pick another voice language to use it."
        case .dictationOff:
            return "Dictation is off, so Wingsuit can’t listen for “Hey Wingsuit”. Turn on Dictation in Keyboard settings."
        case .keepsFailing(let what):
            return "Wingsuit stopped listening for “Hey Wingsuit”. \(what) \(Self.triesAgain)"
        }
    }

    /// After giving up: what happens next, and what the user can do meanwhile.
    static let triesAgain = "Wingsuit will try again by itself later. To try now, turn this off and on again."

    /// Named by where it goes: it shows in Wingsuit's own Settings, so “Open Settings” would not say
    /// that it leaves for System Settings.
    var buttonTitle: String? {
        switch self {
        case .notAsked: return "Allow…"
        case .notAllowed, .noOnDeviceRecognition, .dictationOff: return Wording.openSystemSettings
        case .notInLanguage, .keepsFailing: return nil
        }
    }

    /// For the log: never anything the user said.
    var logText: String {
        switch self {
        case .notAsked: return "not asked"
        case .notAllowed: return "not allowed"
        case .noOnDeviceRecognition(let language): return "no recognition on this Mac for \(language.rawValue)"
        case .notInLanguage(let language): return "not in \(language.rawValue)"
        case .dictationOff: return "Dictation is off"
        case .keepsFailing(let what): return what
        }
    }
}
