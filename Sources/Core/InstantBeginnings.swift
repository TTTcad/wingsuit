import Foundation

/// Whether what was heard so far may be the beginning of a command that goes at once, whose last word isn't written yet, as
/// “volume” is of “volume up”. Recognition writes it up to a second after it was said; asked for its last word (`QuickEnd`), it
/// has it at once. Commands that may go on have a quiet of their own to wait for, by when it is written anyway.
///
/// It is told by trying: with one of a few endings, what was heard has to make such a command. Without its last word, too, as
/// recognition may still be at half of it.
enum InstantBeginnings {
    /// Longer ones aren't tried: hardly any such command has more words, and every request to Claude would be.
    static let mostWords = 6

    private static let endings = [
        "up", "down", "off", "on", "30", "it", "back", "left", "window", "the window", "tab", "new tab", "a new tab", "song", "the music",
        "screen", "screenshot", "a screenshot", "Opus model", "volume up", "the volume up", "brightness down",
        "le son", "son", "la musique", "musique", "la fenêtre", "fenêtre", "onglet", "un nouvel onglet", "capture d’écran", "une capture d’écran",
    ]

    /// With nothing written yet, as right after “Hey Wingsuit”, anything may come.
    static func isOne(_ text: String, knowing context: InstantContext) -> Bool {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".?!…, \n"))
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        guard words.count <= mostWords else { return false }
        return [text, words.dropLast().joined(separator: " ")].contains { beginning in
            !beginning.isEmpty && endings.contains { ending in
                let whole = "\(beginning) \(ending)"
                guard let request = InstantParser.parse(whole, knowing: context) else { return false }
                return InstantQuiet.goesAtOnce(request, words: whole.split(whereSeparator: \.isWhitespace).count)
            }
        }
    }
}
