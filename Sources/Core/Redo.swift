import Foundation

// Doing a request again, with "Do Again" in the History window or as a saved request.
// Wingsuit keeps the words of a request, never what went with them: files, pictures, a part
// of the screen or selected text. A request that had any of these can't simply be sent again,
// as Claude would get the words without what they are about.

/// Where the words of a request came from.
enum WordsOrigin: Equatable {
    /// Typed or spoken by the user.
    case user
    /// Made up by Wingsuit for one of the buttons offered for selected text, such as Rewrite.
    case quickAction(QuickAction)
    /// Made up by Wingsuit for attachments sent without any words.
    case attachmentsAlone
    /// The name of a saved request the user taught Wingsuit by doing the task once.
    case taught

    /// As the history keeps it.
    var storedValue: String {
        switch self {
        case .user: return "user"
        case .quickAction(let action): return action.rawValue
        case .attachmentsAlone: return "attachments"
        case .taught: return "taught"
        }
    }

    /// From what the history keeps. Anything else, such as what a later version may write, counts
    /// as words Wingsuit made up: never sent again as if they were the user's own.
    init(stored: String) {
        if stored == "user" {
            self = .user
        } else if stored == "taught" {
            self = .taught
        } else if let action = QuickAction(rawValue: stored) {
            self = .quickAction(action)
        } else {
            self = .attachmentsAlone
        }
    }

    /// For a request kept before the history said where its words came from, or a saved request:
    /// the words Wingsuit makes up for a button or for attachments are known by their wording.
    /// `attachments`: how many things went with it, if known; words that only fit attachments
    /// count as made up only when something was attached.
    static func inferred(text: String, attachments: Int) -> WordsOrigin {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for action in QuickAction.allCases where action.isShownRequest(words) {
            return .quickAction(action)
        }
        if attachments > 0, AttachmentRequests.wordsForAttachmentsAlone.contains(words) { return .attachmentsAlone }
        return .user
    }
}

extension QuickAction {
    /// Whether `text` is what the chat shows for this button: "Explain the selected text.", or for
    /// Rewrite "Rewrite the selected text in Notes." with any app.
    func isShownRequest(_ text: String) -> Bool {
        if text == shownRequest(sourceApp: nil) { return true }
        guard self == .rewrite else { return false }
        let start = "Rewrite the selected text in "
        return text.hasPrefix(start) && text.hasSuffix(".") && text.count > start.count + 1
    }
}

extension AttachmentRequests {
    /// The words Wingsuit makes up for attachments sent on their own, besides those of the Explain button.
    static var wordsForAttachmentsAlone: Set<String> {
        [standard(for: [Attachment(kind: .picture)]), standard(for: [Attachment(kind: .area)])]
    }
}

/// How many things of each kind went with a request. What they were is never kept.
struct AttachedKinds: Equatable {
    /// Files read as text, PDFs, and files Claude only gets the name of.
    var files = 0
    var pictures = 0
    /// Parts of the screen the user marked.
    var areas = 0
    /// Texts selected in an app.
    var selections = 0

    init(files: Int = 0, pictures: Int = 0, areas: Int = 0, selections: Int = 0) {
        self.files = max(files, 0)
        self.pictures = max(pictures, 0)
        self.areas = max(areas, 0)
        self.selections = max(selections, 0)
    }

    init(_ kinds: [Attachment.Kind]) {
        self.init()
        for kind in kinds {
            switch kind {
            case .picture: pictures += 1
            case .area: areas += 1
            case .textFile, .pdf, .otherFile: files += 1
            case .selection: selections += 1
            }
        }
    }

    var total: Int { files + pictures + areas + selections }
    var isEmpty: Bool { total == 0 }

    /// These and `more`, as when something was attached to what the user added to the request.
    func adding(_ more: AttachedKinds) -> AttachedKinds {
        AttachedKinds(files: files + more.files, pictures: pictures + more.pictures, areas: areas + more.areas,
                      selections: selections + more.selections)
    }
}

extension AttachedKinds: Codable {
    private enum CodingKeys: String, CodingKey { case files, pictures, areas, selections }

    /// Forgiving: a number that is missing or makes no sense counts as none.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) -> Int { ((try? container.decodeIfPresent(Int.self, forKey: key)) ?? nil) ?? 0 }
        self.init(files: count(.files), pictures: count(.pictures), areas: count(.areas), selections: count(.selections))
    }

    /// Only the kinds there are.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if files > 0 { try container.encode(files, forKey: .files) }
        if pictures > 0 { try container.encode(pictures, forKey: .pictures) }
        if areas > 0 { try container.encode(areas, forKey: .areas) }
        if selections > 0 { try container.encode(selections, forKey: .selections) }
    }
}

/// What doing a request again comes to.
enum RedoPlan: Equatable {
    /// The words are the whole request: they are sent again as they are.
    case send
    /// Something went with the words that Wingsuit didn't keep. The chat opens with `words` in its
    /// text field (nil: none, as Wingsuit makes them up again for attachments sent alone) and
    /// `hint` saying what to attach again. The user sends it once they have.
    case attachAgain(words: String?, hint: String)
    /// One of the buttons for selected text. The chat opens with `hint` saying how to use it again:
    /// only the button itself makes sure the text to rewrite is still selected, and types nowhere else.
    case selectAgain(QuickAction, hint: String)
    /// A task the user taught Wingsuit: the saved request that came of it runs, if it is still there. Known by its id or,
    /// without one, by its name.
    case runSaved(String, id: UUID?)

