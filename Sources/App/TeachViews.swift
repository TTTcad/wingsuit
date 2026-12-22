import SwiftUI

// What the user sees while they teach Wingsuit: a small bar while it watches, and a card with what they typed,
// then with the request Claude wrote. Dark, like the chat, in the accent colour and at the chat's size.

struct TeachRootView: View {
    @ObservedObject var app: AppState
    @ObservedObject var teaching: TeachingCenter
    @LocalState private var isCalling = false

    /// At the Standard chat size. The same for the bar and the cards, so that its place on the screen is one, too.
    static let width: CGFloat = 490

    static func width(at size: ChatSize) -> CGFloat { (width * size.scale).rounded() }

    private var scale: CGFloat { app.chatSize.scale }

    var body: some View {
        content
            .frame(width: Self.width(at: app.chatSize))
            .fixedSize(horizontal: false, vertical: true)
            .background(Ink.panelTint)
            // Anywhere but on a button, it can be dragged out of the way.
            .background(DragHandle(controller: { [weak teaching] in teaching?.panel }))
            .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius)
                    .strokeBorder(isCalling ? AnyShapeStyle(app.accent.gradient) : AnyShapeStyle(Color.white.opacity(0.16)),
                                  lineWidth: isCalling ? 2.5 : 1)
            )
            .background(
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size, initial: true) { _, size in app.teachingSizeChanged(size) }
                }
            )
            .onChange(of: teaching.calls) { _, _ in callAttention() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .environment(\.colorScheme, .dark)
            .environment(\.accent, app.accent)
            .environment(\.chatScale, scale)
    }

    @ViewBuilder
    private var content: some View {
        switch teaching.stage {
        case .off:
            Color.clear.frame(height: 1)
        case .watching:
            TeachWatchingBar(teaching: teaching)
        case .reviewing(let why):
            TeachTextsCard(teaching: teaching, why: why)
        case .writing:
            TeachWritingBar(teaching: teaching)
        case .failed(let reason):
            TeachFailedCard(app: app, setup: app.setup, teaching: teaching, reason: reason)
        case .written:
            TeachRequestCard(app: app, teaching: teaching)
        case .saved(let saved):
            TeachSavedBar(app: app, teaching: teaching, saved: saved)
        }
    }

    /// Something else was asked of Wingsuit: the bar lights up for a moment, as it comes first.
    private func callAttention() {
        withAnimation(.easeOut(duration: 0.12)) { isCalling = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            withAnimation(.easeInOut(duration: 0.4)) { isCalling = false }
        }
    }
}

/// The eye that says Wingsuit watches, as it is at the top of the screen too.
struct TeachEye: View {
    var symbol = "eye.fill"
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    var body: some View {
        Image(systemName: symbol)
            .chatFont(12, weight: .semibold)
            .foregroundStyle(.white)
            .frame(width: 28 * scale, height: 28 * scale)
            .background(Circle().fill(accent.gradient))
            .accessibilityHidden(true)
    }
}

/// A title and a line under it.
private struct TeachLines: View {
    let title: String
    var count = ""
    let detail: String
    var isWarning = false
    @Environment(\.chatScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 2 * scale) {
            HStack(spacing: 6 * scale) {
                Text(title)
                    .chatFont(13, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                if !count.isEmpty {
                    Text(count)
                        .chatFont(12, weight: .medium)
                        .monospacedDigit()
                        .foregroundStyle(Ink.secondary)
                }
            }
            .lineLimit(1)
            Text(detail)
                .chatFont(11.5)
                .foregroundStyle(isWarning ? AnyShapeStyle(Palette.warning.opacity(0.95)) : AnyShapeStyle(Ink.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        // All the room there is, before the empty space beside it gets any.
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }
}

private struct TeachBarFrame<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 11 * scale) { content() }
            .padding(.leading, 13 * scale)
            .padding(.trailing, 12 * scale)
            // No window of this kind is lower than 60 points (`PanelController.setContentHeight`).
            .frame(height: max(58 * scale, 60))
    }
}

// MARK: - The bars

struct TeachWatchingBar: View {
    @ObservedObject var teaching: TeachingCenter
    @Environment(\.chatScale) private var scale

