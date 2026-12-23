import Foundation

/// Tells the voice of whoever talks to Wingsuit from everybody else's, by nothing but how loud the microphone hears them.
///
/// Whatever is heard lies between two marks. One is the main voice: the loudest there is. The other is the room: what can be heard while
/// the main voice is silent, be it a television, people who talk, or next to nothing. A stretch of sound that is closer to the room than to
/// the main voice is somebody else's; but only if it is closer by a margin, as losing a word of the user's is worse than letting in one of
/// somebody else's. In a room that falls silent when the user does, even their softest words are far from the room, and nothing is left out.
/// A fan is no voice: whoever talks in its steady noise is as far from the room as if there were none, unless somebody else was there first.
///
/// What is loudest may be no voice, but a door, a cup or a cough. So the main voice has the steady tone of a voice in it, if anything has, and is
/// not much louder than the user ever is. And whoever has just said “Hey Wingsuit” is the user, whoever is louder.
///
/// Nobody can know at once whether a louder voice is still to come, or what a room sounds like. So everything since the beginning is judged
/// again, ten times a second: what was the main voice's may turn out to be somebody else's a moment later, and the other way round.
///
/// Times are in seconds of sound since the first it was given.
struct NearVoice {
    // MARK: What it tells

    /// What is somebody else's: silence is to take its place before speech recognition hears it (see `Rehearing`). In order, without
    /// overlaps. Empty as long as nobody else is there: then all sound is to stay exactly as it is.
    private(set) var leftOut: [ClosedRange<Double>] = []
    /// When the main voice was last heard: the quiet that ends listening counts from here. It goes back when what came after turns out to
    /// be somebody else's. Nil as long as nobody near has been heard.
    private(set) var lastHeard: Double?
    /// When anybody was last heard whose words stay in: the main voice, or one that can't be told from it.
    private(set) var lastKept: Double?
    /// How loud the main voice is, in dBFS; nil as long as nobody near has been heard.
    private(set) var loudness: Double?
    /// The same, but nil also if hardly anything else they said was nearly as loud: then that was a dog, say, or a shout, and tells nothing about how loud the
    /// user usually is.
    private(set) var usualNow: Double?
    /// Somebody near may have been heard, also if they aren't certain to be: where nobody asked for listening, this is asked before words are dropped.
    private(set) var mayBeNear = false
    /// Whoever was heard last has been silent for so long, in seconds, with nothing to be heard but steady noise; 0 as long as there is anything else, or if
    /// nobody has been heard. A television goes on.
    private(set) var silentFor = 0.0
    /// From the first to the last word of what the main voice has said last, without a pause in it longer than `pause`. As long as nobody else is there,
    /// that is whoever can be heard. Unlike `leftOut`, this doesn't count in whoever is hard to tell from it.
    private(set) var talk: ClosedRange<Double>?
    /// Whatever else could be heard in the `pause` before that: others, and who can't be told from them; but not steady noise.
    private(set) var beforeTalk: [ClosedRange<Double>] = []
    /// The talk, but only if they haven't stopped since, and began while it listened.
    var talkGoingOn: ClosedRange<Double>? {
        talk.flatMap { seconds - $0.upperBound < Self.isSilentAfter && $0.lowerBound > max(knownSince + 0.5, waitingSince + 0.1) ? $0 : nil }
    }
    /// If somebody has just said “Hey Wingsuit”, they began to then. Nil if nobody said anything lately.
    var callBegan: Double? { lastCall?.began }
    /// How much sound it was given.
    var seconds: Double { Double(heard) / sampleRate }
    /// What was heard before this is forgotten: see `forget`.
    var knownSince: Double { time(0) }

    // MARK: Numbers

    /// Loudness is taken in steps of this many seconds. A syllable is four to eight times as long.
    static let step = 0.025
    /// Rumble below this, in hertz, is taken out first.
    static let rumble = 100.0
    /// Softer than this, in dBFS, nothing is taken for a voice, as in `VoiceActivity`.
    static let quietest = -55.0

    /// The main voice is as loud as this many seconds of the loudest there is...
    static let loudest = 0.6
    /// ...or as no more than this, if what comes next is so many decibels softer: a short command, with a television on.
    static let shortest = 0.25
    static let farSofter = 12.0

