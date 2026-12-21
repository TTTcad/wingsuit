import AVFoundation
import Combine
import Speech

/// Listens for “Hey Wingsuit” while that is switched on in Settings, and takes down what the user says
/// after it, as listening begun with the shortcut does. While Claude works, it listens only for
/// “Hey Wingsuit, stop”.
///
/// The microphone stays on, but speech recognition runs only while there is speech-like sound (see
/// `WakeGate`), and only on this Mac: nothing it hears goes to Apple's servers. The words are not
/// lost for that: recognition starts with the last moments of sound before it (see `SoundRelay`),
/// and after “Hey Wingsuit” the same recognition goes on, so that a request said in one breath is
/// heard whole.
@MainActor
final class WakeWordListener: ObservableObject {
    /// What to make of what is said after the words.
    enum PhraseUse: Equatable {
        /// Take it down as a request, as listening begun with the shortcut does, ending by these rules.
        case request(ListeningTimings)
        /// Only “stop” and the like count, said within a few seconds: Claude is working.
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
    /// “Hey Wingsuit, stop”, while Claude works.
    var onStopWord: (() -> Void)?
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
        /// Since when “stop” is awaited.
        case stopWord(since: Double)
    }

    private struct Request {
        var timings: ListeningTimings
        /// When the words were heard; on `Self.clock`.
        var startedAt: Double
        var lastWordsAt: Double?
        /// What was said after the words, so far.
        var words = ""
        /// Recognition hears no more, and the last words are being worked out.
        var isFinishing = false
        var wasCutShort = false
    }

    /// The language it listens in; nil while paused.
    private(set) var language: VoiceLanguage?
    /// The microphone is on, or the self-test's stand-in for it.
    private var isOn = false
    private var engine: AVAudioEngine?
    private var engineWatcher: NSObjectProtocol?
    private var relay: SoundRelay<AVAudioPCMBuffer>?
    private var recognizer: SFSpeechRecognizer?
    /// Goes up whenever the microphone is turned on or off, so that late reports from it are ignored.
    private var microphoneID = 0
    private var gate = WakeGate()
    /// Goes up whenever a recognition starts or ends, so that what an old one still has to say is ignored.
    private var recognitionID = 0
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// What the recognition going on heard. A mark goes where it began again from nothing after a pause, as
    /// someone may start saying something new there: “Hey Wingsuit” counts there as it does at the start.
    private var spoken = SpokenText(marksPauses: true)
    /// The words were heard in the recognition going on, and dealt with: once is enough.
    private var phraseDealtWith = false
    private var following = Following.nothing
    /// What was said with the words and after them, while something follows them.
    private var transcript: WakeTranscript?
    /// How many recognitions ended by themselves since the words, each followed by another.
    private var recognitionsGoneOn = 0
    /// At most this many: a recognition that ends at once, again and again, does not go on for ever.
    private static let mostRecognitionsGoneOn = 10
    private var timer: Task<Void, Never>?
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

