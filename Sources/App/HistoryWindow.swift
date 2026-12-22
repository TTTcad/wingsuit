import AppKit
import SwiftUI

// The History window: the requests the user made, by day, and for each one what Wingsuit
// did and what Claude said, with buttons to do it again or save it. Like Settings, it
// looks like any other Mac window, light or dark as the Mac is.

final class HistoryWindow: NSWindow {
    /// Whether the window is on screen; dialogs opened from it leave the user there.
    static var isOpen: Bool {
        NSApp.windows.contains { $0 is HistoryWindow && $0.isVisible }
    }

    /// ⌘F: to the search field.
    var find: () -> Void = {}
    /// ⌘C with no text selected: the request that is selected.
    var copySelection: () -> Void = {}

    /// The app has no menu bar of its own, so the usual shortcuts are handled here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(SystemShortcut.relevantModifiers)
        if flags == .command {
            switch AppState.shortcutLetter(event) {
            case "w":
                performClose(nil)
                return true
            case "f":
                find()
                return true
            case "c":
                if NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self) { return true }
                copySelection()
                return true
            default:
                break
            }
        }
        if let action = EditShortcut.action(for: event), NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 860, height: 580)
    static let minimumSize = NSSize(width: 700, height: 420)

    private let app: AppState
    private let selection = HistorySelection()
    private(set) var window: HistoryWindow?

    init(app: AppState) {
        self.app = app
        super.init()
    }

    func show() {
        app.history.loadIfNeeded()
        app.history.refreshKeptCopies()
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible {
            fit(window)
            selection.selectNewest(in: app.history.entries)
        }
        // An idle chat in front of the window would only be in the way, as for Settings.
        app.makeWayForSettings()
        window.showWhereTheUserIs()
    }

    private func makeWindow() -> HistoryWindow {
        let window = HistoryWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                   backing: .buffered, defer: false)
        window.title = "Wingsuit History"
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumSize
        window.contentView = NSHostingView(rootView: HistoryView(app: app, history: app.history, selection: selection,
                                                                 close: { [weak window] in window?.performClose(nil) }))
        window.setContentSize(Self.size)
        window.delegate = self
        window.find = { [selection] in selection.focusSearch() }
        window.copySelection = { [app, selection] in
            if let entry = selection.entry(in: app.history.entries) { app.copyHistoryEntry(entry) }
        }
        window.center()
        return window
    }

    /// Small screens get a smaller window.
    private func fit(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        if frame != window.frame { window.setFrame(window.constrainFrameRect(frame, to: screen), display: false) }
    }

    func windowWillClose(_ notification: Notification) {
        // Back to the app the user was in before, once the window has gone.
        DispatchQueue.main.async {
            guard !NSApp.windows.contains(where: { $0.isKeyWindow && $0.isVisible }) else { return }
            ActiveApp.giveBack()
        }
    }
}

/// Which request is selected, and the search field, shared by the window and its contents.
@MainActor
final class HistorySelection: ObservableObject {
    @Published var id: UUID?
    weak var searchField: NSSearchField?

    func entry(in entries: [HistoryEntry]) -> HistoryEntry? {
        guard let id else { return nil }
        return entries.first { $0.id == id }
    }

    func selectNewest(in entries: [HistoryEntry]) {
        id = entries.first?.id
    }

    func focusSearch() {
        guard let searchField else { return }
        searchField.window?.makeFirstResponder(searchField)
    }
}

// MARK: - The window's contents

struct HistoryView: View {
    @ObservedObject var app: AppState
    @ObservedObject var history: RequestHistory
    @ObservedObject var selection: HistorySelection
    /// The time the days are counted from; fixed for snapshots.
    var now: Date?
    /// Closes the window: Claude works on the user's screen, not this window, once a request is done again.
    var close: () -> Void = {}
    @LocalState private var query = ""

    private var shown: [HistoryEntry] { HistoryLog.matching(query, in: history.entries) }
    private var selected: HistoryEntry? { selection.entry(in: shown) }