    /// A stretch is somebody else's if it is this much closer to the room than to the main voice, in decibels. And whatever isn't this much
    /// softer than the main voice is taken for it, so that it doesn't count as the room.
    static let margin = 4.0
    /// A single short word, with others there, doesn't make a stretch of its own. Yet whatever is as loud as the main voice for this long, in seconds, or
    /// closer to it than to what is around it, is theirs.
    static let shortestWord = 0.15
    /// The longer somebody talks, the further apart are their loudest and their softest words. So after this many seconds, the margin grows by
    /// a decibel for every two more, up to this: whoever dictates doesn't lose a sentence.
    static let shortRequest = 8.0
    static let largestMargin = 10.0
    /// The room is known once this many seconds of it have been heard. Until then it is taken, in part, for one in which others talk: their
    /// loud moments stand out from its middle by so many decibels.
    static let roomIsKnown = 1.5
    static let othersStandOut = 6.0
    /// What is left out keeps this distance from the main voice, in seconds, as words begin and end softly.
    static let before = 0.25
    static let after = 0.3

    /// Somebody else is there only if there are so many seconds of them: a breath or an echo of somebody who is alone changes nothing...
    static let othersFor = 0.7
    /// ...however many there are in a long dictation: beside a voice, what has no tone in it counts only if it goes on for so long, with hardly a quiet moment, as a
    /// crowd does. The soft end of a word, an “s”, a breath, or the echo of the room is over before that...
    static let shortestCrowd = 1.2
    /// ...and nor does a fan. What isn't this many decibels louder than the quietest there is counts as steady noise; and as long as there is
    /// nothing else but the main voice and one softer than that, both are the user's.
    static let aboveNoise = 4.0
    /// Unless somebody else was heard from the first moment on, and for this many seconds before the main voice, whatever is so much louder than that noise
    /// stands out from it as from silence: somebody who leans back, or walks away, says one soft sentence after the other.
    static let wereThereFirst = 0.3
    static let standsOutOfNoise = 2.0

    /// A voice has a tone, for this many seconds in all, and for so many at a time (see `VoicedSound`). A door, a cup and most coughs have less: they aren't the
    /// main voice, however loud, as long as there is a voice. A whisper has none, either. So where nothing has, the loudest counts.
    static let leastVoice = 0.15
    static let shortestTone = 0.02
    /// Nobody is this many decibels louder than usual, nor than people are as a rule, as long as that isn't known. A dog may be: it counts as that loud.
    static let louderThanUsual = 8.0
    static let louderThanCommon = 14.0
    /// Whoever has called Wingsuit is taken to be no more than so much louder afterwards. And whatever is no more than so much softer than the call is never
    /// somebody else's, whoever else may be louder.
    static let louderThanCall = 10.0
    static let softerThanCall = 6.0
    /// “Hey Wingsuit” is made out no sooner than so long after it was said, in seconds, as a rule; it began no longer ago than that; and most of it is this long,
    /// and its loud moments this long together.
    static let madeOutAfter = 0.2
    static let longestSinceCall = 1.8
    static let mostOfCall = 0.45
    static let loudestOfCall = 0.25
    /// So much louder than the middle of what the user has said, in decibels, the loudest of it says nothing about how loud they are.
    static let farFromUsual = 10.0

    /// Somebody who goes on after a longer pause than this, in seconds, begins to say something new...
    static let pause = 2.0
    /// ...and is silent once nothing has been heard of them for this long.
    static let isSilentAfter = 1.0
    /// Whoever has just called Wingsuit had paused for at least this long before that, or has said nothing before; and “Hey Wingsuit” takes at least so
    /// long.
    static let pauseBeforeCall = 1.2
    static let shortestCall = 0.6

    /// Somebody near is this much louder than what the microphone heard at first, in decibels, or no more than so much softer than usual. A
    /// television that was on already, across the room, is neither.
    static let rises = 8.0
    static let softerThanUsual = 3.0
    /// Whoever began to talk before anything else was heard can't stand out from it, nor does a single word with a television on. So whoever says something no
    /// more than this much softer than usual, in decibels, may be near. Nobody talks as loud every time.
    static let softerForOnce = 6.0
    /// How loud people are half a metre from a Mac, in dBFS, as long as it isn't known better.
    static let commonLoudness = -28.0

    /// Listening goes on for a minute at most. What comes after this many seconds isn't judged any more: it stays in.
    static let longest = 90.0

    // MARK: What it is given

