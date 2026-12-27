import SwiftUI

// The floating bar's interface.

// MARK: - Shared styling

enum Ink {
    /// Laid over the blurred window background. The blur alone takes on the
    /// brightness of whatever is behind the bar; this keeps the bar dark, and
    /// its text easy to read, over a white window as well as a dark one.
    static let panelTint = Color(red: 0.07, green: 0.075, blue: 0.095).opacity(0.66)
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.40)
    static let hairline = Color.white.opacity(0.09)
    static let field = Color.white.opacity(0.08)
    static let raised = Color.white.opacity(0.12)
}

struct LogoMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path(LogoGeometry.path(in: rect))
    }
}

/// A capsule button. `primary` is the one the user is most likely to want.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accent) private var accent
        @Environment(\.chatScale) private var scale
        @LocalState private var hovering = false

        var body: some View {
            configuration.label
                .chatFont(12.5, weight: .semibold)
                .foregroundStyle(Color.white.opacity(kind == .primary ? 1 : 0.92))
                .lineLimit(1)
                .padding(.horizontal, 13 * scale)
                .padding(.vertical, 6.5 * scale)
                .background(
                    Capsule().fill(kind == .primary
                        ? AnyShapeStyle(accent.gradient)
                        : AnyShapeStyle(Color.white.opacity(hovering ? 0.18 : 0.12)))
                )
                .brightness(kind == .primary && hovering ? 0.06 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

/// A small round button holding one symbol.
struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 26
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .chatFont(11.5, weight: .semibold)
                .foregroundStyle(Color.white.opacity(hovering ? 0.95 : 0.62))
                .frame(width: size * scale, height: size * scale)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A key name drawn like a key, e.g. "esc".
struct KeyCap: View {
    let text: String
    @Environment(\.chatScale) private var scale

    var body: some View {
        Text(text)
            .chatFont(10, weight: .medium, design: .rounded)
            .foregroundStyle(Color.white.opacity(0.6))
            .padding(.horizontal, 5 * scale)
            .padding(.vertical, 1.5 * scale)
            .background(RoundedRectangle(cornerRadius: 4 * scale).fill(Color.white.opacity(0.12)))
    }
}

/// The keys of a shortcut, drawn side by side.
struct ShortcutKeys: View {
    let choice: HotKeyChoice
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 3 * scale) {
            ForEach(choice.keys, id: \.name) { key in
                KeyCap(text: key.cap)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.spokenName)
    }
}

/// Three dots that pulse in turn while Claude is busy.
///
/// Their size follows the clock rather than a repeating animation. A repeating
/// animation also catches any change of position that happens while it starts,
/// and would then move the dots back and forth for ever.
struct ActivityDots: View {
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.heldTime) private var heldTime

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let time = (heldTime ?? context.date).timeIntervalSinceReferenceDate
            HStack(spacing: 4 * scale) {
                ForEach(0..<3, id: \.self) { index in
                    let level = Self.level(at: time, index: index)
                    Circle()
                        .fill(accent.gradient)
                        .frame(width: 6 * scale, height: 6 * scale)
                        .scaleEffect(0.55 + 0.45 * level)
                        .opacity(0.35 + 0.65 * level)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// A wave that travels along the dots: 0 at rest, 1 at its peak.
    static func level(at time: TimeInterval, index: Int) -> Double {
        let phase = time / 1.2 - Double(index) * 0.18
        return 0.5 - 0.5 * cos(2 * Double.pi * phase)
    }
}

/// Lays children out in rows, wrapping to a new row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Between the lines, if not the same.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, width: width)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, needed > width {
                rows.append(current)
                current = Row(y: current.y + current.height + (lineSpacing ?? spacing))
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

// MARK: - The bar

struct PanelRootView: View {
    @ObservedObject var app: AppState
    @ObservedObject var setup: SetupChecker
    /// Opens the settings menus; supplied by the app.
    var menus: MenuActions

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(app: app, menus: menus)
            Rectangle().fill(Ink.hairline).frame(height: 1)

            if app.showsChecklist {
                SetupChecklistView(app: app, setup: setup)
            } else {
                if app.items.isEmpty {
                    WelcomeView(app: app)
                } else {
                    TranscriptView(items: app.items, leavesRoom: app.approval?.files != nil, helpers: app.helpers.count)
                }
                FooterView(app: app)
            }
        }
        .frame(width: app.chatWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(Ink.panelTint)
        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .overlay(DropHighlight(app: app, tray: app.tray))
        .background(
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                    app.contentHeightChanged(height)
                }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .environment(\.accent, app.accent)
        .environment(\.chatScale, app.chatSize.scale)
        .environment(\.openMemorySettings, { [weak app] in app?.openMemorySettings() })
        .environment(\.askClaudeInstead, app.isBusy ? nil : { [weak app] rowID in app?.askClaudeInstead(rowID) })
        .environment(\.fileRowActions, FileRowActions(
            isBusy: app.isBusy,
            undo: { [weak app] in app?.undoFileChange($0) },
            chooseFolder: { [weak app] in app?.chooseFolder(forRow: $0) }
        ))
        .environment(\.userMessageActions, UserMessageActions(
            canSave: !app.isBusy,
            isSavable: { [app] rowID in app.history.canSave(row: rowID) },
            // A dialog, once the menu has closed.
            save: { [app] rowID, text in DispatchQueue.main.async { app.saveRequestFromChat(rowID: rowID, text: text) } },
            copy: { [app] text in app.historyUI.copy(text) }
        ))
        .environment(\.doItNow, DoItNow(isAvailable: !app.isBusy) { [app] request in app.doNow(request) })
    }
}

/// The menus that are built in AppKit and opened from buttons in the bar.
struct MenuActions {
    var showModelMenu: () -> Void = {}
    var showMainMenu: () -> Void = {}
}

// MARK: Header

struct HeaderView: View {
    @ObservedObject var app: AppState
    var menus: MenuActions
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 6 * scale) {
            LogoMark()
                .fill(accent.gradient)
                .frame(width: 19 * scale, height: 19 * scale)
                .accessibilityHidden(true)
            Text("Wingsuit")
                .chatFont(13.5, weight: .semibold, design: .rounded)
                .foregroundStyle(Ink.primary)
                .padding(.leading, 2)

            Spacer(minLength: 8)

            ModelPill(title: app.modelTitle, action: menus.showModelMenu)
                .disabled(app.isBusy)
                .padding(.trailing, 2)
            IconButton(symbol: "square.and.pencil", help: "New conversation") {
                app.startNewConversation()
            }
            .disabled(app.isBusy || app.items.isEmpty)
            IconButton(symbol: "ellipsis", help: "More", action: menus.showMainMenu)
            IconButton(symbol: "xmark", help: "Hide Wingsuit") {
                app.hidePanel()
            }
        }
        .padding(.leading, 16 * scale)
        .padding(.trailing, 10 * scale)
        .frame(height: 44 * scale)
        .background(DragHandle(controller: { [weak app] in app?.panel }))
    }
}

