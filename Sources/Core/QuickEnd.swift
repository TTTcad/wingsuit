import Foundation

/// When a whole command, such as “volume up”, goes, while the microphone is on and the user may still go on talking.
///
/// Recognition makes out the last word late: in recordings, 0.4 seconds after it was said as a rule, and up to a second. Told that
/// the sound is over, though, it says all it has made out within a tenth of a second. So once what was heard is a whole
/// command and the voice has been quiet for a moment, recognition is asked for its last word: the sound it gets ends there. The
/// microphone stays on, and the sound from then on is kept (`SoundRelay.hold`). If the answer is a whole command, too, and
/// nobody talks again, it goes. Otherwise another recognition goes on with the sound kept, and what the first one heard stays
/// in front of it, as if nothing had happened.
///
/// This only decides; the listeners do it. Times are in seconds, on any clock that only goes forward.
struct QuickEnd: Equatable {
    /// Recognition is asked once the voice has been quiet for this long. In 167 of 168 recordings, sound that ended then was
    /// understood as well as with quiet after it.
    static let quietBeforeAsking = 0.35
    /// Right after “Hey Wingsuit”, while the start sound waits for it, it is asked sooner: a command said in the same breath is over
    /// by then as a rule, and asking too soon costs nothing. It doesn't go sooner for that: only after this long, which is about when
    /// the answer comes otherwise.
    static let quietInOneBreath = 0.2
    static let quietToGoInOneBreath = 0.4
    /// It is given this long to answer. In recordings it took 0.11 seconds at most on this Mac, and 0.28 at Apple's servers.
    static let usualWait = 0.5
    /// It is given longer once the user has ended listening themselves, as nothing more can come then, and their last word may still
    /// be on its way. In recordings that ended early it took up to 0.52 seconds.
    static let longestWaitOnceStopped = 1.0
    /// When the user goes on talking, there is no hurry: it is given this long to say what it made out before that.
    static let longestWaitToGoOn = 2.0
    /// It is asked this often at most while the user goes on talking; after that, commands go as without it.
    static let mostTimes = 3
    /// The next recognition also hears this much of the sound from before the last was asked: enough for the start of a word said
    /// just then, too little for the end of the one before.
    static let soundKept = 0.2
    /// Words come in this long after they were said at most. A voice that was heard earlier wasn't theirs: they were whispered, or it
    /// couldn't be told. Then nobody can say when it has been quiet, and commands go as without all this.
    static let longestForWords = 1.2
    /// While Wingsuit's own start sound plays, nobody can tell whether the user is talking. This long after it, it is clear again.
    static let clearAfterSound = 0.2
    /// Sound that may be somebody beginning to talk is given this long to turn out as a voice...
    static let momentToTell = 0.1
    /// ...and holds a command back for this long at most, as it may be a door or a keyboard.
    static let longestHoldForSound = 0.4

    private enum State: Equatable {
        /// Recognition hears what the microphone hears.
        case listening
        /// Recognition was told that the sound is over.
        case asked(at: Double)
        /// It has said its last word on what was heard until `askedAt`, or, if not `isCertain`, it has broken down.
        case answered(askedAt: Double, at: Double, isCertain: Bool)
    }
    private var state = State.listening
    /// When there were last new words when it was asked.
    private var wordsBeforeAt: Double?
    /// `usualWait`, but longer in the self-test, as a busy Mac takes its time.
    private let longestWait: Double

    init(longestWait: Double = QuickEnd.usualWait) { self.longestWait = longestWait }

    /// How often it was asked since listening began, and whether it was right after “Hey Wingsuit”, which is once at most.
    private(set) var times = 0
    private var wasAskedInOneBreath = false
    /// Listening goes on whatever the answer is.
    private var goesOn = false
    /// The answer takes this much longer, as whoever was asked first hears it all once more.
    private var extraWait = 0.0

