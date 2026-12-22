import SwiftUI

// What the chat shows of talking to Claude while it works; see AppState+Talking.swift.

/// How Claude's question can be answered out loud, as its small print says.
enum SpokenAnswer: Equatable {
    case pressing(HotKeyChoice)
    case holding(HotKeyChoice)
    case afterWakeWord
}

extension AppState {
    /// Nil while voice can't work, or macOS would first have to ask about the microphone.
    var spokenAnswer: SpokenAnswer? {
        guard setup.voice == .allowed, voiceProblem == nil else { return nil }
        if listensForWakeWord, wakeListener.status == .listening { return .afterWakeWord }
        guard hotKeyWorks, !hotKeyIsSetAside else { return nil }
        return pressOnceToTalk ? .pressing(hotKey) : .holding(hotKey)
    }

    /// What the text field asks for while Claude works.
    var addingPlaceholder: String {
        if phase == .stopping { return "One moment…" }
        if approval != nil { return "Or tell Claude what to do instead…" }
        return typesWhileWorking ? "Add something…" : "Click here to add something…"
    }
}

/// The small print of Claude's question: “You can also press ⌃⇧Space and say yes or no.”
struct SpokenAnswerLine: View {
    let answer: SpokenAnswer
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 5 * scale) {
            switch answer {
            case .pressing(let shortcut):
                Text("You can also press")
                ShortcutKeys(choice: shortcut)
                Text("and say yes or no.")
            case .holding(let shortcut):
                Text("You can also hold")
                ShortcutKeys(choice: shortcut)
                Text("and say yes or no.")
            case .afterWakeWord:
                Text("You can also say “Hey Wingsuit, yes” or “Hey Wingsuit, no”.")
            }
        }
        .chatFont(11.5)
        .foregroundStyle(Ink.tertiary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Under the text field while the user talks to Claude at work.
struct TalkingFootnote: View {
    @ObservedObject var app: AppState
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 5 * scale) {
            if app.approval != nil {
                Text("Say yes or no, or what to do instead.")
            } else if app.pressingShortcutSends {
                Text("Claude waits while you talk. Pause or press")
                ShortcutKeys(choice: app.hotKey)
                Text("to send.")
            } else {
                Text("Claude waits while you talk. \(app.pushToTalkActive ? "Let go" : "Pause") to send.")
            }
        }
    }
}

/// Under what the user added to a request while Claude was working on it.
struct AdditionCaption: View {
    @Environment(\.chatScale) private var scale

    var body: some View {
        Text(HistoryWording.additionsTitle)
            .chatFont(10.5)
            .foregroundStyle(Ink.tertiary)
            .padding(.trailing, 4 * scale)
    }
}
