import AppKit

/// The dialogs of the history and saved requests, and the clipboard: what `HistoryUI` stands for
/// in the app itself. The self-test never shows them.
@MainActor
enum HistoryDialogs {
    static func live(app: AppState, openHistory: @escaping () -> Void, openSettings: @escaping () -> Void) -> HistoryUI {
        HistoryUI(
            openHistory: openHistory,
            editSavedRequest: { [weak app] draft in
                guard let app else { return nil }
                return withDialog(app) { editSavedRequest(draft) }
            },
            askToTurnOffHistory: { [weak app] count in
                guard let app else { return .cancel }
                return withDialog(app) { askToTurnOffHistory(count) }
            },
            confirmClearHistory: { [weak app] count in
                guard let app else { return false }
                let alsoCopies = app.history.hasKeptCopies
                return withDialog(app) { confirmClearHistory(count, alsoCopies: alsoCopies) }
            },
            inform: { [weak app] title, message in
                guard let app else { return }
                withDialog(app) {
                    let alert = NSAlert()
                    alert.messageText = title
                    alert.informativeText = message
                    alert.addButton(withTitle: "OK")
                    alert.askWhereTheUserIs()
                }
            },
            copy: { text in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            },
            openNotificationSettings: {
                for address in ["x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(AppDelegate.bundleIdentifier)",
                                "x-apple.systempreferences:com.apple.preference.notifications"] {
                    if let url = URL(string: address), NSWorkspace.shared.open(url) { return }
                }
            },
            openSettings: openSettings
        )
    }

