import SwiftUI

// What the user sees of the folders Claude can work in: the line in the chat about a change, with Undo; the
// button to choose a folder; every file a question is about; and the section of Settings.

// MARK: - In the chat

private struct FileRowActionsKey: EnvironmentKey {
    static let defaultValue: FileRowActions? = nil
}

/// What the buttons in rows about files do.
struct FileRowActions {
    /// Claude is working: nothing can be undone or chosen under its hands.
    var isBusy = false
    let undo: (_ change: UUID) -> Void
    let chooseFolder: (_ rowID: UUID) -> Void
}

extension EnvironmentValues {
    var fileRowActions: FileRowActions? {
        get { self[FileRowActionsKey.self] }
        set { self[FileRowActionsKey.self] = newValue }
    }
}

/// “Moved 34 files into 5 folders  Undo”. In the place of the row that said it was being done.
struct FileChangeRow: View {
    let change: FileChangeLine
    @Environment(\.fileRowActions) private var actions
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @LocalState private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9 * scale) {
            Image(systemName: change.state == .undone ? "arrow.uturn.backward" : "folder")
                .chatFont(10.5, weight: .medium)
                .foregroundStyle(Ink.secondary)
                .frame(width: 22 * scale)
            Text(change.text)
                .chatFont(12.5)
                .foregroundStyle(change.state == .undone ? Ink.tertiary : Ink.secondary)
                .strikethrough(change.state == .undone, color: Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            switch change.state {
            case .undone:
                label(FileWording.undone)
            case .partlyUndone:
                label(FileWording.partlyUndone)
            case .undoing:
                label("Undoing…")
            case .made, .canUndo:
                Image(systemName: "checkmark")
                    .chatFont(8.5, weight: .bold)
                    .foregroundStyle(Palette.success.opacity(0.85))
                    // Small as it is, it would hang a little low beside the words.
                    .offset(y: -1.5 * scale)
                    .accessibilityLabel("Done")
            }
            if change.canUndo, let actions, !actions.isBusy {
                Button { actions.undo(change.id) } label: {
                    Text("Undo")
                        .chatFont(12.5, weight: .semibold)
                        .foregroundStyle(accent.start)
                        .brightness(isHovering ? 0.15 : 0)
                        .underline(isHovering)
                        .fixedSize()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .help(change.state == .canUndo ? "Put everything back where it was" : "Put back the rest, too")
                .accessibilityLabel("Undo: \(change.text)")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1 * scale)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .chatFont(11.5)
            .foregroundStyle(Ink.tertiary)
            .fixedSize()
    }
}

/// Under a reply in which Claude asks for a folder.
struct ChooseFolderRow: View {
    let rowID: UUID
    /// What the folder is called, if Claude can work in it by now.
    var chosen: String?
    @Environment(\.fileRowActions) private var actions
    @Environment(\.chatScale) private var scale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10 * scale) {
            Button { actions?.chooseFolder(rowID) } label: {
                HStack(spacing: 6 * scale) {
                    Image(systemName: chosen == nil ? "folder.badge.plus" : "folder").chatFont(11.5, weight: .semibold)
                    Text(chosen == nil ? Wording.chooseFolder : Wording.goAhead)
                }
            }
            .buttonStyle(PillButtonStyle(kind: .primary))
            .disabled(actions?.isBusy == true)
            .help(chosen == nil ? "Pick the folder Claude may work in. You can take it off again in Settings, under Privacy." : "Have Claude go on with what you asked for")
            if let chosen {
                Text("Claude can work in \(FileWording.quoted(chosen)) now.")
                    .chatFont(12.5)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        // In line with the words above it.
        .padding(.leading, 31 * scale)
        .padding(.top, 1 * scale)
    }
}

/// Under the question about a change to files: what it is for, and every file, once the user wants to see them.
struct FilePreviewList: View {
    let files: FilePreview
    @LocalState private var isOpen: Bool
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale

    init(files: FilePreview, isOpen: Bool = FilePreviewList.startsOpen) {
        self.files = files
        _isOpen = LocalState(wrappedValue: isOpen)
    }

    /// For the snapshots: as if Show had been clicked.
    static var startsOpen = false
    /// At the Standard chat size. What doesn't fit scrolls, and fades out at the edge where there is more.
    static let mostHeight: CGFloat = 170
    private static let fade: CGFloat = 22
    /// How tall the whole list is, for the fade.
    @LocalState private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 7 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 10 * scale) {
                if !files.summary.isEmpty {
                    Text(files.summary)
                        .chatFont(12.5)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { isOpen.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4 * scale) {
                        Text(isOpen ? "Hide" : "Show")
                            .chatFont(12.5, weight: .semibold)
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                            .chatFont(8.5, weight: .bold)
                    }
                    .foregroundStyle(Color.white.opacity(0.88))
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Hide the list" : "Show everything this is about")
                .accessibilityLabel(isOpen ? "Hide the list" : "Show the list")
            }
            if isOpen { list }
        }
        .padding(.top, 2 * scale)
    }

    private var list: some View {
        let most = Self.mostHeight * scale
        let scrolls = contentHeight > most
        return UpToHeight(most: most) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 9 * scale) {
                    ForEach(Array(files.groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 3 * scale) {
                            HStack(spacing: 6 * scale) {
                                Image(systemName: group.symbol)
                                    .chatFont(10, weight: .semibold)
                                    .foregroundStyle(accent.start)
                                    .frame(width: 15 * scale)
                                Text(group.title)
                                    .chatFont(12, weight: .semibold)
                                    .foregroundStyle(Ink.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if group.areFiles, group.lines.count > 1 {
                                    Text("\(group.lines.count)")
                                        .chatFont(11)
                                        .foregroundStyle(Ink.tertiary)
                                }
                            }
                            ForEach(Array(group.lines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .chatFont(12)
                                    .foregroundStyle(Ink.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.leading, 21 * scale)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10 * scale)
                .background(
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in contentHeight = height }
                    }
                )
                // So that the last line can be scrolled clear of the fade.
                .padding(.bottom, scrolls ? Self.fade * scale * 0.6 : 0)
            }
        }
        // macOS hides the scroll bar until somebody scrolls: without this, nothing would say that there is more to see
        // before allowing it.
        .mask(
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(scrolls ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fade * scale)
            }
        )
        .background(RoundedRectangle(cornerRadius: 10 * scale).fill(Color.black.opacity(0.22)))
    }
}

