import Foundation

/// Names the user sees in more than one place, written once so the menus, buttons, hints and help
/// always call a thing by the same name.
enum Wording {
    /// Marking a part of the screen to ask Claude about it: the viewfinder button beside the text
    /// field, the item in the ⋯ and menu bar menus (with “…”), and the hints that point to it.
    static let askAboutArea = "Ask About an Area"

    /// A button that leaves Wingsuit for a page of System Settings. Said the same way wherever it
    /// is, in the chat or in Wingsuit's own Settings, so it is never mistaken for Wingsuit's Settings.
    /// The text beside it says which page.
    static let openSystemSettings = "Open System Settings"

    /// The button in the chat under a shortcut another app is using: it opens Wingsuit's own
    /// Settings at Voice, where the shortcut is recorded.
    static let changeShortcut = "Change Shortcut…"

    /// Picks a folder for Claude to work in: the button in Settings, and the one under a reply in which Claude asks for one.
    static let chooseFolder = "Choose Folder…"
    /// Under a reply in which Claude asked for a folder that the user has added in Settings since.
    static let goAhead = "Go Ahead"
    /// What a new version of Wingsuit brought, on its page on GitHub: in the chat after an update, and in Settings.
    static let whatsNew = "What’s New"
}

/// What the buttons beside one thing remembered say, in Settings › Memory, and the question
/// before it is deleted. VoiceOver reads which memory each button is for.
enum MemoryRowWording {
    /// As much of a memory as a button's name for VoiceOver holds.
    static let labelLength = 60
    /// As much of it as the question before deleting it shows.
    static let questionLength = 120

    static let editHelp = "Edit this memory"
    static let deleteHelp = "Delete this memory"

    /// “Edit “Uses Safari for browsing…””, for VoiceOver.
    static func editLabel(_ text: String) -> String {
        "Edit “\(shortened(text, limit: labelLength))”"
    }

    static func deleteLabel(_ text: String) -> String {
        "Delete “\(shortened(text, limit: labelLength))”"
    }

    static let deleteQuestion = "Delete this memory?"

    /// Under the question: what goes, and that it is for good, as “Forget Everything…” says it.
    static func deleteDetail(_ text: String) -> String {
        "This deletes “\(shortened(text, limit: questionLength))” from what Claude remembers about you. "
            + "It can’t be undone."
    }

    static let deleteButton = "Delete"

    /// On one line, and cut after a whole word with “…” when longer than `limit` characters, so
    /// VoiceOver never reads half a word. A single word longer than that is cut where it must be.
    static func shortened(_ text: String, limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard line.count > limit else { return line }
        let cut = line.prefix(limit)
        // Cut just before a space, the last word is whole already.
        let words = line[cut.endIndex].isWhitespace ? cut : cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        // Only from the end: no space or comma is left before the “…”, while a memory that starts
        // with, say, “-” keeps it.
        let trimmed = String(words.reversed().drop { Self.trailing.contains($0) }.reversed())
        return (trimmed.isEmpty ? String(cut) : trimmed) + "…"
    }

    /// What is never left just before the “…”.
    private static let trailing: Set<Character> = [" ", "\t", ",", ";", ":", "-", "–", "—"]
}
