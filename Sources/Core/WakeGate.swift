import Foundation

/// When the “Hey Wingsuit” listener has speech recognition work on what the microphone hears:
/// only while there is speech-like sound, which saves power.
///
/// Recognition starts as soon as there is, with the sound from just before first, so that the first
/// word is not lost. It ends once there has been none for a while. Recognition that goes on and on
/// starts over now and then, with that bit of sound from before again, so that what was being said
/// at that moment is heard in full by the new one. While words are awaited after “Hey Wingsuit”,
/// the gate is held: recognition then goes on, whatever the sound, until the listener lets it go.
///
/// Times are in seconds, on any clock that only goes forward.
struct WakeGate: Equatable {
    /// Recognition is given this much sound from before speech-like sound started, in seconds.
    static let soundBefore = 1.5
    /// Recognition ends once there has been no speech-like sound for this long.
    static let quietBeforeEnding = 2.5
    /// Recognition that has gone on for this long starts over.
    static let longestRecognition = 30.0

    enum Decision: Equatable {
        case none
        /// Start recognition: first the sound of the last `soundBefore` seconds, then what is heard from now on.
        case start
        /// End recognition: it has been quiet.
        case end
        /// Start a new recognition, as for `start`, and end the one going on.
        case startOver
    }

    private(set) var activity = VoiceActivity()
    /// When the recognition going on started; nil while there is none.
    private(set) var recognizingSince: Double?
    /// While held, recognition goes on however quiet it is and however long it lasts.
    var isHeld = false
    /// The recognition going on, or the last, started in the middle of what was being said, rather than where someone
    /// began to talk: it started over, or the one before it was cut short while someone talked on. What it hears
    /// first then begins nothing. Set with every `.start` and `.startOver`.
    private(set) var startsMidway = false
    /// The last recognition was cut short by the listener, rather than ending in the quiet or by itself.
    private var lastWasCutShort = false

    /// Speech-like sound less than this long before a recognition starts, in seconds, was part of the same talk: no pause came in between.
    static let pauseBetweenTalks = ListeningTimings.stillTalking

    var isRecognizing: Bool { recognizingSince != nil }
    /// When speech-like sound was last heard; nil if it never was.
    var lastSpeechAt: Double? { activity.lastSpeechAt }
    /// The same, but only what may be the user's.
    var lastUserSpeechAt: Double? { activity.lastUserSpeechAt }
    /// When an “umm” was last heard; nil if one never was. See `VoiceActivity.lastFillerAt`.
    var lastFillerAt: Double? { activity.lastFillerAt }
    /// When a voice was last heard; nil if one never was. See `VoiceActivity.lastVoiceAt`.
    var lastVoiceAt: Double? { activity.lastVoiceAt }
    /// When the steady voiced sound going on now began; nil while there is none. See `VoiceActivity.voicedSince`.
    var voicedSince: Double? { activity.voicedSince }

    /// Takes the level of one piece of the microphone's sound, in dBFS, heard at `time`; for how long steady voiced
    /// sound had gone on at the most in it, and for how long that still going on at its end had, in seconds (see
    /// `VoiceActivity.hear` and `VoicedSound`), and `near`, what is known of the closest voice. Any speech-like sound starts recognition.
    mutating func hear(_ level: Double, voicedFor: Double = 0, stillVoicedFor: Double? = nil, near: NearReport? = nil, at time: Double) -> Decision {
        let speechBefore = activity.lastSpeechAt
        let speechLike = activity.hear(level, voicedFor: voicedFor, stillVoicedFor: stillVoicedFor, near: near, at: time)
        guard let since = recognizingSince else {
            guard speechLike else { return .none }
            recognizingSince = time
            // After one that was cut short, someone may be talking on: then this one starts where they are.
            startsMidway = lastWasCutShort && speechBefore.map { time - $0 < Self.pauseBetweenTalks } == true
            lastWasCutShort = false
            return .start
        }
        guard !isHeld else { return .none }
        let lastSpeech = max(activity.lastSpeechAt ?? since, since)
        if time - lastSpeech >= Self.quietBeforeEnding {
            recognizingSince = nil
            lastWasCutShort = false
            return .end
        }
        if time - since >= Self.longestRecognition {
            recognizingSince = time
            startsMidway = true
            return .startOver
        }
        return .none
    }

    /// Recognition was started for another reason: words were supplied without sound, as in the self-test.
    mutating func recognitionStarted(at time: Double) {
        recognizingSince = time
        startsMidway = false
        lastWasCutShort = false
    }

    /// Another recognition has taken over from the one going on: it hears only whoever is talking just now, from their first word on or, if that isn't
    /// known, `midway`. See `FocusedRelay`.
    mutating func anotherTookOver(midway: Bool, at time: Double) {
        guard isRecognizing else { return }
        recognizingSince = time
        startsMidway = midway
    }

    /// It has turned out that the recognition going on hears whoever is talking from their first word on: somebody else was talking when it began.
    mutating func heardFromTheBeginning() { startsMidway = false }

    /// Recognition has ended, by itself or because the listener ended it. The gate is let go.
    /// `cutShort`: the listener ended it, or it broke down, perhaps while someone was talking.
    mutating func recognitionEnded(cutShort: Bool = false) {
        recognizingSince = nil
        isHeld = false
        lastWasCutShort = cutShort
    }

    /// Sound until `time` is passed over, such as Wingsuit's own sounds.
    mutating func ignoreSound(until time: Double) {
        activity.ignore(until: time)
    }

