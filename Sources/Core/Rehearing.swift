import Foundation

/// Decides what speech recognition gets of the microphone's sound, now that `NearVoice` may think again about what it was given before.
///
/// Recognition can't take back what it has heard: a television's words from before the user began stay in front of theirs, and none of
/// the commands tried that way was understood. But it is quick: on this Mac it hears ten seconds of sound in a third of a second. So sound
/// goes on to it at once, as ever; and when it turns out that some of what it heard was somebody else's, or that some of the user's was
/// kept from it, another recognition hears everything from the start, as it is known by then. As long as nobody else is there, it hears all
/// that the microphone does.
///
/// And it hears soft voices worse: it missed 35 of 88 whispered words, and only 18 of them once they were louder. So when whoever talks is
/// soft enough for that, another recognition hears it all louder.
///
/// This only decides; the listeners do it. They keep all sound of the microphone since the start, and do what `next` says after every piece.
/// What was heard so far stays on the screen until the new recognition has caught up.
///
/// Times are in seconds of sound since the first, as in `NearVoice`.
struct Rehearing: Equatable {
    enum Step: Equatable {
        /// Another recognition takes over: all of the steps that follow are for it, and begin with the first sound again.
        case startOver
        /// Recognition gets the microphone's sound from one time to another, `louder` by so many decibels...
        case sound(from: Double, to: Double)
        /// ...or as much silence, so that its clock runs on.
        case silence(from: Double, to: Double)
    }

    /// So much sound that is the user's after all, and was kept from recognition, is worth another; and so much of somebody else's, that it
    /// heard. Words are longer.
    static let mostMissing = 0.1
    static let mostExtra = 0.3
    /// Only once it has been so for this long, as `NearVoice` may think again at the next piece.
    static let settles = 0.15
    /// No sooner than this after the last one took over, and not before that had the time to catch up: it hears at least so many times as fast
    /// as people talk.
    static let apart = 0.3
    static let faster = 20.0
    /// Should a voice be hard to tell, and what is known go to and fro, each waits twice as long as the one before, up to this. Whatever it is by then, the
    /// last word is right: see `finish`.
    static let mostApart = 4.0
    static let lately = 8.0
    /// “Hey Wingsuit” comes within this many seconds of somebody's first word, and is known to be close by then.
    static let longestCall = 4.0
    /// Sound that is left out just now is held back for this long, as it may be the soft beginning of what the user is about to say. That
    /// is a little more than `NearVoice.before`.
    static let holdsBack = 0.35

    /// A voice is made as loud as this, in dBFS, if that is at least so many decibels more, and by no more than so many. Whoever is at the Mac has to whisper for
    /// that: of voices at -34 dBFS, it missed as many words louder as it did without, and their commands went a tenth of a second later for hearing them again.
    static let goodLoudness = -20.0
    static let leastLouder = 22.0
    static let mostLouder = 25.0
    /// Whoever has called Wingsuit may be across the room, in the noise of it. Of 40 such requests, 16 were right without this, and 19 with it.
    static let leastLouderWhenCalled = 8.0
    /// This much louder than it should be, the loudest of it is cut off, at full scale: then it is heard softer again.
    static let tooLoud = 11.0
    /// How loud somebody is, is only known once they have talked for a moment: that has to be so for this long.
    static let loudnessSettles = 1.0

    private let leastLouder: Double
    /// By how many decibels recognition gets the sound louder than it is.
    private(set) var louder: Double
    /// How many recognitions there were, with the first.
    private(set) var recognitions = 1
    /// Some of the sound isn't there any more: whoever hears it goes on with it, and nobody takes over.
    var goesOnWhateverComes = false
    /// The one going on got no sound from before this, and nor does whoever takes over; and what came before `earliest` is over and done with.
    private(set) var begins = 0.0
    private(set) var earliest = 0.0
    /// Up to where the one going on got anything, and where it got silence.
    private var until = 0.0
    private var silent: [ClosedRange<Double>] = []
    /// Since when it has heard something else than it should have; and when it took over.
    private var differsSince: Double?
    private var hasWrongLoudnessSince: Double?
    private var tookOverAt = 0.0
    /// When others took over because of what is known, those of late.
    private var changes: [Double] = []