    /// One for each microphone, and each time Wingsuit listens. `usualLoudness`: what `loudness` was after requests that worked, if known.
    init(sampleRate: Double, usualLoudness: Double? = nil) {
        self.sampleRate = sampleRate.isFinite ? max(sampleRate, 1000) : 48_000
        self.usualLoudness = usualLoudness ?? Self.commonLoudness
        loudestUsual = usualLoudness.map { $0 + Self.louderThanUsual } ?? Self.commonLoudness + Self.louderThanCommon
        highPass = HighPass(at: Self.rumble, sampleRate: self.sampleRate)
    }

    /// Takes the next piece of the microphone's sound, of any length: `count` samples, `stride` apart.
    mutating func take(_ samples: UnsafePointer<Float>, count: Int, stride: Int = 1) {
        var stepBegan = 0
        func isVoiced(until end: Int) -> Bool {
            defer { stepBegan = end }
            return end > stepBegan && voicing.take(samples + stepBegan * stride, count: end - stepBegan, stride: stride, sampleRate: sampleRate) >= Self.shortestTone
        }
        for index in 0..<max(count, 0) {
            let sample = Double(highPass.next(samples[index * stride]))
            sum += sample * sample
            summed += 1
            heard += 1
            guard heard >= Int((Double(forgotten + levels.count + 1) * Self.step * sampleRate).rounded()) else { continue }
            guard length(levels.count) < Self.longest else { (lastHeard, lastKept) = (nil, nil); continue }
            let isOwn = time(levels.count) < ownSoundUntil
            levels.append(isOwn ? Self.ownSound : 10 * log10(max(sum / Double(summed), 1e-12)))
            voiced.append(isVoiced(until: index + 1) && !isOwn)
            (sum, summed) = (0, 0)
        }
        _ = isVoiced(until: count)    // the rest belongs to the next step
        // Every tenth of a second is enough.
        if levels.count >= judged + 4 { judge() }
    }

    mutating func take(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { if let start = $0.baseAddress { take(start, count: $0.count) } }
    }

    /// What was heard until `time` no longer counts, neither as a voice nor as the room: as while Wingsuit waits for “Hey Wingsuit”, all day. Times go on
    /// as before.
    mutating func forget(before time: Double) {
        let count = min(Int(((time - knownSince) / Self.step).rounded(.down)), levels.count)
        guard count > 0 else { return }
        levels.removeFirst(count)
        voiced.removeFirst(count)
        forgotten += count
        judged = max(0, judged - count)
        loudnessSteps = LoudnessSteps()
        (stretches, measured) = ([], [:])
    }

    /// Somebody has said “Hey Wingsuit”, and says what they want now: they are there, however softly they are heard, and they are the one who counts. And how
    /// much the loudness of one person varies counts from here (see `shortRequest`). Not told, it counts from the first sound.
    mutating func requestBegins() { (requestSince, callLevel) = (seconds, lastCall?.level) }
    /// Nobody says what they want now, but somebody may call. That is something new, however soon it comes.
    mutating func waitForName() { (requestSince, callLevel, waitingSince) = (nil, nil, seconds) }

    /// For this long from now on, a sound of Wingsuit's own can be heard, such as the one that says that it listens. That is nobody's voice,
    /// and it isn't what the room sounds like.
    mutating func ignoreOwnSound(for seconds: Double) { ownSoundUntil = max(ownSoundUntil, time(levels.count) + seconds) }

    // MARK: Inside

    private let sampleRate: Double
    private let usualLoudness: Double, loudestUsual: Double
    private var highPass: HighPass
    private var voicing = VoicedSound()
    /// Samples taken so far, and the squares of those since the last step.
    private var heard = 0, summed = 0, sum = 0.0
    /// How loud each step is, in dBFS, and how many there were when it judged last. And how many came before them, and are forgotten.
    private var levels: [Double] = [], judged = 0, forgotten = 0
    /// Whether there was steady voiced sound in each step.
    private var voiced: [Bool] = []
    private var requestSince: Double?, waitingSince = 0.0
    /// How loud “Hey Wingsuit” was, if this is the request after it.
    private var callLevel: Double?
    /// Up to here, in dBFS, it is steady noise.
    private var noise = 0.0
    private var loudnessSteps = LoudnessSteps()
    private var stretches: [Stretch] = []
    /// What is known of those that were cut the last time.
    private var measured: [Range<Int>: Stretch] = [:]
    private var ownSoundUntil = 0.0