    /// Another microphone has taken over: the room's level is learnt anew.
    mutating func forgetBackground() {
        activity.forgetBackground()
    }
}

/// When the “Hey Wingsuit” listener tries again by itself, having given up after failing again and again:
/// what went wrong may have been put right meanwhile, such as speech recognition that was unavailable for a while.
enum WakeRetry {
    /// The first time, after this long, in seconds...
    static let first = 300.0
    /// ...then twice as long each time, up to this long.
    static let longest = 1800.0

    /// How long to wait before trying again, having given up `times` times before without hearing anything since.
    static func delay(afterGivingUp times: Int, first: Double = WakeRetry.first) -> Double {
        min(first * pow(2, Double(max(0, min(times, 30)))), max(longest, first))
    }
}

/// Passes the microphone's sound from the audio thread to speech recognition, keeping the last
/// moments of it so that recognition started late still hears them.
///
/// Every piece of sound is either kept, or kept and passed on, under one lock. So when sound starts
/// going somewhere new, that place gets the sound kept until then and, after it, every piece that
/// comes along: none twice, and none missing.
final class SoundRelay<Piece>: @unchecked Sendable {
    private let lock = NSLock()
    private var recent: [(piece: Piece, seconds: Double)] = []
    private var recentSeconds = 0.0
    /// All sound is kept until it goes somewhere again: see `hold`.
    private var holds = false
    /// Held sound is kept for this long at most, in seconds: far longer than anybody holds it.
    static var longestHeld: Double { 10 }
    /// About this much sound is kept, in seconds: never less, unless less has come since it was forgotten.
    let keeps: Double
    private var destination: ((Piece) -> Void)?
    private var lastSeconds: Double?
    /// All that went to the last destination, for the next that is to hear it again; nil once that is more than `longestAgain`.
    /// And what has come since it was held.
    private var given: [(piece: Piece, seconds: Double)]?
    private var held: [(piece: Piece, seconds: Double)] = []
    /// So much is heard again at most, in seconds. Recognition takes about a twentieth of that for it.
    static var longestAgain: Double { 10 }
    /// To be sure that it can, this much of it is left for what comes until then, in seconds.
    static var leftForMore: Double { 1 }

    init(keeping seconds: Double) {
        keeps = seconds
    }

    /// One more piece of sound, `seconds` long; called from the audio thread.
    func take(_ piece: Piece, seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        lastSeconds = seconds
        if let destination {
            destination(piece)
            given?.append((piece, seconds))
            if let given, Self.length(given) > Self.longestAgain { self.given = nil }
        } else if holds {
            held.append((piece, seconds))
            if Self.length(held) > Self.longestAgain { given = nil }
        }
        recent.append((piece, seconds))
        recentSeconds += seconds
        while let oldest = recent.first, recentSeconds - oldest.seconds >= (holds ? max(keeps, Self.longestHeld) : keeps) {
            recent.removeFirst()
            recentSeconds -= oldest.seconds
        }
    }

    /// From now on sound goes to `destination`: first the sound kept, then every piece that comes.
    /// Nothing more goes where sound went before.
    func send(to destination: @escaping (Piece) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        for (piece, _) in recent { destination(piece) }
        self.destination = destination
        holds = false
        given = recent
        held = []
    }

    /// The same, but first comes all that went to the destination before, from its first piece on, and what has come since: it
    /// hears everything once more. False, and nothing is sent, if that is too much.
    func sendAgain(to destination: @escaping (Piece) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard holds, let given, Self.length(given) + Self.length(held) <= Self.longestAgain else { return false }
        let all = given + held
        for (piece, _) in all { destination(piece) }
        self.destination = destination
        holds = false
        self.given = all
        held = []
        return true
    }

    /// Whether another that takes over soon can hear everything again: see `sendAgain`. Not where the last has heard sound for long
    /// already, as while a television is on.
    var canSendAgain: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let given else { return false }
        return Self.length(given) + Self.length(held) + Self.leftForMore <= Self.longestAgain
    }

    private static func length(_ sound: [(piece: Piece, seconds: Double)]) -> Double { sound.reduce(0) { $0 + $1.seconds } }

    /// Sound goes nowhere from now on, and every piece that comes is kept until it goes somewhere again; of what was kept
    /// before, only the last `seconds`. So whoever gets it next hears on from here, without a gap, and nothing twice.
    func hold(keeping seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        destination = nil
        holds = true
        held = []
        forget(keeping: seconds)
    }

    /// Sound goes nowhere from now on; it is only kept.
    func stopSending() {
        lock.lock()
        defer { lock.unlock() }
        destination = nil
    }

    /// The sound kept so far is let go, so that recognition started next does not hear it; all of it, or all but
    /// the last `seconds` of it at least.
    func forgetRecent(keeping seconds: Double = 0) {
        lock.lock()
        defer { lock.unlock() }
        holds = false
        forget(keeping: seconds)
    }

    private func forget(keeping seconds: Double) {
        while let oldest = recent.first, seconds <= 0 || recentSeconds - oldest.seconds >= seconds {
            recent.removeFirst()
            recentSeconds -= oldest.seconds
        }
        if recent.isEmpty { recentSeconds = 0 }
    }

    /// How long the last piece was, in seconds. Nil until one has come.
    var pieceSeconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        return lastSeconds
    }

    /// How much sound is kept now, in seconds.
    var secondsKept: Double {
        lock.lock()
        defer { lock.unlock() }
        return recentSeconds
    }
}
