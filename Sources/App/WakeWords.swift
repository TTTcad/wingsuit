import AppKit
import SwiftUI

// “Hey Wingsuit”, “Hey Wingsuit, stop”, and listening on after a reply: how the app goes along with
// the listener in WakeWordListener.swift, and the rows for them in Settings.

/// What listening goes to: the speech controller, or the “Hey Wingsuit” listener.
@MainActor
protocol VoiceInput: AnyObject {
    /// The user ends listening: it goes on until their voice is over, half a second at most, and what was heard is
    /// delivered. `cutShort` says that they may not have finished; it then ends at once.
    func finish(cutShort: Bool)
    /// Hears no more, and delivers nothing.
    func cancel()
    /// Sound in the next `seconds` is not taken for the user talking, such as Wingsuit's own sounds.
    func ignoreSound(for seconds: Double)
    /// How long a quiet after what was heard so far ends listening, in seconds, for words that are complete as they
    /// are, such as “stop”. Nil: as usual. Set whenever new words come in.
    var quietThatEnds: Double? { get set }
    /// Whether what was heard so far sounds finished, and goes sooner for it (see `SoundsFinished`). Nil where that doesn't count, as with
    /// “Send sooner when I sound finished” off. Set whenever new words come in.
    var soundsFinished: Bool? { get set }
    /// Speech-like sound was heard while listening went on, or the last time it did.
    var heardSpeechLikeSound: Bool { get }
    /// Asked to finish before the microphone was even on.
    var finishesAsSoonAsStarted: Bool { get }
    /// What was known of the closest voice, if Wingsuit followed that and somebody near was heard.
    var voiceHeard: VoiceHeard? { get }
    /// Another reading of what was heard last, if there is one: see `HeardTwice`.
    var otherReading: String? { get }
    /// What was heard last is as one recognition alone has it: the other heard something else, or nothing.
    var isDisputed: Bool { get }
}

extension VoiceInput {
    func finish() { finish(cutShort: false) }
    var otherReading: String? { nil }
    var isDisputed: Bool { false }
}

extension SpeechController: VoiceInput {}
extension WakeWordListener: VoiceInput {}

extension AppState {
    /// Where listening goes on: after “Hey Wingsuit”, the listener goes on with what it hears.
    var voiceInput: VoiceInput { voiceSource == .wakeWord ? wakeListener : speech }

    /// Called from `start()`, once the speech controller has been wired: what the listener takes down
    /// after “Hey Wingsuit” goes the same way as what the speech controller does, while it is what listening goes to.
    func wireWakeListener() {
        let listener = wakeListener
        // Whatever the speech controller's reports do, looked up when they come.
        listener.onStarted = { [weak self] in self?.fromWakeListener { $0.onStarted?() } }
        listener.onPartial = { [weak self] text in self?.fromWakeListener { $0.onPartial?(text) } }
        listener.onFinishing = { [weak self] in self?.fromWakeListener { $0.onFinishing?() } }
        listener.onLevel = { [weak self] value in self?.fromWakeListener { $0.onLevel?(value) } }
        listener.onFinished = { [weak self] text, isComplete in self?.fromWakeListener { $0.onFinished?(text, isComplete) } }
        listener.onFailure = { [weak self] message, remedy in self?.fromWakeListener { $0.onFailure?(message, remedy) } }
        listener.onPhrase = { [weak self] in self?.wakePhraseHeard() ?? .ignore }
        listener.onStopWord = { [weak self] saidAt in
            // Said to a request that has ended since: the one going on now is another.
            guard let self, !self.requestEnded(since: saidAt) else { return }
            self.stopByVoice()
        }
        listener.onTroubleChanged = { [weak self] in self?.updateWakeListening() }
        presence.onBack = { [weak self] in
            // The Mac woke up, or was unlocked: worth another try if it had given up, as things may be different now.
            self?.wakeListener.startAfresh()
            self?.updateWakeListening()
        }
        updateWakeListening()
    }

    /// What the listener reports while it takes down a request is handled as the speech controller's reports are.
    private func fromWakeListener(_ report: (SpeechController) -> Void) {
        guard voiceSource == .wakeWord, voiceState != .off else { return }
        report(speech)
    }

    /// Lets the listener listen, or pauses it, as things are now, and tells Settings why. Cheap: called whenever
    /// something that matters may have changed, and every second besides.
    func updateWakeListening() {
        // Not before `start()`: never in snapshots.
        guard wakeListener.onPhrase != nil else { return }
        // Whether it can go on again, once the user has put it right in System Settings.
        if wakeListener.noticeWhileOff != nil || (listensForWakeWord && setup.voice != .allowed) { setup.refreshPermissions() }
        if setup.voice == .allowed { wakeListener.noticeWhileOff = nil }
        let status = currentWakeStatus()
        let language = status == .listening ? voiceLanguage : nil
        // Paused, or listening in another language, in the middle of a request: it goes, as listening that is
        // cancelled does. So does one the listener is not taking down after all.
        if voiceSource == .wakeWord, voiceState != .off,
           language == nil || wakeListener.language != language
               || (!wakeListener.isTakingDownRequest && !wakeListener.isHandlingPhrase) {
            cancelVoice()
        }
        if wakeListener.status != status { wakeListener.status = status }
        wakeListener.listen(in: language)
        if language != nil { wakeListener.checkMicrophone() }
    }

