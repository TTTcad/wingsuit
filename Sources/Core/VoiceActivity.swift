import Foundation

/// Tells sound that is probably someone talking from the steady sound of the room,
/// from how loud each piece of the microphone's sound is.
///
/// It keeps track of how loud the background is. A quieter moment lowers that level
/// at once; louder sound raises it only slowly, about a decibel a second, so that
/// someone who keeps talking is not taken for the background. Sound counts as
/// speech-like when it is well above the background, and not very quiet in itself.
///
/// It also tells an “umm” from other sounds: speech-like sound that is steady and voiced (see
/// `VoicedSound`), and has gone on for at least `shortestFiller`, as when someone holds an
/// “ummm” while they think. A grunt, a cough, a laugh or a click is speech-like, but no “umm”.
/// Steady voiced sound that is shorter may still be a voice: a word, or the start of one, as
/// well as a grunt or a laugh.
///
/// With “Focus on the closest voice” on, it is told what is known of that one, too (see `NearVoice`). As soon as others are known to
/// be there, only the closest counts for when the user was last heard. Until then it makes no difference.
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
    /// Steady voiced sound is an “umm” once it has gone on for this long, in seconds. A grunt is shorter.
    static let shortestFiller = 0.5
    /// Steady voiced sound this long, in seconds, may be the user's voice: a syllable, short as some are, as well as a
    /// grunt or a laugh. Shorter, it is more likely a knock, or the clatter of a keyboard. `VoicedSound` counts in steps
    /// of 10 milliseconds: this is 6 of them, as a number between two counts is never rounded the wrong way.
    static let shortestVoice = 0.055
    /// The end of what is said may have no steady voice in it: an “s”, or a voice that creaks as it fades. Speech-like sound that
    /// goes on after a voice is still the user's for this long at most, in seconds...
    static let longestEnd = 0.7
    /// ...unless there is a pause in between that is longer than those within words.
    static let pauseWithinWords = 0.25
    /// Sound that is this much softer than the voice before it, in decibels, isn't the user's, but a keyboard's, say. The soft end of
    /// a word is louder than that.
    static let softestEnd = 22.0

    /// How loud the background is, in dBFS. Nil until there has been sound to learn it from.
    private(set) var background: Double?
    /// When speech-like sound was last heard, whoever made it. Nil until it has been.
    private(set) var lastSpeechAt: Double?
    /// The same, but only what may be the user's.
    var lastUserSpeechAt: Double? { closest.map(\.kept) ?? (nobodyIsNear ? nil : lastSpeechAt) }
    /// When an “umm” was last heard: speech-like sound that had been steady and voiced for at least
    /// `shortestFiller` by then. While one goes on, this keeps up with it; once it ends, it is when it ended.
    /// Nil until one has been heard.
    var lastFillerAt: Double? { closest.map { one in fillers.last { $0 <= one.kept + Self.soundComesLate } } ?? any.lastFillerAt }
    /// When a voice was last heard: speech-like sound that had been steady and voiced for at least `shortestVoice`.
    /// Every “umm” is one. Nil until one has been heard.
    var lastVoiceAt: Double? { closest?.heard ?? any.lastVoiceAt }
    /// When what was said with that voice ended: see `longestEnd`. While sound is passed over, that can be later than now. Nil until
    /// a voice has been heard.
    var voiceEndedAt: Double? { closest.map { talksOn(from: $0.heard) } ?? any.voiceEndedAt }
    /// When speech-like sound was last heard that may be the user's, as it isn't much softer than the voice before: see
    /// `softestEnd`. Until there has been a voice, any may be. Nil until there has been some.
    var lastUserSoundAt: Double? { closest?.kept ?? any.lastUserSoundAt }
    /// How loud the voice was at its loudest lately, in dBFS.
    private var voiceLevel: Double?
    /// When the steady voiced sound going on at the end of the last piece of sound began, if that piece was
    /// speech-like; nil while there is none. It may be too short yet to tell whether it is a voice.
    var voicedSince: Double? { near?.report.isSomebodyElse == true ? nil : any.voicedSince }

    /// The same, whoever's sound it is.
    private struct Heard: Equatable { var lastFillerAt: Double?, lastVoiceAt: Double?, voiceEndedAt: Double?, lastUserSoundAt: Double?, voicedSince: Double? }
    private var any = Heard()
    /// When an “umm” could be heard lately, whoever's: which was the user's may only be known later.
    private var fillers: [Double] = []
    private static let fillersKept = 200
    /// What was known of the closest voice after the last piece of sound, and when that was heard.
    private struct Near: Equatable { var report: NearReport, at: Double }
    private var near: Near?
    /// Since when sound is passed over, if whoever talked then is taken to talk on.
    private var talksOnSince: Double?
    /// A piece of sound ends this long before it is heard at the most, in seconds, and what is known of the closest voice is that much more exact.
    private static let soundComesLate = 0.15

    /// When the closest voice, and any that can't be told from it, was last heard; nil as long as all goes by whoever can be heard.
    private var closest: (heard: Double, kept: Double)? {
        guard let near, near.report.othersAreThere, let heard = near.report.heardAgo else { return nil }
        return (near.at - heard, near.at - min(heard, near.report.keptAgo ?? heard))
    }
    /// Only others have been heard, and nobody near.
    private var nobodyIsNear: Bool { near != nil && !somebodyWasNear }
    private var somebodyWasNear = false

    /// Words of the user's come in this long after they were last heard at most, in seconds. Later ones were said by somebody else.
    static let longestForUsersWords = 1.0
    /// When words that came in at `time` count as heard, for the quiet that ends listening.
    func whenSaid(_ time: Double) -> Double { closest.map { min(time, keptLately.reduce($0.kept) { max($0, $1.kept) } + Self.longestForUsersWords) } ?? time }
    /// Words come in about this long after they were said, in seconds: as a rule 0.2 to 0.4.
    static let wordsComeAfter = 0.3
    /// Another recognition has just written what was said before in another way (see `CatchingUp`). When that counts as said: as before, if nobody has talked since the
    /// last new words, `before`; otherwise as if it had come in as words do.
    func whenHeardAnew(before: Double?, now: Double) -> Double {
        guard let heard = [lastVoiceAt, lastUserSoundAt].compactMap({ $0 }).max() else { return now }
        if let before, before >= heard { return min(before, now) }
        return min(heard + Self.wordsComeAfter, now)
    }

    /// How far a level, in dBFS, stands out from the background, for showing that somebody is heard: 0 for a fan, which moves by a few decibels, 1 for a voice.
    /// A soft voice in a room with a fan is close to that one.
    func standsOut(_ level: Double) -> Double {
        guard let background, level >= Self.quietest else { return 0 }
        return min(max((level - background - 3) / 5, 0), 1)
    }

    /// What was known of late of when anybody was last heard whose words stay in. Often it is learnt bit by bit that others were talking: listening doesn't
    /// end in the middle of that, with half of their words.
    private var keptLately: [Kept] = []
    private struct Kept: Equatable { var at: Double, kept: Double }
    /// It has to be so for this long, in seconds.
    static let settles = 0.4

    private func talksOn(from heard: Double) -> Double {
        guard let since = talksOnSince, heard > since - Self.pauseWithinWords - Self.soundComesLate else { return heard }
        return max(heard, ignoredUntil)
    }
    /// When the last sound that counted was heard.
    private var lastHeardAt: Double?
    /// Sound before this moment is passed over altogether: the microphone is settling,
    /// or Wingsuit's own start sound is playing.
    private(set) var ignoredUntil: Double

    init(ignoringUntil: Double = -.infinity) {
        ignoredUntil = ignoringUntil
    }

    /// Takes the level of one piece of sound, in dBFS, heard at `time`, and, as `VoicedSound` tells, `voicedFor`: for
    /// how long, in seconds, steady voiced sound had gone on at the most in it (0 if it was not voiced); and
    /// `stillVoicedFor`: for how long the steady voiced sound still going on at its end had (0 if none was).
    /// Without that, voiced sound is taken to go on. `near`: what is known of the closest voice by then, if anybody tells
    /// it. Returns whether it sounded like speech.
    @discardableResult
    mutating func hear(_ level: Double, voicedFor: Double = 0, stillVoicedFor: Double? = nil, near: NearReport? = nil, at time: Double) -> Bool {
        self.near = near.map { Near(report: $0, at: time) }
        if near?.mayBeNear == true { somebodyWasNear = true }
        keptLately = near == nil ? [] : keptLately.filter { time - $0.at < Self.settles } + [Kept(at: time, kept: closest?.kept ?? time)]
        guard time >= ignoredUntil else { return false }
        // The latest piece of sound tells whether voiced sound is going on; one that comes in late does not.
        let isLatest = time >= (lastHeardAt ?? -.infinity)
        guard !level.isNaN, level > Self.silence else {
            if isLatest { any.voicedSince = nil }
            return false
        }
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
        // Only what was heard since sound counts again: what went before was passed over, such as Wingsuit's own sound.
        // Nonsense, such as a length that is not a number, counts for nothing.
        let counted = time - ignoredUntil
        let voiced = voicedFor >= 0 ? min(voicedFor, counted) : 0
        let stillVoiced = stillVoicedFor ?? voicedFor
        let goingOn = stillVoiced >= 0 ? min(stillVoiced, voiced) : 0
        if speechLike {
            let isVoice = voiced >= Self.shortestVoice
            if isVoice { voiceLevel = any.lastVoiceAt.map { time - $0 < 1 } == true ? max(voiceLevel ?? level, level) : level }
            let mayBeUser = level >= (voiceLevel ?? level) - Self.softestEnd
            if mayBeUser { any.lastUserSoundAt = max(any.lastUserSoundAt ?? time, time) }
            if isVoice {
                any.lastVoiceAt = max(any.lastVoiceAt ?? time, time)
                any.voiceEndedAt = max(any.voiceEndedAt ?? time, time)
            } else if mayBeUser, let lastVoiceAt = any.lastVoiceAt, let ended = any.voiceEndedAt, time > ended,
                      time - ended <= Self.pauseWithinWords, time - max(lastVoiceAt, ignoredUntil) <= Self.longestEnd {
                any.voiceEndedAt = time
            }
        }
        if speechLike, voiced >= Self.shortestFiller {
            any.lastFillerAt = max(any.lastFillerAt ?? time, time)
            if near != nil { fillers = fillers.suffix(Self.fillersKept) + [time] }
        }
        if isLatest { any.voicedSince = speechLike && goingOn > 0 ? time - goingOn : nil }
        return speechLike
    }

    /// Sound until `time` is passed over, for example while a sound of Wingsuit's own plays.
    mutating func ignore(until time: Double) {
        guard time > ignoredUntil else { return }
        // Whoever is talking just now is taken to talk on meanwhile, as nobody can tell.
        if let ended = any.voiceEndedAt, let lastHeardAt, lastHeardAt - ended <= Self.pauseWithinWords { any.voiceEndedAt = time }
        talksOnSince = lastHeardAt
        ignoredUntil = time
        // What goes on meanwhile does not count: voiced sound counts again from then on.
        any.voicedSince = nil
    }

    /// Another microphone has taken over: its background is learnt anew, and it hears voiced sound anew.
    /// When speech-like sound, a voice and an “umm” were last heard is kept.
    mutating func forgetBackground() {
        any = Heard(lastFillerAt: lastFillerAt, lastVoiceAt: lastVoiceAt, voiceEndedAt: voiceEndedAt, lastUserSoundAt: lastUserSoundAt)
        near = nil
        keptLately = []
        fillers = []
        talksOnSince = nil
        background = nil
        voiceLevel = nil
        lastHeardAt = nil
    }
}