    /// `usualLoudness`: as for `NearVoice`. Whoever is always that soft is made louder from the first word on. `isForCalls`: it is for “Hey Wingsuit”, and what
    /// follows that.
    init(usualLoudness: Double? = nil, isForCalls: Bool = false) {
        leastLouder = isForCalls ? Self.leastLouderWhenCalled : Self.leastLouder
        louder = 0
        louder = wanted(usualLoudness) ?? 0
    }

    /// What to do after a piece of sound that ended at `now`. `leftOut` and `loudness` are what `NearVoice` says then.
    mutating func next(leftOut: [ClosedRange<Double>], loudness: Double?, now: Double) -> [Step] {
        differsSince = differs(from: leftOut) ? differsSince ?? now : nil
        hasWrongLoudnessSince = hasWrongLoudness(loudness) ? hasWrongLoudnessSince ?? now : nil
        let isDue = !goesOnWhateverComes && (differsSince.map { now - $0 >= Self.settles } == true || hasWrongLoudnessSince.map { now - $0 >= Self.loudnessSettles } == true)
        return (isDue && hadTime(at: now) ? startOver(loudness, at: now) : []) + handOn(leftOut, to: now, holdingBack: Self.holdsBack)
    }

    /// Listening ends at `now`, or recognition is asked for its last word: it gets the rest, or another gets everything.
    mutating func finish(leftOut: [ClosedRange<Double>], loudness: Double?, now: Double) -> [Step] {
        let isDue = !goesOnWhateverComes && (differs(from: leftOut) || hasWrongLoudness(loudness))
        return (isDue ? startOver(loudness, at: now) : []) + handOn(leftOut, to: now, holdingBack: 0)
    }

    /// Another recognition takes over at `now` for a reason of the listener's own, as when the user goes on after what was a whole command:
    /// it hears everything from the start, too. Or from `begins` on, and so does whoever comes after it.
    mutating func tookOver(at now: Double, from begins: Double? = nil) {
        self.begins = begins ?? self.begins
        (until, silent, differsSince, hasWrongLoudnessSince, tookOverAt) = (self.begins, [], nil, nil, now)
        recognitions += 1
    }

    /// What was heard until `time` is over and done with: whoever hears it next begins there. The one going on has heard more, which is no reason for
    /// another.
    mutating func forget(before time: Double) {
        earliest = max(earliest, time)
        begins = max(begins, time)
        until = max(until, begins)
    }

    /// While Wingsuit waits for “Hey Wingsuit”, nobody is hurried by what somebody else says. All that matters is who talks just now: the name has to
    /// begin what is said, so recognition has to have heard them from their first word on, and nobody else right before. `talk` is what they have said
    /// without a longer pause, and `others` what could be heard right before that, as `NearVoice` has it; nil while nobody who counts is talking, or if nobody
    /// knows how they began. If something is wrong with that, another recognition begins with it. Not once they have talked for longer: then they haven't
    /// called.
    mutating func next(waitingFor talk: ClosedRange<Double>?, after others: [ClosedRange<Double>] = [], leftOut: [ClosedRange<Double>], loudness: Double?, now: Double) -> [Step] {
        let isWrong = talk.map { talk in
            guard now - talk.lowerBound <= Self.longestCall else { return false }
            let before = max(begins, talk.lowerBound - NearVoice.pause)
            return max(heard(leftOut, from: before, to: talk.lowerBound), heard(others, from: before, to: talk.lowerBound)) >= Self.mostExtra
                || missing(leftOut, from: talk.lowerBound) >= Self.mostMissing
        }
        differsSince = isWrong == true ? differsSince ?? now : nil
        var steps: [Step] = []
        if let talk, let since = differsSince, now - since >= Self.settles, hadTime(at: now) {
            begins = max(earliest, talk.lowerBound - NearVoice.before)
            steps = startOver(loudness, at: now)
        }
        return steps + handOn(leftOut, to: now, holdingBack: Self.holdsBack)
    }

