import CoreGraphics
import Foundation

/// The user's pointer, on loan to Claude for one action.
///
/// Claude's clicks reach apps as real events, and a real event takes the pointer to its spot. So
/// Claude borrows the pointer, and puts it back where the user had it, plus whatever they moved
/// the mouse meanwhile. This works out where that is, from looks at the pointer in between.
struct PointerLoan: Equatable {
    /// How far the pointer may be from where it was put and still be there: where it lands is rounded.
    static let tolerance: CGFloat = 2
    /// How long the pointer stays where Claude acted once its last event has gone out, in seconds:
    /// an app that asks where the pointer is while it handles a click still finds it there.
    static let restAfterAction = 0.05
    /// Longer after a click that brings up a menu: some apps take a moment to open it, and open it
    /// wherever the pointer is by then.
    static let restAfterMenuClick = 0.15

    /// Where the user had it.
    let home: CGPoint
    /// How far the user has moved the mouse since, as far as has been seen.
    private(set) var moved = CGVector.zero
    /// Where Claude's last event put it; its home, until there is one.
    private(set) var put: CGPoint
    /// Whether any event of Claude's has put it anywhere.
    private(set) var wasPut = false
    /// Where it was before Claude's events put it at that spot.
    private var before: CGPoint
    /// Where it was put back, once it has been.
    private(set) var returned: CGPoint?

    init(home: CGPoint) {
        self.home = home
        put = home
        before = home
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Whether the pointer, now at `now`, is where Claude's last event put it rather than still
    /// where it was before. An event takes a moment to get through.
    private func hasArrived(at now: CGPoint) -> Bool {
        Self.distance(now, put) <= Self.distance(now, before)
    }

    /// Whether Claude's last event is clearly still on its way: the pointer hasn't stirred from
    /// where it was before. (Anywhere else, it has got through, and the user may have moved on.)
    func isWaitingForEvent(at now: CGPoint) -> Bool {
        wasPut && Self.distance(now, put) > Self.tolerance && Self.distance(now, before) <= Self.tolerance
    }

    /// An event of Claude's is about to put the pointer at `point`. `now` is where it is until
    /// then: any way it has gone from where it was last put is the user's own movement.
    mutating func willPut(at point: CGPoint, from now: CGPoint) {
        takeIn(now)
        // The press after the move to a spot leaves the pointer there: it came from where it was before the move.
        let staysPut = wasPut && Self.distance(point, put) <= Self.tolerance && hasArrived(at: now)
        if !staysPut { before = now }
        put = point
        wasPut = true
    }

    private mutating func takeIn(_ now: CGPoint) {
        let from = hasArrived(at: now) ? put : before
        guard Self.distance(now, from) > Self.tolerance else { return }
        moved.dx += now.x - from.x
        moved.dy += now.y - from.y
    }

    /// Where the pointer goes back to: home, plus the way the user has moved the mouse meanwhile,
    /// kept on the displays. Worked out once, from where the pointer is now.
    mutating func returnPlace(from now: CGPoint, displays: [CGRect]) -> CGPoint {
        if let returned { return returned }
        takeIn(now)
        let place = Self.kept(CGPoint(x: home.x + moved.dx, y: home.y + moved.dy), on: displays)
        returned = place
        return place
    }

    /// Whether the pointer, put back already, has been carried off again by an event of Claude's
    /// that was still on its way: it is right where that event put it. Anywhere else, it is the
    /// user who has moved it, and their hand always wins.
    func wasCarriedOff(to now: CGPoint) -> Bool {
        guard wasPut, let returned, Self.distance(put, returned) > 2 * Self.carriedOffReach else { return false }
        return Self.distance(now, put) <= Self.carriedOffReach
    }

    /// How near to where Claude's last event put it that is: the user may have nudged it since.
    private static let carriedOffReach = 4 * tolerance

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
}