/// When listening ends by itself, rather than when the user lets go of the shortcut.
///
/// Only the user talking keeps it listening: new words from speech recognition, “umm” and the like among them, and an
/// “umm” held while they think, which recognition may write nothing for (see `VoiceActivity.lastFillerAt`). Other
/// sounds, such as a grunt, a cough, a laugh, a clap or the clatter of a keyboard, do not. Recognition takes a moment
/// to make out words, though: a voice heard just as listening would end may be more words, and is given that moment,
/// a second at most (see `longestWaitForWords`).
struct ListeningTimings: Equatable {
    /// With no words at all, listening ends after this long, in seconds...
    var firstWords: Double
    /// ...unless an “umm” is going on then. It then waits for words up to this long in all.
    var longestWithoutWords: Double
    /// Before any words, an “umm” counts as going on for this long after it was last heard.
    var speechLingers: Double = 0.6
    /// After words, listening ends once there have been no new ones, nor an “umm”, for this long.
    var quiet: Double
    /// After words, an “umm” with no new words counts for at most this long after them. Someone thinking aloud soon
    /// goes on with words; voiced sound that goes on and on without them, such as a television, is not the user.
    var soundWithoutNewWords: Double = 4
    /// Listening ends after this long whatever is going on. Nil: there is no limit of its own.
    var longest: Double?
    /// Whether an “umm” held without words counts, as well as recognised words, and a voice just as listening would end.
    var hearsSound: Bool