    /// Sound without a pause or a lasting change of loudness. The quiet in between isn't there.
    private struct Stretch {
        /// Which steps.
        var steps: Range<Int>
        /// How loud its loud moments are, in dBFS, and how long they are together, in seconds; and there is a voice in them, rather than a bang. Nobody can
        /// tell a whisper from that.
        var level: Double, length: Double, hasVoice = false
        var isOther = false, mayBeMain = true
    }

    /// The level of digital silence, and what stands for a sound of Wingsuit's own: nobody knows what else there was.
    private static let nothing = -120.0, ownSound = -130.0

    /// How long so many steps are, and when a step begins.
    private func length(_ steps: Int) -> Double { Double(steps) * Self.step }
    private func time(_ step: Int) -> Double { Double(forgotten + step) * Self.step }

    private mutating func judge() {
        judged = levels.count
        cut()
        (leftOut, lastHeard, lastKept, loudness, usualNow, mayBeNear, silentFor, talk, beforeTalk) = ([], nil, nil, nil, nil, false, 0, nil, [])
        guard let loudest = mainVoice() else { return }
        let main = min(loudest, callLevel.map { $0 + Self.louderThanCall } ?? loudestUsual)

        // The room: everything but the main voice, and a tenth of a second on either side of it.
        var isRoom = levels.map { $0 > Self.ownSound }, room = Loudnesses(levels.filter { $0 > Self.ownSound })
        noise = (Loudnesses(heardLevels).level(at: 0.05) ?? 0) + Self.aboveNoise
        for one in stretches where main - one.level < Self.margin || isCaller(one) {
            for step in one.steps.widened(by: 4, within: levels.count) where isRoom[step] { isRoom[step] = false; room.remove(levels[step]) }
        }
        let first = stretches.first { main - $0.level < Self.margin || isCaller($0) }?.steps.lowerBound ?? 0
        let begin = atFirst
        let othersWereFirst = begin > noise && length(stretches.reduce(0) { $0 + ($1.steps.upperBound <= first && $1.level > noise ? $1.steps.count : 0) }) >= Self.wereThereFirst
        let margin = min(Self.largestMargin, Self.margin + max(0, seconds - (requestSince ?? knownSince) - Self.shortRequest) / 2)
        for index in stretches.indices {
            let one = stretches[index]
            // Nobody is compared with themselves.
            var rest = room
            for step in one.steps.widened(by: 2, within: levels.count) where isRoom[step] { rest.remove(levels[step]) }
            let known = min(1, length(rest.count) / Self.roomIsKnown), softer = main - one.level
            let middle = rest.level(at: 0.5) ?? one.level, isAlone = !othersWereFirst && middle < noise && one.level > noise + Self.standsOutOfNoise
            let standsOut = isAlone ? .infinity : known * max(0, one.level - middle) + (1 - known) * Self.othersStandOut
            let isAllNoise = known == 1 && (rest.level(at: 0.9) ?? 0) < noise
            stretches[index].isOther = softer - standsOut > margin && !isAllNoise && !isCaller(one)
            stretches[index].mayBeMain = softer <= standsOut || isCaller(one)
        }
        stretches = stretches.flatMap { $0.mayBeMain ? [$0] : shortWords(in: $0, asLoudAs: main) }
        // Whoever has called Wingsuit counts, however far away they are. And where there was nothing but a fan at first, any voice has come since.
        if requestSince != nil || main >= usualLoudness - Self.softerThanUsual || main >= begin + Self.rises || (begin <= noise && main > noise + Self.standsOutOfNoise) {
            let middle = middleOfWhatIsKept ?? loudest
            loudness = min(loudest, middle + Self.farFromUsual)
            usualNow = loudest < middle + Self.farFromUsual ? loudest : nil
            lastHeard = stretches.last { $0.mayBeMain }.map { time($0.steps.upperBound) }
        }
        if let last = stretches.last(where: { $0.level > noise + Self.standsOutOfNoise }) { silentFor = max(0, seconds - time(last.steps.upperBound)) }
        mayBeNear = loudness != nil || saysWord(asLoudAs: usualLoudness - Self.softerForOnce)
        lastKept = stretches.last { !$0.isOther }.map { time($0.steps.upperBound) }
        leaveOut()
        findTalk()
        guard let talk else { return }
        for one in stretches where !one.mayBeMain && one.level > noise {
            let start = max(time(one.steps.lowerBound), talk.lowerBound - Self.pause), end = min(time(one.steps.upperBound), talk.lowerBound)
            if start < end { beforeTalk.append(start...end) }
        }
    }