    /// The last words can take this long to be worked out, in seconds.
    var longestWait = 4.0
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
            // changed to, though not in the middle of what follows the words.
            guard case .nothing = following, !isHandlingPhrase, chooseMicrophone() != microphone else { return }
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
    /// How many recognitions were started; for the self-test.
    private(set) var recognitionsStarted = 0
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
        if SafeMode.isOn {
            guard rehearses else { return "The self-test leaves the microphone alone." }
            if let problemForTesting { return problemForTesting }
            isOn = true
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

        let relay = SoundRelay<AVAudioPCMBuffer>(keeping: WakeGate.soundBefore)
        let tap = Self.makeTap(relay: relay, voicing: VoicedSoundTap()) { [weak self] decibels, voicedFor, stillVoicedFor, time in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.heard(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: stillVoicedFor, at: time, id: id)
                }
            }
        }
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            return "The microphone couldn’t be started. \(error.localizedDescription)"
        }

        self.engine = engine
        self.relay = relay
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
        relay = nil
        recognizer = nil
        microphone = nil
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

    /// The level of a piece of the microphone's sound, in dBFS; for how long steady voiced sound had gone on at the most
    /// in it, and for how long that still going on at its end had, in seconds: see `VoicedSound`.
    private func heard(decibels: Double, voicedFor: Double, stillVoicedFor: Double, at time: Double, id: Int) {
        guard id == microphoneID, isOn else { return }
        switch gate.hear(decibels, voicedFor: voicedFor, stillVoicedFor: stillVoicedFor, at: time) {
        case .none: break
        case .start, .startOver: startRecognition()
        case .end: endRecognition()
        }
        if case .request(let request) = following, !request.isFinishing {
            onLevel?(SpeechController.shownLevel(decibels))
        }
    }

    /// Starts recognition, with the sound of the last moments first. One going on ends.
    private func startRecognition() {
        endRecognition()
        recognitionsStarted += 1
        // In the self-test the words come from the test; see `rehearse`.
        guard !SafeMode.isOn, let recognizer, let relay else { return }
        let id = recognitionID
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = ["Wingsuit", "Hey Wingsuit"]
        relay.send(to: Self.destination(request))
        self.request = request
        task = recognizer.recognitionTask(with: request, resultHandler: Self.makeResultHandler { [weak self] text, isFinal, trouble in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.recognized(id: id, text: text, isFinal: isFinal, trouble: trouble)
                }
            }
        })
    }

    /// Ends recognition: it hears no more, and what it still has to say no longer counts.
    private func endRecognition() {
        recognitionID += 1
        relay?.stopSending()
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        spoken = SpokenText(marksPauses: true)
        phraseDealtWith = false
    }

    private func recognized(id: Int, text: String?, isFinal: Bool, trouble: SpeechController.Trouble?) {
        guard id == recognitionID, isOn else { return }
        if let text {
            spoken.update(text)
            transcript?.update(text)
        }
        if !spoken.text.isEmpty { recognitionWorks() }
        switch following {
        case .nothing:
            // Only where they begin what is said: elsewhere the words are talk about wingsuits, or about the app.
            if !phraseDealtWith, WakePhrase.firstMatch(in: spoken.text, startsMidway: gate.startsMidway) != nil {
                phraseDealtWith = true
                phraseHeard()
            }
        case .request:
            takeDown()
        case .stopWord:
            lookForStopWord()
        }
        guard isFinal || trouble != nil, id == recognitionID else { return }
        recognitionOver(trouble: trouble)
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
        transcript = WakeTranscript(heard: spoken.withEnds, startsMidway: gate.startsMidway)
        recognitionsGoneOn = 0
        switch use {
        case .request(let timings):
            gate.isHeld = true
            following = .request(Request(timings: timings, startedAt: Self.clock()))
            lastRequestHeardSpeech = false
            onStarted?()
            takeDown()    // what was said in the same breath
            checkWhetherDone()
        case .stopWord:
            gate.isHeld = true
            following = .stopWord(since: Self.clock())
            awaitsStopWord = true
            lookForStopWord()
        case .ignore:
            // Nothing comes of it. Recognition starts afresh with what is said next, without these words.
            endFollowing()
        }
    }

    // MARK: Taking down a request

    private func takeDown() {
        guard case .request(var request) = following, let transcript else { return }
        let words = WakePhrase.tidied(transcript.request)
        guard words != request.words else { return }
        request.words = words
        request.lastWordsAt = Self.clock()
        following = .request(request)
        onPartial?(words)
        if !request.isFinishing { checkWhetherDone() }
    }

    /// When speech-like sound was last heard after the words, if it was. `margin` passes over the first
    /// moments, which may be the end of the words themselves: they are made out while they are still being said.
    private func speechAfterWords(_ request: Request, margin: Double = 0) -> Double? {
        gate.lastSpeechAt.flatMap { $0 >= request.startedAt + margin ? $0 : nil }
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
        request.timings.verdict(startedAt: request.startedAt, now: now, lastWordsAt: request.lastWordsAt,
                                lastFillerAt: fillerAfterWords(request), lastVoiceAt: voiceAfterWords(request),
                                voicedSince: gate.voicedSince)
    }

    /// How long the end of “Wingsuit” may still be heard after it is made out, in seconds.
    static let endOfWords = 0.4

    /// Ends the request if its timings say it is time to, or looks again when it may be.
    private func checkWhetherDone() {
        guard case .request(let request) = following, !request.isFinishing else { return }
        let now = Self.clock()
        let mayStillBeTalking = request.timings.mayStillBeTalking(now: now, lastWordsAt: request.lastWordsAt,
                                                                  lastFillerAt: fillerAfterWords(request))
        switch verdict(request, at: now) {
        case .listen(let until):
            timer?.cancel()
            let id = recognitionID
            timer = Task { [weak self] in
                await snooze(until - now)
                guard let self, !Task.isCancelled, self.recognitionID == id else { return }
                self.checkWhetherDone()
            }
        case .done:
            finish(cutShort: mayStillBeTalking)
        case .nothingSaid:
            finish(cutShort: true)
        case .tooLong:
            Log.write("Listened after “Hey Wingsuit” for as long as it may")
            finish(cutShort: mayStillBeTalking)
        }
    }

    /// Recognition hears no more of the request, and it is delivered once the last words are worked out.
    /// The microphone stays on, for the next “Hey Wingsuit”.
    func finish(cutShort: Bool = false) {
        guard case .request(var request) = following, !request.isFinishing else { return }
        request.isFinishing = true
        request.wasCutShort = cutShort
        following = .request(request)
        timer?.cancel()
        relay?.stopSending()
        self.request?.endAudio()
        // The stop sound is about to play, and the microphone hears it.
        gate.ignoreSound(until: Self.clock() + ListeningSound.stop.length + 0.15)
        onLevel?(0)
        onFinishing?()
        // Recognition normally answers within a second. If it does not, the last words may be missing.
        let id = recognitionID
        timer = Task { [weak self] in
            await snooze(self?.longestWait ?? 0)
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.deliver(isComplete: false)
        }
    }

    /// Ends the request without delivering anything.
    func cancel() {
        guard case .request = following else { return }
        endFollowing()
        onLevel?(0)
    }

    /// Sound picked up during the next `seconds` is not taken for the user talking, such as Wingsuit's own sounds.
    func ignoreSound(for seconds: Double) {
        gate.ignoreSound(until: Self.clock() + seconds)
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
                return deliver(isComplete: endedByItself)
            }
            // It ended by itself, as recognition does on some versions of macOS after a pause. While the request's
            // own rules say to listen on, another recognition goes on from here, as this one would have.
            if endedByItself, keepsListening(request), goOnWithAnotherRecognition() { return }
            if request.words.isEmpty {
                switch trouble {
                case .dictationIsOff:
                    return failRequest("To talk to Claude, turn on Dictation in your Mac's Keyboard settings.", remedy: .openDictationSettings)
                case .other(let description):
                    Log.write("Recognition after “Hey Wingsuit” ended with \(description)")
                    return failRequest("Speech recognition isn't working right now. Try again, or type instead.", remedy: nil)
                case .nothingHeard, nil:
                    break
                }
            }
            // It ended by itself, again and again, or broke down. That is fine if the user had stopped talking by then.
            let isComplete = endedByItself
                && !request.timings.mayStillBeTalking(now: Self.clock(), lastWordsAt: request.lastWordsAt,
                                                      lastFillerAt: fillerAfterWords(request))
            deliver(isComplete: isComplete)
        case .stopWord(let since):
            // “Stop” may still come, and another recognition hears it.
            if endedByItself, Self.clock() < stopWordDeadline(since: since), goOnWithAnotherRecognition() { return }
            endFollowing()
        case .nothing:
            // It gave up by itself, or broke down. The next speech-like sound starts another. Having ended by
            // itself, it heard what was said up to a pause: the next one starts after that, rather than with the
            // last words of it again, so that what it hears first is what is said next.
            endRecognition()
            if endedByItself { relay?.forgetRecent(keeping: Self.soundKeptAfterPause) }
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
        endFollowing()
        onLevel?(0)
        Log.write(text.isEmpty ? "Heard nothing after “Hey Wingsuit”"
                  : "Heard a request after “Hey Wingsuit” (\(text.count) characters\(isWhole ? "" : ", perhaps not all of it"))")
        onFinished?(text, isWhole)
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
        guard case .stopWord(let since) = following else { return }
        if WakePhrase.stopIntent(of: transcript?.afterLast ?? "") == .stop {
            Log.write("Heard “Hey Wingsuit, stop”")
            endFollowing()
            onStopWord?()
            return
        }
        // Not yet. It waits a few seconds, and a moment longer while the user is still talking.
        let now = Self.clock()
        let end = stopWordDeadline(since: since)
        guard now < end else { return endFollowing() }
        timer?.cancel()
        let id = recognitionID
        timer = Task { [weak self] in
            await snooze(end - now)
            guard let self, !Task.isCancelled, self.recognitionID == id else { return }
            self.lookForStopWord()
        }
    }

    /// Until when “stop” is waited for, the words having been heard at `since`: see `WakePhrase.stopWordDeadline`.
    private func stopWordDeadline(since: Double) -> Double {
        let talkingUntil = gate.lastSpeechAt.map { $0 + ListeningTimings.pressOnce.speechLingers }
        return WakePhrase.stopWordDeadline(heardAt: since, talkingUntil: talkingUntil)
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
        startRecognition()
        transcript?.startOver()
        // What was waiting for the one that ended now waits for this one.
        switch following {
        case .request: checkWhetherDone()
        case .stopWord: lookForStopWord()
        case .nothing: break
        }
        return true
    }

    /// Whatever followed the words ends, and so does the recognition that heard them: the next one starts
    /// afresh, without the sound kept from before, so that the same words are not heard twice.
    private func endFollowing() {
        following = .nothing
        transcript = nil
        timer?.cancel()
        timer = nil
        if awaitsStopWord { awaitsStopWord = false }
        endRecognition()
        relay?.forgetRecent()
        // Perhaps in the middle of what someone was saying: the next recognition may start where they are.
        gate.recognitionEnded(cutShort: true)
    }

    // MARK: Rehearsals, for the self-test

    /// Behaves as if the microphone had picked up sound this loud, in dBFS; voiced, and steady for `voicedFor` seconds
    /// by now and still going on, as a held “ummm” is once that is 0.5 or more (see `VoicedSound`). Sound that is not
    /// voiced, such as the room's, ends it. Safe mode only.
    func rehearse(soundLevel decibels: Double, voicedFor: Double = 0) {
        guard SafeMode.isOn else { return }
        heard(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: voicedFor, at: Self.clock(), id: microphoneID)
    }

    /// Behaves as if recognition had reported these words: normally all of them since it started, but a report
    /// may also hold only what was said since a pause, as on versions of macOS that begin again from nothing.
    /// If no recognition is running, one starts, as speech-like sound would start it. Safe mode only.
    func rehearse(hearing words: String?, isFinal: Bool = false) {
        guard SafeMode.isOn, isOn else { return }
        if !gate.isRecognizing {
            gate.recognitionStarted(at: Self.clock())
            startRecognition()
        }
        recognized(id: recognitionID, text: words, isFinal: isFinal, trouble: nil)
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

    nonisolated private static func makeTap(
        relay: SoundRelay<AVAudioPCMBuffer>, voicing: VoicedSoundTap,
        report: @escaping @Sendable (_ decibels: Double, _ voicedFor: Double, _ stillVoicedFor: Double, _ time: Double) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            // A copy of its own: the moments kept for the next recognition outlive the engine's buffer.
            guard let copy = copied(buffer) else { return }
            relay.take(copy, seconds: Double(copy.frameLength) / max(copy.format.sampleRate, 1))
            let voiced = voicing.voicing(copy)
            report(SpeechController.decibels(of: copy), voiced.longest, voiced.still, clock())
        }
    }

    nonisolated private static func destination(_ request: SFSpeechAudioBufferRecognitionRequest) -> (AVAudioPCMBuffer) -> Void {
        { buffer in request.append(buffer) }
    }

    nonisolated private static func makeResultHandler(
        _ report: @escaping @Sendable (_ text: String?, _ isFinal: Bool, _ trouble: SpeechController.Trouble?) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            report(result?.bestTranscription.formattedString, result?.isFinal ?? false, error.map(SpeechController.Trouble.init))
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

    /// The line under the switch. `whileClaudeWorks`: only “Hey Wingsuit, stop” is listened for now.
    func line(whileClaudeWorks: Bool) -> String {
        switch self {
        case .off: return ""
        case .listening:
            return whileClaudeWorks ? "Listening for “Hey Wingsuit, stop” while Claude works." : "Listening for “Hey Wingsuit”."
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

    var line: String {
        switch self {
        case .talking: return "Paused while you talk to Wingsuit."
        case .away: return "Paused while your Mac is locked or asleep."
        case .setup: return "Paused until Wingsuit is set up."
        case .bluetooth: return "Paused while the only microphone is your Bluetooth headset’s, so it keeps sounding its best."
        case .selfTest: return "Paused during the self-test."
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
            return "This Mac can’t recognize \(language.nameInEnglish) speech on its own yet, so Wingsuit can’t listen for "
                + "“Hey Wingsuit”. Turn on Dictation in Keyboard settings, or pick another voice language."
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
