import Foundation

/// Words such as “pause”, “skip this”, “the next one” and “a bit darker”, which don't say what they are about. With nothing
/// going on, that is the music, or the screen. While Claude works, or just after it has asked or done something, it is as
/// often that: see `InstantRules`.
enum InstantBareWords {
    /// With one of these, it is said: “pause the music”, “next song”, “make the screen darker”. Not “playing”, which Claude
    /// may be doing itself, in a game.
    private static let things: Set<String> = [
        "music", "song", "songs", "track", "tune", "video", "podcast", "audio", "movie", "show", "episode", "playback", "sound",
        "musique", "chanson", "piste", "morceau", "titre", "balado", "film", "lecture", "son",
        "screen", "display", "monitor", "brightness", "ecran", "luminosite",
    ]
    private static let skips: Set<String> = ["skip", "passe", "passer", "passez", "passes", "saute", "sauter", "sautez", "sautes"]

    /// Whether the words `keys` that `commands` were made of leave out what they are about.
    static func nameNothing(_ keys: [String], for commands: [InstantCommand]) -> Bool {
        commands.contains { $0.kind == .media || $0.kind == .brightness } && !keys.contains(where: things.contains)
    }

    /// Of those, the ones that may be about what Claude has just said or done: “the next one”, “darker”. “Pause” and “skip
    /// this” are about the music it has just put on.
    static func pointBack(_ keys: [String], for commands: [InstantCommand]) -> Bool {
        commands.contains { [.media(.nextIfPlaying), .media(.previousIfPlaying)].contains($0) || $0.kind == .brightness }
            && !keys.contains(where: skips.contains)
    }
}