    /// Whether anybody has said as much as a word that loud.
    private func saysWord(asLoudAs level: Double) -> Bool {
        var count = 0
        return levels.indices.contains { step in
            count = loudest(around: step) >= level ? count + 1 : 0
            return length(count) >= Self.shortestWord
        }
    }

    /// A stretch that isn't the main voice's, as far as can be told, and single words of the main voice in it.
    private func shortWords(in one: Stretch, asLoudAs main: Double) -> [Stretch] {
        var parts: [Stretch] = [], from = one.steps.lowerBound, step = from
        let enough = min(main - Self.margin, max((main + one.level) / 2, one.level + Self.othersStandOut))
        func rest(_ steps: Range<Int>) -> [Stretch] { steps.isEmpty ? [] : [Stretch(steps: steps, level: one.level, length: length(steps.count), hasVoice: one.hasVoice, isOther: one.isOther, mayBeMain: false)] }
        while step < one.steps.upperBound {
            let word = (step..<one.steps.upperBound).prefix { loudest(around: $0) >= enough }
            if length(word.count) >= Self.shortestWord {
                parts += rest(from..<step) + [Stretch(steps: step..<step + word.count, level: main, length: length(word.count), hasVoice: one.hasVoice)]
                from = step + word.count
            }
            step += word.count + 1
        }
        return from == one.steps.lowerBound ? [one] : parts + rest(from..<one.steps.upperBound)
    }

    /// How loud half of what the user has said was, at least: of all that stays in and has a voice in it, or of all where nothing has.
    private var middleOfWhatIsKept: Double? {
        let all = stretches.filter { $0.mayBeMain && !$0.isOther && $0.level > noise + Self.standsOutOfNoise }.sorted { $0.level < $1.level }
        let voices = all.filter(\.hasVoice), kept = voices.isEmpty ? all : voices
        var left = kept.reduce(0) { $0 + $1.length } / 2
        return kept.first { left -= $0.length; return left <= 0 }?.level
    }

    /// “Hey Wingsuit”, if somebody has just said that: when they began to, and how loud it was. It is made out a moment after it was said, so it takes up most
    /// of the time before that moment. A television did so before that, too. And somebody at the Mac, or a cup, may have come in since, louder than that.
    private var lastCall: (began: Double, level: Double)? {
        guard talk != nil else { return nil }
        func share(_ one: Stretch) -> Double { max(0, min(time(one.steps.upperBound), seconds - Self.madeOutAfter) - max(time(one.steps.lowerBound), seconds - Self.longestSinceCall)) }
        func loudShare(_ one: Stretch) -> Double { share(one) * one.length / length(one.steps.count) }
        func isNew(_ one: Stretch) -> Bool { !stretches.contains { $0.steps.upperBound <= one.steps.lowerBound && $0.level > one.level - Self.margin } }
        let heard = stretches.filter { $0.level > noise + Self.standsOutOfNoise && share($0) > 0 }, long = heard.filter { share($0) >= Self.mostOfCall && loudShare($0) >= Self.loudestOfCall }
        let voices = long.filter(\.hasVoice), said = voices.isEmpty ? long : voices
        guard let call = said.first(where: isNew) ?? said.max(by: { $0.level < $1.level }) ?? heard.max(by: { loudShare($0) < loudShare($1) }) ?? stretches.last(where: { $0.mayBeMain }) else { return nil }
        // Whatever the same voice said right before, without a pause, belongs to it. Between “Hey” and “Wingsuit” may be one.
        var began = time(call.steps.lowerBound)
        for one in stretches.reversed() where one.steps.upperBound <= call.steps.lowerBound && (one.mayBeMain || one.level > call.level - Self.softerThanCall) && one.level > noise {
            guard began - time(one.steps.upperBound) < Self.pauseBeforeCall || seconds - began < Self.shortestCall else { break }
            began = time(one.steps.lowerBound)
        }
        return (max(began, waitingSince), call.level)
    }
    /// It is as loud as whoever has called Wingsuit, or louder.
    private func isCaller(_ one: Stretch) -> Bool { callLevel.map { one.level > $0 - Self.softerThanCall } ?? false }

