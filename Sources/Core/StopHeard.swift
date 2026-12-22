import Foundation

/// What “stop” comes to, said after “Hey Wingsuit” while Claude works. Nobody should have to wait for it to count. But since
/// Wingsuit does simple things itself, it can be the beginning of “stop the music” as well, which leaves Claude alone.
enum StopHeard: Equatable {
    /// Claude is stopped: “stop, that's wrong”.
    case now
    /// So far it can be either. Claude is stopped this many seconds after “stop” was first made out, unless more words have
    /// told by then. It gives way meanwhile anyway.
    case soon(Double)
    /// It is about something else: “stop the music”, “stop the timer and click the other one”.
    case somethingElse

    /// After “stop” alone, in seconds. People say the rest in the same breath, and then recognition reports the next word
    /// within half a second (measured on a real Mac).
    static let quiet = 0.6
    /// After the start of something else, such as “stop the”.
    static let quietInTheMiddle = 1.5

    /// The first words of a request that could be a command, at most.
    private static let mostWords = 8
    /// “Stop playing the” is as long as the start of one gets.
    private static let mostWordsBefore = 3
    /// What may follow in one word: enough to tell whether “stop the” can go on as a command.
    private static let things = ["music", "song", "timer", "musique", "minuteur"]
    /// All that may, to tell whether the last word can be the start of one of these.
    private static let allThings = things + [
        "timers", "countdown", "reminder", "video", "podcast", "playback", "track", "audio", "movie", "episode",
        "minuterie", "rappel", "chanson", "piste", "balado", "lecture", "film",
    ]

    /// Nil if `words` don't begin by saying to stop. `context`: what instant commands are read by, nil while there are none.
    static func of(_ words: String, knowing context: InstantContext?) -> StopHeard? {
        guard let said = SaidWhileWorking.fromStop(words) else { return nil }
        guard let context else { return .now }
        func isCommand(_ text: Substring) -> Bool {
            guard let request = InstantParser.parse(String(text), knowing: context) else { return false }
            return !request.namesNothing && request.commands != [.wingsuit(.stop)]
        }
        let text = String(said), found = WakePhrase.words(in: text)
        // What comes after it doesn't matter: it is for Claude to hear.
        if found.prefix(mostWords).contains(where: { isCommand(text[..<$0.range.upperBound]) }) { return .somethingElse }
        guard let last = found.last, found.count <= mostWordsBefore + 1 else { return .now }
        let goesOn = found.count <= mostWordsBefore && things.contains { isCommand(text[..<last.range.upperBound] + " " + $0) }
        // Recognition writes a word before it has heard the end of it: “stop the time”, then “stop the timer”.
        let isCutOff = found.count > 1 && allThings.contains { $0 != last.key && $0.hasPrefix(last.key) && isCommand(text[..<last.range.lowerBound] + $0) }
        guard goesOn || isCutOff else { return .now }
        // Only a bare “stop” is as likely to be all there is. “Arrête la” isn't, though it can be “arrête là”.
        return .soon(found.count == 1 ? quiet : quietInTheMiddle)
    }
}
