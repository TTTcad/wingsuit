import CoreGraphics
import Foundation

/// What one look on the Mac saw of something watched: a small grey copy of the picture, and the window's title.
struct Glimpse: Equatable {
    var signature: ScreenSignature
    /// Empty for a whole display. A title often tells before the picture does, such as “(1) Messages”: an app
    /// may stop drawing a window that others cover, but it still changes its title.
    var title = ""
    /// How big what it shows is, in points.
    var size: CGSize

    /// How much of the window must have changed for it to be news, in square points: more than a blinking caret,
    /// and about a word.
    static let areaThatCounts = 150.0

    /// That area, in pixels of the grey copy, which has the same size for a small window as for a whole display.
    var pixelsThatCount: Int {
        let grid = Double(ScreenSignature.width * ScreenSignature.height)
        let area = max(Double(size.width * size.height), 1)
        return max(6, Int((Self.areaThatCounts * grid / area).rounded(.up)))
    }

    /// How two looks compare.
    enum Change: Int, Comparable {
        case none
        /// A little has changed, such as a caret, a clock, or a short word.
        case slight
        /// Something that is worth a look: a word, a button, a window, or another title.
        case news

        static func < (first: Change, second: Change) -> Bool { first.rawValue < second.rawValue }
    }

    func change(since other: Glimpse) -> Change {
        if title != other.title { return .news }
        let news = pixelsThatCount
        let changed = signature.pixelsChanged(since: other.signature, upTo: news)
        return changed >= news ? .news : changed >= max(3, news / 3) ? .slight : .none
    }

    /// Whether the picture is a single colour, as when macOS has nothing to show of a window.
    var isBlank: Bool {
        guard let least = signature.pixels.min(), let most = signature.pixels.max() else { return true }
        return most - least <= 2
    }
}

extension ScreenSignature {
    /// How many pixels have changed, counted up to `most`. Pictures that can't be compared count as all changed.
    func pixelsChanged(since other: ScreenSignature, upTo most: Int) -> Int {
        guard pixels.count == other.pixels.count else { return most }
        return pixels.withUnsafeBufferPointer { now in
            other.pixels.withUnsafeBufferPointer { before in
                var changed = 0
                for index in 0..<now.count where abs(Int(now[index]) - Int(before[index])) > Self.pixelThreshold {
                    changed += 1
                    if changed >= most { break }
                }
                return changed
            }
        }
    }
}

/// When Claude is asked about something watched for.
///
/// Every few seconds, Wingsuit takes a small picture and compares it with earlier ones, on the Mac, which costs
/// nothing. Asking Claude takes a little of the user's plan, so that is done when there is a reason to: something
/// new has shown and holds still; something small has changed and stays that way; or what kept moving has come to
/// rest, as a progress bar does at the end. What never holds still is asked about once a minute, and what doesn't
/// change, every few minutes, in case it did in a way the small picture doesn't show.
///
/// There are only so many checks for one thing, and they last until its time is over, however long that is: a few
/// can be made at the start, and the others only as the time for them comes, one after the other. So for something
/// watched for hours, what never holds still, or doesn't change, is asked about less often.
struct WatchPace {
    struct Timings: Equatable {
        /// Between two looks on the Mac, in seconds.
        var look = 3.0
        /// The same, once it has been watched for an hour.
        var lookLater = 5.0
        /// Until the next look when something has just changed, to see whether it holds still.
        var settle = 1.0
        /// Between two checks with Claude, at least. It doubles with every check in a row that finds nothing, up to `busy`.
        var shortest = 8.0
        /// No longer than this, once what kept moving has come to rest: that is how most things end.
        var rest = 30.0
        /// How long something has to hold still, once it has done so again and again without anything having happened,
        /// as a download does that keeps stopping for a moment. Until then, it takes less each time.
        var calm = 45.0
        /// How long something new may go on moving before Claude has a look at it all the same.
        var unrest = 15.0
        /// From then on, the time between two checks while it still doesn't hold still.
        var busy = 60.0
        /// The longest that something which doesn't change goes without a check.
        var quiet = 180.0
    }

    /// Claude is asked at most this often about one thing.
    static let mostChecks = 60
    /// The first looks at something that has begun to change come sooner, to see whether it holds still again.
    private static let mostQuickLooks = 3
    /// Looks in a row that must each have seen it change for it to count as moving: more than a caret that blinks
    /// is likely to manage.
    private static let looksThatMove = 6
    /// Looks in a row that must have seen the same slight change for it to count: a caret that blinks is hardly
    /// ever there so many times in a row.
    private static let looksThatStay = 8

    let timings: Timings
    /// As in `timings`, or longer for something watched for hours.
    let busy: Double
    let quiet: Double

    /// How often Claude has been asked about it. Kept up by whoever asks: one check can take two questions.
    var checksMade: Int
    private let checksBefore: Int
    /// Of the checks there are: how many can be made at any time, and how many more come evenly, as time goes by.
    /// The rest are for the last look, and for the second one that follows a yes.
    private let headStart: Double
    private let evenly: Double
    private let seconds: Double

