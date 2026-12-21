import Foundation

/// Tells sound that is probably someone talking from the steady sound of the room,
/// from how loud each piece of the microphone's sound is.
///
/// It keeps track of how loud the background is. A quieter moment lowers that level
/// at once; louder sound raises it only slowly, about a decibel a second, so that
/// someone who keeps talking is not taken for the background. Sound counts as
/// speech-like when it is well above the background, and not very quiet in itself.
///
/// Times are in seconds, on any clock that only goes forward.
struct VoiceActivity: Equatable {
    /// Speech-like sound is at least this much louder than the background, in decibels.
    static let margin = 10.0
    /// Sound quieter than this, in dBFS, is never taken for speech.
    static let quietest = -55.0
    /// How fast the background level follows louder sound, in decibels per second.
    static let risePerSecond = 1.0
    /// A microphone that delivers nothing at all, as when it is only starting up,
    /// says nothing about the room. Levels at or below this, in dBFS, are passed over.
    static let silence = -100.0

    /// How loud the background is, in dBFS. Nil until there has been sound to learn it from.
    private(set) var background: Double?
    /// When speech-like sound was last heard. Nil until it has been.
    private(set) var lastSpeechAt: Double?
    /// When the last sound that counted was heard.
    private var lastHeardAt: Double?
    /// Sound before this moment is passed over altogether: the microphone is settling,
    /// or Wingsuit's own start sound is playing.
    private(set) var ignoredUntil: Double

    init(ignoringUntil: Double = -.infinity) {
        ignoredUntil = ignoringUntil
    }

    /// Takes the level of one piece of sound, in dBFS, heard at `time`.
    /// Returns whether it sounded like speech.
    @discardableResult
    mutating func hear(_ level: Double, at time: Double) -> Bool {
        guard !level.isNaN, level > Self.silence, time >= ignoredUntil else { return false }
        let level = min(level, 0)    // nothing a microphone delivers is louder than full scale
        let speechLike = background.map { level >= $0 + Self.margin } == true && level >= Self.quietest

        if let background {
            // Down at once; up slowly, and never past the sound itself.
            let elapsed = max(0, time - (lastHeardAt ?? time))
            self.background = level <= background ? level : min(level, background + Self.risePerSecond * elapsed)
        } else {
            background = level
        }
        lastHeardAt = max(lastHeardAt ?? time, time)
        if speechLike { lastSpeechAt = max(lastSpeechAt ?? time, time) }
        return speechLike
    }

    /// Sound until `time` is passed over, for example while a sound of Wingsuit's own plays.
    mutating func ignore(until time: Double) {
        ignoredUntil = max(ignoredUntil, time)
    }

    /// Another microphone has taken over: its background is learnt anew.
    /// When speech-like sound was last heard is kept.
    mutating func forgetBackground() {
        background = nil
        lastHeardAt = nil
    }
}

/// When listening ends by itself, rather than when the user lets go of the shortcut.
struct ListeningTimings: Equatable {
    /// With no words at all, listening ends after this long, in seconds...
    var firstWords: Double
    /// ...unless speech-like sound is going on then. It then waits for words up to this long in all.
    var longestWithoutWords: Double
    /// Speech-like sound counts as going on for this long after it was heard.
    var speechLingers: Double = 0.6
    /// After words, listening ends once there have been no new ones, nor speech-like sound, for this long.
    var quiet: Double
    /// After words, speech-like sound with no new words counts for at most this long. Someone talking
    /// is soon made out; sound that goes on without words, such as a television, is not the user.
    var soundWithoutNewWords: Double = 4
    /// Listening ends after this long whatever is going on. Nil: there is no limit of its own.
    var longest: Double?
    /// Whether speech-like sound counts, as well as recognised words.
    var hearsSound: Bool

    /// Someone who said something less than this long ago may still be talking, in seconds.
    static let stillTalking = 1.0

    /// The chat's microphone button, as it has always been.
    static let microphoneButton = ListeningTimings(firstWords: 7, longestWithoutWords: 7, quiet: 2, longest: nil, hearsSound: false)
    /// A single press of the shortcut.
    static let pressOnce = ListeningTimings(firstWords: 3, longestWithoutWords: 8, quiet: 3, longest: 60, hearsSound: true)

    /// Listening on after a reply goes on for at most this long, in seconds: nobody asked for it, and the
    /// sound of a room, such as a television, could otherwise keep it going for a minute.
    static let longestFollowUp = 15.0

    /// The same, for listening on after a reply: as long at most as `longestFollowUp`.
    var forFollowUp: ListeningTimings {
        var timings = self
        timings.longest = min(longest ?? Self.longestFollowUp, Self.longestFollowUp)
        return timings
    }

    enum Verdict: Equatable {
        /// Listening goes on. Look again at this time at the latest.
        case listen(until: Double)
        /// Words were said, and it has been quiet since.
        case done
        /// Nothing was said.
        case nothingSaid
        /// Listening has gone on for as long as it may.
        case tooLong
    }

