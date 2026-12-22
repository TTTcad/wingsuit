import AppKit
import SwiftUI
import UniformTypeIdentifiers

// What the user sees of memory and off-limits apps: a quiet line in the chat when
// Claude saves something, and two sections of Settings.

// MARK: - The line in the chat

private struct OpenMemorySettingsKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// Opens Settings at Memory.
    var openMemorySettings: () -> Void {
        get { self[OpenMemorySettingsKey.self] }
        set { self[OpenMemorySettingsKey.self] = newValue }
    }
}

/// "Saved to memory", quietly. Clicking it shows what Claude remembers, in Settings.
/// Drawn at the chat size chosen in Settings, like every row of the chat.
struct MemoryLine: View {
    let text: String
    @Environment(\.openMemorySettings) private var openMemorySettings
    @Environment(\.chatScale) private var scale
    @LocalState private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: openMemorySettings) {
                HStack(spacing: 9 * scale) {
                    Image(systemName: "brain")
                        .chatFont(10.5, weight: .medium)
                        .frame(width: 22 * scale, height: 20 * scale)
                    Text(text)
                        .chatFont(12.5)
                    Image(systemName: "chevron.right")
                        .chatFont(8, weight: .semibold)
                        .opacity(isHovering ? 1 : 0.55)
                }
                .foregroundStyle(isHovering ? Ink.secondary : Ink.tertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help("See and change what Claude remembers, in Settings")
            .accessibilityLabel(text)
            .accessibilityHint("Opens Memory in Settings")
            Spacer(minLength: 0)
        }
        .padding(.vertical, -2 * scale)
    }
}

// MARK: - Settings: Memory

/// "Let Claude remember things about you", and everything remembered: see it, change it, delete it, add to it.
struct MemorySettingsSection: View {
    @ObservedObject var memory: MemoryStore
    let actions: SettingsActions
    @LocalState private var newText = ""
    @LocalState private var problem: String?
    @LocalState private var search = ""
    @LocalState private var showsAll = false

    /// Settings scrolls here when the line in the chat is clicked.
    static let anchor = "memory"
    /// What the section holds. Not “Memory” again: the window's title and the tab say that just above.
    static let header = "What Claude remembers"

