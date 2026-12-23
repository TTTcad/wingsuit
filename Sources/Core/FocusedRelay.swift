import Foundation

/// How a microphone's pieces of sound are measured, heard, and cut.
struct SoundCutting<Piece> {
    /// How many moments of sound there are in a piece, and in a second.
    var count: (Piece) -> Int
    var rate: (Piece) -> Double
    /// Gives a piece to the ear that tells the closest voice.
    var hear: (Piece, inout NearVoice) -> Void
    /// Part of a piece, louder by so many decibels, or fading; and as much silence in its place. Nil if that can't be made.
    var part: (Piece, Range<Int>, SoundGain) -> Piece?
    var silence: (Piece, Range<Int>) -> Piece?
    /// How much of such sound may be kept, in seconds.
    var most: (Piece) -> Double = { _ in .infinity }
}

/// How much louder or softer a part of the sound is to be than the microphone heard it.
struct SoundGain: Equatable {
    var decibels = 0.0
    /// And from its first moment to its last, times this: 0 is nothing, 1 all.
    var from = 1.0
    var to = 1.0
}

/// What is known of the closest voice after a piece of sound. Times are in seconds, back from the end of that piece.
struct NearReport: Equatable, Sendable {
    /// Somebody else is there, and left out. As long as nobody is, all goes on as if nobody told voices apart.
    var othersAreThere = false
    /// How long ago the closest voice was last heard. Nil: nobody near has been.
    var heardAgo: Double?
    /// How long ago anybody was whose words stay in.
    var keptAgo: Double?
    /// What can be heard right now is somebody else's.
    var isSomebodyElse = false
    /// How loud the closest voice is, in dBFS. Nil: nobody near has been heard.
    var loudness: Double?
    /// The closest voice is known from others that are there.
    var tellsClosest: Bool { othersAreThere && heardAgo != nil }
    /// Somebody near has been, or perhaps: see `NearVoice.mayBeNear`.
    var mayBeNear = false
    /// For how long whoever was heard last has been silent, in seconds: see `NearVoice.silentFor`.
    var silentFor = 0.0
}

/// Passes a microphone's sound on to speech recognition, as `SoundRelay` does, but only the closest voice's: silence comes in the place of what
/// others say (see `NearVoice`). As that is only known a moment later, it keeps all sound since the beginning, and another recognition can hear it
/// again as it is known by then (see `Rehearing`).
///
/// Every piece is kept, and passed on, under one lock. So whoever takes over gets every moment once, and in order.
final class FocusedRelay<Piece>: @unchecked Sendable {
    /// Kept for so long, in seconds: nobody is listened to for longer in one go, as a rule. After that, nothing is heard again any more.
    static var keeps: Double { NearVoice.longest }
    /// While Wingsuit waits for “Hey Wingsuit”, only this much is, and only that much counts for telling voices apart.
    static var keepsWhileWaiting: Double { 10 }

    private let lock = NSLock()
    private let cutting: SoundCutting<Piece>
    private let usualLoudness: Double?
    /// Made with the first piece, which tells how many moments a second has.
    private var near: NearVoice?
    /// A sound of Wingsuit's own that began before that, for so many seconds.
    private var ownSoundBefore = 0.0
    private var rate = 1.0
    private var rehearing: Rehearing
    private var pieces: [(piece: Piece, start: Int, count: Int)] = []
    /// How much sound there has been in all.
    private var heard = 0
    private var destination: ((Piece) -> Void)?
    /// What the next recognition gets as soon as it is there; nil while none is asked for.
    private var waitingForNext: [Piece]?
    /// Where the first sound of a recognition begins that begins with somebody's first word, in moments since the first of all: up to that word, it fades
    /// in. Otherwise what somebody else says right before it gets in its way: with a television on, recognition made out “Hey Wingsuit” in 40 of 48
    /// recordings that way, and in 33 without. In the middle of a request it made no difference.
    private var fadesInAt: Int?
    private var isWaitingForName: Bool
    /// Since when sound goes nowhere; nil until it did for the first time.
    private var stoppedAt: Double?
    /// Everything goes on as the microphone hears it: the voice it followed turned out to say nothing.
    private(set) var hasGivenUp = false
    /// The last recognition to take over is still hearing what there was: until it has caught up, no other does.
    private var isCatchingUp = false
    /// How many recognitions there were, since the last request began if it waits for the name.
    private var recognitions = 0
    private var most = Double.infinity