    /// What Claude was last asked about. At first, how it looked as watching began, which Claude saw itself.
    private var asked: Glimpse?
    private var previous: Glimpse?
    private let startedAt: Double
    private var lastCheckAt: Double
    /// When a look last saw it move.
    private var movedAt: Double
    /// Checks in a row that have found nothing, and those of them made while it held still.
    private var fruitless = 0
    private var fruitlessAtRest = 0
    private var looksMoving = 0
    private var looksStill = 0
    /// Looks in a row that have seen the same slight change.
    private var looksChanged = 0
    /// Since when it has been unlike what Claude was asked about, without holding still.
    private var unrestSince: Double?
    private var looksAgainSoon = false
    /// It was moving, and has come to rest since the last check.
    private var hasComeToRest = false
    /// A check is due whatever the pictures say: one couldn't be made, or something kept Wingsuit from looking.
    private var owesCheck = false

    /// `seconds`: how long it is watched for. `checksMade`: before, as when Wingsuit was closed and opened again.
    /// `time`: now, on a clock that only goes forward.
    init(seconds: Double, checksMade: Int = 0, startingAt time: Double, with first: Glimpse? = nil, timings: Timings = Timings()) {
        let left = Double(max(Self.mostChecks - checksMade, 1))
        self.timings = timings
        self.seconds = max(seconds, 1)
        self.checksMade = checksMade
        checksBefore = checksMade
        headStart = left / 6
        evenly = left * 0.8
        busy = max(timings.busy, seconds / evenly)
        quiet = max(timings.quiet, seconds / (left / 3))
        startedAt = time
        lastCheckAt = time
        movedAt = time
        asked = first
        previous = first
    }

    /// How long until the next look on the Mac.
    func pause(at time: Double) -> Double {
        if looksAgainSoon { return timings.settle }
        return time - startedAt > 3600 ? timings.lookLater : timings.look
    }

    /// Whether another check can be made now, and there will still be some later on.
    private func hasChecksToSpare(at time: Double) -> Bool {
        let share = min(max((time - startedAt) / seconds, 0), 1)
        return Double(checksMade - checksBefore) < headStart + evenly * share
    }

    /// The least time until the next check, no longer than `most`.
    private func gap(upTo most: Double) -> Double {
        min(timings.shortest * pow(2, Double(min(fruitless, 20))), most)
    }

    /// How long something has to hold still to be asked about.
    private var calm: Double {
        fruitlessAtRest < 2 ? 0 : min(timings.look * pow(2, Double(min(fruitlessAtRest, 20) - 1)), timings.calm)
    }

    /// Takes in what a look saw. True once Claude should be asked about it.
    mutating func saw(_ glimpse: Glimpse, at time: Double) -> Bool {
        // Nothing to compare with at the very first look: whether it holds still, the next one tells.
        let moved = previous.map { glimpse.change(since: $0) } ?? .news
        previous = glimpse
        let holdsStill = moved < .news
        if !holdsStill {
            // After a quiet spell, the next thing that happens is asked about at once again.
            if time - movedAt >= timings.busy * 2 { (fruitless, fruitlessAtRest) = (min(fruitless, 1), 0) }
            movedAt = time
        }
        if moved == .none {
            looksStill += 1
            if looksStill >= 2 {
                if looksMoving >= Self.looksThatMove { hasComeToRest = true }
                looksMoving = 0
            }
        } else {
            looksMoving += 1
            looksStill = 0
            hasComeToRest = false
        }
        // How it looked at first isn't known, as after Wingsuit was opened again: Claude has a look soon.
        let change = asked.map { glimpse.change(since: $0) } ?? .news

        looksChanged = change != .none && moved == .none ? looksChanged + 1 : 0
        let isRestless = change == .news && !holdsStill
        unrestSince = isRestless ? unrestSince ?? time : nil
        // Something is new: seen again in a moment, it holds still or it doesn't.
        looksAgainSoon = isRestless && looksMoving <= Self.mostQuickLooks

        guard hasChecksToSpare(at: time) else { return false }
        let since = time - lastCheckAt
        if owesCheck { return since >= timings.shortest }
        if let unrestSince {
            return unrestSince > lastCheckAt ? time - unrestSince >= timings.unrest && since >= gap(upTo: busy) : since >= busy
        }
        let isAtRest = hasComeToRest && change != .none
        if isAtRest || change == .news {
            return since >= gap(upTo: isAtRest ? timings.rest : timings.busy) && (time - movedAt >= calm || since >= busy)
        }
        // Something small, such as the minute of a clock, doesn't use up what clearer news will need.
        return since >= (looksChanged >= Self.looksThatStay ? busy : quiet)
    }

    /// Whether it makes sense to ask Claude about how it looked last, now that it can't be looked at any more: not about
    /// what Claude has seen already.
    func isWorthAsking(_ glimpse: Glimpse, at time: Double) -> Bool {
        hasChecksToSpare(at: time) && asked.map { glimpse.change(since: $0) != .none } ?? true
    }

    /// Claude has been asked about `glimpse`, and it hasn't happened yet.
    mutating func checked(_ glimpse: Glimpse, at time: Double) {
        fruitless += 1
        if unrestSince == nil { fruitlessAtRest += 1 }
        lastCheckAt = time
        asked = glimpse
        looksChanged = 0
        hasComeToRest = false
        owesCheck = false
        looksAgainSoon = false
    }

    /// Something kept Wingsuit from looking, or Claude from answering: it is asked about soon, whatever has changed.
    mutating func missedSomething() {
        owesCheck = true
    }
}
