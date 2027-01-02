import SwiftUI

// How the chat shows what was done instantly, and the switch for it in Settings › Claude.

/// What the chat says of something Wingsuit did itself, without asking Claude.
struct InstantRow: Equatable {
    enum State: Equatable { case running, done, failed }

    var text: String
    var state: State
    /// What to ask Claude instead, for the button beside something that didn't work.
    var forClaude: Handover?

    struct Handover: Equatable {
        var words: String
        var mode: AssistMode
        var spoken: SpokenWords?
    }

    /// While it takes longer than a moment, such as for a large app to open.
    static let waiting = InstantRow(text: "One moment…", state: .running)
}

private struct AskClaudeInsteadKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    /// Gives Claude the request of a row that didn't work. Nil while Claude is busy, and in pictures of the chat.
    var askClaudeInstead: ((_ rowID: UUID) -> Void)? {
        get { self[AskClaudeInsteadKey.self] }
        set { self[AskClaudeInsteadKey.self] = newValue }
    }
}

/// One line with a bolt: “Opened Safari.”
struct InstantLineView: View {
    let row: InstantRow
    let rowID: UUID
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.askClaudeInstead) private var askClaudeInstead

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9 * scale) {
            Image(systemName: row.state == .failed ? "bolt.slash.fill" : InstantWording.symbol)
                .chatFont(10.5, weight: .semibold)
                .foregroundStyle(symbolStyle)
                .frame(width: 22 * scale)
                .accessibilityHidden(true)
            Text(row.text)
                .chatFont(13)
                .foregroundStyle(row.state == .running ? Ink.secondary : Ink.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if row.forClaude != nil {
                Button(InstantWording.askClaude) { askClaudeInstead?(rowID) }
                    .buttonStyle(AskClaudeButtonStyle())
                    .disabled(askClaudeInstead == nil)
                    .help(InstantWording.askClaudeHelp)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1 * scale)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.text) \(row.state == .done ? InstantWording.doneInstantly : "")")
    }

    private var symbolStyle: AnyShapeStyle {
        switch row.state {
        case .running: return AnyShapeStyle(Ink.tertiary)
        case .done: return AnyShapeStyle(accent.gradient)
        case .failed: return AnyShapeStyle(Palette.warning.opacity(0.9))
        }
    }
}

/// A small button that sits on a line of text.
private struct AskClaudeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.chatScale) private var scale
        @Environment(\.isEnabled) private var isEnabled
        @LocalState private var isHovering = false

        var body: some View {
            configuration.label
                .chatFont(11.5, weight: .semibold)
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9 * scale)
                .padding(.vertical, 3 * scale)
                .background(Capsule().fill(Color.white.opacity(isHovering ? 0.18 : 0.12)))
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(Capsule())
                .onHover { isHovering = $0 }
        }
    }
}

// MARK: - Settings

/// “Do simple things instantly”, and what there is to say.
struct InstantSettingsSection: View {
    @ObservedObject var app: AppState
    @LocalState private var showsExamples = false

    static let title = "Do simple things instantly"
    static let detail = "Wingsuit does things like “open Safari”, “volume 40%” or “what’s 15% of 80?” itself, right away, "
        + "without asking Claude. "
        + "Everything else goes to Claude."

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { app.doesSimpleThingsInstantly }, set: { app.setDoesSimpleThingsInstantly($0) })) {
                Text(Self.title)
                Text(Self.detail)
            }
            LabeledContent("What you can say") {
                Button("See Examples") { showsExamples = true }
                    .popover(isPresented: $showsExamples, arrowEdge: .bottom) {
                        InstantExamplesView(accent: app.accent, hasTimers: app.instantTimers != nil)
                    }
            }
        } header: {
            Text("Simple things")
        }
    }
}

/// Things to say, by kind.
struct InstantExamplesView: View {
    let accent: AccentColor
    let hasTimers: Bool

    private var groups: [InstantWording.Examples] { InstantWording.examples.filter { !$0.needsTimers || hasTimers } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(groups) { group in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: group.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(accent.gradient)
                        .frame(width: 20, height: 17)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.title)
                            .font(.system(size: 13, weight: .semibold))
                        FlowLayout(spacing: 9, lineSpacing: 3) {
                            ForEach(group.phrases, id: \.self) { phrase in
                                Text("“\(phrase)”")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Divider()
            Text("Type them or say them, in English or French, and join a few with “and”: “Open Notes and set the volume to 30”.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 430, alignment: .leading)
    }
}
