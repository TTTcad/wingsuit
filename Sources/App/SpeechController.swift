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
    /// Changes as well when another microphone takes over during a session.
    private var recognitionID = 0
    private var finishRequestedWhileStarting = false
    private var engine: AVAudioEngine?
    private var engineWatcher: NSObjectProtocol?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    /// False for the moment between one microphone and the next.
    private var isHearing = false
    private var microphoneChanges = 0
    private static let maximumMicrophoneChanges = 5
    private var spoken = SpokenText()
    /// When listening started, and when there were last new words; on `Self.clock`.
    private var startedAt = 0.0
    private var lastWordsAt: Double?
    /// Tells someone talking from the sound of the room, from the microphone's level.
    private var activity = VoiceActivity()
    /// Listening ended although the user may still have been talking.
    private var wasCutShort = false
    /// The last words can take this long to be worked out, in seconds.
    var longestWait = 4.0
    /// When listening ends by itself. Nil: only when `finish()` is called.
    private var timings: ListeningTimings?
    private var silenceTimer: Task<Void, Never>?
    private var finishTimer: Task<Void, Never>?
    /// The first moments of sound from a microphone that has just been turned on are passed over, in seconds.
    private static let settling = 0.1

    /// Seconds on a clock that only goes forward.
    nonisolated static func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    var isActive: Bool { stage != .idle }
    /// Listening was asked to end before the microphone was even on: it ends as soon as it is.
    var finishesAsSoonAsStarted: Bool { finishRequestedWhileStarting }
    /// The microphone picked up speech-like sound while listening went on, or the last time it did,
    /// apart from Wingsuit's own sounds. Together with no words, someone probably talked and was not understood.
    var heardSpeechLikeSound: Bool { activity.lastSpeechAt != nil }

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
        activity = VoiceActivity()
        microphoneChanges = 0
        wasCutShort = false
        finishRequestedWhileStarting = false
        self.timings = timings
        let id = sessionID
        Task { await self.begin(language: language, id: id) }
    }

    /// Sound picked up during the next `seconds` is not taken for the user talking,
    /// for example while a sound of Wingsuit's own plays.
    func ignoreSound(for seconds: Double) {
        guard stage == .listening else { return }
        activity.ignore(until: Self.clock() + seconds)
    }

    /// Stops listening and delivers what was heard. `cutShort` says that the
    /// user may not have finished talking.
    func finish(cutShort: Bool = false) {
        switch stage {
        case .idle, .finishing:
            return
        case .starting:
            finishRequestedWhileStarting = true
        case .listening:
            stage = .finishing
            wasCutShort = cutShort
            silenceTimer?.cancel()
            // Between two microphones nobody is working on the last words.
            guard isHearing else { return deliver(isComplete: false) }
            stopAudio()
            onFinishing?()
            // Recognition normally answers within a second. If it does not, the
            // last words may be missing.
            let id = sessionID
            finishTimer = Task { [weak self] in
                await snooze(self?.longestWait ?? 0)
                guard let self, !Task.isCancelled, self.sessionID == id else { return }
                self.deliver(isComplete: false)
            }
        }
    }

    /// The user takes over the listening going on, as with a press of the shortcut while Wingsuit listens on after a
    /// reply: what was heard so far stays, the microphone stays on, and from now on listening ends by `timings`, as if
    /// it had started now. Nil: only when `finish()` is called. Does nothing once the last words are being worked out.
    func takeOver(timings: ListeningTimings?) {
        guard stage == .starting || stage == .listening else { return }
        self.timings = timings
        silenceTimer?.cancel()
        silenceTimer = nil
        // While starting, the rules count from when the microphone is on, as always.
        guard stage == .listening else { return }
        let now = Self.clock()
        startedAt = now
        // Words heard before are kept; the quiet after them counts from now, so that there is time to say more.
        if lastWordsAt != nil { lastWordsAt = now }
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

            guard let recognizer = SFSpeechRecognizer(locale: language.locale()) ?? SFSpeechRecognizer(),
                  recognizer.isAvailable else {
                fail("Speech recognition isn't available right now. Check your internet connection, or try typing.")
                return
            }
            self.recognizer = recognizer
        }

        guard id == sessionID, stage == .starting else { return }
        if let problem = openMicrophone() { return fail(problem) }
        stage = .listening
        startedAt = Self.clock()
        lastWordsAt = nil
        activity = VoiceActivity(ignoringUntil: startedAt + Self.settling)
        Log.write("Listening (\(recognizer?.locale.identifier ?? "rehearsal"))")
        onStarted?()
        guard stage == .listening, id == sessionID else { return }    // it may have been stopped meanwhile

        if finishRequestedWhileStarting {
            finish()
        } else {
            checkWhetherDone()
        }
    }

    // MARK: The microphone

    /// Turns the microphone on and starts working out what it hears. Returns what went wrong, if anything did.
    private func openMicrophone() -> String? {
        recognitionID += 1
        let id = recognitionID
        if SafeMode.isOn {
            isHearing = problemForTesting == nil
            return problemForTesting
        }

        guard let recognizer else { return "Speech recognition isn't available right now." }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // Recognition is left to choose between this Mac and Apple's servers.
        // Requiring on-device recognition fails outright on a Mac that has not
        // downloaded the dictation model for the language.

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "No microphone was found." }

        let tap = Self.makeTap(feeding: request, voicing: VoicedSoundTap()) { [weak self] decibels, voicedFor, stillVoicedFor, time in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.heard(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: stillVoicedFor, at: time, id: id)
                }
            }
        }
        // Without a format of its own, the tap takes whatever the microphone delivers.
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            return "The microphone couldn't be started. \(error.localizedDescription)"
        }

        self.engine = engine
        self.request = request
        isHearing = true
        engineWatcher = Self.watch(engine) { [weak self] in
            // The engine must not be taken down from inside its own message.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.microphoneChanged(id: id) }
            }
        }

        task = recognizer.recognitionTask(with: request, resultHandler: Self.makeResultHandler { [weak self] text, isFinal, trouble in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.recognitionUpdate(id: id, text: text, isFinal: isFinal, trouble: trouble)
                }
            }
        })
        return nil
    }

    /// Headphones with a microphone were connected, or one was unplugged. The
    /// engine has stopped by then, and nothing the user says is heard. Goes on
    /// with the microphone macOS uses now.
    private func microphoneChanged(id: Int) {
        guard id == recognitionID, stage == .listening else { return }
        Log.write("The microphone changed while listening")
        recognitionID += 1    // what the old one still has to say no longer counts
        stopAudio()
        task?.cancel()
        task = nil
        spoken.startOver()
        microphoneChanges += 1

        let session = sessionID
        Task {
            await snooze(0.3)    // the new one needs a moment
            guard self.sessionID == session, self.stage == .listening else { return }
            let problem = self.microphoneChanges > Self.maximumMicrophoneChanges
                ? "The microphone keeps changing. Try again, or type instead." : self.openMicrophone()
            guard let problem else {
                // Another microphone hears another room.
                self.activity.forgetBackground()
                self.activity.ignore(until: Self.clock() + Self.settling)
                return
            }
            if self.spoken.text.isEmpty { self.fail(problem) } else { self.deliver(isComplete: false) }
        }
    }

    // The system calls the closures below on its own threads, so they are
    // built outside the main actor and hand their results back to it explicitly.

    nonisolated private static func watch(_ engine: AVAudioEngine, _ report: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
            report()
        }
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    nonisolated private static func makeTap(
        feeding request: SFSpeechAudioBufferRecognitionRequest, voicing: VoicedSoundTap,
        report: @escaping @Sendable (_ decibels: Double, _ voicedFor: Double, _ stillVoicedFor: Double, _ time: Double) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            let voiced = voicing.voicing(buffer)
            report(decibels(of: buffer), voiced.longest, voiced.still, clock())
        }
    }

    nonisolated private static func makeResultHandler(
        _ report: @escaping @Sendable (_ text: String?, _ isFinal: Bool, _ trouble: Trouble?) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            report(result?.bestTranscription.formattedString, result?.isFinal ?? false, error.map(Trouble.init))
        }
    }

    // MARK: While listening

    /// The level of a piece of the microphone's sound, in dBFS; for how long steady voiced sound had gone on at the most
    /// in it, and for how long that still going on at its end had, in seconds: see `VoicedSound`.
    private func heard(decibels: Double, voicedFor: Double, stillVoicedFor: Double, at time: Double, id: Int) {
        guard recognitionID == id, stage == .listening else { return }
        activity.hear(decibels, voicedFor: voicedFor, stillVoicedFor: stillVoicedFor, at: time)
        onLevel?(Self.shownLevel(decibels))
    }

    private func recognitionUpdate(id: Int, text: String?, isFinal: Bool, trouble: Trouble?) {
        guard id == recognitionID, stage == .listening || stage == .finishing else { return }
        let before = spoken.text
        if let text { spoken.update(text) }
        if spoken.text != before {
            lastWordsAt = Self.clock()
            onPartial?(spoken.text)
            if stage == .listening {
                checkWhetherDone()    // a pause after speaking ends the request
            }
        }
        guard isFinal || trouble != nil else { return }

        let wasListening = stage == .listening
        if wasListening { stopAudio() }
        if spoken.text.isEmpty {
            switch trouble {
            case .dictationIsOff:
                return fail("To talk to Claude, turn on Dictation in your Mac's Keyboard settings.", remedy: .openDictationSettings)
            case .other(let description):
                Log.write("Speech recognition ended with \(description)")
                // After the microphone is off, this is just one way of saying that nothing was understood.
                if wasListening { return fail("Speech recognition isn't working right now. Try again, or type instead.") }
            case .nothingHeard, nil:
                break
            }
        }

        var isComplete = trouble == nil || trouble == .nothingHeard
        if wasListening {
            // It ended by itself, which it does after about a minute. That is
            // fine if the user had stopped talking by then.
            isComplete = isComplete && timings.map {
                !$0.mayStillBeTalking(now: Self.clock(), lastWordsAt: lastWordsAt ?? startedAt, lastFillerAt: activity.lastFillerAt)
            } == true
        }
        deliver(isComplete: isComplete)
    }

    /// Ends listening if the timings say it is time to, or looks again when it may be.
    private func checkWhetherDone() {
        guard stage == .listening, let timings else { return }
        let now = Self.clock()
        switch timings.verdict(startedAt: startedAt, now: now, lastWordsAt: lastWordsAt, lastFillerAt: activity.lastFillerAt,
                               lastVoiceAt: activity.lastVoiceAt, voicedSince: activity.voicedSince) {
        case .listen(let until):
            silenceTimer?.cancel()
            let id = sessionID
            silenceTimer = Task { [weak self] in
                await snooze(until - now)
                guard let self, !Task.isCancelled, self.sessionID == id, self.stage == .listening else { return }
                self.checkWhetherDone()
            }
        case .done:
            // An “umm” that goes on and on with no new words is most likely the room. It may be the user, though,
            // with their words not made out yet: then nothing is sent by itself.
            finish(cutShort: timings.mayStillBeTalking(now: now, lastWordsAt: lastWordsAt, lastFillerAt: activity.lastFillerAt))
        case .nothingSaid:
            // Words that only come in after this are the start of something the user was still saying.
            finish(cutShort: true)
        case .tooLong:
            Log.write("Listened for as long as it may")
            finish(cutShort: timings.mayStillBeTalking(now: now, lastWordsAt: lastWordsAt, lastFillerAt: activity.lastFillerAt))
        }
    }

    /// Behaves as if these words had been heard. Works only in the self-test's
    /// safe mode, where the microphone is never used.
    func rehearse(hearing words: String?, isFinal: Bool = false) {
        guard SafeMode.isOn else { return }
        recognitionUpdate(id: recognitionID, text: words, isFinal: isFinal, trouble: nil)
    }

    /// Behaves as if the microphone had picked up sound this loud, in dBFS, in the self-test's safe mode; voiced, and
    /// steady for `voicedFor` seconds by now and still going on, as a held “ummm” is once that is 0.5 or more (see
    /// `VoicedSound`). Sound that is not voiced, such as the room's, ends it.
    func rehearse(soundLevel decibels: Double, voicedFor: Double = 0) {
        guard SafeMode.isOn else { return }
        heard(decibels: decibels, voicedFor: voicedFor, stillVoicedFor: voicedFor, at: Self.clock(), id: recognitionID)
    }

    /// Whether listening ends by itself, and when; for the self-test.
    var timingsForTesting: ListeningTimings? { timings }

    /// For how much longer sound is passed over, in seconds; for the self-test.
    var secondsOfSoundIgnoredForTesting: Double { max(0, activity.ignoredUntil - Self.clock()) }

    /// Behaves as if the microphone had been changed, in the self-test's safe mode.
    func rehearseAnotherMicrophone() {
        guard SafeMode.isOn else { return }
        microphoneChanged(id: recognitionID)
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
        isHearing = false
        if let engineWatcher { NotificationCenter.default.removeObserver(engineWatcher) }
        engineWatcher = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        request?.endAudio()
        request = nil
    }

    private func deliver(isComplete: Bool) {
        guard stage == .listening || stage == .finishing else { return }
        let text = spoken.text.trimmed
        let isWhole = isComplete && !wasCutShort
        tearDown()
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
        silenceTimer = nil
        finishTimer = nil
        stopAudio()
        task?.cancel()
        task = nil
        recognizer = nil
        spoken = SpokenText()
        finishRequestedWhileStarting = false
        stage = .idle
        sessionID += 1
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

    /// Loudness on a 0–1 scale that looks natural in the interface.
    nonisolated static func shownLevel(_ decibels: Double) -> Float {
        guard !decibels.isNaN else { return 0 }
        return Float(min(max((decibels + 50) / 40, 0), 1))
    }
}
