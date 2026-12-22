import Foundation

// What Claude is told about the folders it can work in, and what it can say about them.

extension Prompts {
    /// How Claude works with files in the folders the user chose.
    static let filesSection = """
    # Files

    The user can choose folders for you to work in directly. The tag [folders you can work in: …] lists them and where they are, at the start of a conversation and whenever that changes; without it there are none, nor any tools for files. In those folders use list_files, read_file, change_files, new_file and undo_files rather than clicking in the Finder: it takes seconds and needs no screenshots. Paths start with the folder's name, such as Downloads/Invoices/a.pdf.
    - To tidy or sort, list the folder once, then do it all in one change_files call: into a few folders with plain names, and none for a single file. Go by names, kinds and dates; read a file only when its name says too little and it matters. Leave alone what you are not sure about, and say so.
    - Never call request_approval for these tools, whatever the ask tag says: Wingsuit asks the user itself when they want that, and shows them every file.
    - Nothing is deleted for good: trash means the Trash. Changes can be undone: by you with undo_files when the user asks, or by them with a button in the chat, which the tag [undone by the user: …] tells you of.
    - In show and answer mode you can list and read, but not change anything.
    - After changing files, take a new screenshot before you click anything.
    - If the user wants more than about five files in a folder that is not listed looked through or, in do mode, changed, do not click your way through the Finder. Say in a sentence that you can do it in seconds once they choose that folder, and end your reply with \(ChooseFolderMark.example), with where it is as far as you know, or [choose folder]. Wingsuit turns that into a Choose Folder… button, and you hear once they have chosen. If they would rather not, do it in the Finder.
    """
}

/// The mark Claude ends a reply with when it needs a folder the user hasn't chosen: the chat then offers a button.
/// Nothing else comes of it. The user presses the button, and picks the folder.
struct ChooseFolderMark: Equatable {
    static let example = "[choose folder: ~/Downloads]"

    /// Where the folder is, as Claude has it. Nil if it didn't say.
    var path: String?

    /// The name of a folder can have brackets in it, too: “[choose folder: ~/Projects [2024]]”. The spaces around it are taken
    /// off afterwards: with room for them in here as well, a long run of spaces could be told apart in endless ways.
    private static let pattern: NSRegularExpression? = {
        let plain = #"[^\[\]\n]"#
        let inBrackets = #"\[(?:"# + plain + #"|\["# + plain + #"*\])*\]"#
        return try? NSRegularExpression(pattern: #"\[ {0,3}choose folder {0,3}(?::((?:"# + plain + "|" + inBrackets + #"){1,500}))?\]"#, options: [.caseInsensitive])
    }()

    /// The text without the marks, and the last mark in it, if any. Text without one is left exactly as it is.
    static func removed(from text: String) -> (text: String, mark: ChooseFolderMark?) {
        guard let pattern else { return (text, nil) }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let last = matches.last else { return (text, nil) }
        let path = Range(last.range(at: 1), in: text).map { text[$0].trimmingCharacters(in: .whitespaces) }
        var shown = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: shown) else { continue }
            var start = range.lowerBound
            while start > shown.startIndex, shown[shown.index(before: start)] == " " { start = shown.index(before: start) }
            shown.removeSubrange(start..<range.upperBound)
        }
        return (shown.trimmingCharacters(in: .whitespacesAndNewlines), ChooseFolderMark(path: path.flatMap { $0.isEmpty ? nil : $0 }))
    }
}

/// The folders, in the lines Wingsuit adds to a message (see `ConversationNotes`).
enum FolderNotes {
    /// “Downloads (~/Downloads)”.
    static func entry(_ folder: WorkFolder, home: String) -> String {
        "\(folder.label) (\(FolderRules.shownPath(folder.path, home: home)))"
    }

    static func line(_ folders: [String]) -> String {
        "[folders you can work in: \(folders.isEmpty ? "none" : folders.joined(separator: ", "))]"
    }

    /// The user took back a change with the button in the chat. `what`: such as “Moved 34 files into 5 folders”. `back`: how
    /// many of its changes were, `count`: of how many.
    static func undone(_ what: String, back: Int, of count: Int) -> String {
        "[undone by the user\(back < count ? " in part, \(back) of \(count) changes" : ""): \(what.prefix(1).lowercased() + what.dropFirst())]"
    }

    /// Sent for the user once they have chosen a folder Claude asked for, so it goes on by itself.
    static let goAhead = "Go ahead, I’ve chosen the folder."
}

/// What new_file may make: text, under a name that says so.
enum NewTextFile {
    static let mostBytes = 1_000_000
    /// Text files that have no extension by custom.
    private static let bareNames: Set<String> = ["readme", "license", "licence", "makefile", "dockerfile", "changelog", "notice", "todo", "authors"]

    /// The name the file gets: with “.txt”, if it says nothing. Throws if it isn't one for a text file.
    static func name(_ given: String) throws -> String {
        let name = FileNames.tidied(given)
        if let problem = FileNames.problem(withNew: name) { throw FileProblem(problem) }
        if AttachmentFiles.textExtensions.contains(FileNames.split(name).extension.lowercased()) { return name }
        if FileNames.hasKnownExtension(name) || FileNames.isPackageByName(name) {
            throw FileProblem("“\(name)” isn't what a text file is called. Only text files can be made, such as .txt, .md or .csv.")
        }
        return bareNames.contains(name.lowercased()) ? name : name + ".txt"
    }
}
