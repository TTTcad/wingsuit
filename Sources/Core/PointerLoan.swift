import CoreGraphics
import Foundation

/// The user's pointer, on loan to Claude for one action.
///
/// Claude's clicks reach apps as real events, and a real event takes the pointer to its spot. So
/// Claude borrows the pointer, and puts it back where the user had it, plus whatever they moved
/// the mouse meanwhile. This works out where that is, from looks at the pointer in between.
///
/// Every event of Claude's puts the pointer at a place of its own, wherever the user has moved it
/// by then, and takes a moment to get through: a millisecond or so as a rule, but some tens of
/// them on a busy Mac, while the next moves of a drag are on their way already. So for each look
/// it is worked out which of those places the pointer has got to, and only the way from there is
/// the user's own. Looked at every few milliseconds, that is plain to see as it happens.
///
/// Times are in seconds, by the time since the Mac was started.
struct PointerLoan: Equatable {
    /// How far the pointer may be from where it was put and still be there: where it lands is rounded.
    static let tolerance: CGFloat = 2
    /// How long the pointer stays where Claude acted once its last event has gone out, in seconds:
    /// an app that asks where the pointer is while it handles a click still finds it there.
    static let restAfterAction = 0.05
    /// Longer after a click that brings up a menu: some apps take a moment to open it, and open it
    /// wherever the pointer is by then.
    static let restAfterMenuClick = 0.15
    /// And after scrolling: a turn of the wheel has no place of its own, but goes to whatever is
    /// under the pointer as it gets through. Held up on its way, it would scroll the user's window.
    static let restAfterScroll = 0.15

    /// As fast as a hand takes the pointer, in points per second, but for the wildest flick.
    static let fastestHand: CGFloat = 4000
    /// An event that hasn't got through after this long, in seconds, is late: the Mac is busy.
    static let usualDelay = 0.008

    /// Where the user had it.
    let home: CGPoint
    /// How far the user has moved the mouse since, as far as has been seen.
    private(set) var moved = CGVector.zero
    /// Where Claude's last event put it; its home, until there is one.
    private(set) var put: CGPoint
    /// Whether any event of Claude's has put it anywhere.
    private(set) var wasPut = false
    /// Where it was put back, once it has been.
    private(set) var returned: CGPoint?

    /// Somewhere an event of Claude's puts the pointer.
    private struct Stop: Equatable {
        let place: CGPoint
        /// When the event was sent. Nil for one of the loan before.
        let sentAt: Double?
    }

    /// Where the pointer was at the last look, and when that was.
    private var seen: CGPoint
    private var seenAt: Double
    /// Where Claude's events put it that it hasn't been seen to get to yet, in order.
    private var ahead: [Stop]
    /// One of Claude's events has been seen to be late: the next ones may be too.
    private var isSlow = false