    private func currentWakeStatus() -> WakeStatus {
        guard listensForWakeWord else { return wakeListener.noticeWhileOff.map(WakeStatus.problem) ?? .off }
        if let trouble = wakeListener.trouble { return .problem(trouble) }
        switch setup.voice {
        case .notAsked: return .problem(.notAsked)
        case .denied: return .problem(.notAllowed)
        case .allowed: break
        }
        if !WakePhrase.canBeHeard(inLanguage: voiceLanguage.identifier) { return .problem(.notInLanguage(voiceLanguage)) }
        if !wakeListener.canRecognizeOnDevice(voiceLanguage) { return .problem(.noOnDeviceRecognition(voiceLanguage)) }
        if presence.absenceNow != nil { return .paused(.away) }
        if teaching.isInUse { return .paused(.teaching) }
        // One microphone at a time: listening begun another way has it.
        if voiceState != .off, voiceSource != .wakeWord { return .paused(.talking) }
        if !setup.isReady { return .paused(.setup) }
        if SafeMode.isOn, !wakeListener.rehearses { return .paused(.selfTest) }
        if wakeListener.chooseMicrophone() == .none { return .paused(.bluetooth) }
        return .listening
    }

    /// What was said, as it is shown and sent, and whether it began with “Hey Wingsuit”, which is left out: it
    /// only calls Wingsuit, which was listening already. After the words, the listener has left them out itself.
    func spokenRequest(_ text: String, from source: VoiceSource) -> (words: String, calledWingsuit: Bool) {
        if source == .wakeWord { return (text, true) }
        guard let rest = WakePhrase.afterLeadingWords(in: text) else { return (text, false) }
        return (WakePhrase.tidied(rest), true)
    }

    /// The listener heard “Hey Wingsuit”. What follows is a request, as after a single press of the shortcut; while
    /// Claude works, something to add to that, or “stop”.
    func wakePhraseHeard() -> WakeWordListener.PhraseUse {
        guard listensForWakeWord, phase != .stopping, voiceState == .off else { return .ignore }
        // When what follows can't be taken down while Claude works, “stop” still counts.
        let otherwise = phase == .working ? WakeWordListener.PhraseUse.stopWord : .ignore
        // The user is typing in the chat: that is theirs, and not taken over.
        if wakeWhileTyping == .passesOver {
            Log.write("Passed over “Hey Wingsuit” while typing in the chat")
            return otherwise
        }
        startVoice(from: .wakeWord)
        return voiceState == .starting && voiceSource == .wakeWord ? .request(pressOnceTimings) : otherwise
    }

    /// What “Hey Wingsuit” makes of the chat's text field now.
    var wakeWhileTyping: WakeWhileTyping {
        WakeWhileTyping.of(chatHasKeyboard: panel?.isVisible == true && panel?.isKey == true, typedText: draft,
                           secondsSinceTyping: typedInChatAt.map { SpeechController.clock() - $0 })
    }

    /// “Hey Wingsuit, stop”: as the Stop button, with the sound that says listening has stopped.
    func stopByVoice() {
        guard phase == .working else { return }
        if playsListeningSounds {
            wakeListener.ignoreSound(for: ListeningSound.stop.length + 0.15)    // the microphone hears it too
            playListeningSound(.stop)
        }
        stop()
    }

    /// “Listen for “Hey Wingsuit”” was switched on or off in Settings.
    func wakeWordSwitched(_ on: Bool) {
        // Not before `start()`: a snapshot only shows the switch, and never asks macOS anything.
        guard wakeListener.onPhrase != nil else { return }
        wakeListener.noticeWhileOff = nil
        wakeListener.startAfresh()
        if on {
            setup.refreshPermissions()
            switch setup.voice {
            case .allowed:
                break
            case .denied:
                // It can't listen: the switch goes back off, and the line under it says what to do.
                setListensForWakeWord(false)
                wakeListener.noticeWhileOff = .notAllowed
            case .notAsked:
                askForWakeAccess()
            }
        } else if voiceSource == .wakeWord, voiceState != .off {
            cancelVoice()
        }
        updateWakeListening()
    }

    /// The user's own doing, from Settings: macOS shows its prompts for the microphone and Speech Recognition.
    private func askForWakeAccess() {
        wakeListener.askForVoiceAccess { [weak self] in
            guard let self else { return }
            self.setup.refreshPermissions()
            if self.setup.voice != .allowed, self.listensForWakeWord {
                self.setListensForWakeWord(false)
                self.wakeListener.noticeWhileOff = .notAllowed
            }
            self.updateWakeListening()
        }
    }