    /// Someone who said something less than this long ago may still be talking, in seconds.
    static let stillTalking = 1.0
    /// A voice heard just as listening would end, other than an “umm”, counts as going on for this long after it was
    /// last heard, in seconds: it may be words that speech recognition has not made out yet...
    static let voiceLingers = 0.6
    /// ...but listening goes on for it, and for voiced sound too short yet to tell, by this much at most, in seconds.
    /// A grunt, a laugh or a cough just then holds it up no longer than that; anywhere else, not at all.
    static let longestWaitForWords = 1.0
    /// The microphone's sound comes in pieces, each heard by this long after it ends at the latest, in seconds. Voiced
    /// sound going on just as listening would end is given this long, besides `VoiceActivity.shortestVoice`, to tell
    /// whether it is a voice.
    static let soundComesWithin = 0.15
    /// An “umm” heard less than this long ago is still going on, in seconds.
    static let fillerGoesOn = 0.5

    /// The chat's microphone button: it waits longer for the first words, and ends after a shorter quiet.
    static let microphoneButton = ListeningTimings(firstWords: 7, longestWithoutWords: 7, quiet: 2, longest: nil, hearsSound: true)
    /// A single press of the shortcut.
    static let pressOnce = ListeningTimings(firstWords: 3, longestWithoutWords: 8, quiet: 3, longest: 60, hearsSound: true)