    /// ⌘X, ⌘C, ⌘V, ⌘A, ⌘Z and ⇧⌘Z in a dialog's text fields, such as the saved request's name.
    /// The app has no Edit menu, which would otherwise give them. Returns true if the key was used up.
    static func performEditShortcut(_ event: NSEvent, in dialog: NSWindow) -> Bool {
        // An input method is in the middle of putting a character together: every key is meant for it.
        if (dialog.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        guard let action = EditShortcut.action(for: event) else { return false }
        return dialog.firstResponder?.tryToPerform(action, with: nil) ?? false
    }

    /// Shows a dialog. Afterwards the user is back where they were: in the app they were
    /// using, or in one of Wingsuit's windows, and the chat has the keyboard if it had it.
    private static func withDialog<Answer>(_ app: AppState, _ body: () -> Answer) -> Answer {
        let chatHadKeyboard = app.panel?.isKey == true
        NSApp.activate(ignoringOtherApps: true)
        defer {
            if !SettingsWindow.isOpen, !HistoryWindow.isOpen { ActiveApp.giveBack() }
            if chatHadKeyboard {
                Task {
                    await snooze(0.2)    // by then the other app is active
                    app.showPanel(focus: true)
                }
            }
        }
        return body()
    }

    // MARK: Saved requests

    static func editSavedRequest(_ draft: SavedRequestDraft) -> SavedRequestDraft? {
        var draft = draft
        var problem: String?
        // Asked again, with what was typed still there, until there are words to save.
        while true {
            let (alert, form, confirm) = makeSavedRequestAlert(draft, problem: problem)
            guard alert.askWhereTheUserIs() == .alertFirstButtonReturn else { return nil }

            draft = form.result(from: draft)
            if SavedRequest.cleanText(draft.text).isEmpty {
                problem = "Type what Claude should do, then click \(confirm)."
                continue
            }
            return draft
        }
    }

    /// The dialog, ready to show. Also drawn for snapshots.
    static func makeSavedRequestAlert(_ draft: SavedRequestDraft, problem: String? = nil) -> (NSAlert, SavedRequestForm, String) {
        let alert = NSAlert()
        let confirm: String
        switch draft.purpose {
        case .save:
            alert.messageText = "Save this request"
            alert.informativeText = "Run it again with one click, from Wingsuit in the menu bar or from the empty chat."
            confirm = "Save"
        case .edit:
            alert.messageText = "Edit saved request"
            alert.informativeText = "The name is what you see in the menu and the chat. The request is what Claude is asked."
            confirm = "Save"
        case .add:
            alert.messageText = "New saved request"
            alert.informativeText = "Run it with one click, from Wingsuit in the menu bar or from the empty chat."
            confirm = "Add"
        }
        if let problem { alert.informativeText = problem }
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Cancel")

        let form = SavedRequestForm(draft: draft)
        alert.accessoryView = form.view
        alert.window.initialFirstResponder = draft.purpose == .add ? form.textField : form.nameField
        return (alert, form, confirm)
    }

    // MARK: History

    static func askToTurnOffHistory(_ count: Int) -> HistoryTurnOffChoice {
        switch makeTurnOffHistoryAlert(count).askWhereTheUserIs() {
        case .alertFirstButtonReturn: return .keepHistory
        case .alertSecondButtonReturn: return .deleteHistory
        default: return .cancel
        }
    }

    /// The question, ready to ask: its buttons in the order `askToTurnOffHistory` reads the answer in.
    static func makeTurnOffHistoryAlert(_ count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Turn off history?"
        // Both buttons do what the title says, and then say what becomes of what is kept. The first,
        // which Return presses, keeps it.
        alert.informativeText = "Wingsuit will stop keeping your requests. Do you want to keep the "
            + (count == 1 ? "request" : "\(count) requests") + " it has kept, or delete "
            + (count == 1 ? "it" : "them") + "?"
        alert.addButton(withTitle: "Turn Off and Keep")
        let delete = alert.addButton(withTitle: "Turn Off and Delete")
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func confirmClearHistory(_ count: Int, alsoCopies: Bool = false) -> Bool {
        makeClearHistoryAlert(count, alsoCopies: alsoCopies).askWhereTheUserIs() == .alertFirstButtonReturn
    }

    /// The question before the history is cleared. `alsoCopies`: copies of earlier history files are kept
    /// too (see `KeptCopies`), which go with it.
    static func makeClearHistoryAlert(_ count: Int, alsoCopies: Bool) -> NSAlert {
        let alert = NSAlert()
        let copy = "the copy Wingsuit kept of an earlier history file"
        if count == 0 {
            // Only the copy is left.
            alert.messageText = "Delete the copy of your earlier history?"
            alert.informativeText = "This deletes \(copy). It can’t be undone. Your saved requests stay."
        } else {
            alert.messageText = "Clear your history?"
            alert.informativeText = "This deletes " + (count == 1 ? "the request" : "all \(count) requests")
                + " in your history" + (alsoCopies ? ", and \(copy)" : "") + ". Your saved requests stay."
        }
        let clear = alert.addButton(withTitle: count == 0 ? "Delete" : "Clear History")
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}

/// The usual editing shortcuts, for windows of an app without menus of its own.
@MainActor
enum EditShortcut {
    /// The action a key press stands for, such as `paste:` for ⌘V. Nil for any other key.
    static func action(for event: NSEvent) -> Selector? {
        let flags = event.modifierFlags.intersection(SystemShortcut.relevantModifiers)
        guard flags == .command || flags == [.command, .shift] else { return nil }
        switch (AppState.shortcutLetter(event), flags.contains(.shift)) {
        case ("x", false): return #selector(NSText.cut(_:))
        case ("c", false): return #selector(NSText.copy(_:))
        case ("v", false): return #selector(NSText.paste(_:))
        case ("a", false): return #selector(NSText.selectAll(_:))
        case ("z", false): return Selector(("undo:"))
        case ("z", true): return Selector(("redo:"))
        default: return nil
        }
    }
}

/// The fields of the saved-request dialog: name, words and mode.
@MainActor
final class SavedRequestForm {
    let view: NSView
    let nameField: NSTextField
    let textField: NSTextField
    private let modes: NSPopUpButton
    private let editsText: Bool

    init(draft: SavedRequestDraft) {
        editsText = draft.purpose != .save
        let width: CGFloat = 300

        nameField = NSTextField(string: draft.name)
        nameField.placeholderString = editsText ? "Leave empty to use the request’s first words" : SavedRequest.defaultName(for: draft.text)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.widthAnchor.constraint(equalToConstant: width).isActive = true

        if editsText {
            textField = NSTextField(string: draft.text)
            textField.placeholderString = "For example: Tidy my Downloads folder"
            textField.usesSingleLineMode = false
            textField.cell?.wraps = true
            textField.cell?.isScrollable = false
            textField.lineBreakMode = .byWordWrapping
            textField.heightAnchor.constraint(equalToConstant: 64).isActive = true
        } else {
            // What is being saved, to read; it can be changed in Settings afterwards.
            textField = NSTextField(wrappingLabelWithString: ActionDescriber.preview(draft.text, limit: 280))
            textField.textColor = .secondaryLabelColor
            textField.preferredMaxLayoutWidth = width
            textField.maximumNumberOfLines = 4
            textField.cell?.truncatesLastVisibleLine = true
        }
        textField.widthAnchor.constraint(equalToConstant: width).isActive = true

        modes = NSPopUpButton(frame: .zero, pullsDown: false)
        for mode in AssistMode.allCases {
            modes.addItem(withTitle: HistoryWording.modeTitle(mode.rawValue))
            modes.lastItem?.image = NSImage(systemSymbolName: HistoryWording.modeSymbol(mode.rawValue), accessibilityDescription: nil)
        }
        modes.selectItem(at: AssistMode.allCases.firstIndex(of: draft.mode) ?? 0)

        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        let grid = NSGridView(views: [
            [label("Name:"), nameField],
            [label("Request:"), textField],
            [label("Mode:"), modes],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 1).yPlacement = .top
        let size = grid.fittingSize
        grid.frame = NSRect(origin: .zero, size: size)
        view = grid
    }

    func result(from draft: SavedRequestDraft) -> SavedRequestDraft {
        var result = draft
        result.name = nameField.stringValue
        if editsText { result.text = textField.stringValue }
        let index = modes.indexOfSelectedItem
        if AssistMode.allCases.indices.contains(index) { result.mode = AssistMode.allCases[index] }
        return result
    }
}