    /// Whether listening that began at `startedAt` should go on at `now`. `lastWordsAt` is
    /// when recognition last found new words, `lastSpeechAt` when speech-like sound was
    /// last heard; nil if never.
    func verdict(startedAt: Double, now: Double, lastWordsAt: Double?, lastSpeechAt: Double?) -> Verdict {
        let cap = longest.map { startedAt + $0 } ?? .infinity
        if now >= cap { return .tooLong }
        let speech = soundThatCounts(lastWordsAt: lastWordsAt, lastSpeechAt: lastSpeechAt)
        let end: Double
        if let lastWordsAt {
            // The quiet counts from whichever came last: the words, or sound that may be more of them.
            end = max(lastWordsAt, speech ?? -.infinity) + quiet
            if now >= end { return .done }
        } else {
            // Someone who is talking, though no words have been made out yet, is given longer.
            let talking = (speech ?? -.infinity) + speechLingers
            end = min(max(startedAt + firstWords, talking), startedAt + max(longestWithoutWords, firstWords))
            if now >= end { return .nothingSaid }
        }
        return .listen(until: min(end, cap))
    }

    /// Whether the user may still have been talking at `now`, so that what was heard may not be all of it:
    /// there were new words a moment ago, or speech-like sound. Sound counts here however long it has gone
    /// on without new words. That it stops keeping listening going only means listening does not go on
    /// for ever; it can still be the user, with their words not made out yet.
    func mayStillBeTalking(now: Double, lastWordsAt: Double?, lastSpeechAt: Double?) -> Bool {
        let sound = hearsSound ? lastSpeechAt : nil
        let latest = max(lastWordsAt ?? -.infinity, sound ?? -.infinity)
        return now - latest < Self.stillTalking
    }

    /// When speech-like sound that counts was last heard, if any did.
    private func soundThatCounts(lastWordsAt: Double?, lastSpeechAt: Double?) -> Double? {
        guard hearsSound, let lastSpeechAt else { return nil }
        guard let lastWordsAt else { return lastSpeechAt }
        return min(lastSpeechAt, lastWordsAt + soundWithoutNewWords)
    }
}

/// What one press of the shortcut does while "Press once to talk" is on.
enum ShortcutPress: Equatable {
    /// A second press soon after the one that started listening. Listening stops, and
    /// the press does what a tap does with the switch off: it opens the chat, or puts it away.
    case doublePress
    /// Listening is going on: what has been heard goes now.
    case finishListening
    /// Claude is working, or the last words are still being worked out: the press does
    /// what it does with the switch off.
    case asWithSwitchOff
    case startListening

    /// Two presses are never taken for a double press when further apart than this, in seconds...
    static let longestDoublePress = 0.8
    /// ...and always when closer together than this.
    static let shortestDoublePress = 0.4

    /// Two presses closer together than this, in seconds, are a double press: as for a double click
    /// at the speed set on this Mac, `doubleClick` seconds, within limits. Pressing keys together
    /// twice takes longer than clicking twice, and a long wait would hold up the start sound,
    /// and pressing again to send.
    static func doublePressInterval(doubleClick: Double) -> Double {
        guard doubleClick.isFinite else { return shortestDoublePress }
        return min(max(doubleClick, shortestDoublePress), longestDoublePress)
    }

    /// - Parameters:
    ///   - sinceStartingPress: seconds since the press that started listening, if no other press came since.
    ///   - doublePressInterval: two presses closer together than this, in seconds, are a double press.
    ///   - isListening: the microphone is on, or about to be.
    ///   - isFinishing: the microphone is off, and the last words are being worked out.
    ///   - isBusy: Claude is working on a request.
    static func action(sinceStartingPress: Double?, doublePressInterval: Double,
                       isListening: Bool, isFinishing: Bool, isBusy: Bool) -> ShortcutPress {
        if let since = sinceStartingPress, since >= 0, since < doublePressInterval { return .doublePress }
        if isListening { return .finishListening }
        if isFinishing || isBusy { return .asWithSwitchOff }
        return .startListening
    }
}

/// Where the dot that shows while Wingsuit listens goes: at the top middle of the screen
/// with the menu bar, in the middle of the menu bar, or just below the notch if the screen
/// has one, where it can be seen. AppKit's coordinates: y grows upward.
enum ListeningDotPlacement {
    /// Room between the notch and the dot, in points.
    static let gapBelowNotch: CGFloat = 4

    /// The middle of the dot.
    /// - Parameters:
    ///   - screen: the frame of the screen with the menu bar.
    ///   - menuBarHeight: how tall its menu bar is, as far as can be told from the space it takes up.
    ///     Less than `shortestMenuBar` when the menu bar hides itself.
    ///   - notchHeight: how far the notch reaches down from the top; 0 without one.
    ///   - fallbackMenuBarHeight: how tall the menu bar is when it shows, if it hides itself.
    static func center(screen: CGRect, menuBarHeight: CGFloat, notchHeight: CGFloat,
                       dotDiameter: CGFloat, fallbackMenuBarHeight: CGFloat = 24) -> CGPoint {
        if notchHeight > 0 {
            return CGPoint(x: screen.midX, y: screen.maxY - notchHeight - gapBelowNotch - dotDiameter / 2)
        }
        let barHeight = menuBarHeight >= shortestMenuBar ? menuBarHeight : fallbackMenuBarHeight
        return CGPoint(x: screen.midX, y: screen.maxY - barHeight / 2)
    }

    /// No menu bar is less tall than this, in points.
    static let shortestMenuBar: CGFloat = 16

    /// Which of `count` screens get a dot, the first being the one with the menu bar: only that one,
    /// or, when each display has Spaces of its own and so a menu bar of its own, every one.
    static func screensWithDot(count: Int, separateSpaces: Bool) -> Range<Int> {
        0..<(separateSpaces ? max(count, 0) : min(max(count, 0), 1))
    }
}