struct ModelPill: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4 * scale) {
                Text(title)
                    .chatFont(11.5, weight: .medium)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .chatFont(7.5, weight: .bold)
                    .opacity(0.7)
            }
            .foregroundStyle(Color.white.opacity(hovering ? 0.95 : 0.72))
            .padding(.horizontal, 9 * scale)
            .padding(.vertical, 4.5 * scale)
            .background(Capsule().fill(Color.white.opacity(hovering ? 0.16 : 0.09)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { hovering = $0 }
        .help("Choose which Claude model to use")
        .accessibilityLabel("Model: \(title)")
    }
}

// MARK: Welcome

struct Suggestion: Identifiable {
    let id = UUID()
    let text: String
    let symbol: String
    /// Nil keeps whichever mode is selected.
    let mode: AssistMode?

    static let all: [Suggestion] = [
        Suggestion(text: "What’s on my screen?", symbol: "eye", mode: nil),
        Suggestion(text: "Open my Downloads folder", symbol: "cursorarrow.click.2", mode: .act),
        Suggestion(text: "Show me how to turn on Dark Mode", symbol: "scope", mode: .guide),
        Suggestion(text: "Find a banana bread recipe", symbol: "cursorarrow.click.2", mode: .act),
    ]
}

struct WelcomeView: View {
    @ObservedObject var app: AppState
    @Environment(\.chatScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 13 * scale) {
            VStack(alignment: .leading, spacing: 4 * scale) {
                Text("What should Claude do?")
                    .chatFont(18, weight: .semibold, design: .rounded)
                    .foregroundStyle(Ink.primary)
                Text("Claude can see your screen. It can do things for you, show you how, just answer, or tell you when something happens. Drop files or pictures here. While Claude works, keep talking or typing to tell it more.")
                    .chatFont(13)
                    .foregroundStyle(Ink.secondary)
            }
            // The user's saved requests, once there are any, in place of the examples.
            SavedRequestChips(app: app, saved: app.savedRequests) {
                FlowLayout(spacing: 7 * scale) {
                    ForEach(Suggestion.all) { suggestion in
                        SuggestionChip(suggestion: suggestion) {
                            if let mode = suggestion.mode { app.mode = mode }
                            app.send(suggestion.text, mode: app.chatMode)
                        }
                    }
                    TeachChip { app.startTeaching() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16 * scale)
        .padding(.top, 16 * scale)
        .padding(.bottom, 2 * scale)
    }
}

struct SuggestionChip: View {
    let suggestion: Suggestion
    let action: () -> Void
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6 * scale) {
                Image(systemName: suggestion.symbol)
                    .chatFont(10.5, weight: .medium)
                    .foregroundStyle(accent.start)
                Text(suggestion.text)
                    .chatFont(12.5)
                    .foregroundStyle(Color.white.opacity(hovering ? 0.98 : 0.82))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11 * scale)
            .padding(.vertical, 6.5 * scale)
            .background(Capsule(style: .circular).fill(Color.white.opacity(hovering ? 0.14 : 0.07)))
            .overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: Conversation

struct TranscriptView: View {
    let items: [TranscriptItem]
    /// The question below has a list to open: both together must fit on a small display, at the Large chat size too.
    var leavesRoom = false
    /// How many have a line below: a long conversation makes room for them, so the chat doesn't grow and shrink as they come and go.
    var helpers = 0
    @Environment(\.chatScale) private var scale
    @LocalState private var contentHeight: CGFloat = 40

    /// At the Standard chat size.
    static let maximumHeight: CGFloat = 290
    private static let bottomID = "bottom"
    private var maximumHeight: CGFloat { ((leavesRoom ? 200 : Self.maximumHeight) - HelperLines.height(helpers)) * scale }

    /// When there is more conversation than fits, rows fade out under the
    /// header instead of being cut off sharply.
    private var topFade: some View {
        let scrolls = contentHeight > maximumHeight
        return VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(scrolls ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 16 * scale)
            Color.black
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 9 * scale) {
                    ForEach(items) { item in
                        TranscriptRow(item: item)
                    }
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(.horizontal, 16 * scale)
                .padding(.top, 14 * scale)
                .padding(.bottom, 4 * scale)
                .background(
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                            contentHeight = height
                        }
                    }
                )
            }
            .frame(height: min(max(contentHeight, 24 * scale), maximumHeight))
            .mask(topFade)
            .onChange(of: items.last?.id) { _, _ in
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: contentHeight) { _, _ in
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onAppear {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }
}

struct TranscriptRow: View {
    let item: TranscriptItem
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.userMessageActions) private var messageActions