    /// What a listener knows at a moment.
    struct Facts: Equatable {
        /// What was heard so far is a whole command, and this is what is known of it; nil if it isn't one.
        var command: CommandQuiet?
        /// When there were last new words, a voice, the end of what was said with it, any sound that may be the user's, and an
        /// “umm”: see `VoiceActivity`.
        var lastWordsAt: Double?
        var lastVoiceAt: Double?
        var voiceEndedAt: Double?
        var lastSoundAt: Double?
        var lastFillerAt: Double?
        /// Since when voiced sound has been going on that is too short yet to tell whether it is a voice.
        var voicedSince: Double?
        /// Sound until then was passed over, as Wingsuit's own was playing: see `VoiceActivity.ignoredUntil`.
        var ignoredUntil: Double?
        /// “Hey Wingsuit” was just heard, and the start sound waits: what was said in the same breath may be all there is.
        var isInOneBreath = false
        /// Another recognition has only just heard all of it once more, faster than it was said: what it has written so far may be the beginning of what it
        /// has to say, however long ago it was said.
        var mayHaveMore = false
        /// Others can be heard, too, and the voice is the closest: no television's.
        var isClosestVoice = false
        /// When the words last said more than before, and weren't only written another way; nil where nobody keeps that.
        var newWordsAt: Double?
        /// When the user took over what was being listened to, with the shortcut.
        var takenOverAt: Double?

        fileprivate func hasVoice(since time: Double) -> Bool { lastVoiceAt.map { $0 > time } == true }
    }

    enum Step: Equatable {
        /// There is nothing to do for a command: listening goes by its own rules.
        case none
        /// Nothing yet; look again then, and whenever something is heard.
        case wait(until: Double)
        /// End the sound recognition gets, and keep what comes from now on.
        case ask
        /// The command goes.
        case go
        /// Another recognition goes on with the sound kept.
        case goOn
    }

    /// Recognition gets no sound: it was asked, and listening hasn't gone on since.
    var isAsking: Bool { state != .listening }
    /// It was asked and has yet to answer.
    var awaitsAnswer: Bool { if case .asked = state { return true } else { return false } }
    /// Somebody has talked since it was asked, or is beginning to: that sound was only kept, and no recognition has heard it yet.
    func hasKeptVoice(_ facts: Facts) -> Bool {
        switch state {
        case .listening: return false
        case .asked(let at), .answered(let at, _, _): return facts.hasVoice(since: at) || facts.voicedSince != nil
        }
    }

