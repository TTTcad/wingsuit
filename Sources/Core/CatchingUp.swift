import Foundation

/// Another recognition hears once more all that the one before it heard, now that more is known about whose words are whose (see `Rehearing`).
/// It hears a recording many times as fast as people talk. Until it has caught up, what the one before made out stands: on the screen, and when it is
/// told whether that is a whole command. From then on, only what this one makes out counts, though it may be less for good: somebody else's words are gone.
struct CatchingUp: Equatable {
    /// It has caught up after this long, in seconds, and a twentieth of the sound it hears again. In recordings, nine in ten had by then, and the
    /// rest a moment later.
    static let head = 0.2
    static let timesAsFast = 20.0
    /// When it has made out nothing at all this long after that, though the one before had, there is nothing to make out: whatever it was given isn't
    /// a voice, but a door or a cough, say. Words are made out a second after they are said at the latest.
    static let longestSilence = 1.2

    /// When it began, and how much sound it hears again, in seconds.
    let startedAt: Double
    let seconds: Double
    /// It has said something.
    private(set) var hasReported = false

    init(startedAt: Double, seconds: Double) {
        self.startedAt = startedAt
        self.seconds = max(seconds, 0)
    }

    /// By then it has caught up.
    var latest: Double { startedAt + Self.head + seconds / Self.timesAsFast }

    mutating func reported() { hasReported = true }

    /// Whether it has caught up at `now`: once it has had the time, or its words show that it has. `before` is what the one before had made out,
    /// `text` what it has so far.
    func isDone(at now: Double, before: String, text: String) -> Bool {
        guard hasReported else { return false }
        if now >= latest { return true }
        let old = SpokenText.words(before), new = SpokenText.words(text)
        // The same last words: what came before them was somebody else's. A single one, such as “the”, is said too often to tell.
        return new.count >= old.count || (new.count > 1 && new.suffix(2) == old.suffix(2))
    }

    /// Some take longer than that, and what they have written by then may be the beginning of more: up to this much longer, in seconds.
    static let longestTail = 1.0

    /// It has had more than enough time, and said nothing.
    func saysNothing(at now: Double) -> Bool { !hasReported && now >= latest + Self.longestSilence }

    /// When to look again, should no report come until then.
    var looksAgainAt: Double { hasReported ? latest : latest + Self.longestSilence }
}
