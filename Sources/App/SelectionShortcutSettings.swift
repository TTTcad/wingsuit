import SwiftUI

/// The row in Settings for the shortcut that asks Claude about selected text: its label and buttons
/// on one line, and what there is to say about it on a line of its own underneath. With the
/// label as long as it is, the note beside the buttons would not fit, and the buttons would drop
/// under the label whenever it shows, as while recording. Label and buttons keep their whole
/// width, so neither is cut short: “Press the new shortcut” included.
struct SelectionShortcutRow: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder

    static let label = "Ask about selected text"

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 8) {
                Text(Self.label)
                    .fixedSize()
                Spacer(minLength: 0)
                SelectionShortcutField(app: app, recorder: recorder)
                    .fixedSize()
            }
            if let note = SelectionShortcutField.note(app: app, recorder: recorder) {
                Text(note.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(note.isProblem ? Color.red : Color.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        // VoiceOver hears which shortcut its buttons are for, as it does with a labeled row.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.label)
    }
}

/// The shortcut that asks Claude about the text selected in any app, in Settings: recorded
/// like the main shortcut, and with a button that switches it off or on again.
struct SelectionShortcutField: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder

    var body: some View {
        HStack(spacing: 8) {
            if recorder.isRecording {
                Button("Cancel") { recorder.cancel() }
            } else if app.selectionHotKey == nil {
                Button("Turn On") { app.setSelectionHotKeyOn(true) }
                    .help("Use \(recorder.standard.title)")
            } else {
                if app.selectionHotKey != recorder.standard {
                    Button("Reset") { recorder.reset() }
                        .help("Go back to \(recorder.standard.title)")
                }
                Button("Turn Off") { app.setSelectionHotKeyOn(false) }
                    .help("Switch this shortcut off")
            }
            Button {
                if recorder.isRecording { recorder.cancel() } else { recorder.start() }
            } label: {
                Text(fieldText)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(isQuiet ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .frame(minWidth: 110)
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
            .accessibilityLabel(recorder.isRecording ? "Recording a new shortcut for selected text"
                                : app.selectionHotKey.map { "Shortcut for selected text: \($0.spokenName)" }
                                ?? "Shortcut for selected text: off")
            .accessibilityHint(recorder.isRecording ? "Press the new shortcut, or Escape to cancel" : "Records a new shortcut")
        }
    }

    private var isQuiet: Bool {
        recorder.isRecording ? recorder.heldModifiers.isEmpty : app.selectionHotKey == nil
    }

    private var fieldText: String {
        guard recorder.isRecording else { return app.selectionHotKey?.title ?? "Off" }
        if recorder.heldModifiers.isEmpty { return "Press the new shortcut" }
        return HotKeyChoice.symbols(of: recorder.heldModifiers) + "…"
    }

    /// What to say under the row: a problem, or how to record, or nothing.
    static func note(app: AppState, recorder: ShortcutRecorder) -> (text: String, isProblem: Bool)? {
        if let problem = recorder.problem { return (problem, true) }
        if recorder.isRecording { return ("Use ⌃, ⌥ or ⌘ with a key, for example ⌃⇧X. Esc cancels.", false) }
        if let choice = app.selectionHotKey, !app.selectionHotKeyWorks {
            return ("Another app is using \(choice.title). Click to record a different one.", true)
        }
        return nil
    }

    /// The sentence about it under the section, starting with a space; empty while it is off.
    static func footnote(_ choice: HotKeyChoice?) -> String {
        guard let choice else { return "" }
        return " Select text in any app and press \(choice.title) to ask Claude about it."
    }
}
