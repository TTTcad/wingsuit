import Accelerate
import Foundation

/// Finds steady voiced sound in the microphone's sound, as when someone holds an “ummm”, “uhhh” or “hmmm” while
/// they think: sound with a clear pitch in the range of a voice, that goes on without a break. Speech recognition
/// may write nothing for it, yet the user is still talking. A grunt does not go on for long enough; coughs, sneezes,
/// breaths, sniffs, claps, clicks and the clatter of a keyboard have no clear pitch; a laugh keeps breaking off.
///
/// The sound is looked at in steps of 10 milliseconds, each time at the last 40 milliseconds of it. Sound with a
/// pitch repeats itself, so it is compared with itself a little later, up to one period of the lowest voice: how well
/// the two match, from 0 to 1, tells how clear the pitch is (McLeod's normalized square difference). The sound is
/// first thinned out to about 11,000 samples a second, plenty for the pitch of a voice, rumble below it is taken out,
/// and what is high above it is muffled, so that this is cheap enough to do as the microphone delivers its sound.
struct VoicedSound {
    /// The pitch of a voice is between these, in hertz.
    static let lowestPitch = 70.0
    static let highestPitch = 500.0
    /// How well the sound must match itself one period later, from 0 to 1, to have a clear pitch.
    static let clearPitch: Float = 0.8
    /// The first of the peaks in that match at least this close to the best one gives the pitch, rather than
    /// a multiple of the period, which matches nearly as well.
    static let peakNearBest: Float = 0.9
    /// The sound is looked at in steps this long, in seconds...
    static let step = 0.01
    /// ...each time the last this long of it.
    static let window = 0.04
    /// The sound is thinned out to about this many samples a second.
    static let analysisRate = 11_000.0
    /// Rumble below this, in hertz, is taken out first: traffic, wind, the Mac being touched.
    static let rumble = 50.0
    /// Sound above about this, in hertz, is muffled: the lowest harmonics of a voice tell its pitch best, as a rough or
    /// tired voice, saying “uhhh”, blurs the higher ones.
    static let muffledAbove = 1500.0
    /// Steps quieter than this, in dBFS, have no pitch worth speaking of.
    static let quietest = -65.0
    /// Steady sound does not drop by more than this, in decibels, below the loudest of it so far.
    static let largestDip = 12.0
    /// From one step to the next, the pitch of steady sound changes by less than this ratio.
    static let largestPitchChange = 1.15
    /// Steady sound goes on across up to this many steps in a row that do not fit in, such as where its pitch
    /// was not made out for a moment. One more ends it.
    static let missableSteps = 2

    /// How long steady voiced sound has gone on, up to the last step, in seconds; 0 while there is none.
    private(set) var length = 0.0
    /// Its pitch at the last step that fitted in, in hertz.
    private(set) var pitch = 0.0

    // How the sound is looked at, for its sample rate.
    private var sampleRate = 0.0
    private var thinning = 1
    private var windowLength = 0
    private var stepLength = 0
    private var stepSeconds = 0.0
    private var longestLag = 0
    private var rate = 0.0
    private var highPass: Float = 0
    private var lowPass: Float = 0

    // Thinning out, taking out the rumble, and muffling.
    private var sum: Float = 0
    private var summed = 0
    private var lastIn: Float = 0
    private var lastOut: Float = 0
    private var muffledOnce: Float = 0
    private var muffledTwice: Float = 0

    /// The last `windowLength` samples, twice over, so that they are always side by side, oldest first,
    /// from `head` on.
    private var recent: [Float] = []
    private var head = 0
    private var filled = 0
    /// Samples since the last step.
    private var sinceStep = 0

    /// The loudest step of the steady sound going on, in dBFS.
    private var loudest = -Double.infinity
    /// Steps in a row, just now, that did not fit in with it.
    private var missed = 0

    /// Takes the next piece of the microphone's sound: `count` samples, `stride` apart, `sampleRate` of them a second.
    /// Returns for how long steady voiced sound had gone on at the most, in this piece, in seconds: what had gone
    /// on before it too, and also when it ended in this piece. 0 if there was none.
    mutating func take(_ samples: UnsafePointer<Float>, count: Int, stride: Int = 1, sampleRate: Double) -> Double {
        guard sampleRate.isFinite, sampleRate >= 1000, count > 0, stride > 0 else { return length }
        if sampleRate != self.sampleRate { prepare(for: sampleRate) }
        var longest = 0.0
        var stepped = false
        for index in 0..<count {
            let sample = samples[index * stride]
            sum += sample.isFinite ? sample : 0
            summed += 1
            guard summed == thinning else { continue }
            let thinned = sum / Float(thinning)
            sum = 0
            summed = 0
            // A first-order high-pass filter, then a second-order low-pass one: two first-order ones in a row.
            let out = highPass * (lastOut + thinned - lastIn)
            lastIn = thinned
            lastOut = out.isFinite ? out : 0
            muffledOnce = lowPass * muffledOnce + (1 - lowPass) * lastOut
            muffledTwice = lowPass * muffledTwice + (1 - lowPass) * muffledOnce
            recent[head] = muffledTwice
            recent[head + windowLength] = muffledTwice
            head = (head + 1) % windowLength
            filled = min(filled + 1, windowLength)
            sinceStep += 1
            guard filled == windowLength, sinceStep >= stepLength else { continue }
            sinceStep = 0
            takeStep()
            stepped = true
            longest = max(longest, length)
        }
        return stepped ? longest : length
    }