    /// `attached`: what went with it, if known; `attachments`: how many things, which is all an older
    /// history knows. `selectionShortcut`: the shortcut that asks about selected text, as the
    /// chat shows it, such as "⌃⌥S"; nil while it is off.
    static func forRequest(text: String, origin: WordsOrigin, attached: AttachedKinds?, attachments: Int,
                           selectionShortcut: String?, savedID: UUID? = nil) -> RedoPlan {
        switch origin {
        case .quickAction(let action):
            return .selectAgain(action, hint: RedoWording.useButtonAgain(action, selectionShortcut: selectionShortcut))
        case .attachmentsAlone:
            return .attachAgain(words: nil, hint: RedoWording.attachAgain(attached, count: attachments, selectionShortcut: selectionShortcut))
        case .taught:
            return .runSaved(text, id: savedID)
        case .user:
            let count = max(attachments, attached?.total ?? 0)
            guard count > 0 else { return .send }
            return .attachAgain(words: text, hint: RedoWording.attachAgain(attached, count: count, selectionShortcut: selectionShortcut))
        }
    }

    /// For a saved request: only its words are kept. Those of a button for selected text, saved
    /// before such requests could no longer be saved, are never sent on their own.
    static func forSaved(text: String, selectionShortcut: String?) -> RedoPlan {
        let origin = WordsOrigin.inferred(text: text, attachments: 0)
        return forRequest(text: text, origin: origin, attached: nil, attachments: 0, selectionShortcut: selectionShortcut)
    }

    /// Only a request that is its words alone can be saved: a saved request runs with one click,
    /// with nothing attached.
    var canBeSaved: Bool { self == .send }
}

/// The words for doing a request again.
enum RedoWording {
    /// Why "Save Request…" is off for a request that had attachments or selected text.
    static let cantSave = "Attachments and selected text aren’t kept, so this request can’t be saved."
    /// The same, shorter, under the menu item it is about.
    static let cantSaveShort = "Attachments and selected text aren’t kept"
    /// For a task the user taught Wingsuit, which was saved then.
    static let savedAlready = "You taught Wingsuit this, and saved it"
    /// When Do Again finds that saved request gone.
    static let savedIsGone = "That saved request is gone. You can teach Wingsuit again, or just ask for it."

    /// Why "Save Request…" is off for a request in the history.
    static func whyNotSaved(_ plan: RedoPlan) -> String {
        if case .runSaved = plan { return savedAlready + "." }
        return cantSave
    }

    /// What to do so the request can be sent again: "Wingsuit doesn’t keep attachments. Attach the
    /// file again, then press Return." `attached`: nil if not known, as for an older history.
    static func attachAgain(_ attached: AttachedKinds?, count: Int, selectionShortcut: String?) -> String {
        guard let attached, !attached.isEmpty else {
            return "Wingsuit doesn’t keep attachments. Attach " + (count > 1 ? "them" : "it") + " again, then press Return."
        }
        var clauses: [String] = []
        var things: [String] = []
        if attached.files > 0 { things.append(attached.files == 1 ? "the file" : "the \(attached.files) files") }
        if attached.pictures > 0 { things.append(attached.pictures == 1 ? "the picture" : "the \(attached.pictures) pictures") }
        if !things.isEmpty { clauses.append("attach " + things.joined(separator: " and ")) }
        if attached.areas > 0 {
            clauses.append(attached.areas == 1 ? "mark the part of the screen" : "mark the \(attached.areas) parts of the screen")
        }
        if attached.selections > 0 {
            clauses.append(attached.selections == 1 ? "select the text" : "select the texts")
        }
        // "Again" once, after what is to be done first.
        clauses[0] += " again"
        if attached.selections > 0 {
            clauses[clauses.count - 1] += " and " + pressShortcut(selectionShortcut)
        }
        let kept = attached.selections == 0 ? "attachments"
            : attached.selections == attached.total ? "selected text" : "attachments or selected text"
        return "Wingsuit doesn’t keep \(kept). " + capitalized(clauses.joined(separator: ", ")) + ", then press Return."
    }

    /// How to use a button for selected text again: "Wingsuit doesn’t keep selected text. Select it
    /// again and press ⌃⌥S, then click Rewrite."
    static func useButtonAgain(_ action: QuickAction, selectionShortcut: String?) -> String {
        "Wingsuit doesn’t keep selected text. Select it again and \(pressShortcut(selectionShortcut)), then click \(action.title)."
    }

    private static func pressShortcut(_ shortcut: String?) -> String {
        shortcut.map { "press \($0)" } ?? "press the shortcut for selected text (turn it on in Settings, under Voice)"
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// A line under a request in History that can't simply be done again: why it can't be saved, and
    /// what Do Again does instead. Nil for one that can.
    static func historyNote(_ plan: RedoPlan) -> String? {
        switch plan {
        case .send:
            return nil
        case .attachAgain(let words, _):
            return "Attachments and selected text aren’t kept, so this request can’t be saved. Do Again "
                + (words == nil ? "opens the chat and says what to add again." : "puts its words in the chat and says what to add again.")
        case .selectAgain(let action, _):
            return "The selected text isn’t kept, so this request can’t be saved. Do Again says how to use \(action.title) again."
        case .runSaved:
            return "\(savedAlready). Do Again runs the saved request."
        }
    }

    /// What "Do Again" does, for its help tag.
    static func doAgainHelp(_ plan: RedoPlan) -> String {
        switch plan {
        case .send: return "Ask Claude the same thing again, in the same mode"
        case .attachAgain(let words, _):
            return words == nil ? "Open the chat to attach it all again, then send it"
                : "Put the request in the chat, so you can attach what went with it again"
        case .selectAgain(let action, _):
            return "Open the chat, so you can select the text again and click \(action.title)"
        case .runSaved:
            return "Run the saved request you taught Wingsuit"
        }
    }
}