    var body: some View {
        Group {
            if history.entries.isEmpty {
                // Nothing to list: the whole window says why.
                nothingKept
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: 300)
                    Divider()
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: HistoryWindowController.minimumSize.width, minHeight: HistoryWindowController.minimumSize.height)
        .onChange(of: history.entries) { old, new in
            // A request that has just ended is shown, unless the user is reading another one or the
            // search hides it; a deleted one makes way for the next.
            let next = HistoryLog.selection(after: old, new, selected: selection.id, query: query)
            if selection.id != next { selection.id = next }
        }
        .onChange(of: query) { _, _ in
            if selection.entry(in: shown) == nil { selection.id = shown.first?.id }
        }
    }

    // MARK: The list

    private var sidebar: some View {
        VStack(spacing: 0) {
            HistorySearchField(text: $query, selection: selection)
                .frame(height: 28)
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)
            if !history.isOn, !history.entries.isEmpty {
                offBanner
            }
            if shown.isEmpty {
                listPlaceholder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection.id) {
                    ForEach(HistoryLog.days(shown, now: now ?? Date())) { day in
                        Section(day.title) {
                            ForEach(day.entries) { entry in
                                HistoryRow(entry: entry)
                                    .tag(entry.id)
                                    .contextMenu { menu(for: entry) }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .onDeleteCommand {
                    if let selected { app.deleteHistoryEntry(selected.id) }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Text(countText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Clear History…") { app.clearHistory() }
                    .controlSize(.small)
                    .disabled(history.entries.isEmpty || app.isBusy)
                    .help(app.isBusy ? "You can clear your history once Claude is done." : "Delete every request in your history")
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
        }
    }

    private var countText: String {
        let count = history.entries.count
        if !query.trimmed.isEmpty { return "\(shown.count) of \(count)" }
        return count == 1 ? "1 request" : "\(count) requests"
    }

    private var offBanner: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("History is off. These are from before.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Turn On") { app.setKeepsHistory(true) }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var listPlaceholder: some View {
        HistoryPlaceholder(symbol: "magnifyingglass", title: "No Results",
                           text: "Nothing in your history matches “\(query.trimmed)”.")
    }

    @ViewBuilder
    private var nothingKept: some View {
        if !history.isOn {
            HistoryPlaceholder(symbol: "clock.badge.xmark", title: "History Is Off",
                               text: "Turn it on to keep your requests here, with what Wingsuit did for each." + copyNote) {
                VStack(spacing: 8) {
                    Button("Turn On History") { app.setKeepsHistory(true) }
                    deleteCopyButton
                }
            }
        } else {
            HistoryPlaceholder(symbol: "clock.arrow.circlepath", title: "No Requests Yet",
                               text: "Requests you make show up here, with what Wingsuit did for each, so you can do one again." + copyNote) {
                deleteCopyButton
            }
        }
    }

    /// Only a copy of an earlier history file is left: it can be deleted here too.
    private var copyNote: String {
        history.hasKeptCopies ? " Wingsuit kept a copy of an earlier history file." : ""
    }

    @ViewBuilder
    private var deleteCopyButton: some View {
        if history.hasKeptCopies {
            Button("Delete the Copy…") { app.clearHistory() }
                .disabled(app.isBusy)
                .help(app.isBusy ? "You can delete it once Claude is done." : "Delete the copy of the earlier history file")
        }
    }

    @ViewBuilder
    private func menu(for entry: HistoryEntry) -> some View {
        Button("Do Again") { doAgain(entry) }
        // It asks in a dialog, which waits until Claude is done.
        Button("Save Request…") { save(entry) }
            .disabled(app.isBusy || !entry.canBeSaved)
        if !entry.canBeSaved {
            Text(entry.origin == .taught ? RedoWording.savedAlready : RedoWording.cantSaveShort)
        }
        Button("Copy") { app.copyHistoryEntry(entry) }
        Divider()
        Button("Delete") { app.deleteHistoryEntry(entry.id) }
    }

    private func doAgain(_ entry: HistoryEntry) {
        if app.doAgain(entry) { close() }
    }

    private func save(_ entry: HistoryEntry) {
        // It can show a dialog: after the click has been handled.
        DispatchQueue.main.async {
            app.saveHistoryEntry(entry)
        }
    }

    // MARK: The selected request

    @ViewBuilder
    private var detail: some View {
        if let selected {
            HistoryDetail(entry: selected, accent: app.accent, canSave: !app.isBusy,
                          redo: selected.redoPlan(selectionShortcut: app.selectionHotKey?.title),
                          doAgain: { doAgain(selected) },
                          save: { save(selected) },
                          copy: { app.copyHistoryEntry(selected) },
                          delete: { app.deleteHistoryEntry(selected.id) })
                .id(selected.id)
        } else if !shown.isEmpty {
            HistoryPlaceholder(symbol: "sidebar.left", title: "No Request Selected",
                               text: "Pick a request on the left to see what Wingsuit did.")
        } else {
            Color.clear
        }
    }
}

/// One request in the list.
struct HistoryRow: View {
    let entry: HistoryEntry
    /// Increased on the selected row of the active window, drawn in the accent colour: a coloured
    /// word would hardly show on it.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: entry.instant ? InstantWording.symbol : HistoryWording.modeSymbol(entry.mode))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 17)
                .help(entry.instant ? InstantWording.doneInstantly : HistoryWording.modeTitle(entry.mode))
            VStack(alignment: .leading, spacing: 3) {
                Text(ActionDescriber.preview(entry.text, limit: 160))
                    .font(.system(size: 13))
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(entry.date, style: .time)
                    if entry.origin == .taught {
                        Text("·")
                        Text(HistoryWording.taughtFact)
                    }
                    if !entry.outcome.isDone {
                        Text("·")
                        Text(entry.outcome.title)
                            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary)
                                             : AnyShapeStyle(OutcomeStyle(entry.outcome).color))
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// What the user added to a request while Claude was working on it, in order.
struct AdditionsList: View {
    let additions: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(HistoryWording.additionsTitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            ForEach(Array(additions.enumerated()), id: \.offset) { _, text in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "plus.bubble")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(text)
                        .font(.system(size: 14, weight: .medium))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// How an outcome looks.
struct OutcomeStyle {
    let symbol: String
    let color: Color

    init(_ outcome: RequestOutcome) {
        switch outcome {
        case .done: (symbol, color) = ("checkmark.circle.fill", Self.green)
        case .stopped: (symbol, color) = ("stop.circle.fill", .secondary)
        case .didNotFinish: (symbol, color) = ("exclamationmark.circle.fill", Self.orange)
        case .failed: (symbol, color) = ("xmark.octagon.fill", Self.red)
        }
    }

    // The system colours read well on a dark window. On a light one, as small text, they don't: these
    // darker ones are at least 4.5 : 1 on white, on a selected row's grey and on the badge's tint.
    static let lightGreen = NSColor(srgbRed: 0, green: 105 / 255, blue: 45 / 255, alpha: 1)
    static let lightOrange = NSColor(srgbRed: 165 / 255, green: 50 / 255, blue: 0, alpha: 1)
    static let lightRed = NSColor(srgbRed: 180 / 255, green: 25 / 255, blue: 25 / 255, alpha: 1)
    static let green = adaptive(light: lightGreen, dark: .systemGreen)
    static let orange = adaptive(light: lightOrange, dark: .systemOrange)
    static let red = adaptive(light: lightRed, dark: .systemRed)

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

/// Everything about one request.
struct HistoryDetail: View {
    let entry: HistoryEntry
    let accent: AccentColor
    /// Saving asks in a dialog, which waits until Claude is done.
    var canSave = true
    /// What Do Again comes to: sending it again, or the chat, to attach or select again what went with it.
    var redo: RedoPlan = .send
    let doAgain: () -> Void
    let save: () -> Void
    let copy: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if let reason = entry.outcome.reason {
                        reasonNote(reason)
                    }
                    actions
                    if !entry.reply.isEmpty {
                        reply
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(spacing: 8) {
                Button(action: doAgain) {
                    Label("Do Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .tint(accent.end)
                .help(RedoWording.doAgainHelp(redo))
                Button("Save Request…", action: save)
                    .disabled(!canSave || !redo.canBeSaved)
                    .help(!redo.canBeSaved ? RedoWording.whyNotSaved(redo)
                          : canSave ? "Keep it in your saved requests, to run with one click"
                          : "You can save it once Claude is done.")
                Button("Copy", action: copy)
                    .help(entry.instant ? "Copy the request and what Wingsuit did" : "Copy the request, what Wingsuit did and Claude’s reply")
                Spacer(minLength: 12)
                Button(role: .destructive, action: delete) {
                    Label("Delete", systemImage: "trash")
                }
                .help("Delete this request from your history")
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.text)
                .font(.system(size: 17, weight: .semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !entry.additions.isEmpty { AdditionsList(additions: entry.additions) }
            FlowLayout(spacing: 6) {
                fact(HistoryWording.modeTitle(entry.mode), symbol: HistoryWording.modeSymbol(entry.mode))
                fact(AppState.historyDate(entry.date), symbol: "calendar")
                if entry.spoken {
                    fact(HistoryWording.spokenFact, symbol: "mic")
                }
                if entry.origin == .taught {
                    fact(HistoryWording.taughtFact, symbol: TeachWording.symbol)
                }
                if let attached = HistoryWording.attachmentsFact(entry.attachments) {
                    fact(attached, symbol: "paperclip")
                }
                if !entry.model.isEmpty {
                    fact(entry.model, symbol: "sparkle")
                }
                outcomeBadge
            }
            // Why Save Request… is off, and what Do Again does instead.
            if let note = RedoWording.historyNote(redo) {
                Label {
                    Text(note)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func fact(_ text: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
            Text(text)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private var outcomeBadge: some View {
        let style = OutcomeStyle(entry.outcome), isInstant = entry.instant && entry.outcome.isDone
        return HStack(spacing: 4) {
            Image(systemName: isInstant ? InstantWording.symbol : style.symbol)
                .font(.system(size: 10.5))
            Text(isInstant ? InstantWording.doneInstantly : entry.outcome.title)
                .fontWeight(.medium)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(style.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(style.color.opacity(0.13)))
    }

    private func reasonNote(_ reason: String) -> some View {
        let style = OutcomeStyle(entry.outcome)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: style.symbol)
                .foregroundStyle(style.color)
            Text(reason)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(style.color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(style.color.opacity(0.25), lineWidth: 1))
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("What Wingsuit did")
            if entry.actions.isEmpty {
                Text(!entry.outcome.isDone ? "Nothing on screen." : "Nothing on screen: \(entry.instant ? "Wingsuit" : "Claude") only answered.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entry.actions.enumerated()), id: \.offset) { index, action in
                        if index > 0 { Divider().padding(.leading, 36) }
                        actionRow(action)
                    }
                    if entry.moreActions > 0 {
                        Divider().padding(.leading, 36)
                        Text("and \(entry.moreActions) more")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 36)
                            .padding(.vertical, 7)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
    }

    private func actionRow(_ action: HistoryAction) -> some View {
        HStack(spacing: 8) {
            Image(systemName: action.symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(action.text)
                .font(.system(size: 12.5))
                .foregroundStyle(action.state == .notDone ? .secondary : .primary)
                .lineLimit(2)
            Spacer(minLength: 8)
            switch action.state {
            case .done:
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.green)
                    .accessibilityLabel("Done")
            case .failed:
                Text("didn’t work")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
            case .notDone:
                Text("not done")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 7)
    }

    private var reply: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(entry.instant ? "Answer" : "Claude’s reply")
            HStack(alignment: .top, spacing: 10) {
                if entry.instant {
                    Image(systemName: InstantWording.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent.gradient)
                        .frame(width: 14, height: 17)
                        .accessibilityHidden(true)
                } else {
                    LogoMark()
                        .fill(accent.gradient)
                        .frame(width: 14, height: 14)
                        .padding(.top, 1.5)
                        .accessibilityHidden(true)
                }
                Text(entry.reply)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// A symbol, a title and a line or two, in the middle of an empty area.
struct HistoryPlaceholder<Extra: View>: View {
    let symbol: String
    let title: String
    let text: String
    let extra: Extra

    init(symbol: String, title: String, text: String, @ViewBuilder extra: () -> Extra) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.extra = extra()
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            extra
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: 300)
    }
}

extension HistoryPlaceholder where Extra == EmptyView {
    init(symbol: String, title: String, text: String) {
        self.init(symbol: symbol, title: title, text: text) { EmptyView() }
    }
}

/// The Mac's own search field.
struct HistorySearchField: NSViewRepresentable {
    @Binding var text: String
    let selection: HistorySelection

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        selection.searchField = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func changed(_ sender: NSSearchField) {
            if text.wrappedValue != sender.stringValue { text.wrappedValue = sender.stringValue }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            if text.wrappedValue != field.stringValue { text.wrappedValue = field.stringValue }
        }
    }
}