    private mutating func findTalk() {
        guard let end = stretches.last(where: { $0.mayBeMain }).map({ time($0.steps.upperBound) }) else { return }
        guard end > waitingSince else { return }
        var start = end
        for one in stretches.reversed() where one.mayBeMain {
            guard start - time(one.steps.upperBound) < Self.pause, time(one.steps.upperBound) > waitingSince else { break }
            start = max(time(one.steps.lowerBound), waitingSince)
        }
        talk = start...end
    }

    /// Cuts what was heard into stretches.
    private mutating func cut() {
        // The last two steps may still change by what comes after them.
        for step in loudnessSteps.count..<max(loudnessSteps.count, levels.count - 2) { loudnessSteps.append(loudest(around: step)) }
        let settled = loudnessSteps.count
        for step in settled..<levels.count { loudnessSteps.append(loudest(around: step)) }
        let ranges = loudnessSteps.ranges(louderThan: Self.quietest)
        loudnessSteps.removeLast(levels.count - settled)
        // Most are those of the last time.
        let known = measured
        measured = [:]
        stretches = ranges.compactMap { range in
            if let same = known[range] {
                measured[range] = same
                return same
            }
            // All but one in seven of its steps are softer than its loud moments, which reach down to 12 decibels below that.
            let sorted = levels[range].sorted(), level = sorted[Int((Double(sorted.count - 1) * 0.85).rounded())]
            guard level > Self.quietest else { return nil }
            // Somebody may talk while a dog barks: their voice isn't the dog's.
            let tone = length(range.reduce(0) { $0 + (voiced[$1] && levels[$1] >= level - 12 ? 1 : 0) })
            let one = Stretch(steps: range, level: level, length: length(sorted.filter { $0 >= level - 12 }.count), hasVoice: tone >= Self.leastVoice)
            measured[range] = one
            return one
        }
    }

    /// Loudness goes down between syllables and in the middle of a “t”; the loudest within 50 ms either way does not.
    private func loudest(around step: Int) -> Double { levels[(step..<step + 1).widened(by: 2, within: levels.count)].reduce(Self.quietest - 1.5, max) }

    /// How loud the main voice is; nil as long as nobody has been heard.
    private func mainVoice() -> Double? {
        loudest(of: stretches.filter(\.hasVoice)) ?? loudest(of: stretches)
    }

    /// How loud the loudest are, for as long as a word at least.
    private func loudest(of stretches: [Stretch]) -> Double? {
        var level: Double?, length = 0.0
        for one in stretches.sorted(by: { $0.level > $1.level }) {
            if let level, length >= Self.shortest, one.level < level - Self.farSofter { break }
            level = one.level
            length += one.length
            if length >= Self.loudest { break }
        }
        return level
    }

    /// How loud it is while the microphone delivers anything, and Wingsuit itself makes no sound.
    private var heardLevels: [Double] { levels.filter { $0 > -100 } }

    /// How loud it was in the first quarter of a second.
    private var atFirst: Double {
        let first = heardLevels.prefix(10).sorted()
        return first.isEmpty ? .infinity : first[first.count * 4 / 5]
    }

    /// Leaves out all that isn't the main voice's, if somebody else is there: their voices, and what is too soft to tell.
    private mutating func leaveOut() {
        guard length(theirs) >= Self.othersFor else { return }
        var from = knownSince
        for one in stretches where !one.isOther {
            let start = beginning(of: one)
            if start > from { leftOut.append(from...start) }
            from = max(from, time(one.steps.upperBound) + Self.after)
        }
        if from < seconds { leftOut.append(from...seconds) }
    }

    /// For how many steps somebody else is there.
    private var theirs: Int {
        let nobodyHasTone = !stretches.contains { $0.hasVoice }
        return stretches.reduce(0) { count, one in
            // Where somebody is only beginning to talk, that isn't told from the noise before it yet.
            guard one.isOther, one.level > noise + (one.steps.upperBound == levels.count ? Self.standsOutOfNoise : 0) else { return count }
            return one.hasVoice || nobodyHasTone || goesOn(one) ? count + one.steps.count : count
        }
    }
    /// It is long, and nine tenths of it at least are louder than the quietest there is.
    private func goesOn(_ one: Stretch) -> Bool {
        let quiet = max(noise - Self.aboveNoise / 2, Self.quietest)
        return length(one.steps.count) >= Self.shortestCrowd && one.steps.reduce(0) { $0 + (loudest(around: $1) > quiet ? 1 : 0) } * 10 >= one.steps.count * 9
    }