    /// What to do now. After `.ask` and `.goOn` it counts as done. `mayBecomeCommand`: whether what was heard so far, which is no whole
    /// command, may be the beginning of one that goes at once (`InstantBeginnings`). Only asked when it matters.
    mutating func next(_ facts: Facts, now: Double, mayBecomeCommand: () -> Bool = { false }) -> Step {
        switch state {
        case .listening:
            guard let lastWordsAt = facts.lastWordsAt else { return .none }
            guard let command = facts.command else {
                // “Volume”: “up” may have been said, and only not be written yet. That is asked once, as somebody who thinks about
                // the rest of a request makes many a pause.
                let isInOneBreath = facts.isInOneBreath && !wasAskedInOneBreath
                guard isInOneBreath || times == 0, let asksAt = asksAt(facts, lastWordsAt, now) else { return .none }
                guard now >= asksAt else { return .wait(until: asksAt) }
                // In one breath with “Hey Wingsuit”, hardly any of it is written yet, whatever it is.
                guard isInOneBreath || mayBecomeCommand() else { return .none }
                return ask(facts, lastWordsAt, now)
            }
            let latest = command.end(facts, lastWordsAt: lastWordsAt, now: now)
            guard now < latest else { return facts.mayHaveMore ? ask(facts, lastWordsAt, now) : .go }
            guard times < Self.mostTimes, let asksAt = asksAt(facts, lastWordsAt, now) else { return .wait(until: latest) }
            guard now >= asksAt else { return .wait(until: min(asksAt, latest)) }
            return ask(facts, lastWordsAt, now)

        case .asked(let askedAt):
            guard !goesOn, let command = facts.command, let lastWordsAt = facts.lastWordsAt, !facts.hasVoice(since: askedAt) else {
                // The user goes on, or it was no command after all. What was made out before that comes first.
                let latest = askedAt + Self.longestWaitToGoOn + extraWait
                guard now >= latest else { return .wait(until: latest) }
                startOver()
                return .goOn
            }
            let end = max(askedAt + longestWait + extraWait, command.end(facts, lastWordsAt: lastWordsAt, now: now))
            return now >= end ? .go : .wait(until: end)

        case .answered(let askedAt, let answeredAt, let isCertain):
            guard !goesOn, let command = facts.command, let lastWordsAt = facts.lastWordsAt, !facts.hasVoice(since: askedAt) else {
                startOver()
                return .goOn
            }
            var end = max(answeredAt, (facts.voiceEndedAt ?? lastWordsAt) + (facts.isInOneBreath ? max(command.atLeast, Self.quietToGoInOneBreath) : command.atLeast))
            if !isCertain || endsWithFiller(facts, askedAt: askedAt) {
                end = max(end, command.end(facts, lastWordsAt: lastWordsAt, now: now))
            } else if !command.goesAtOnce {
                // The words are certain, so the quiet counts from the voice, not from when they came in.
                end = max(end, (facts.voiceEndedAt ?? lastWordsAt) + command.seconds)
            }
            // Somebody may just be beginning to talk again.
            if now < end + Self.longestHoldForSound {
                if facts.voicedSince != nil { end = max(end, now + Self.momentToTell) }
                if let lastSoundAt = facts.lastSoundAt, lastSoundAt > askedAt { end = max(end, lastSoundAt + Self.momentToTell) }
            }
            return now >= end ? .go : .wait(until: end)
        }
    }

    /// When recognition may be asked: once the voice has been quiet for long enough. Nil if nobody can say when that was.
    private func asksAt(_ facts: Facts, _ lastWordsAt: Double, _ now: Double) -> Double? {
        guard let voiceEndedAt = facts.voiceEndedAt, voiceEndedAt > lastWordsAt - Self.longestForWords else { return nil }
        var asksAt = voiceEndedAt + (facts.isInOneBreath ? Self.quietInOneBreath : Self.quietBeforeAsking)
        if let ignoredUntil = facts.ignoredUntil, ignoredUntil > voiceEndedAt { asksAt = max(asksAt, ignoredUntil + Self.clearAfterSound) }
        if facts.voicedSince != nil { asksAt = max(asksAt, now + Self.momentToTell) }
        return asksAt
    }

    private mutating func ask(_ facts: Facts, _ lastWordsAt: Double, _ now: Double) -> Step {
        state = .asked(at: now)
        extraWait = 0
        wordsBeforeAt = lastWordsAt
        // Right after “Hey Wingsuit” it doesn't count: often nothing was said yet, and what comes then is only beginning.
        if facts.isInOneBreath, !wasAskedInOneBreath { wasAskedInOneBreath = true } else { times += 1 }
        return .ask
    }

    /// The last that was heard of the user was an “umm”: more is to come. It came after the words, as they were known when recognition
    /// was asked: a word said with a steady voice, such as “window”, can sound like an “umm” too, but is only written after that. So with
    /// the answer, as often as not: whatever sounded like that then was a word.
    private func endsWithFiller(_ facts: Facts, askedAt: Double) -> Bool {
        guard let lastFillerAt = facts.lastFillerAt, let lastVoiceAt = facts.lastVoiceAt, let wordsBeforeAt,
              facts.lastWordsAt.map({ $0 <= askedAt }) == true else { return false }
        return lastFillerAt > lastVoiceAt - Self.momentToTell && lastFillerAt > wordsBeforeAt
    }

