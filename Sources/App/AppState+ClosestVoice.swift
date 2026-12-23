import SwiftUI

// “Focus on the closest voice” (Settings › Voice): both listeners follow whoever is closest and loudest, and leave out a television and people
// further away. How that is told is in Sources/Core/NearVoice.swift, and what speech recognition gets to hear in FocusedRelay.swift.
extension AppState {
    /// Called once, from start(), before anything listens.
    func connectClosestVoice() {
        let usual: () -> UsualLoudness? = { [weak self] in
            guard let self, self.focusesOnClosestVoice else { return nil }
            return self.usualLoudness
        }
        speech.closestVoice = usual
        wakeListener.closestVoice = usual
    }

    func setFocusesOnClosestVoice(_ on: Bool) {
        guard on != focusesOnClosestVoice else { return }
        keepFocusOnClosestVoice(on)
        // “Hey Wingsuit” goes by it from now on, once nothing is being said to it. What is being said now goes on as it began.
        updateWakeListening()
    }

    /// The user was understood: that is how loud they are, with this microphone. After a reply, they may be as far away as when they called.
    func learnLoudness() {
        guard focusesOnClosestVoice, let heard = voiceInput.voiceHeard, heard.isUsual else { return }
        usualLoudness.learn(heard.loudness, microphone: heard.microphone, called: voiceSource == .wakeWord || voiceSource == .followUp)
    }

    /// Request done, with a sound. If Wingsuit listens on right after that, the microphone hears it, too, and that is nobody's voice.
    func playDoneSound() {
        playAlertSound(.done)
        doneSoundEndsAt = SpeechController.clock() + AlertSound.doneLength
        leaveOutDoneSound()
    }
    /// Called again once the microphone is on.
    func leaveOutDoneSound() {
        let left = doneSoundEndsAt - SpeechController.clock()
        if left > 0 { speech.ignoreOwnSound(for: left) }
    }
}

/// “Focus on the closest voice”: a row of the section “Listening” in Settings.
struct ClosestVoiceRow: View {
    @ObservedObject var app: AppState

    static let title = "Focus on the closest voice"
    static let footnote = "Leaves out a television and people further away."

    var body: some View {
        Toggle(isOn: Binding(get: { app.focusesOnClosestVoice }, set: { app.setFocusesOnClosestVoice($0) })) {
            Text(Self.title)
            Text(Self.footnote)
        }
    }
}