    /// How much of `leftOut` this recognition has heard between two moments, and how much it was kept from that isn't left out, since one.
    private func heard(_ leftOut: [ClosedRange<Double>], from start: Double, to end: Double) -> Double {
        guard end > start else { return 0 }
        return seconds(in: leftOut.compactMap { $0.within(start...end) }, notIn: silent)
    }
    private func missing(_ leftOut: [ClosedRange<Double>], from start: Double) -> Double {
        guard until > start else { return 0 }
        return seconds(in: silent.compactMap { $0.within(start...until) }, notIn: leftOut)
    }

    /// The last to take over has had the time to catch up.
    private func hadTime(at now: Double) -> Bool {
        let ofLate = changes.filter { now - $0 < Self.lately }.count
        return now - tookOverAt >= max(min(Self.apart * pow(2, Double(max(ofLate - 1, 0))), Self.mostApart), (now - begins) / Self.faster)
    }

    private mutating func startOver(_ loudness: Double?, at now: Double) -> [Step] {
        louder = wanted(loudness) ?? louder
        changes = changes.suffix(8) + [now]
        tookOver(at: now)
        return [.startOver]
    }

    /// By how much a voice of this loudness is to be made louder; nil if nobody near has been heard: then that stays as it is.
    private func wanted(_ loudness: Double?) -> Double? {
        loudness.map { Self.goodLoudness - $0 }.map { $0 >= leastLouder ? min($0, Self.mostLouder) : 0 }
    }

    /// Recognition would hear it better louder than it gets it, or softer.
    private func hasWrongLoudness(_ loudness: Double?) -> Bool {
        guard let loudness else { return false }
        let more = min(max(Self.goodLoudness - loudness, 0), Self.mostLouder) - louder
        return more >= leastLouder || -more >= Self.tooLoud
    }

    /// Whether recognition was given something else than it should have been, as far as is known now.
    private func differs(from leftOut: [ClosedRange<Double>]) -> Bool {
        seconds(in: silent, notIn: leftOut) >= Self.mostMissing || seconds(in: leftOut, notIn: silent) >= Self.mostExtra
    }

    private func seconds(in some: [ClosedRange<Double>], notIn others: [ClosedRange<Double>]) -> Double {
        some.reduce(0) { sum, one in
            let start = max(one.lowerBound, begins), end = min(one.upperBound, until)
            guard end > start else { return sum }
            return sum + end - start - others.reduce(0) { $0 + max(0, min($1.upperBound, end) - max($1.lowerBound, start)) }
        }
    }

    private mutating func handOn(_ leftOut: [ClosedRange<Double>], to now: Double, holdingBack: Double) -> [Step] {
        var steps: [Step] = []
        func sound(to time: Double) { if time > until { steps.append(.sound(from: until, to: time)); until = time } }
        func silence(to time: Double) {
            guard time > until else { return }
            steps.append(.silence(from: until, to: time))
            // Pieces of one silence are one.
            if let last = silent.last, last.upperBound == until { silent[silent.count - 1] = last.lowerBound...time } else { silent.append(until...time) }
            until = time
        }
        for range in leftOut where range.upperBound > until && range.lowerBound < now {
            sound(to: range.lowerBound)
            // The judgement may be a moment older than the sound: what is left out at its end goes on being so.
            let goesOn = range.upperBound > now - 0.2
            silence(to: goesOn ? now - holdingBack : range.upperBound)
            if goesOn { return steps }
        }
        sound(to: now)
        return steps
    }
}

private extension ClosedRange where Bound == Double {
    /// The part of it that lies in `other`; nil if none does.
    func within(_ other: ClosedRange<Double>) -> ClosedRange<Double>? {
        let start = Swift.max(lowerBound, other.lowerBound), end = Swift.min(upperBound, other.upperBound)
        return start < end ? start...end : nil
    }
}