    /// `isWaitingForName`: for “Hey Wingsuit”, all day, until `requestBegins`.
    init(cutting: SoundCutting<Piece>, usualLoudness: Double? = nil, isWaitingForName: Bool = false) {
        self.cutting = cutting
        self.usualLoudness = usualLoudness
        self.isWaitingForName = isWaitingForName
        rehearing = Rehearing(usualLoudness: isWaitingForName ? nil : usualLoudness, isForCalls: isWaitingForName)
    }

    private var now: Double { Double(heard) / rate }

    // MARK: From the microphone's thread

    /// One more piece of sound. `needsAnother`: another recognition is to take over, which hears it all again, and is to be given to `send`.
    func take(_ piece: Piece) -> (report: NearReport, needsAnother: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let count = cutting.count(piece)
        if near == nil {
            rate = max(cutting.rate(piece), 1)
            most = cutting.most(piece)
            near = NearVoice(sampleRate: rate, usualLoudness: usualLoudness)
            near?.ignoreOwnSound(for: ownSoundBefore)
        }
        if !hasGivenUp { cutting.hear(piece, &near!) }
        pieces.append((piece, heard, count))
        heard += count
        forgetWhatIsPast()
        guard destination != nil || waitingForNext != nil else { return (report, false) }
        rehearing.goesOnWhateverComes = lacksSound || isCatchingUp
        let steps = isWaitingForName
            ? rehearing.next(waitingFor: near?.talkGoingOn, after: near?.beforeTalk ?? [], leftOut: leftOut, loudness: near?.loudness, now: now)
            : rehearing.next(leftOut: leftOut, loudness: loudness, now: now)
        return (report, carryOut(steps))
    }

    // MARK: From the listener

    /// How much another recognition hears of what there was before it.
    enum Beginning: Equatable {
        /// All since the beginning.
        case all
        /// Only the last seconds.
        case last(Double)
        /// Only what came since sound went nowhere, and so many seconds before that.
        case sinceStopped(before: Double)
    }

    /// From now on sound goes to `destination`, for another recognition: first what there was, then every piece that comes. Nothing more goes where it
    /// went before. When `take` or `finish` asked for it, it hears what they had in mind.
    func send(to destination: @escaping (Piece) -> Void, from beginning: Beginning = .all) {
        lock.lock()
        defer { lock.unlock() }
        self.destination = destination
        recognitions += 1
        if let waitingForNext {
            self.waitingForNext = nil
            for piece in waitingForNext { destination(piece) }
            return
        }
        switch beginning {
        case .all: rehearing.tookOver(at: now, from: max(rehearing.begins, keptSince))
        case .last(let seconds): rehearing.tookOver(at: now, from: max(now - seconds, keptSince, rehearing.earliest))
        case .sinceStopped(let before): rehearing.tookOver(at: now, from: max((stoppedAt ?? now) - before, keptSince, rehearing.earliest))
        }
        beginsAnew()
        carryOut(rehearing.next(leftOut: leftOut, loudness: nil, now: now))
    }