    /// Where a stretch may begin that stays in. If Wingsuit's own sound was playing right before it, whoever it is may have begun to talk during that: people
    /// don't wait for the end of the start sound.
    private func beginning(of one: Stretch) -> Double {
        var first = one.steps.lowerBound
        if let sounded = levels[max(0, first - Int(Self.before / Self.step))..<first].lastIndex(where: { $0 <= Self.nothing }) {
            first = sounded
            while first > 0, levels[first - 1] <= Self.nothing { first -= 1 }
            return time(first)
        }
        return time(first) - Self.before
    }
}

private extension Range where Bound == Int {
    /// So many more on either side, from 0 up to `end`.
    func widened(by count: Int, within end: Int) -> Range<Int> { Swift.max(0, lowerBound - count)..<Swift.min(end, upperBound + count) }
}

/// Takes rumble out: a filter of the second order.
private struct HighPass {
    private let b: Float, a1: Float, a2: Float
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

    init(at frequency: Double, sampleRate: Double) {
        let w = 2 * Double.pi * frequency / sampleRate, alpha = sin(w) / 2.0.squareRoot()
        b = Float((1 + cos(w)) / 2 / (1 + alpha))
        a1 = Float(-2 * cos(w) / (1 + alpha))
        a2 = Float((1 - alpha) / (1 + alpha))
    }

    mutating func next(_ sample: Float) -> Float {
        // A sample that is no number, or far too large, would be in everything from here on.
        let x = abs(sample) < 100 ? sample : 0, y = b * (x - 2 * x1 + x2) - a1 * y1 - a2 * y2
        (x2, x1, y2, y1) = (x1, x, y1, y)
        return y
    }
}

/// How often it was how loud, in halves of a decibel: so the middle of thousands of levels is found without sorting them.
private struct Loudnesses {
    private var counts = [Int](repeating: 0, count: 250)
    private(set) var count: Int

    init(_ levels: [Double]) {
        count = levels.count
        for level in levels { counts[Self.place(level)] += 1 }
    }
    mutating func remove(_ level: Double) {
        counts[Self.place(level)] -= 1
        count -= 1
    }
    /// The level that this part of them stays below; nil if there are none.
    func level(at part: Double) -> Double? {
        guard count > 0 else { return nil }
        var left = Int(Double(count - 1) * part)
        for (place, count) in counts.enumerated() {
            if left < count { return Double(place) / 2 - 119.75 }
            left -= count
        }
        return nil
    }
    private static func place(_ level: Double) -> Int { min(max(Int((level + 120) * 2), 0), 249) }
}

/// Sees a loudness that goes up and down as steps: the cheapest way, where every step costs something, and so does every moment's distance
/// from its step's mean, squared (optimal partitioning, Jackson et al. 2005). What comes later never changes the best way to see what came
/// before, so only the last moments have to be worked out each time.
private struct LoudnessSteps {
    /// What a step costs, in squared decibels: a change of 6 dB counts once it has lasted 0.6 seconds, one of 12 dB after 0.2. Shorter ones
    /// are the loud and the soft words of one sentence.
    static let cost = 900.0
    /// No step is longer than this many moments, two seconds: a voice that comes in unnoticed is noticed with the next one.
    static let longest = 80

    private var sums = [0.0], squares = [0.0], best = [0.0], from = [0]
    var count: Int { from.count - 1 }

    mutating func append(_ level: Double) {
        sums.append(sums[count] + level)
        squares.append(squares[count] + level * level)
        let end = sums.count - 1
        var least = Double.infinity, start = 0
        for index in max(0, end - Self.longest)..<end {
            let sum = sums[end] - sums[index], way = best[index] + squares[end] - squares[index] - sum * sum / Double(end - index)
            if way < least { least = way; start = index }
        }
        best.append(least + Self.cost)
        from.append(start)
    }

    mutating func removeLast(_ count: Int) {
        sums.removeLast(count); squares.removeLast(count); best.removeLast(count); from.removeLast(count)
    }

    /// The steps that are louder than this on average, in order. A click of less than three moments isn't one.
    func ranges(louderThan quiet: Double) -> [Range<Int>] {
        var out: [Range<Int>] = [], end = count
        while end > 0 {
            let start = from[end]
            if end - start >= 3, (sums[end] - sums[start]) / Double(end - start) > quiet { out.append(start..<end) }
            end = start
        }
        return out.reversed()
    }
}