    /// Listening on after a reply goes on for at most this long, in seconds: nobody asked for it, and the
    /// sound of a room, such as a television, could otherwise keep it going for a minute.
    static let longestFollowUp = 15.0

    /// The same, but a quiet of `seconds` after words is enough to end it, if that is shorter: for words that say all
    /// there is to say as they are, such as “stop”. Nil: the same.
    func ending(afterQuiet seconds: Double?) -> ListeningTimings {
        guard let seconds else { return self }
        var timings = self
        timings.quiet = min(quiet, seconds)
        return timings
    }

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

    /// Whether listening that began at `startedAt` should go on at `now`. `lastWordsAt` is when recognition last found
    /// new words, `lastFillerAt` when an “umm” was last heard, and `lastVoiceAt` when a voice was; nil if never.
    /// `voicedSince` is when the steady voiced sound going on now began; nil while there is none. See `VoiceActivity`.
    /// Other sounds have no say.
    func verdict(startedAt: Double, now: Double, lastWordsAt: Double?, lastFillerAt: Double?,
                 lastVoiceAt: Double? = nil, voicedSince: Double? = nil) -> Verdict {
        let cap = longest.map { startedAt + $0 } ?? .infinity
        if now >= cap { return .tooLong }
        let filler = fillerThatCounts(lastWordsAt: lastWordsAt, lastFillerAt: lastFillerAt)
        // When it ends by the words and an “umm”; and the latest it may end.
        let byWords: Double, latest: Double
        if let lastWordsAt {
            // The quiet counts from whichever came last: the words, or the end of an “umm” after them.
            byWords = max(lastWordsAt, filler ?? -.infinity) + quiet
            latest = cap
        } else {
            // Someone who says “ummm”, with no words made out yet, is given longer.
            latest = min(startedAt + max(longestWithoutWords, firstWords), cap)
            byWords = min(max(startedAt + firstWords, (filler ?? -.infinity) + speechLingers), latest)
        }
        var end = byWords
        if hearsSound {
            let mostForWords = min(byWords + Self.longestWaitForWords, latest)
            // A voice just then may be more words, which recognition makes out a moment later. An “umm” is not waited
            // for this way: it counts by itself, for as long as it may.
            if let lastVoiceAt, lastVoiceAt > (lastFillerAt ?? -.infinity) {
                end = max(end, min(lastVoiceAt + Self.voiceLingers, mostForWords))
            }
            // Voiced sound going on then, too short yet to tell whether it is a voice, is given the moment that takes.
            if now >= end, let voicedSince, voicedSince < end {
                end = max(end, min(voicedSince + VoiceActivity.shortestVoice + Self.soundComesWithin, mostForWords))
            }
        }
        if now >= end { return lastWordsAt == nil ? .nothingSaid : .done }
        return .listen(until: min(end, cap))
    }