    /// Before recognition is told that there is no more: it gets what was held back. False if it has heard something else than it should have. Then
    /// another is to hear it all, given to `send`.
    func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard destination != nil || waitingForNext != nil else { return true }
        rehearing.goesOnWhateverComes = lacksSound
        carryOut(rehearing.finish(leftOut: leftOut, loudness: loudness, now: now))
        return waitingForNext == nil
    }

    /// Another recognition was asked for by `take`, or by `finish`, and isn't there yet.
    var needsAnother: Bool { locked { waitingForNext != nil } }
    /// Sound goes somewhere.
    var isSending: Bool { locked { destination != nil || waitingForNext != nil } }

    /// Sound goes nowhere from now on; it is only kept.
    func stopSending() {
        locked {
            if destination != nil || waitingForNext != nil { stoppedAt = now }
            destination = nil
            waitingForNext = nil
        }
    }

    /// What there was until now is over and done with, but for the last `seconds`: nobody hears it again.
    func forgetRecent(keeping seconds: Double = 0) {
        locked { rehearing.forget(before: max(now - seconds, keptSince)) }
    }

    /// “Hey Wingsuit” was heard: what follows is a request, and the one going on has heard the name. What was said before that is over and done with,
    /// but for what the user said in the same breath.
    /// `beganWithIt`: “Hey Wingsuit” is the first that the one going on has made out, and there are words after it: then all it has heard is the user's request.
    func requestBegins(beganWithIt: Bool = false) {
        locked {
            isWaitingForName = false
            recognitions = 1
            if !beganWithIt { rehearing.forget(before: max(near?.callBegan.map { $0 - NearVoice.before } ?? 0, keptSince)) }
            near?.requestBegins()
        }
    }

    /// It is over, and Wingsuit waits for the name again. Nobody hears again what was said until now.
    func waitForName() {
        locked {
            isWaitingForName = true
            hasGivenUp = false
            near?.waitForName()
            rehearing = Rehearing(isForCalls: true)
            rehearing.forget(before: now)
        }
    }

    /// The one that took over last is hearing what there was, or has caught up.
    func catchesUp(_ isCatchingUp: Bool) { locked { self.isCatchingUp = isCatchingUp } }

    /// Everything goes on as the microphone hears it from now on, also what another recognition hears again.
    func giveUp() { locked { hasGivenUp = true } }

    /// For this long from now on, in seconds, a sound of Wingsuit's own can be heard. Also before the first piece has come: as a rule, the start sound
    /// begins as soon as the microphone is on. What is in that piece is from a moment before then.
    func ignoreOwnSound(for seconds: Double) {
        locked {
            if near == nil { ownSoundBefore = max(ownSoundBefore, seconds + Self.heardBeforeFirstPiece) } else { near?.ignoreOwnSound(for: seconds) }
        }
    }
    private static var heardBeforeFirstPiece: Double { 0.1 }

    /// Whether another recognition could hear all of it again without anybody noticing the time that takes, with a second to spare: as `SoundRelay`'s.
    var canHearAgainQuickly: Bool {
        locked { now - rehearing.begins + SoundRelay<Piece>.leftForMore <= SoundRelay<Piece>.longestAgain && rehearing.begins >= keptSince }
    }
    /// All of it is still there.
    var canHearAgain: Bool { locked { rehearing.begins >= keptSince } }

    /// How much sound the next to hear it all gets, in seconds.
    var secondsToHearAgain: Double { locked { now - max(rehearing.begins, keptSince) } }
    /// How long the last piece was, in seconds. Nil until one has come.
    var pieceSeconds: Double? { locked { pieces.last.map { Double($0.count) / rate } } }
    /// How loud the closest voice is, in dBFS, and what else is worth knowing of it once a request is over; nil if nobody near has been heard.
    var heardNow: (loudness: Double, isUsual: Bool, othersWereThere: Bool)? {
        locked { loudness.map { ($0, near?.usualNow != nil, !leftOut.isEmpty) } }
    }
    /// Somebody is talking just now, and the recognition going on hears them from their first word on: they didn't begin before it, nor longer ago than
    /// anybody remembers.
    var talkHasBeginning: Bool { locked { near?.talkGoingOn.map { $0.lowerBound >= rehearing.begins } ?? false } }
    /// For the log: how many seconds are left out, and how many recognitions there were.
    var summary: (leftOut: Double, recognitions: Int) {
        locked { (leftOut.reduce(0) { $0 + max(0, $1.upperBound - max($1.lowerBound, rehearing.begins)) }, recognitions) }
    }

    /// What is left out by now, in seconds since the first sound; for tests.
    var leftOutForTesting: [ClosedRange<Double>] { locked { leftOut } }

    // MARK: Inside

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private var leftOut: [ClosedRange<Double>] { hasGivenUp ? [] : near?.leftOut ?? [] }
    private var loudness: Double? { hasGivenUp ? nil : near?.loudness }
    private var keptSince: Double { pieces.first.map { Double($0.start) / rate } ?? now }
    /// Some of what would have to be heard again isn't there any more.
    private var lacksSound: Bool { !isWaitingForName && rehearing.begins < keptSince }

    private var report: NearReport {
        guard let near, !hasGivenUp else { return NearReport() }
        let ago = { (time: Double) in max(0, near.seconds - time) }
        // What is left out goes on to the end of what was judged, which is up to a tenth of a second ago.
        let isElse = near.leftOut.last.map { near.seconds - $0.upperBound < 0.15 } ?? false
        return NearReport(othersAreThere: !near.leftOut.isEmpty, heardAgo: near.lastHeard.map(ago), keptAgo: near.lastKept.map(ago),
                          isSomebodyElse: isElse, loudness: near.loudness, mayBeNear: near.mayBeNear, silentFor: near.silentFor)
    }

    private func forgetWhatIsPast() {
        if isWaitingForName, let near, near.seconds - near.knownSince > Self.keepsWhileWaiting + 1 { self.near?.forget(before: near.seconds - Self.keepsWhileWaiting) }
        let keeps = min(isWaitingForName ? Self.keepsWhileWaiting : Self.keeps, most)
        while let oldest = pieces.first, now - Double(oldest.start + oldest.count) / rate >= keeps { pieces.removeFirst() }
    }

    /// Whether another recognition is to take over.
    @discardableResult
    private func carryOut(_ steps: [Rehearing.Step]) -> Bool {
        var needsAnother = false
        for step in steps {
            switch step {
            case .startOver:
                needsAnother = true
                destination = nil
                waitingForNext = []
                beginsAnew()
            case .sound(let from, let to): pass(from, to, isSilent: false)
            case .silence(let from, let to): pass(from, to, isSilent: true)
            }
        }
        return needsAnother
    }

    private func moment(_ time: Double) -> Int { Int((time * rate).rounded()) }

    /// Another recognition gets its first sound.
    private func beginsAnew() {
        let begins = rehearing.begins
        fadesInAt = leftOut.contains { $0.lowerBound < begins && $0.upperBound > begins - 0.1 } ? moment(begins) : nil
    }

    /// Hands on what was heard between two moments, or as much silence.
    private func pass(_ from: Double, _ to: Double, isSilent: Bool) {
        let first = moment(from), end = moment(to)
        guard first < end, var index = pieces.lastIndex(where: { $0.start <= first }) ?? (pieces.isEmpty ? nil : 0) else { return }
        while index < pieces.count, pieces[index].start < end {
            let one = pieces[index], part = max(first, one.start)..<min(end, one.start + one.count)
            index += 1
            guard !part.isEmpty else { continue }
            if isSilent { give(cutting.silence(one.piece, part.shifted(by: -one.start))); continue }
            var rest = part
            if let fadesInAt {
                let fade = fadesInAt..<(fadesInAt + moment(NearVoice.before))
                let fading = part.clamped(to: fade)
                if !fading.isEmpty {
                    let length = Double(fade.count)
                    give(cutting.part(one.piece, fading.shifted(by: -one.start), SoundGain(decibels: rehearing.louder, from: Double(fading.lowerBound - fade.lowerBound) / length,
                                                                                          to: Double(fading.upperBound - fade.lowerBound) / length)))
                    rest = fading.upperBound..<part.upperBound
                }
                if part.upperBound >= fade.upperBound { self.fadesInAt = nil }
            }
            guard !rest.isEmpty else { continue }
            give(rest.count == one.count && rehearing.louder == 0 ? one.piece : cutting.part(one.piece, rest.shifted(by: -one.start), SoundGain(decibels: rehearing.louder)))
        }
    }

    private func give(_ sound: Piece?) {
        guard let sound else { return }
        if let destination { destination(sound) } else { waitingForNext?.append(sound) }
    }
}

private extension Range where Bound == Int {
    func shifted(by count: Int) -> Range<Int> { lowerBound + count..<upperBound + count }
}
