import Foundation

// Rules for reading the text selected in another app, for keeping the user's clipboard while
// Wingsuit copies it, and for typing over it again later. Accessibility and the clipboard
// themselves are left to the app; what their answers mean is decided here, so it can be tested.

/// What Accessibility says about the text that has the keyboard in the app in front.
enum AccessibilityReading: Equatable, Sendable {
    /// What is selected in it.
    case text(String)
    /// It is a text with a caret and nothing selected. Copying would only beep, or in some
    /// editors copy the whole line.
    case noSelection
    /// No answer: Accessibility can't tell, as in many web pages and in apps that don't say.
    /// Copying may still work.
    case nothing
    /// The keyboard is in a password field.
    case passwordField
}

/// What Accessibility gave when asked about the element that has the keyboard.
struct AccessibilityProbe: Equatable, Sendable {
    /// Whether it said which element of the app has the keyboard.
    var foundFocus = false
    var isPasswordField = false
    /// A text field, a text area or a combo box that can be typed in: a text with a caret and a
    /// selection, which it keeps in step with what is shown.
    var isTextElement = false
    /// Its selected text, if it said.
    var selectedText: String?
    /// How long its selection is, in characters, if it said.
    var selectionLength: Int?
}

enum SelectionRules {
    /// The roles of elements that are texts with a caret.
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]

    static func hasWords(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What an answer from Accessibility means.
    static func reading(of probe: AccessibilityProbe) -> AccessibilityReading {
        guard probe.foundFocus else { return .nothing }
        if probe.isPasswordField { return .passwordField }
        if let text = probe.selectedText, hasWords(text) { return .text(text) }
        // A text that says its selection is empty has nothing selected.
        if probe.isTextElement, probe.selectionLength == 0 { return .noSelection }
        return .nothing
    }

    /// The selection, from what ⌘C put on the clipboard. Nil when it is no selection: nothing
    /// with words in it, or the line an editor copies when nothing is selected. The editor gives
    /// that away by saying so with what it copied (`saysEmptySelection`), or by saying through
    /// Accessibility that its selection is empty. Where Accessibility can't tell, a single whole
    /// line from an editor known to copy the line it is on (`copiesLineWithoutSelection`) is
    /// taken for that line too.
    static func copiedSelection(_ copied: String?, selectionLength: Int?, copiesLineWithoutSelection: Bool = false,
                                saysEmptySelection: Bool = false) -> String? {
        guard let copied, hasWords(copied), !saysEmptySelection else { return nil }
        if isOneWholeLine(copied), selectionLength == 0 || (selectionLength == nil && copiesLineWithoutSelection) { return nil }
        return copied
    }

    /// Code editors that copy the whole line the caret is on when nothing is selected, and
    /// whose text Accessibility often can't read: by the start of their bundle identifiers.
    static let lineCopyingEditors = [
        "com.sublimetext.", "com.microsoft.VSCode", "com.vscodium", "com.todesktop.230313mzl4w4u92",    // the last is Cursor
        "dev.zed.Zed", "com.jetbrains.", "com.google.android.studio", "com.exafunction.windsurf",
    ]

    static func copiesLineWhenNothingIsSelected(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return lineCopyingEditors.contains { bundleID.hasPrefix($0) }
    }

    /// The kind of data web pages and apps built like them (Visual Studio Code, Cursor) put
    /// their own kinds of copied data in.
    static let webCustomDataType = "org.chromium.web-custom-data"

    /// Whether that data says the copy was made with nothing selected, as Visual Studio Code
    /// and the editors made from it say when they copy the line the caret is on. Its text is
    /// in UTF-16, or in UTF-8 in other versions.
    static func saysEmptySelection(webCustomData data: Data) -> Bool {
        let marker = "\"isFromEmptySelection\":true"
        let utf16 = marker.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        return data.range(of: Data(utf16)) != nil || data.range(of: Data(marker.utf8)) != nil
    }

    /// Whether a key pressed is ⌘C or ⌘X, with which the user copies something themselves.
    /// `characters`: what the key types without modifiers in the keyboard layout in use; the key
    /// codes are those of C and X where they are on a US keyboard, as ⌘ shortcuts use in some layouts.
    static func isCopyKey(characters: String?, keyCode: Int, command: Bool) -> Bool {
        guard command else { return false }
        if let characters, ["c", "x"].contains(characters.lowercased()) { return true }
        return keyCode == 8 || keyCode == 7    // C and X
    }

    /// One line, with the line break that ends it.
    static func isOneWholeLine(_ text: String) -> Bool {
        guard let last = text.last, last.isNewline else { return false }
        return !text.dropLast().contains(where: \.isNewline)
    }

    /// Whether the text selected now is still the text that was attached, before it is typed
    /// over. Nil when Accessibility can't tell. `isComplete`: false if only the start of the
    /// selection was attached.
    static func isStillSelected(_ now: AccessibilityReading, attached: String, isComplete: Bool) -> Bool? {
        switch now {
        case .text(let selected):
            let selected = comparable(selected)
            let attached = comparable(attached)
            guard !attached.isEmpty else { return false }
            return isComplete ? selected == attached : selected.hasPrefix(attached)
        case .noSelection, .passwordField:
            return false
        case .nothing:
            return nil
        }
    }

    /// Text as two apps may hand over the same selection: one kind of line break, ordinary
    /// spaces, and nothing around it.
    static func comparable(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - The clipboard

/// Why Wingsuit did not copy the selection: the clipboard could not have been put back as it was.
enum ClipboardProblem: Equatable, Sendable {
    /// It holds something private, such as a password, which Wingsuit neither reads nor puts back.
    case privateContent
    /// It holds too much to keep, or the app it came from is slow to hand it over.
    case tooMuch
}

enum ClipboardRules {
    /// Types that password managers and the like put on the clipboard to mark what is on it as
    /// secret, or there only for a moment (see nspasteboard.org), with the older ones some apps still use.
    static let privateMarkers: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType", "net.antelle.keeweb",
    ]

    /// Whether the clipboard, by the types of its items, holds something Wingsuit leaves alone.
    static func holdsSomethingPrivate(_ itemTypes: [[String]]) -> Bool {
        itemTypes.contains { types in types.contains(where: privateMarkers.contains) }
    }

    /// The most one kind of data on the clipboard may take, and all of it together, for Wingsuit
    /// to keep it while it copies. Past these, it doesn't copy. A copied photo or a screenshot of
    /// a whole screen fits.
    static let largestKind = 64_000_000
    static let largestTotal = 128_000_000

    /// Whether data of these sizes, so far, can still be kept.
    static func fits(kind: Int, total: Int) -> Bool {
        kind <= largestKind && total <= largestTotal
    }
}