/// As tall as what is in it, names on two lines and all, up to a limit. That is known as the chat is laid out, rather than
/// measured afterwards, so the chat makes room for it in one step.
private struct UpToHeight: Layout {
    let most: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? whole.width, height: min(whole.height, most))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Settings

/// The folders Claude can work in: choose one, take one off.
struct FolderSettingsSection: View {
    @ObservedObject var folders: WorkFolders

    static let header = "Folders Claude can work in"

    var body: some View {
        Section {
            if folders.folders.isEmpty {
                Text("None yet. Choose one, and tidying it takes Claude seconds instead of lots of clicks.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(folders.folders) { folder in
                row(folder)
            }
            if let problem = folders.problem {
                Text(problem)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                ForEach(folders.suggestions, id: \.self) { name in
                    Button { folders.addSuggestion(name) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            Text(name)
                        }
                    }
                    .help("Let Claude work in your \(name) folder")
                    .accessibilityLabel("Add \(name)")
                }
                Spacer()
                Button(Wording.chooseFolder) { folders.choose() }
            }
        } header: {
            Text(Self.header)
        } footer: {
            Text("Claude can look through these folders, read files in them, and move, rename, copy and make files there. Nothing is overwritten or deleted for good: what Claude removes goes to the Trash, and you can undo its changes in the chat. The names of files, and what is in those it reads, go to Claude, as your screen does.")
                .settingsFootnote()
        }
        .task { await folders.refreshForSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // One may have been moved in the Finder meanwhile, or allowed in System Settings.
            Task { await folders.refreshForSettings() }
        }
    }

    private func row(_ folder: WorkFolders.Folder) -> some View {
        HStack(spacing: 10) {
            Image(systemName: folder.state == .missing ? "questionmark.folder" : "folder.fill")
                .font(.system(size: 15))
                .foregroundStyle(folder.state == .missing ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.label)
                    .foregroundStyle(folder.state == .missing ? .secondary : .primary)
                Text(detail(folder))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if folder.state == .denied {
                Button(Wording.openSystemSettings) { folders.hooks.openPrivacySettings() }
                    .controlSize(.small)
            }
            Button { folders.remove(folder.id) } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Take \(folder.label) off the list. The folder itself stays as it is.")
            .accessibilityLabel("Remove \(folder.label)")
        }
    }

    private func detail(_ folder: WorkFolders.Folder) -> String {
        switch folder.state {
        case .ready: return folders.shownPath(folder)
        case .missing: return "\(folders.shownPath(folder)) can’t be found. It may have been deleted, or its disk isn’t connected."
        case .denied: return "macOS doesn’t let Wingsuit in here. Turn it on for Wingsuit under Files & Folders."
        }
    }
}