    /// Recognition has given its last result, or given up. `isCertain`: it has said all it heard.
    mutating func answered(at now: Double, isCertain: Bool = true) {
        guard case .asked(let askedAt) = state else { return }
        state = .answered(askedAt: askedAt, at: now, isCertain: isCertain)
    }

    /// Whoever was asked just now hears it all once more before it can answer, which takes so many seconds.
    mutating func takesLonger(by seconds: Double) { extraWait = max(extraWait, seconds) }

    /// The user has something to add, and says so: whatever was heard so far doesn't go now.
    mutating func goOn() { goesOn = isAsking }

    /// Another recognition hears what the microphone does, also for a reason of its own, as when the microphone has changed.
    mutating func startOver() {
        state = .listening
        goesOn = false
    }

    /// When a command goes that was heard whole when the user ended listening themselves, at `stoppedAt`, should recognition not say
    /// its last word.
    func endWithoutAnswer(_ command: CommandQuiet, _ facts: Facts, stoppedAt: Double, now: Double) -> Double {
        max(stoppedAt + max(longestWait, Self.longestWaitOnceStopped),
            facts.lastWordsAt.map { command.end(facts, lastWordsAt: $0, now: now) } ?? stoppedAt)
    }
}

/// What is known of a whole command: see `InstantQuiet`.
struct CommandQuiet: Equatable {
    /// How long a quiet after it is enough, in seconds.
    var seconds: Double
    /// Nothing is likely to follow it: once it is certain that this is all that was said, it needs no quiet of its own.
    var goesAtOnce = false
    /// It still goes no sooner than this many seconds after the voice, as with “turn the volume up… to thirty”.
    var atLeast = 0.0

    /// When it goes by the words that came in, while recognition may still make out more.
    fileprivate func end(_ facts: QuickEnd.Facts, lastWordsAt: Double, now: Double) -> Double {
        InstantQuiet.end(quiet: seconds, lastWordsAt: lastWordsAt, lastVoiceAt: facts.voiceEndedAt, lastFillerAt: facts.lastFillerAt,
                         voicedSince: facts.voicedSince, isClosestVoice: facts.isClosestVoice, now: now)
    }
}

/// How long listening goes on after the user has let go of the shortcut, or pressed it again to send what they said.
///
/// Many let go while they are still saying the last word. In recordings cut a tenth of a second before the end of the voice, it was
/// lost in 5 of 24, and in 15 of 24 when cut 0.3 seconds before. So listening goes on until the voice is over. The quiet that
/// recognition needs after it is made up (see `RecognitionSound`), so nobody has to wait for that.
enum LettingGo {
    /// It goes on for this long at most, in seconds.
    static let longest = 0.5
    /// The voice is over once there has been no sound of theirs for this long. In the middle of a word, as before the “t” in
    /// “desktop”, the pause is shorter.
    static let quiet = 0.15
    /// The microphone delivers its sound in pieces, a tenth of a second long as a rule, and longer from some headsets. The one it was
    /// just filling when the user let go is waited for, and so is one without their voice: each is there this long after it is full.
    static let pieceComesWithin = 0.05
    static let usualPiece = 0.1

    /// When listening ends, on the same clock as the rest; it is over if that is `now` or earlier. `lastPieceAt`: when the
    /// microphone last delivered sound, if it did. `lastSoundAt`: when any was that may be the user's. `piece`: how long its pieces
    /// are.
    static func end(letGoAt: Double, lastPieceAt: Double?, lastSoundAt: Double?, piece: Double = usualPiece) -> Double {
        let latest = letGoAt + longest, nextPiece = max(quiet, piece + pieceComesWithin)
        guard let lastPieceAt, lastPieceAt > letGoAt else { return min(letGoAt + nextPiece, latest) }
        // Nobody was talking when the user let go: there is nothing to wait for.
        guard let lastSoundAt, lastSoundAt > letGoAt - nextPiece else { return letGoAt }
        return min(lastSoundAt + nextPiece, latest)
    }
}
