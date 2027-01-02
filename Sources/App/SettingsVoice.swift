import AppKit
import SwiftUI

// Settings › Voice: the shortcuts, and talking to Wingsuit.

struct VoiceSettingsTab: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder
    /// Records the shortcut for selected text. Without one, its row is left out.
    var selectionRecorder: ShortcutRecorder?

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    ShortcutField(app: app, recorder: recorder)
                }
                Toggle("Press once to talk", isOn: Binding(get: { app.pressOnceToTalk },
                                                           set: { app.setPressOnceToTalk($0) }))
                if let selectionRecorder {
                    SelectionShortcutRow(app: app, recorder: selectionRecorder)
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text(shortcutsFootnote)
                    .settingsFootnote()
            }

            Section("Listening") {
                Picker("Voice language", selection: Binding(get: { app.voiceLanguage },
                                                            set: { app.setVoiceLanguage($0) })) {
                    ForEach(VoiceLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
                MicrophoneRow(app: app)
                ClosestVoiceRow(app: app)
                SendsSoonerRow(app: app)
                Toggle("Open the chat while I talk", isOn: Binding(get: { app.opensBarWhileTalking },
                                                                   set: { app.setOpensBarWhileTalking($0) }))
                WakeWordSettingsRows(app: app, listener: app.wakeListener)
                Toggle("Play sounds when listening starts and stops", isOn: Binding(get: { app.playsListeningSounds },
                                                                                    set: { app.setPlaysListeningSounds($0) }))
            }
        }
    }

    /// All of the footnote under the shortcuts: what the shortcut does; where it says the chat
    /// stays closed, that a question in “Just answer” opens it with the answer; what talking does
    /// while Claude works; and what the shortcut for selected text does.
    private var shortcutsFootnote: String {
        let staysClosed = !app.opensBarWhileTalking && (!app.pressOnceToTalk || app.voiceProblem == nil)
        return SettingsView.talkingFootnote(pressOnce: app.pressOnceToTalk, opensChat: app.opensBarWhileTalking,
                                            shortcut: app.hotKey.title, voiceProblem: app.voiceProblem,
                                            sendsSooner: app.maySendSooner)
            + (staysClosed ? " In “Just answer”, it opens with the answer." : "")
            + (app.voiceProblem == nil ? SettingsView.whileWorkingFootnote : "")
            + (selectionRecorder != nil ? SelectionShortcutField.footnote(app.selectionHotKey) : "")
    }
}

extension SettingsView {
    static let whileWorkingFootnote = " While Claude works, talk the same way to change what it’s doing, as in “no, the other one”, "
        + "or say “stop”."

    /// What the shortcut does, under the shortcuts. With `voiceProblem`, voice can't work
    /// right now, and a single press does what it does with "Press once to talk" off.
    static func talkingFootnote(pressOnce: Bool, opensChat: Bool, shortcut: String, voiceProblem: VoiceProblem? = nil, sendsSooner: Bool = false) -> String {
        guard pressOnce else {
            return opensChat
                ? "Tap the shortcut to open Wingsuit. Hold it to talk, and the chat opens while you do."
                : "Tap the shortcut to open Wingsuit. Hold it to talk: the chat stays closed, and opens only if Claude needs you."
        }
        switch voiceProblem {
        case .notAllowed:
            return "The microphone or Speech Recognition is turned off for Wingsuit in System Settings, so for now "
                + "a tap of the shortcut opens Wingsuit. When they’re on, press it once and say what you need."
        case .dictationOff:
            return "Dictation was off when Wingsuit last listened, so for now a tap of the shortcut opens Wingsuit. "
                + "Turn Dictation on in Keyboard settings, and hold the shortcut to talk. After that, a single press talks again."
        case nil:
            break
        }
        return "Press \(shortcut) once and say what you need. Wingsuit sends it once you’ve been quiet for 3 seconds, "
            + (sendsSooner ? SendsSoonerRow.inFootnotes : "") + "or stops listening if you say nothing. Press it again to send right away, or twice quickly to open the chat. "
            + (opensChat ? "The chat opens while you talk." : "The chat stays closed, and opens only if Claude needs you.")
    }
}

/// “Send sooner when I sound finished”: see `SoundsFinished`.
struct SendsSoonerRow: View {
    @ObservedObject var app: AppState

    static let title = "Send sooner when I sound finished"
    static let footnote = "A plain request, such as “click the blue button”, goes after about a second and a half of quiet. In English and French."
    /// What the footnotes that tell of the 3 seconds say of it.
    static let inFootnotes = "sooner if you sound finished, "

    var body: some View {
        Toggle(isOn: Binding(get: { app.sendsSoonerWhenFinished }, set: { app.setSendsSoonerWhenFinished($0) })) {
            Text(Self.title)
            Text(Self.footnote)
        }
    }
}

/// The shortcut, shown in a field. Clicking it records a new one.
struct ShortcutField: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 8) {
                if recorder.isRecording {
                    Button("Cancel") { recorder.cancel() }
                } else if app.hotKey != recorder.standard {
                    Button("Reset") { recorder.reset() }
                        .help("Go back to \(recorder.standard.title)")
                }
                Button {
                    if recorder.isRecording { recorder.cancel() } else { recorder.start() }
                } label: {
                    Text(fieldText)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(recorder.isRecording && recorder.heldModifiers.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .frame(minWidth: 140)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(recorder.isRecording ? app.accent.start : Color(nsColor: .separatorColor),
                                              lineWidth: recorder.isRecording ? 2 : 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recorder.isRecording ? "Press the new shortcut, or Esc to cancel" : "Click, then press the new shortcut")
                .accessibilityLabel(recorder.isRecording ? "Recording a new shortcut" : "Shortcut: \(app.hotKey.spokenName)")
                .accessibilityHint(recorder.isRecording ? "Press the new shortcut, or Escape to cancel" : "Records a new shortcut")
            }
            if let note {
                Text(note.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(note.isProblem ? Color.red : Color.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300, alignment: .trailing)
            }
        }
    }

    private var fieldText: String {
        guard recorder.isRecording else { return app.hotKey.title }
        if recorder.heldModifiers.isEmpty { return "Press the new shortcut" }
        return HotKeyChoice.symbols(of: recorder.heldModifiers) + "…"
    }

    private var note: (text: String, isProblem: Bool)? {
        if let problem = recorder.problem { return (problem, true) }
        if recorder.isRecording { return ("Use ⌃, ⌥ or ⌘ with a key, for example ⌃⌥Space. Esc cancels.", false) }
        if !app.hotKeyWorks { return ("Another app is using \(app.hotKey.title). Click to record a different one.", true) }
        return nil
    }
}
