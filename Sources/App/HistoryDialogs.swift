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
            if TeachWording.isTooLong(draft.text) {
                problem = TeachWording.tooLong    // rather than cut its end off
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
        alert.window.initialFirstResponder = draft.purpose == .add ? form.textView : form.nameField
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

/// Where a request is written in a dialog. It can have many lines, as one written up from a task the user showed does:
/// Return makes a new one, Tab goes on to the next field, and ⌘Return is the dialog's button.
@MainActor
final class RequestTextView: NSTextView {
    /// How many lines show: enough for what is there and a little more, up to about as many as such a request has.
    static let lines: ClosedRange<CGFloat> = 5...12
    var placeholder = ""

    static func make(_ text: String, placeholder: String, width: CGFloat) -> (NSView, RequestTextView) {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let line = NSLayoutManager().defaultLineHeight(for: font)
        // The room for the text itself, less what is kept free on either side.
        let needed = (text as NSString).boundingRect(with: NSSize(width: width - 30, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                                     attributes: [.font: font]).height / line + 2
        let height = (line * min(max(needed, lines.lowerBound), lines.upperBound)).rounded() + 12
        let view = RequestTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.string = text
        view.placeholder = placeholder
        view.font = font
        view.isRichText = false
        view.allowsUndo = true
        view.textColor = .textColor
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: -1, height: 2)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = NSSize(width: 0, height: height)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        // A text that Claude is to type as it stands can be in it.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel("Request")
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // Always there if there is more to see than fits.
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .legacy
        return (RequestBox(scroll, width: width, height: height), view)
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertTab(_:)): window?.selectNextKeyView(nil)
        case #selector(insertBacktab(_:)): window?.selectPreviousKeyView(nil)
        // Esc is Cancel, as in the other fields, and no list of words to complete. The command can come a moment after its
        // key, when another event is the current one.
        case #selector(cancelOperation(_:)):
            guard let window, let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                            isARepeat: false, keyCode: NamedKey.escape.keyCode) else { return }
            _ = window.performKeyEquivalent(with: escape)
        default: super.doCommand(by: selector)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(SystemShortcut.relevantModifiers)
        guard flags == .command, event.keyCode == NamedKey.returnKey.keyCode, window?.firstResponder === self, let button = window?.defaultButtonCell else {
            return super.performKeyEquivalent(with: event)
        }
        button.performClick(nil)
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true    // the placeholder comes and goes
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), let font else { return }
        let start = NSPoint(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 5), y: textContainerOrigin.y)
        (placeholder as NSString).draw(at: start, withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
    }
}

/// Puts it in the box of a text field, as macOS draws it, so that it looks like the others in the dialog.
@MainActor
private final class RequestBox: NSView {
    private let box = NSTextField()
    private let scroll: NSScrollView

    init(_ scroll: NSScrollView, width: CGFloat, height: CGFloat) {
        self.scroll = scroll
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        box.refusesFirstResponder = true
        box.setAccessibilityElement(false)
        for (view, inset) in [(box, 0), (scroll, 3)] as [(NSView, CGFloat)] {
            view.frame = bounds.insetBy(dx: inset, dy: inset)
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        widthAnchor.constraint(equalToConstant: width).isActive = true
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A click on its edge is one in the text.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === box ? scroll.documentView : hit
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scroll.flashScrollers()
    }
}

/// The fields of the saved-request dialog: name, words and mode.
@MainActor
final class SavedRequestForm {
    let view: NSView
    let nameField: NSTextField
    /// Where the request can be changed. Nil while it is only saved: then it is there to read.
    let textView: RequestTextView?
    private let modes: NSPopUpButton

    init(draft: SavedRequestDraft) {
        let editsText = draft.purpose != .save
        let width: CGFloat = editsText ? 400 : 300

        nameField = NSTextField(string: draft.name)
        nameField.placeholderString = editsText ? "Leave empty to use the request’s first words" : SavedRequest.defaultName(for: draft.text)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.widthAnchor.constraint(equalToConstant: width).isActive = true

        let request: NSView
        if editsText {
            let (box, view) = RequestTextView.make(draft.text, placeholder: "For example: Tidy my Downloads folder", width: width)
            (request, textView) = (box, view)
        } else {
            // What is being saved, to read; it can be changed in Settings afterwards.
            let textField = NSTextField(wrappingLabelWithString: ActionDescriber.preview(draft.text, limit: 280))
            textField.textColor = .secondaryLabelColor
            textField.preferredMaxLayoutWidth = width
            textField.maximumNumberOfLines = 4
            textField.cell?.truncatesLastVisibleLine = true
            textField.widthAnchor.constraint(equalToConstant: width).isActive = true
            (request, textView) = (textField, nil)
        }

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
            [label("Request:"), request],
            [label("Mode:"), modes],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 1).yPlacement = .top
        if editsText { grid.row(at: 1).rowAlignment = .none }    // a text of many lines has no one baseline
        let size = grid.fittingSize
        grid.frame = NSRect(origin: .zero, size: size)
        view = grid
    }

    func result(from draft: SavedRequestDraft) -> SavedRequestDraft {
        var result = draft
        result.name = nameField.stringValue
        if let textView { result.text = textView.string }
        let index = modes.indexOfSelectedItem
        if AssistMode.allCases.indices.contains(index) { result.mode = AssistMode.allCases[index] }
        return result
    }
}