    var body: some View {
        let listing = MemoryListing(items: memory.items, search: search, showsAll: showsAll)
        Section {
            Toggle("Let Claude remember things about you", isOn: Binding(get: { memory.isOn }, set: { memory.setOn($0) }))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    TextField("New memory", text: Binding(get: { newText }, set: {
                        newText = String($0.prefix(MemoryBook.maximumLength))
                        problem = nil
                    }), prompt: Text("Something Claude should always know, like “I use Chrome”"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(newText.trimmed.isEmpty)
                }
                if let problem {
                    Text(problem)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                }
            }

            if listing.showsSearch {
                TextField("Search", text: $search, prompt: Text("Search what Claude remembers"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }

            if let fileNote {
                Label {
                    Text(fileNote)
                        .font(.system(size: 11.5))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                .foregroundStyle(.secondary)
            }

            if memory.items.isEmpty {
                Text(memory.isUnavailable ? "Nothing can be shown until Wingsuit can open the file."
                     : memory.isOn ? "Nothing yet. Claude saves things here as you work together, and you can add your own."
                     : "Nothing is remembered.")
                    .foregroundStyle(.secondary)
            } else if let nothingMatches = listing.nothingMatches {
                Text(nothingMatches)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(listing.rows) { item in
                    MemoryRow(item: item, memory: memory, actions: actions)
                }
                if let showAll = listing.showAllTitle {
                    Button(showAll) { showsAll = true }
                        .buttonStyle(.link)
                }
            }

            if memory.hasAnythingToForget {
                HStack {
                    Text(countText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Forget Everything…", role: .destructive, action: confirmForgetEverything)
                }
            }
        } header: {
            Text(Self.header)
        } footer: {
            Text(memory.isOn
                 ? "Claude saves useful things about you as you work together, such as the apps you use, and uses them in every request. What you add is kept until you delete it."
                 : "Claude doesn’t remember anything new, and nothing here is shared with Claude. You can still see, change and delete it.")
                .memoryFootnote()
        }
        .id(Self.anchor)
        // A file that couldn't be opened may open now.
        .onAppear { memory.reloadIfUnavailable() }
        // With few enough left that the search field goes, so does what was typed in it,
        // and the list starts short again should it grow.
        .onChange(of: listing.showsSearch) { _, shows in
            if !shows {
                search = ""
                showsAll = false
            }
        }
    }

    /// What happened to memory.json, while it matters: it can't be opened, or copies of earlier files are kept.
    private var fileNote: String? {
        if memory.isUnavailable {
            return "Wingsuit can’t open your memory file right now, so Claude doesn’t get or save memories. "
                + "Its permissions may have changed. Wingsuit tries again with each request."
        }
        if memory.keptCopies.contains(.unreadable) {
            return "Wingsuit couldn’t read all of an earlier memory file, so it kept a copy in its folder in Application Support. "
                + "Forget Everything deletes the copy too."
        }
        if memory.keptCopies.contains(.newerVersion) {
            return "A newer version of Wingsuit wrote your memory file, so this one kept a copy of it before changing it. "
                + "Forget Everything deletes the copy too."
        }
        return nil
    }

    private var countText: String {
        let count = memory.items.count
        // What is in the file isn't known, as the note above says, or only a copy of an earlier file is left to forget.
        if memory.isUnavailable { return "" }
        if count == 0 { return "A copy of an earlier file is kept" }
        let things = count == 1 ? "1 memory" : "\(count) memories"
        return count >= MemoryBook.maximumItems - 10 ? "\(things) of \(MemoryBook.maximumItems)" : things
    }

    private func add() {
        let text = newText
        guard !text.trimmed.isEmpty else { return }
        if let reason = memory.add(text) {
            problem = reason
        } else {
            newText = ""
            problem = nil
        }
    }

    private func confirmForgetEverything() {
        Self.forgetEverything(memory, actions)
    }

    /// "Forget Everything…": asks first.
    static func forgetEverything(_ memory: MemoryStore, _ actions: SettingsActions) {
        let unavailable = memory.isUnavailable
        let confirm = actions.confirmForgetEverything ?? { count, answer in
            MemoryDialogs.confirmForgetEverything(count, fileUnavailable: unavailable, answer)
        }
        confirm(memory.items.count) { confirmed in
            if confirmed { memory.forgetEverything() }
        }
    }

    /// The trash button beside one memory: asks first, as “Forget Everything…” does, since it can't
    /// be undone. Then deletes that one, by its id: should Claude have reworded it while the question
    /// was up, it is still the one the user picked; should it be gone already, nothing happens.
    static func delete(_ item: MemoryItem, _ memory: MemoryStore, _ actions: SettingsActions) {
        let confirm = actions.confirmDeleteMemory ?? MemoryDialogs.confirmDelete
        let id = item.id
        confirm(item.text) { confirmed in
            if confirmed { memory.delete(id: id) }
        }
    }
}

/// One thing remembered. It can be changed where it is, or deleted.
struct MemoryRow: View {
    let item: MemoryItem
    let memory: MemoryStore
    let actions: SettingsActions
    @LocalState private var isEditing = false
    @LocalState private var draft = ""
    @LocalState private var problem: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if isEditing {
                    TextField("Memory", text: Binding(get: { draft }, set: {
                        draft = String($0.prefix(MemoryBook.maximumLength))
                        problem = nil
                    }), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .focused($isFocused)
                    .onSubmit(save)
                    .onExitCommand(perform: cancel)
                    if let problem {
                        Text(problem)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                    }
                } else {
                    Text(item.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .onTapGesture(count: 2, perform: edit)
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if isEditing {
                HStack(spacing: 6) {
                    Button("Cancel", action: cancel)
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(draft.trimmed.isEmpty)
                }
                .controlSize(.small)
            } else {
                // VoiceOver lists buttons on their own, so each says which memory it is for.
                HStack(spacing: 10) {
                    Button(action: edit) {
                        Image(systemName: "pencil")
                    }
                    .help(MemoryRowWording.editHelp)
                    .accessibilityLabel(MemoryRowWording.editLabel(item.text))
                    Button { MemorySettingsSection.delete(item, memory, actions) } label: {
                        Image(systemName: "trash")
                    }
                    .help(MemoryRowWording.deleteHelp)
                    .accessibilityLabel(MemoryRowWording.deleteLabel(item.text))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        let who = item.source == .user ? "Added by you" : "Saved by Claude"
        return "\(who) · \(item.updated.formatted(date: .abbreviated, time: .omitted))"
    }

    private func edit() {
        draft = item.text
        problem = nil
        isEditing = true
        DispatchQueue.main.async { isFocused = true }
    }

    private func save() {
        guard isEditing else { return }
        if draft.trimmed == item.text {
            isEditing = false
            return
        }
        if let reason = memory.edit(id: item.id, text: draft) {
            problem = reason
        } else {
            isEditing = false
        }
    }

    private func cancel() {
        isEditing = false
        problem = nil
    }
}

/// The questions before what is remembered is deleted.
@MainActor
enum MemoryDialogs {
    /// `fileUnavailable`: memory.json can't be opened right now, so what is in it isn't known.
    static func confirmForgetEverything(_ count: Int, fileUnavailable: Bool = false, _ answer: @escaping (Bool) -> Void) {
        // The self-test and the snapshots never show a dialog.
        guard !SafeMode.isOn, AppPaths.testRoot == nil else { return answer(false) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Forget everything Claude remembers?"
        alert.informativeText = fileUnavailable
            ? "This deletes your memory file, which Wingsuit can’t open right now, and any copy it kept of an earlier one. It can’t be undone."
            : count == 0
            ? "This deletes the copy Wingsuit kept of an earlier memory file. It can’t be undone."
            : count == 1
            ? "This deletes the one thing Claude remembers about you. It can’t be undone."
            : "This deletes all \(count) things Claude remembers about you, including what you added. It can’t be undone."
        alert.addButton(withTitle: "Forget Everything").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        ask(alert, answer)
    }

    /// Before one memory is deleted, with as much of it as fits, so it is clear which one.
    static func confirmDelete(_ text: String, _ answer: @escaping (Bool) -> Void) {
        // The self-test and the snapshots never show a dialog.
        guard !SafeMode.isOn, AppPaths.testRoot == nil else { return answer(false) }
        ask(deleteAlert(text), answer)
    }

    /// The question before one memory is deleted, as the snapshots draw it too.
    static func deleteAlert(_ text: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = MemoryRowWording.deleteQuestion
        alert.informativeText = MemoryRowWording.deleteDetail(text)
        alert.addButton(withTitle: MemoryRowWording.deleteButton).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// Over Settings when it is open, as a sheet; otherwise on its own.
    private static func ask(_ alert: NSAlert, _ answer: @escaping (Bool) -> Void) {
        if let window = NSApp.windows.first(where: { $0 is SettingsWindow && $0.isVisible }) {
            alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
        } else {
            answer(alert.askWhereTheUserIs() == .alertFirstButtonReturn)
        }
    }
}

// MARK: - Settings: Off-limits apps

/// Apps Wingsuit never looks at or touches, with a menu to add more.
struct OffLimitsSettingsSection: View {
    @ObservedObject var offLimits: OffLimitsApps

    var body: some View {
        Section {
            if offLimits.bundleIDs.isEmpty {
                Text("None yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(offLimits.apps) { app in
                HStack(spacing: 10) {
                    AppIconView(bundleID: app.bundleID, size: 20)
                    Text(app.name)
                    Spacer()
                    Button { offLimits.remove(app.bundleID) } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove \(app.name)")
                    .accessibilityLabel("Remove \(app.name)")
                }
            }
            HStack {
                Spacer()
                Menu("Add App") {
                    ForEach(offLimits.running) { app in
                        Button { offLimits.add(app) } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                Image(nsImage: AppIconView.image(for: app.bundleID, size: 16))
                            }
                        }
                    }
                    if !offLimits.running.isEmpty { Divider() }
                    Button("Choose…") { offLimits.choose() }
                }
                .fixedSize()
                .help("Add an app that is open, or choose one from your Applications folder")
            }
        } header: {
            Text("Off-limits apps")
        } footer: {
            // Selected text, as well as pictures: the selection reader refuses these apps too.
            // Some ways of bringing one forward can't be seen coming, such as Spotlight or a link: then it is hidden again.
            Text("Wingsuit never looks at or touches these apps: their windows and menu bar icons are left out of what Claude sees, text you select in them is never read, and Claude can’t click, type in or open them. If something Claude does brings one to the front anyway, Wingsuit hides it again and tells Claude to leave it alone. Wingsuit’s own windows, such as this one, are always hidden from Claude too.")
                .memoryFootnote()
        }
        .onAppear { offLimits.startWatchingRunningApps() }
        .onDisappear { offLimits.stopWatchingRunningApps() }
    }
}

/// An app's icon, or a plain one for an app that can't be found.
struct AppIconView: View {
    let bundleID: String
    let size: CGFloat

    var body: some View {
        Image(nsImage: Self.image(for: bundleID, size: size))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    static func image(for bundleID: String, size: CGFloat) -> NSImage {
        let icon = AppLookup.current.icon(bundleID) ?? NSWorkspace.shared.icon(for: .applicationBundle)
        let sized = (icon.copy() as? NSImage) ?? icon
        sized.size = NSSize(width: size, height: size)
        return sized
    }
}

private extension View {
    func memoryFootnote() -> some View {
        font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