    var body: some View {
        switch item.kind {
        case .user(let text):
            VStack(alignment: .trailing, spacing: 4 * scale) {
                if !item.attachments.isEmpty {
                    SentAttachmentsRow(labels: item.attachments)
                }
                HStack {
                    Spacer(minLength: 70 * scale)
                    // Not selectable: the text's own menu would take the right-click on its words,
                    // and this menu's Copy copies the whole message.
                    Text(text)
                        .chatFont(13.5)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12 * scale)
                        .padding(.vertical, 7.5 * scale)
                        .background(RoundedRectangle(cornerRadius: 15 * scale).fill(accent.gradient).opacity(0.92))
                        .contextMenu {
                            if let messageActions {
                                let savable = messageActions.isSavable(item.id)
                                Button("Copy") { messageActions.copy(text) }
                                // What was added to a request is only part of one.
                                if !item.isAddition {
                                    Button("Save Request…") { messageActions.save(item.id, text) }
                                        .disabled(!messageActions.canSave || !savable)
                                    if !savable {
                                        // Why, where a menu can say it: in a line of its own.
                                        Text(RedoWording.cantSaveShort)
                                    }
                                }
                            }
                        }
                }
                if item.isAddition { AdditionCaption() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

        case .assistant(let text):
            HStack(alignment: .top, spacing: 9 * scale) {
                LogoMark()
                    .fill(accent.gradient)
                    .frame(width: 13 * scale, height: 13 * scale)
                    .frame(width: 22 * scale, height: 22 * scale)
                    .background(Circle().fill(Color.white.opacity(0.09)))
                    .accessibilityHidden(true)
                Text(text)
                    .chatFont(13.5)
                    .lineSpacing(2 * scale)
                    .foregroundStyle(Ink.primary)
                    .textSelection(.enabled)
                    .padding(.top, 2.5 * scale)
                Spacer(minLength: 24 * scale)
            }

        case .action(let title, let symbol, let state):
            HStack(spacing: 9 * scale) {
                Image(systemName: symbol)
                    .chatFont(10.5, weight: .medium)
                    .foregroundStyle(Ink.secondary)
                    .frame(width: 22 * scale, height: 20 * scale)
                Text(title)
                    .chatFont(12.5)
                    .foregroundStyle(state == .stopped ? Ink.tertiary : Ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                switch state {
                case .running:
                    EmptyView()    // the bar below shows that Claude is busy
                case .done:
                    Image(systemName: "checkmark")
                        .chatFont(8.5, weight: .bold)
                        .foregroundStyle(Palette.success.opacity(0.85))
                        .accessibilityLabel("Done")
                case .failed:
                    Text("didn’t work")
                        .chatFont(11.5)
                        .foregroundStyle(Palette.warning.opacity(0.9))
                        .fixedSize()
                        .help("This step didn’t work, so Claude looks for another way.")
                case .stopped:
                    Text("stopped")
                        .chatFont(11.5)
                        .foregroundStyle(Ink.tertiary)
                        .fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, -2 * scale)

        case .approval(let action, let answer):
            HStack(alignment: .top, spacing: 9 * scale) {
                Image(systemName: answer == .allowed ? "checkmark.circle.fill" : "hand.raised.fill")
                    .chatFont(12)
                    .foregroundStyle(answer == .allowed ? Palette.success : Palette.warning)
                    .frame(width: 22 * scale, height: 17 * scale)
                Text(Self.approvalText(action, answer))
                    .chatFont(12.5)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

        case .note(let text):
            Text(text)
                .chatFont(12)
                .foregroundStyle(Ink.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 1 * scale)

        case .problem(let text):
            HStack(alignment: .top, spacing: 9 * scale) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .chatFont(12)
                    .foregroundStyle(Palette.danger)
                    .padding(.top, 1.5 * scale)
                Text(text)
                    .chatFont(12.5)
                    .foregroundStyle(Ink.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11 * scale)
            .padding(.vertical, 9 * scale)
            .background(RoundedRectangle(cornerRadius: 12 * scale).fill(Palette.danger.opacity(0.13)))
            .overlay(RoundedRectangle(cornerRadius: 12 * scale).strokeBorder(Palette.danger.opacity(0.30), lineWidth: 1))

        case .divider(let text):
            HStack(spacing: 10 * scale) {
                Rectangle().fill(Ink.hairline).frame(height: 1)
                Text(text)
                    .chatFont(11, weight: .medium)
                    .foregroundStyle(Ink.tertiary)
                    .fixedSize()
                Rectangle().fill(Ink.hairline).frame(height: 1)
            }
            .padding(.vertical, 3 * scale)

        case .memory(let text):
            MemoryLine(text: text)

        case .told(let text, let detail, let symbol, let offer):
            ToldLine(text: text, detail: detail, symbol: symbol, offer: offer)

        case .instant(let row):
            InstantLineView(row: row, rowID: item.id)

        case .fileChange(let change):
            FileChangeRow(change: change)

        case .chooseFolder(let wish):
            ChooseFolderRow(rowID: item.id, chosen: wish.chosen)
        }
    }

    private static func approvalText(_ action: String, _ answer: ApprovalAnswer) -> String {
        switch answer {
        case .allowed: return "You allowed: \(action)"
        case .denied: return "You didn’t allow: \(action)"
        case .noAnswer: return "No answer for \(AppState.minutesToAnswerApproval) minutes, so Claude didn’t: \(action)"
        case .cancelled: return action
        }
    }
}

// MARK: Footer: the composer, and above it the mode, or what Claude is doing or asking

struct FooterView: View {
    @ObservedObject var app: AppState
    @Environment(\.chatScale) private var scale

    /// Between its parts, at the Standard chat size.
    static let spacing: CGFloat = 10

    var body: some View {
        VStack(spacing: Self.spacing * scale) {
            HelperLines(helpers: app.helpers)
            if let approval = app.approval {
                ApprovalCard(request: approval, canBeAllowed: app.approvalCanBeAllowed, spokenAnswer: app.spokenAnswer,
                             escapeStops: app.escapeStopsClaude) {
                    app.answerApproval($0)
                }
            } else if app.isBusy {
                WorkingBar(app: app)
            } else {
                if app.offersNextStep {
                    StepBar(app: app)
                }
                HStack(spacing: 8 * scale) {
                    // A request made again that waits in the text field shows its own mode, for it alone.
                    ModeSwitch(mode: Binding(get: { app.chatMode }, set: { app.mode = $0 }), looksThingsUp: app.looksThingsUp)
                    Spacer(minLength: 0)
                    if app.hasHighlights {
                        Button("Hide Circles") { app.dismissHighlights() }
                            .buttonStyle(PillButtonStyle())
                    }
                }
                QuickActionsRow(app: app, tray: app.tray)
            }
            // The same text field throughout: what the user is typing stays there while Claude starts, asks or finishes.
            AttachmentChipsRow(tray: app.tray)
            if app.approval == nil { WaitingChipsRow(waiting: app.waiting) }
            ComposerView(app: app, tray: app.tray)
            footnote
        }
        .padding(.horizontal, 14 * scale)
        .padding(.top, 12 * scale)
        .padding(.bottom, 13 * scale)
    }

    /// One quiet line under the text field: whatever is most useful to know right now.
    @ViewBuilder
    private var footnote: some View {
        if app.voiceState == .listening, app.isBusy {
            TalkingFootnote(app: app)
                .modifier(Footnote())
        } else if app.voiceState == .listening {
            HStack(spacing: 5 * scale) {
                if app.voiceSource == .followUp {
                    // Listening on after a reply: typing ends it too, and the shortcut takes it over.
                    Text("Say more to follow up, or press")
                } else if app.pressingShortcutSends {
                    // Pressing the shortcut again sends at once; after “Hey Wingsuit”, however the shortcut is set to work.
                    Text("Pause or press")
                    ShortcutKeys(choice: app.hotKey)
                    Text("to send, or")
                } else {
                    Text(app.pushToTalkActive ? "Let go to send, or press" : "Pause to send, or press")
                }
                KeyCap(text: "esc")
                Text("to cancel.")
            }
            .modifier(Footnote())
        } else if app.voiceState == .finishing {
            Text("One moment…")
                .modifier(Footnote())
        } else if let hint = app.hint {
            HStack(spacing: 10 * scale) {
                Text(hint.text)
                    .modifier(Footnote(isWarning: !hint.isNews, fillsWidth: hint.action == nil))
                if let action = hint.action {
                    Button(action.buttonTitle) { app.followHint() }
                        .buttonStyle(PillButtonStyle())
                }
            }
            .frame(maxWidth: .infinity)
        } else if !app.hotKeyWorks {
            HStack(spacing: 10 * scale) {
                // The button says what to do about it.
                Text("Another app is using \(app.hotKey.spokenName).")
                    .modifier(Footnote(isWarning: true, fillsWidth: false))
                // Wingsuit's own Settings opens at Voice, where the shortcut is.
                Button(Wording.changeShortcut) { app.openSettings(at: .voice) }
                    .buttonStyle(PillButtonStyle())
            }
            .frame(maxWidth: .infinity)
        } else if app.offersNextStep {
            Text(app.isCheckingStep ? "Checking whether you’ve done this step…"
                 : app.isWatchingStep ? "Do the step and Wingsuit moves on by itself, or press Next Step."
                 : app.hasHighlights && app.clickFinishesStep
                 ? "Click the circled spot and Claude shows the next step, or press Next Step when you’ve done it."
                 : "Press Next Step when you’ve done it.")
                .modifier(Footnote())
        } else if app.items.isEmpty {
            HStack(spacing: 5 * scale) {
                Text("Press")
                ShortcutKeys(choice: app.hotKey)
                Text(app.pressOnceTalks ? "anywhere to talk, or twice to open Wingsuit." : "anywhere to open Wingsuit. Hold it to talk.")
            }
            .modifier(Footnote())
        }
    }
}

struct Footnote: ViewModifier {
    var isWarning = false
    var fillsWidth = true

    func body(content: Content) -> some View {
        content
            .chatFont(11.5)
            .foregroundStyle(isWarning ? Palette.warning.opacity(0.95) : Color.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
    }
}

struct ModeSwitch: View {
    @Binding var mode: AssistMode
    /// Claude may search the web too.
    var looksThingsUp = false
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 2 * scale) {
            segment(.act, symbol: "cursorarrow.click.2",
                    help: "Claude clicks and types on your Mac to get it done.")
            segment(.guide, symbol: "scope",
                    help: "Claude circles where to click, and you do it yourself.")
            segment(.answer, symbol: "text.bubble",
                    help: "Claude looks at your screen\(looksThingsUp ? " or searches the web" : "") if it needs to, and answers in words. It doesn’t click or circle anything.")
        }
        .padding(2.5 * scale)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How Claude helps")
    }

    private func segment(_ value: AssistMode, symbol: String, help: String) -> some View {
        let selected = mode == value
        return Button {
            mode = value
        } label: {
            HStack(spacing: 5 * scale) {
                Image(systemName: symbol)
                    .chatFont(10.5, weight: .semibold)
                Text(value.title)
                    .chatFont(12, weight: selected ? .semibold : .medium)
            }
            .foregroundStyle(Color.white.opacity(selected ? 0.96 : 0.52))
            .padding(.horizontal, 11 * scale)
            .padding(.vertical, 5 * scale)
            .background(Capsule().fill(Color.white.opacity(selected ? 0.16 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ComposerView: View {
    @ObservedObject var app: AppState
    /// Attachments can be sent without words.
    @ObservedObject var tray: AttachmentTray
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    private var placeholder: String {
        switch app.voiceState {
        case .starting: return "Getting the microphone ready…"
        case .listening: return "Listening…"
        case .finishing: return "One moment…"
        case .off:
            if app.isBusy { return app.addingPlaceholder }
            if !tray.isEmpty {
                return tray.chips.allSatisfy { $0.attachment?.kind == .selection }
                    ? "Ask about the selected text…" : "Ask about what you attached…"
            }
            switch app.chatMode {
            case .act: return "Ask Claude to do something…"
            case .guide: return "Ask Claude to show you how…"
            case .answer: return "Ask Claude a question…"
            }
        }
    }

    private var canSend: Bool { !app.draft.trimmed.isEmpty || !tray.isEmpty }
    private var listening: Bool { app.voiceState != .off }

    var body: some View {
        HStack(alignment: .bottom, spacing: 7 * scale) {
            ComposerField(text: Binding(get: { app.draft }, set: { app.editDraft($0) }), placeholder: placeholder, isEnabled: !listening,
                          fontSize: ChatSize.fontSize(ComposerField.standardFontSize, scale: scale),
                          onSubmit: { app.submitDraft() },
                          onEnabled: { [weak app] in app?.panel?.focusComposer() },
                          register: { [weak app] field in app?.panel?.composerField = field })
                .padding(.vertical, 6.5 * scale)

            // Marking an area would cover the screen Claude is working on.
            if !listening, !app.isBusy {
                IconButton(symbol: "viewfinder", help: Wording.askAboutArea, size: 30) { app.askAboutArea() }
            }

            Button {
                app.toggleVoice()
            } label: {
                ZStack {
                    Circle()
                        .fill(listening ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.white.opacity(0.10)))
                    if app.voiceState == .listening {
                        Circle()
                            .stroke(accent.start.opacity(0.55), lineWidth: 2)
                            .scaleEffect(1.06 + CGFloat(app.voiceLevel) * 0.2)
                            .animation(.easeOut(duration: 0.12), value: app.voiceLevel)
                    }
                    Image(systemName: listening ? "waveform" : "mic.fill")
                        .chatFont(12.5, weight: .semibold)
                        .foregroundStyle(Color.white.opacity(listening ? 1 : 0.78))
                }
                .frame(width: 30 * scale, height: 30 * scale)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(listening ? "Stop listening and send" : app.isBusy ? "Tell Claude more while it works" : "Talk to Claude")
            .accessibilityLabel(listening ? "Stop listening and send" : "Talk to Claude")

            if listening {
                IconButton(symbol: "xmark", help: "Cancel", size: 30) { app.cancelVoice() }
            } else {
                sendButton
            }
        }
        .padding(.leading, 14 * scale)
        .padding(.trailing, 6 * scale)
        .padding(.vertical, 5.5 * scale)
        .background(RoundedRectangle(cornerRadius: 21 * scale, style: .circular).fill(Ink.field))
        .overlay(
            RoundedRectangle(cornerRadius: 21 * scale, style: .circular)
                .strokeBorder(listening ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.white.opacity(0.11)),
                              lineWidth: listening ? 1.5 : 1)
        )
    }

    private var sendButton: some View {
        Button {
            app.submitDraft()
        } label: {
            Image(systemName: "arrow.up")
                .chatFont(13, weight: .bold)
                .foregroundStyle(Color.white.opacity(canSend ? 1 : 0.35))
                .frame(width: 30 * scale, height: 30 * scale)
                .background(
                    Circle().fill(canSend ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.white.opacity(0.10)))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .help(app.isBusy ? "Add to what Claude is doing" : "Send")
        .accessibilityLabel("Send")
    }
}

struct WorkingBar: View {
    @ObservedObject var app: AppState
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 11 * scale) {
            ActivityDots()
            VStack(alignment: .leading, spacing: 0) {
                Text(app.workingLine)
                    .chatFont(13.5)
                    .foregroundStyle(Ink.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let place = app.backgroundPlace {
                    Text(place)
                        .chatFont(11)
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8 * scale)
            Button {
                app.stop()
            } label: {
                HStack(spacing: 6 * scale) {
                    Image(systemName: "stop.fill").chatFont(9)
                    Text("Stop")
                    // While the user goes on in another app, Esc is meant for that app.
                    if app.escapeStopsClaude { KeyCap(text: "esc") }
                }
            }
            .buttonStyle(PillButtonStyle())
            .disabled(app.phase == .stopping)
            .help("Stop what Claude is doing")
        }
        .padding(.leading, 16 * scale)
        .padding(.trailing, 8 * scale)
        .frame(height: 46 * scale)
        .background(RoundedRectangle(cornerRadius: 23 * scale, style: .circular).fill(Ink.field))
        .overlay(RoundedRectangle(cornerRadius: 23 * scale, style: .circular).strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
    }
}

struct ApprovalCard: View {
    let request: ApprovalRequest
    let canBeAllowed: Bool
    var spokenAnswer: SpokenAnswer?
    /// Esc stops Claude from anywhere, unless the user goes on in another app meanwhile.
    var escapeStops = true
    let answer: (Bool) -> Void
    @Environment(\.chatScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 13 * scale) {
            HStack(alignment: .top, spacing: 11 * scale) {
                Image(systemName: "hand.raised.fill")
                    .chatFont(15)
                    .foregroundStyle(Palette.warning)
                    .padding(.top, 1 * scale)
                VStack(alignment: .leading, spacing: 3 * scale) {
                    Text("Claude needs your OK to continue")
                        .chatFont(11.5, weight: .semibold)
                        .foregroundStyle(Palette.warning)
                    Text(request.action)
                        .chatFont(14, weight: .medium)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    if let files = request.files {
                        // Its own for every question: the next one starts closed again.
                        FilePreviewList(files: files).id(request.id)
                    }
                    if let spokenAnswer {
                        SpokenAnswerLine(answer: spokenAnswer)
                            .padding(.top, 3 * scale)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8 * scale) {
                if escapeStops {
                    HStack(spacing: 5 * scale) {
                        KeyCap(text: "esc")
                        Text("stops everything")
                            .chatFont(11.5)
                            .foregroundStyle(Ink.tertiary)
                    }
                    .padding(.leading, 26 * scale)
                }
                Spacer(minLength: 0)
                Button("Don’t Allow") { answer(false) }
                    .buttonStyle(PillButtonStyle())
                Button("Allow") { answer(true) }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(!canBeAllowed)
            }
        }
        .padding(14 * scale)
        .background(RoundedRectangle(cornerRadius: 16 * scale).fill(Palette.warning.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16 * scale).strokeBorder(Palette.warning.opacity(0.38), lineWidth: 1))
    }
}

// MARK: - First-run checklist

struct SetupChecklistView: View {
    @ObservedObject var app: AppState
    @ObservedObject var setup: SetupChecker
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    private enum Step: Int { case claudeCode, signIn, screen, control }

    /// The steps still to be done.
    private var missingSteps: [Step] {
        var steps: [Step] = []
        if !setup.hasCLI || setup.needsUpdate { steps.append(.claudeCode) }
        if !setup.signInSatisfied { steps.append(.signIn) }
        if !setup.canSeeScreen { steps.append(.screen) }
        if !setup.canControl { steps.append(.control) }
        return steps
    }
    /// The first of them that needs the user: its button is the bright one. Not Claude Code while Wingsuit
    /// has it update itself.
    private var nextStep: Step? { missingSteps.first { $0 != .claudeCode || !setup.isUpdatingCLI } }

    private var heading: (title: String, detail: String) {
        if setup.isReady { return ("You’re all set", "Everything Wingsuit needs is turned on.") }
        if missingSteps.count == 1 { return ("One more step", "Then Claude can start helping.") }
        return ("Let’s get you set up", "A few quick steps, and you only do them once.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14 * scale) {
            VStack(alignment: .leading, spacing: 4 * scale) {
                Text(heading.title)
                    .chatFont(18, weight: .semibold, design: .rounded)
                    .foregroundStyle(Ink.primary)
                Text(heading.detail)
                    .chatFont(13)
                    .foregroundStyle(Ink.secondary)
            }

            VStack(spacing: 0) {
                claudeCodeRow
                rowDivider
                signInRow
                rowDivider
                screenRow
                rowDivider
                controlRow
                rowDivider
                voiceRow
            }
            .background(RoundedRectangle(cornerRadius: 14 * scale).fill(Color.white.opacity(0.055)))
            .overlay(RoundedRectangle(cornerRadius: 14 * scale).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            if setup.hasCLI, !setup.cliUpdatesItself, !setup.isOutdated {
                updateTip
            }

            if setup.isReady {
                HStack {
                    Spacer()
                    Button("Done") { app.finishSetup() }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
            }
        }
        .padding(.horizontal, 16 * scale)
        .padding(.top, 16 * scale)
        .padding(.bottom, 16 * scale)
    }

    private var rowDivider: some View {
        Rectangle().fill(Ink.hairline).frame(height: 1).padding(.leading, 46 * scale)
    }

    // MARK: Rows

    @ViewBuilder
    private var claudeCodeRow: some View {
        if !setup.hasCheckedCLI {
            SetupRow(number: 1, state: .checking, title: "Claude Code",
                     detail: "Looking for Claude Code on this Mac…")
        } else if !setup.hasCLI {
            SetupRow(number: 1, state: .needed, title: "Install Claude Code",
                     detail: "Wingsuit talks to Claude through Claude Code, Anthropic’s own program, which comes with paid Claude plans. Install it, then come back here.",
                     buttonTitle: "Get Claude Code", isNext: nextStep == .claudeCode,
                     action: { SetupChecker.openClaudeCodeDownloadPage() })
        } else if setup.needsUpdate, setup.isUpdatingCLI {
            // By itself: updating it in Terminal as well would only make one of the two fail.
            SetupRow(number: 1, state: .checking, title: "Updating Claude Code…",
                     detail: "Version \(setup.cliVersion ?? "") is too old for the newest Claude models, so Wingsuit is installing a newer one. This step ticks itself off when the update is in.",
                     buttonTitle: "Skip", isNext: false,
                     action: { setup.skipUpdate() })
        } else if setup.needsUpdate {
            SetupRow(number: 1, state: .needed, title: "Update Claude Code",
                     detail: setup.terminalTask == .update
                         ? "Follow along in the Terminal window. This step ticks itself off when the update is in."
                         : "Version \(setup.cliVersion ?? "") is too old for the newest Claude models. A Terminal window opens and updates it, which takes about a minute.",
                     buttonTitle: "Update", isNext: nextStep == .claudeCode,
                     secondButtonTitle: "Skip", secondAction: { setup.skipUpdate() },
                     action: { setup.updateClaudeCodeWithTerminal() })
        } else if setup.isOutdated, setup.isUpdatingCLI {
            SetupRow(number: 1, state: .done, title: "Claude Code",
                     detail: "Version \(setup.cliVersion ?? "") works. Wingsuit is installing a newer one.")
        } else if setup.isOutdated {
            SetupRow(number: 1, state: .done, title: "Claude Code",
                     detail: "Version \(setup.cliVersion ?? "") works, but it is too old for the newest models.",
                     buttonTitle: "Update", isNext: false,
                     action: { setup.updateClaudeCodeWithTerminal() })
        } else {
            SetupRow(number: 1, state: .done, title: "Claude Code",
                     detail: setup.cliVersion.map { "Installed (version \($0))." } ?? "Installed.")
        }
    }

    @ViewBuilder
    private var signInRow: some View {
        let isWaitingForTerminal = setup.terminalTask == .signIn
        if !setup.hasCLI {
            SetupRow(number: 2, state: .waiting, title: "Sign in to Claude",
                     detail: setup.hasCheckedCLI ? "Wingsuit uses your own Claude plan, such as Pro or Max." : "Comes after Claude Code.")
        } else if setup.signInRejected {
            SetupRow(number: 2, state: .needed, title: "Sign in to Claude again",
                     detail: isWaitingForTerminal
                         ? "Finish signing in in your browser. This step ticks itself off."
                         : setup.accountLacksPlan
                         ? "Claude didn’t accept this account. Wingsuit needs one with a paid Claude plan, such as Pro or Max. Sign in with that account, or press Try Again once you have a plan."
                         : setup.signInKeepsFailing
                         ? "Signing in again didn’t help. Wait a few minutes, then press Try Again. If this keeps happening, Wingsuit may need an update to work with this version of Claude Code."
                         : "Claude didn’t accept your sign-in. It may have expired. A Terminal window opens and sends you to your browser to sign in.",
                     buttonTitle: "Sign In", isNext: nextStep == .signIn,
                     secondButtonTitle: "Try Again", secondAction: { setup.trySignInAgain() },
                     action: { setup.signInWithTerminal() })
        } else if setup.signedIn == true {
            SetupRow(number: 2, state: .done, title: "Signed in to Claude",
                     detail: "Wingsuit uses your own Claude plan.")
        } else if setup.signedIn == nil {
            SetupRow(number: 2, state: .optional, title: "Sign in to Claude",
                     detail: "Wingsuit couldn’t check whether you’re signed in. If Claude doesn’t answer, sign in here.",
                     buttonTitle: "Sign In", isNext: false,
                     action: { setup.signInWithTerminal() })
        } else {
            SetupRow(number: 2, state: .needed, title: "Sign in to Claude",
                     detail: isWaitingForTerminal
                         ? "Finish signing in in your browser. This step ticks itself off."
                         : "A Terminal window opens and sends you to your browser to sign in. You need a paid Claude plan, such as Pro or Max. Wingsuit never sees your password.",
                     buttonTitle: "Sign In", isNext: nextStep == .signIn,
                     action: { setup.signInWithTerminal() })
        }
    }

    @ViewBuilder
    private var screenRow: some View {
        if setup.canSeeScreen {
            SetupRow(number: 3, state: .done, title: "Claude can see your screen",
                     detail: "Only while it’s helping you, watching for something you asked about, or learning a task you show it.")
        } else if setup.askedForScreen {
            SetupRow(number: 3, state: .needed, title: "Let Claude see your screen",
                     detail: "In System Settings, turn on Wingsuit under \(SetupChecker.screenRecordingSettingName). Then restart Wingsuit so it takes effect.",
                     buttonTitle: Wording.openSystemSettings, isNext: nextStep == .screen,
                     secondButtonTitle: "Restart Wingsuit", secondAction: { AppRelauncher.relaunch() },
                     action: { setup.requestScreenAccess() })
        } else {
            SetupRow(number: 3, state: .needed, title: "Let Claude see your screen",
                     detail: "So Claude can look at what you’re working on. It looks only while it’s helping you, watching for something you asked about, or learning a task you show it.",
                     buttonTitle: "Allow…", isNext: nextStep == .screen,
                     action: { setup.requestScreenAccess() })
        }
    }

    @ViewBuilder
    private var controlRow: some View {
        if setup.canControl {
            SetupRow(number: 4, state: .done, title: "Claude can click and type",
                     detail: "Press Esc to stop it, or choose Stop Claude from the menu bar icon.")
        } else if setup.askedForControl {
            SetupRow(number: 4, state: .needed, title: "Let Claude click and type",
                     detail: "In System Settings, turn on Wingsuit under Accessibility.",
                     buttonTitle: Wording.openSystemSettings, isNext: nextStep == .control,
                     action: { setup.requestControlAccess() })
        } else {
            SetupRow(number: 4, state: .needed, title: "Let Claude click and type",
                     detail: "So Claude can use the mouse and keyboard for you. You can stop it at any time, with Esc or from the menu bar icon.",
                     buttonTitle: "Allow…", isNext: nextStep == .control,
                     action: { setup.requestControlAccess() })
        }
    }

    @ViewBuilder
    private var voiceRow: some View {
        switch setup.voice {
        case .allowed:
            SetupRow(number: nil, state: .done, title: "Voice is on",
                     detail: app.pressOnceTalks ? "Press \(app.hotKey.spokenName) once and talk, or click the microphone."
                        : "Hold \(app.hotKey.spokenName) and talk, or click the microphone.", symbol: "mic.fill")
        case .denied:
            SetupRow(number: nil, state: .optional, title: "Talk to Claude (optional)",
                     detail: "The microphone or Speech Recognition is turned off for Wingsuit in System Settings.",
                     symbol: "mic.fill", buttonTitle: Wording.openSystemSettings, isNext: false,
                     action: { setup.requestVoiceAccess() })
        case .notAsked:
            SetupRow(number: nil, state: .optional, title: "Talk to Claude (optional)",
                     detail: app.pressOnceToTalk
                         ? "Speak your requests instead of typing them. You can also turn this on later, by pressing \(app.hotKey.spokenName) once."
                         : "Speak your requests instead of typing them. You can turn this on later.",
                     symbol: "mic.fill", buttonTitle: "Turn On", isNext: false,
                     action: { setup.requestVoiceAccess() })
        }
    }

    private var updateTip: some View {
        HStack(alignment: .center, spacing: 10 * scale) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .chatFont(12, weight: .medium)
                .foregroundStyle(accent.start)
                .frame(width: 24 * scale)
            VStack(alignment: .leading, spacing: 2 * scale) {
                Text("Get new Claude models automatically")
                    .chatFont(12.5, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                Text(setup.terminalTask == .update
                     ? "Follow along in the Terminal window. This goes away when it’s finished."
                     : "Your Claude Code doesn’t update by itself. Switching to the kind that does takes about a minute.")
                    .chatFont(11.5)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6 * scale)
            Button("Switch") { setup.updateClaudeCodeWithTerminal() }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 10 * scale)
        .background(RoundedRectangle(cornerRadius: 14 * scale).fill(accent.start.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14 * scale).strokeBorder(accent.start.opacity(0.20), lineWidth: 1))
    }
}

struct SetupRow: View {
    enum RowState { case done, needed, waiting, checking, optional }

    let number: Int?
    let state: RowState
    let title: String
    let detail: String
    var symbol: String?
    var buttonTitle: String?
    var isNext = false
    var secondButtonTitle: String?
    var secondAction: (() -> Void)?
    var action: (() -> Void)?
    @Environment(\.chatScale) private var scale

    init(number: Int?, state: RowState, title: String, detail: String, symbol: String? = nil,
         buttonTitle: String? = nil, isNext: Bool = false,
         secondButtonTitle: String? = nil, secondAction: (() -> Void)? = nil,
         action: (() -> Void)? = nil) {
        self.number = number
        self.state = state
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.buttonTitle = buttonTitle
        self.isNext = isNext
        self.secondButtonTitle = secondButtonTitle
        self.secondAction = secondAction
        self.action = action
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12 * scale) {
            badge
                .frame(width: 22 * scale, height: 22 * scale)

            VStack(alignment: .leading, spacing: 2 * scale) {
                Text(title)
                    .chatFont(13, weight: .semibold)
                    .foregroundStyle(state == .waiting ? Ink.secondary : Ink.primary)
                Text(detail)
                    .chatFont(11.5)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6 * scale)

            if let buttonTitle, let action {
                VStack(alignment: .trailing, spacing: 6 * scale) {
                    Button(buttonTitle, action: action)
                        .buttonStyle(PillButtonStyle(kind: isNext ? .primary : .secondary))
                    if let secondButtonTitle, let secondAction {
                        Button(secondButtonTitle, action: secondAction)
                            .buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 10 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var badge: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .chatFont(19)
                .foregroundStyle(Palette.success)
                .accessibilityLabel("Done")
        case .checking:
            ActivityDots().scaleEffect(0.7)
        case .needed, .waiting, .optional:
            ZStack {
                Circle().strokeBorder(Color.white.opacity(state == .needed ? 0.45 : 0.22), lineWidth: 1.5)
                if let symbol {
                    Image(systemName: symbol)
                        .chatFont(9.5, weight: .semibold)
                        .foregroundStyle(Ink.secondary)
                } else if let number {
                    Text("\(number)")
                        .chatFont(11.5, weight: .semibold, design: .rounded)
                        .foregroundStyle(state == .needed ? Ink.primary : Ink.tertiary)
                }
            }
        }
    }
}