    /// The button beside the line under the switch.
    func followWakeRemedy() {
        guard case .problem(let problem) = wakeListener.status else { return }
        switch problem {
        case .notAsked:
            askForWakeAccess()
        case .notAllowed:
            wakeListener.openSettingsPage(.openVoiceSettings)
        case .noOnDeviceRecognition, .dictationOff:
            wakeListener.openSettingsPage(.openDictationSettings)
            // Looked at again soon, and tried again: the user is off to turn Dictation on.
            wakeListener.forgetOnDeviceChecks()
            wakeListener.startAfresh()
        case .notInLanguage, .keepsFailing:
            break    // no button: the voice language is picked in Settings, and the switch turned off and on there
        }
    }

    /// Another voice language: whether this Mac recognizes it on its own is looked up, and listening goes on in it.
    func wakeLanguageChanged() {
        wakeListener.startAfresh()
        updateWakeListening()
    }

    /// A key pressed in the chat while it listens on after a reply, or after “Hey Wingsuit”: nobody pressed anything
    /// to talk, and the user's typing comes first. Listening ends if the key changes the text: what it types goes into
    /// the text field, after what was there before, and pasting or undoing goes ahead. Returns whether the key was used up.
    func typedWhileListeningOn(_ event: NSEvent) -> Bool {
        guard voiceSource == .followUp || voiceSource == .wakeWord, voiceState != .off else { return false }
        let characters = event.characters ?? ""
        let key = KeyWhileListeningOn.of(characters: characters, ignoringModifiers: event.charactersIgnoringModifiers ?? "",
                                         keyCode: event.keyCode, command: event.modifierFlags.contains(.command),
                                         control: event.modifierFlags.contains(.control))
        switch key {
        case .leavesText:
            return false
        case .types, .deletes:
            cancelVoice()
            if key == .types { draft += characters }
            panel?.focusComposer()
            return true
        case .edits:
            // The text field is as it was before listening began; then the key does what it does to it.
            cancelVoice()
            return false
        }
    }

    /// The switch and its line, as a snapshot shows them.
    func setWakeForPreview(on: Bool, status: WakeStatus) {
        setListensForWakeWord(on)
        wakeListener.status = status
    }
}

// MARK: - Settings

/// “Listen for “Hey Wingsuit””, the line under it, and “Keep listening after replies”: rows of the section
/// “Talking to Wingsuit” in Settings.
struct WakeWordSettingsRows: View {
    @ObservedObject var app: AppState
    @ObservedObject var listener: WakeWordListener

    static let footnoteWhenOn = whenOn(sendsSooner: false)
    static func whenOn(sendsSooner: Bool) -> String {
        "Say “Hey Wingsuit”, then what you need. Wingsuit sends it once you’ve been quiet for 3 seconds, " + (sendsSooner ? SendsSoonerRow.inFootnotes : "")
            + "or right away when you press the shortcut. It works while Claude is busy too: say “Hey Wingsuit, the other one”, "
            + "or “Hey Wingsuit, stop”. While this is on, your microphone stays on and macOS shows its orange dot. Listening for "
            + "“Hey Wingsuit” happens on this Mac only, and nothing it hears goes to Claude until you say “Hey Wingsuit”."
    }
    static let footnoteWhenOff = "Talk to Wingsuit without pressing anything."
    static let keepListeningFootnote = "After Wingsuit answers something you said, it listens for 3 more seconds, so you can just keep talking."

    var body: some View {
        Toggle(isOn: Binding(get: { app.listensForWakeWord }, set: { app.setListensForWakeWord($0) })) {
            Text("Listen for “Hey Wingsuit”")
            Text(app.listensForWakeWord ? Self.whenOn(sendsSooner: app.maySendSooner) : Self.footnoteWhenOff)
        }
        if listener.status != .off {
            WakeStatusLine(status: listener.status, accent: app.accent) { app.followWakeRemedy() }
        }
        Toggle(isOn: Binding(get: { app.keepsListeningAfterReplies }, set: { app.setKeepsListeningAfterReplies($0) })) {
            Text("Keep listening after replies")
            Text(Self.keepListeningFootnote)
        }
    }
}

/// Whether Wingsuit listens for “Hey Wingsuit” now, and if not, why not.
struct WakeStatusLine: View {
    let status: WakeStatus
    let accent: AccentColor
    let follow: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            symbol
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(status.line)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let title = status.buttonTitle {
                Button(title, action: follow)
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .listening:
            Image(systemName: "waveform").foregroundStyle(accent.gradient)
        case .paused:
            Image(systemName: "pause.circle").foregroundStyle(.secondary)
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .off:
            EmptyView()
        }
    }
}