    private var detail: String {
        if teaching.escapeCancels { return TeachWording.escapeAgain }
        if let away = teaching.lookingAway { return away.line }
        return teaching.stepCount == 0 ? TeachWording.start : teaching.lastStep
    }

    var body: some View {
        TeachBarFrame {
            TeachEye(symbol: teaching.lookingAway == nil ? "eye.fill" : "eye.slash.fill")
            TeachLines(title: TeachWording.watching, count: teaching.stepCount == 0 ? "" : TeachWording.steps(teaching.stepCount),
                       detail: detail, isWarning: teaching.escapeCancels)
            Spacer(minLength: 4 * scale)
            Button(TeachWording.cancel) { teaching.cancel() }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
                .help("Stop watching and forget what was noted")
            Button(TeachWording.done) { teaching.finishWatching() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .fixedSize()
                .disabled(teaching.stepCount == 0)
                .help("Stop watching and turn it into a request")
        }
    }
}

struct TeachWritingBar: View {
    @ObservedObject var teaching: TeachingCenter
    @Environment(\.chatScale) private var scale

    var body: some View {
        TeachBarFrame {
            ActivityDots()
                .frame(width: 28 * scale)
            TeachLines(title: TeachWording.writing,
                       detail: teaching.escapeCancels ? TeachWording.escapeAgain : teaching.retrying ?? TeachWording.writingDetail,
                       isWarning: teaching.escapeCancels)
            Spacer(minLength: 4 * scale)
            Button(TeachWording.cancel) { teaching.cancelWriting() }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
        }
    }
}

struct TeachSavedBar: View {
    @ObservedObject var app: AppState
    @ObservedObject var teaching: TeachingCenter
    let saved: SavedRequest
    @Environment(\.chatScale) private var scale

    var body: some View {
        TeachBarFrame {
            Image(systemName: "checkmark.circle.fill")
                .chatFont(21)
                .foregroundStyle(Palette.success)
                .frame(width: 28 * scale)
                .accessibilityHidden(true)
            TeachLines(title: TeachWording.saved(saved.name), detail: TeachWording.savedShort)
            Spacer(minLength: 4 * scale)
            Button(TeachWording.tryIt) { app.tryTaughtRequest() }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
            IconButton(symbol: "xmark", help: "Close") { teaching.cancel() }
        }
    }
}

// MARK: - The cards

private struct TeachCardFrame<Content: View, Buttons: View>: View {
    let title: String
    var count = ""
    let detail: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons
    @Environment(\.chatScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 13 * scale) {
            VStack(alignment: .leading, spacing: 4 * scale) {
                HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                    Text(title)
                        .chatFont(17, weight: .semibold, design: .rounded)
                        .foregroundStyle(Ink.primary)
                    if !count.isEmpty {
                        Text(count)
                            .chatFont(12.5, weight: .medium)
                            .monospacedDigit()
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Text(detail)
                    .chatFont(12.5)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
            HStack(spacing: 8 * scale) { buttons() }
        }
        .padding(16 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TeachNote: View {
    let text: String
    var symbol = "info.circle"
    var isWarning = false
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7 * scale) {
            Image(systemName: symbol)
                .chatFont(11.5, weight: .medium)
                .frame(width: 15 * scale)
                .accessibilityHidden(true)
            Text(text)
                .chatFont(11.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(isWarning ? AnyShapeStyle(Palette.warning.opacity(0.95)) : AnyShapeStyle(Ink.secondary))
    }
}

/// The texts the user typed, each with what is to become of it, before anything goes to Claude.
struct TeachTextsCard: View {
    @ObservedObject var teaching: TeachingCenter
    /// Wingsuit stopped watching by itself.
    let why: String?
    @Environment(\.chatScale) private var scale
    @LocalState private var listHeight: CGFloat = 80
    static let mostHeight: CGFloat = 340

    private var hasTexts: Bool { !teaching.notes.texts.isEmpty }
    private var scrolls: Bool { listHeight > Self.mostHeight * scale }

    private var detail: String {
        guard hasTexts else { return TeachWording.stoppedDetail(teaching.stepCount) }
        return teaching.notes.texts.contains { $0.text != nil } ? TeachWording.textsDetail : TeachWording.textsNotKeptDetail
    }

    /// With more than fits, the last row fades out rather than being cut off sharply.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(scrolls ? 0.15 : 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 26 * scale)
        }
    }

    var body: some View {
        TeachCardFrame(title: hasTexts ? TeachWording.textsTitle : TeachWording.stoppedTitle,
                       count: hasTexts ? TeachWording.texts(teaching.notes.texts.count) : "", detail: detail) {
            if let why { TeachNote(text: why, symbol: "clock") }
            if hasTexts {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10 * scale) {
                        ForEach(teaching.notes.texts) { text in
                            TeachTextRow(text: text, choose: { teaching.setUse($0, ofText: text.id) },
                                         leaveOut: { teaching.leaveOut(text: text.id) })
                        }
                    }
                    .background(
                        GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in listHeight = height }
                        }
                    )
                }
                .frame(height: min(listHeight, Self.mostHeight * scale))
                .scrollIndicatorsFlash(onAppear: true)
                .mask(fade)
            }
            if teaching.stepCount > 0 { TeachNote(text: TeachWording.goesToClaude, symbol: "lock") }
            if teaching.escapeCancels { TeachNote(text: TeachWording.escapeAgain, symbol: "exclamationmark.triangle", isWarning: true) }
        } buttons: {
            Spacer(minLength: 0)
            Button(TeachWording.cancel) { teaching.cancel() }
                .buttonStyle(PillButtonStyle())
            Button(TeachWording.continueTitle) { teaching.write() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(teaching.stepCount == 0)
        }
    }
}

