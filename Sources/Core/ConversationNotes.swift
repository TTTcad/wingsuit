import Foundation

/// The lines Wingsuit adds to a message, after its tags and before the user's words,
/// so Claude knows what it remembers about the user and which apps are off limits.
///
/// Claude is told at the start of each conversation, and again whenever something
/// has changed since: only what changed, unless the whole list is shorter. What Claude
/// changed itself is not told back, once it has had the results. Claude Code can shorten
/// a long conversation into a summary, which may leave them out, so after that Claude is
/// told everything afresh.
struct ConversationNotes: Equatable {
    enum Memory: Equatable {
        /// The user has switched memory off.
        case off
        case on([MemoryNote])
    }

    /// What Claude knows, or nil if nothing yet in this conversation.
    private(set) var memory: Memory?
    private(set) var offLimits: [String]?
    /// The tag that says what Wingsuit waits for (`WaitPrompts.tag`). Nil if Claude knows of nothing, as at first.
    private(set) var waiting: String?
    private(set) var folders: [String]?
    /// Changes to files the user has taken back since Claude's last message.
    private var undone: [Undone] = []

    /// A change to files that was taken back, all of it or in part.
    struct Undone: Equatable {
        var id: UUID
        /// In words without names.
        var what: String
        /// How many of its changes were, and how many there were.
        var back: Int
        var count: Int
    }
    /// What Claude changed with its own tools during the request in progress. It counts
    /// as known once the request has finished, as Claude then had the results.
    private var claudesChanges: [MemoryBook.Change] = []

    /// A new conversation, or one Claude Code has just summarised.
    mutating func reset() {
        memory = nil
        offLimits = nil
        waiting = nil
        folders = nil
        undone = []
        claudesChanges = []
    }

    /// The user took back a change of Claude's to files. Claude hears of it with the next message, and once: how far it
    /// has got in the end, should it have taken more than one try.
    mutating func noteUndone(_ change: Undone) {
        undone.removeAll { $0.id == change.id }
        undone.append(change)
    }

    /// The lines for the next message, given how things are now, or nil if there is
    /// nothing to add. Afterwards they count as said. `folders`: those Claude can work in, as `FolderNotes.entry` has them.
    /// `waiting`: the tag for what Wingsuit waits for, if anything.
    mutating func lines(memory now: Memory, offLimits names: [String], folders chosen: [String] = [], waiting tag: String? = nil) -> String? {
        var lines: [String] = []
        if folders != chosen {
            if !chosen.isEmpty || folders != nil { lines.append(FolderNotes.line(chosen.map(Self.oneLine))) }
            folders = chosen
        }
        lines += undone.map { FolderNotes.undone($0.what, back: $0.back, of: $0.count) }
        undone = []
        if offLimits != names {
            // At the start of a conversation, an empty list goes without saying.
            if !names.isEmpty || offLimits != nil { lines.append(Self.offLimitsLine(names)) }
            offLimits = names
        }
        if let said = Self.memoryLines(from: memory, to: now) { lines.append(said) }
        if waiting != tag {
            lines.append(tag ?? WaitPrompts.nothingTag)
            waiting = tag
        }
        memory = now
        claudesChanges = []
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: What Claude changed itself

    /// Claude saved, changed or forgot something with its tools.
    mutating func noteClaudesChange(_ change: MemoryBook.Change) {
        guard memory != nil else { return }
        claudesChanges.append(change)
    }

    /// The request is over. If it finished, Claude had the results of its own changes;
    /// if it was stopped or failed, perhaps not, so they are told with the next message.
    mutating func requestEnded(finished: Bool) {
        defer { claudesChanges = [] }
        guard finished, case .on(var notes)? = memory else { return }
        for change in claudesChanges {
            switch change {
            case .added(let item, let dropped):
                let gone = Set(dropped.map(\.id) + [item.id])
                notes.removeAll { gone.contains($0.id) }
                notes.append(MemoryNote(item))
            case .updated(let item):
                if let index = notes.firstIndex(where: { $0.id == item.id }) {
                    notes[index] = MemoryNote(item)
                } else {
                    notes.append(MemoryNote(item))
                }
            case .removed(let item):
                notes.removeAll { $0.id == item.id }
            case .alreadyThere:
                break
            }
        }
        memory = .on(notes)
    }

    // MARK: The lines

    /// What to tell Claude about its memory, which it last knew as `before`.
    static func memoryLines(from before: Memory?, to now: Memory) -> String? {
        guard case .on(let notes) = now else {
            return before == .off ? nil : "[memory: off]"
        }
        switch before {
        case nil:
            return notes.isEmpty ? nil : block("[memory]", notes)
        case .off?:
            return notes.isEmpty ? "[memory: empty]" : block("[memory updated]", notes)
        case .on(let known)?:
            let knownByID = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ids = Set(notes.map(\.id))
            let changed = notes.filter { knownByID[$0.id] != $0 }
            let forgotten = known.map(\.id).filter { !ids.contains($0) }
            guard !changed.isEmpty || !forgotten.isEmpty else { return nil }
            if notes.isEmpty { return "[memory: empty]" }
            var changes: [String] = []
            if !changed.isEmpty { changes.append(block("[memory added or changed]", changed)) }
            if !forgotten.isEmpty { changes.append("[memory forgotten: \(forgotten.joined(separator: ", "))]") }
            let onlyChanges = changes.joined(separator: "\n")
            let whole = block("[memory updated]", notes)
            return onlyChanges.count < whole.count ? onlyChanges : whole
        }
    }

    private static func block(_ tag: String, _ notes: [MemoryNote]) -> String {
        ([tag] + notes.map(line) + ["[/memory]"]).joined(separator: "\n")
    }

    static func offLimitsLine(_ names: [String]) -> String {
        "[off-limits apps: \(names.isEmpty ? "none" : names.map(oneLine).joined(separator: ", "))]"
    }

    /// Who added an item, as Claude sees it. In square brackets, which the text itself
    /// never has, so nothing remembered can pass for something the user added.
    static let addedByUser = "[added by the user]"
    static let savedByClaude = "[saved by you]"

    /// One remembered thing, as Claude sees it: "- m3 [saved by you]: Uses Chrome for work".
    static func line(_ note: MemoryNote) -> String {
        "- \(note.id) \(note.byUser ? addedByUser : savedByClaude): \(oneLine(note.text))"
    }

    /// On one line, and without square brackets, so text from the user or an app's
    /// name can never end the list early or pass for one of Wingsuit's tags.
    private static func oneLine(_ text: String) -> String {
        MemoryBook.cleaned(text)
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
    }

    /// The message with the lines put in after its first line, the one with the tags.
    static func inserting(_ lines: String?, into message: String) -> String {
        guard let lines, !lines.isEmpty else { return message }
        guard let end = message.firstIndex(of: "\n") else { return message + "\n" + lines }
        return String(message[..<end]) + "\n" + lines + String(message[end...])
    }
}