    /// Whether the user may still have been talking at `now`, so that what was heard may not be all of it, and
    /// should not go by itself: there were new words a moment ago, or an “umm” is still going on (`lastFillerAt`: when
    /// one was last heard; see `VoiceActivity.lastFillerAt`). An “umm” counts however long it has gone on without new
    /// words: one that goes on and on stops keeping listening going only so that listening does not go on for ever.
    /// Other sounds do not count, a grunt or a cough just before the end among them: they are no reason to hold back
    /// what was said.
    func mayStillBeTalking(now: Double, lastWordsAt: Double?, lastFillerAt: Double?) -> Bool {
        if let lastWordsAt, now - lastWordsAt < Self.stillTalking { return true }
        guard hearsSound, let lastFillerAt else { return false }
        return now - lastFillerAt < Self.fillerGoesOn
    }

    /// When an “umm” that counts was last heard, if one did.
    private func fillerThatCounts(lastWordsAt: Double?, lastFillerAt: Double?) -> Double? {
        guard hearsSound, let lastFillerAt else { return nil }
        guard let lastWordsAt else { return lastFillerAt }
        return min(lastFillerAt, lastWordsAt + soundWithoutNewWords)
    }
}

/// What one press of the shortcut does while "Press once to talk" is on.
enum ShortcutPress: Equatable {
    /// A second press soon after the one that started listening. Listening stops, and
    /// the press does what a tap does with the switch off: it opens the chat, or puts it away.
    case doublePress
    /// Listening is going on: what has been heard goes now.
    case finishListening
    /// Claude is just stopping, or the last words are still being worked out: the press does
    /// what it does with the switch off. While Claude works, a press talks to it as at any other time.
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
    ///   - isBusy: Claude is stopping what it was doing.
    static func action(sinceStartingPress: Double?, doublePressInterval: Double,
                       isListening: Bool, isFinishing: Bool, isBusy: Bool) -> ShortcutPress {
        if let since = sinceStartingPress, since >= 0, since < doublePressInterval { return .doublePress }
        if isListening { return .finishListening }
        if isFinishing || isBusy { return .asWithSwitchOff }
        return .startListening
    }

    /// This soon after the microphone went off, in seconds, nobody can have heard the stop sound yet and pressed the shortcut because of it.
    static let tooSoonToHaveHeard = 0.4

    /// Whether the press was meant to send what has just gone by itself. That is on its way already, so the press does nothing: it would begin another
    /// listening, which Claude waits for, or open the chat.
    /// - Parameters:
    ///   - sinceEndedByItself: how many seconds ago listening ended with words to send, if the user hadn't ended it.
    ///   - isFinishing: the last words are still being worked out.
    static func comesTooLateToSend(sinceEndedByItself: Double?, isFinishing: Bool, within seconds: Double = tooSoonToHaveHeard) -> Bool {
        guard let sinceEndedByItself, sinceEndedByItself >= 0 else { return false }
        return isFinishing || sinceEndedByItself < seconds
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