    /// The same, for sound in an array.
    mutating func take(_ samples: [Float], sampleRate: Double) -> Double {
        samples.withUnsafeBufferPointer { buffer in
            guard let start = buffer.baseAddress else { return length }
            return take(start, count: buffer.count, sampleRate: sampleRate)
        }
    }

    private mutating func prepare(for sampleRate: Double) {
        self = VoicedSound()
        self.sampleRate = sampleRate
        thinning = max(1, Int(sampleRate / Self.analysisRate))
        rate = sampleRate / Double(thinning)
        windowLength = max(8, Int((Self.window * rate).rounded()))
        stepLength = max(1, Int((Self.step * rate).rounded()))
        stepSeconds = Double(stepLength) / rate
        longestLag = min(Int((rate / Self.lowestPitch).rounded(.up)), windowLength / 2)
        highPass = Float(1 / (1 + 2 * Double.pi * Self.rumble / rate))
        lowPass = Float(exp(-2 * Double.pi * Self.muffledAbove / rate))
        recent = [Float](repeating: 0, count: windowLength * 2)
    }

    /// Looks at the last `window` of the sound, and decides whether the steady sound going on goes on.
    private mutating func takeStep() {
        let start = head
        let (level, voiced) = recent.withUnsafeBufferPointer { buffer -> (Double, Double?) in
            let window = buffer.baseAddress! + start
            var meanSquare: Float = 0
            vDSP_measqv(window + windowLength - stepLength, 1, &meanSquare, vDSP_Length(stepLength))
            let level = 10 * log10(max(Double(meanSquare), 1e-12))
            // Quiet sound is not looked at further, which also makes the quiet of a room cheap.
            guard level >= Self.quietest else { return (level, nil) }
            return (level, Self.pitch(of: window, count: windowLength, longestLag: longestLag, rate: rate))
        }
        if length > 0 {
            // The pitch may have moved on further across steps that did not fit in.
            let leeway = pow(Self.largestPitchChange, Double(missed + 1))
            if let voiced, level >= loudest - Self.largestDip, voiced <= pitch * leeway, voiced >= pitch / leeway {
                length += stepSeconds * Double(missed + 1)
                missed = 0
                pitch = voiced
                loudest = max(loudest, level)
                return
            }
            missed += 1
            guard missed > Self.missableSteps else { return }
            length = 0
            missed = 0
        }
        guard let voiced else { return }
        length = stepSeconds
        pitch = voiced
        loudest = level
    }

    /// The pitch of `count` samples, `rate` a second, in hertz; nil if they have no clear pitch of a voice.
    static func pitch(of samples: UnsafePointer<Float>, count: Int, longestLag: Int, rate: Double) -> Double? {
        let lags = longestLag + 1
        guard lags >= 3, count > lags else { return nil }
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: lags + 1) { buffer -> Double? in
            let match = buffer.baseAddress!
            // How well the sound matches itself `lag` samples later: 2·Σ x[i]·x[i+lag] / Σ (x[i]² + x[i+lag]²).
            var energy: Float = 0
            vDSP_svesq(samples, 1, &energy, vDSP_Length(count))
            guard energy > 1e-9 else { return nil }
            var squares = Double(2 * energy)
            match[0] = 1
            for lag in 1...lags {
                let earlier = samples[lag - 1], later = samples[count - lag]
                squares -= Double(earlier * earlier + later * later)
                var product: Float = 0
                vDSP_dotpr(samples, 1, samples + lag, 1, &product, vDSP_Length(count - lag))
                match[lag] = squares > 1e-12 ? Float(2 * Double(product) / squares) : 0
            }
            // Past the match around no lag at all: from where it first goes below 0.
            var lag = 1
            while lag < lags, match[lag] >= 0 { lag += 1 }
            let firstAfterZero = lag
            // The highest point of each rise above 0 from there on, and of all of them.
            func peaks(_ visit: (Int) -> Bool) {
                var lag = firstAfterZero
                var best = -1
                while lag < lags {
                    if match[lag] > 0 {
                        if best < 0 || match[lag] > match[best] { best = lag }
                    } else if best >= 0 {
                        if visit(best) { return }
                        best = -1
                    }
                    lag += 1
                }
                // A rise still going up at the end has its peak beyond the lowest pitch.
                if best >= 0, best < lags - 1 || match[best] >= match[lags] { _ = visit(best) }
            }
            var highest: Float = 0
            peaks { highest = max(highest, match[$0]); return false }
            guard highest >= clearPitch else { return nil }
            var chosen = -1
            peaks {
                guard match[$0] >= highest * peakNearBest else { return false }
                chosen = $0
                return true
            }
            guard chosen > 0, chosen < lags else { return nil }
            // Between samples: the top of a parabola through the peak and its neighbours.
            let before = match[chosen - 1], at = match[chosen], after = match[chosen + 1]
            let curve = before - 2 * at + after
            let shift = curve < 0 ? max(-0.5, min(0.5, 0.5 * (before - after) / curve)) : 0
            let clarity = at - 0.25 * (before - after) * shift
            guard clarity >= clearPitch else { return nil }
            let pitch = rate / (Double(chosen) + Double(shift))
            return pitch >= lowestPitch && pitch <= highestPitch ? pitch : nil
        }
    }
}