    /// - Parameters:
    ///   - home: where the user has it.
    ///   - now: where it is at this moment, unless it is right there.
    ///   - former: the loan before, if that one has only just ended. Should an event of it have been
    ///     held up on its way, it gets through during this one, and is not the user's doing.
    init(home: CGPoint, now: CGPoint? = nil, time: Double, after former: PointerLoan? = nil) {
        self.home = home
        put = home
        seen = now ?? home
        seenAt = time
        ahead = (former?.lateStops(farFrom: seen) ?? []).map { Stop(place: $0, sentAt: nil) }
        // Put back only just now, it may not have got home yet: that is not the user's doing either.
        if Self.distance(seen, home) > Self.tolerance { ahead.append(Stop(place: home, sentAt: nil)) }
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: Looking

    /// Which of the places ahead the pointer, now at `now`, has got to, the user's own movement
    /// since then aside. Nil: none, it has only gone on from where it was at the last look.
    private func reached(at now: CGPoint, time: Double) -> Int? {
        // Right at one of them: nobody has touched the mouse since. Nor if it hasn't stirred.
        if let there = ahead.lastIndex(where: { Self.distance(now, $0.place) <= Self.tolerance }) { return there }
        if Self.distance(now, seen) <= Self.tolerance { return nil }
        // The user is moving the mouse. As long as Claude's events get through at once, it has set out
        // from the last of the places, if a hand can take it that far in the time.
        if !isSlow, let last = ahead.last, let sentAt = last.sentAt,
           Self.distance(now, last.place) <= Self.fastestHand * CGFloat(time - sentAt) { return ahead.count - 1 }
        // Otherwise from whichever is the nearest.
        var nearest: Int?
        var least = Self.distance(now, seen)
        for (index, stop) in ahead.enumerated() where Self.distance(now, stop.place) <= least {
            nearest = index
            least = Self.distance(now, stop.place)
        }
        return nearest
    }

    /// Takes in where the pointer is now: how far the user has moved it, and which of Claude's
    /// events have got through.
    mutating func look(at now: CGPoint, time: Double) {
        guard returned == nil else { return }
        let index = reached(at: now, time: time)
        let from = index.map { ahead[$0].place } ?? seen
        if let index { ahead.removeFirst(index + 1) }
        if let next = ahead.first(where: { $0.sentAt != nil })?.sentAt, time - next > Self.usualDelay { isSlow = true }
        if Self.distance(now, from) > Self.tolerance {
            moved.dx += now.x - from.x
            moved.dy += now.y - from.y
            seen = now
        } else {
            // Still measured from the same place: the small steps of a slow hand add up to a movement.
            seen = from
        }
        seenAt = time
    }

    /// Whether, at the last look, an event of Claude's was still on its way.
    var isWaitingForEvent: Bool { ahead.contains { $0.sentAt != nil } }

    /// An event of Claude's is about to put the pointer at `point`. `now` is where it is until then.
    mutating func willPut(at point: CGPoint, from now: CGPoint, time: Double) {
        look(at: now, time: time)
        ahead.append(Stop(place: point, sentAt: time))
        put = point
        wasPut = true
    }

    // MARK: Going back

    /// Where the pointer goes back to: home, plus the way the user has moved the mouse meanwhile,
    /// kept on the displays. Worked out once, from where the pointer is now.
    /// `userMoved`: false where a game has taken over the mouse and the user hasn't moved it at all. It puts
    /// the pointer back in the middle for every picture it draws, which is no movement of the user's.
    mutating func returnPlace(from now: CGPoint, time: Double, displays: [CGRect], userMoved: Bool? = nil) -> CGPoint {
        if let returned { return returned }
        look(at: now, time: time)
        if userMoved == false { moved = .zero }
        let place = Self.kept(CGPoint(x: home.x + moved.dx, y: home.y + moved.dy), on: displays)
        returned = place
        seen = place
        seenAt = time
        return place
    }

    /// Where an event of Claude's that was held up on its way may still take the pointer. Not to spots
    /// within a few points of where the user has it: there would be a tug-of-war with a user who is
    /// pointing at the same thing.
    private func lateStops(farFrom place: CGPoint) -> [CGPoint] {
        guard wasPut else { return [] }
        return (ahead.map(\.place) + [put]).filter { Self.distance($0, place) > 8 * Self.tolerance }
    }

    /// Once it is back: where the user had the pointer, plus the way they have moved it since, if it has
    /// just been carried off by an event of Claude's that was held up on its way. Nil if it hasn't been:
    /// then, wherever it is, it is the user who has it there, and their hand always wins.
    ///
    /// Such an event shows as the pointer being right where it puts it, or by a leap to somewhere
    /// near that which no hand could have made since the last look.
    mutating func placeBeforeLateEvent(now: CGPoint, time: Double) -> CGPoint? {
        guard returned != nil else { return nil }
        let reach = Self.tolerance + Self.fastestHand * CGFloat(max(time - seenAt, 0))
        seenAt = time
        if let late = lateStops(farFrom: seen).min(by: { Self.distance($0, now) < Self.distance($1, now) }) {
            let away = Self.distance(now, late)
            if away <= Self.tolerance { return seen }
            if away <= reach, Self.distance(now, seen) > reach { return CGPoint(x: seen.x + now.x - late.x, y: seen.y + now.y - late.y) }
        }
        seen = now
        return nil
    }

    /// `point`, or the nearest place on a display if it is on none: moved past an edge, or on a
    /// display that has been unplugged meanwhile.
    static func kept(_ point: CGPoint, on displays: [CGRect]) -> CGPoint {
        let displays = displays.filter { !$0.isEmpty }
        if displays.isEmpty || displays.contains(where: { $0.contains(point) }) { return point }
        let places = displays.map { display in
            // The far edges belong to the next display.
            CGPoint(x: min(max(point.x, display.minX), display.maxX - 1),
                    y: min(max(point.y, display.minY), display.maxY - 1))
        }
        return places.min { distance($0, point) < distance($1, point) } ?? point
    }

    /// The whole point nearest to `place`, on the same display. Put somewhere without an event, the pointer
    /// lands on whole points only, and macOS just drops the rest: as it is, it would come back up to 1.4
    /// points further up and to the left than the user had it. (Moved by hand, it is anywhere in between.)
    static func wholePoint(nearest place: CGPoint, on displays: [CGRect]) -> CGPoint {
        let nearest = CGPoint(x: place.x.rounded(), y: place.y.rounded())
        guard let display = displays.first(where: { $0.contains(place) }) else { return nearest }
        // The far edges belong to the next display.
        return CGPoint(x: min(nearest.x, display.maxX - 1), y: min(nearest.y, display.maxY - 1))
    }
}