struct TeachTextRow: View {
    let text: TaughtText
    let choose: (TaughtText.Use) -> Void
    let leaveOut: () -> Void
    @Environment(\.chatScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 7 * scale) {
            HStack(spacing: 6 * scale) {
                Text(TeachWording.place(of: text))
                    .chatFont(11.5, weight: .medium)
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button(action: leaveOut) {
                    Image(systemName: "xmark")
                        .chatFont(9.5, weight: .semibold)
                        .foregroundStyle(Ink.tertiary)
                        .frame(width: 18 * scale, height: 18 * scale)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(TeachWording.leaveOut)
                .accessibilityLabel(TeachWording.leaveOut)
            }
            if let words = text.text {
                Text(words)
                    .chatFont(13)
                    .foregroundStyle(text.use == .sameEachTime ? Ink.primary : Ink.tertiary)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(words)
                TeachUseSwitch(use: text.use, choose: choose)
            } else {
                Text(TeachWording.notKept)
                    .chatFont(12.5)
                    .foregroundStyle(Ink.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(TeachWording.asksForIt)
                    .chatFont(12, weight: .medium)
                    .foregroundStyle(Ink.secondary)
            }
        }
        .padding(11 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12 * scale).fill(Color.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 12 * scale).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// “Use this text each time” or “Ask me each time”, as the chat's mode switch looks.
struct TeachUseSwitch: View {
    let use: TaughtText.Use
    let choose: (TaughtText.Use) -> Void
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(spacing: 2 * scale) {
            ForEach(TaughtText.Use.allCases, id: \.self) { choice in
                let selected = choice == use
                Button { choose(choice) } label: {
                    Text(choice.title)
                        .chatFont(11.5, weight: selected ? .semibold : .medium)
                        .foregroundStyle(Color.white.opacity(selected ? 0.96 : 0.52))
                        .padding(.horizontal, 10 * scale)
                        .padding(.vertical, 4.5 * scale)
                        .background(Capsule().fill(Color.white.opacity(selected ? 0.16 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2.5 * scale)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .fixedSize()
    }
}

struct TeachFailedCard: View {
    @ObservedObject var app: AppState
    @ObservedObject var setup: SetupChecker
    @ObservedObject var teaching: TeachingCenter
    let reason: String
    @Environment(\.chatScale) private var scale

    var body: some View {
        TeachCardFrame(title: TeachWording.failedTitle, detail: TeachWording.failedDetail) {
            HStack(alignment: .top, spacing: 9 * scale) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .chatFont(12)
                    .foregroundStyle(Palette.danger)
                    .padding(.top, 1.5 * scale)
                    .accessibilityHidden(true)
                Text(reason)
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
            if teaching.escapeCancels { TeachNote(text: TeachWording.escapeAgain, symbol: "exclamationmark.triangle", isWarning: true) }
        } buttons: {
            Spacer(minLength: 0)
            Button(TeachWording.cancel) { teaching.cancel() }
                .buttonStyle(PillButtonStyle())
            if !setup.isReady {
                Button(TeachWording.setup) { app.showSetupWhileTeaching() }
                    .buttonStyle(PillButtonStyle())
            }
            Button(TeachWording.tryAgain) { teaching.write() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// The request as Claude wrote it, to change and save.
struct TeachRequestCard: View {
    @ObservedObject var app: AppState
    @ObservedObject var teaching: TeachingCenter
    @Environment(\.chatScale) private var scale
    @Environment(\.accent) private var accent
    @FocusState private var focus: Field?

    private enum Field { case name, request }
    static let requestHeight: CGFloat = 190
    private var isTooLong: Bool { TeachWording.isTooLong(teaching.request) }

    var body: some View {
        TeachCardFrame(title: TeachWording.requestTitle, detail: TeachWording.requestDetail) {
            VStack(alignment: .leading, spacing: 5 * scale) {
                label("Name")
                TextField("", text: $teaching.name, prompt: Text("What the menu shows").foregroundStyle(Ink.tertiary))
                    .textFieldStyle(.plain)
                    .chatFont(13.5)
                    .foregroundStyle(Ink.primary)
                    .focused($focus, equals: .name)
                    .padding(.horizontal, 11 * scale)
                    .padding(.vertical, 8 * scale)
                    .modifier(TeachFieldLook(hasFocus: focus == .name))
                    .accessibilityLabel("Name")
            }
            VStack(alignment: .leading, spacing: 5 * scale) {
                label("Request")
                TextEditor(text: $teaching.request)
                    .chatFont(13)
                    .lineSpacing(2 * scale)
                    .foregroundStyle(Ink.primary)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .request)
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 8 * scale)
                    .frame(height: Self.requestHeight * scale)
                    .modifier(TeachFieldLook(hasFocus: focus == .request))
                    .accessibilityLabel("Request")
            }
            if let problem = isTooLong ? TeachWording.tooLong : teaching.problem {
                TeachNote(text: problem, symbol: "exclamationmark.triangle", isWarning: true)
            }
            if teaching.escapeCancels { TeachNote(text: TeachWording.escapeAgain, symbol: "exclamationmark.triangle", isWarning: true) }
        } buttons: {
            if teaching.canWriteAgain {
                Button(TeachWording.tryAgain) { teaching.write() }
                    .buttonStyle(PillButtonStyle())
                    .help(TeachWording.tryAgainHelp)
            }
            Spacer(minLength: 0)
            Button(TeachWording.cancel) { teaching.cancel() }
                .buttonStyle(PillButtonStyle())
            Button(TeachWording.save) { app.saveTaughtRequest() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(teaching.request.trimmed.isEmpty || isTooLong)
        }
        .tint(accent.start)
        .onChange(of: teaching.request) { _, _ in teaching.problem = nil }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .chatFont(11.5, weight: .medium)
            .foregroundStyle(Ink.secondary)
            .accessibilityHidden(true)
    }
}

private struct TeachFieldLook: ViewModifier {
    let hasFocus: Bool
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10 * scale).fill(Ink.field))
            .overlay(RoundedRectangle(cornerRadius: 10 * scale)
                .strokeBorder(hasFocus ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.white.opacity(0.11)), lineWidth: hasFocus ? 1.5 : 1))
    }
}

// MARK: - In the empty chat

/// "Teach Wingsuit…", beside the saved requests or the examples. Unlike them it asks Claude nothing, and looks it.
struct TeachChip: View {
    let action: () -> Void
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6 * scale) {
                Image(systemName: TeachWording.symbol)
                    .chatFont(10.5, weight: .medium)
                    .foregroundStyle(accent.start)
                Text(TeachWording.title)
                    .chatFont(12.5)
                    .foregroundStyle(Color.white.opacity(hovering ? 0.98 : 0.72))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11 * scale)
            .padding(.vertical, 6.5 * scale)
            .background(Capsule(style: .circular).fill(Color.white.opacity(hovering ? 0.10 : 0)))
            .overlay(Capsule(style: .circular)
                .strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3.5 * scale, 3 * scale])))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(TeachWording.help)
    }
}
