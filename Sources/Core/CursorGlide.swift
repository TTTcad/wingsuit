import CoreGraphics
import Foundation

/// How Claude's own cursor moves, and how long it stays.
///
/// The click it shows never waits for it: the cursor sets out as the click is made, and gets
/// there a moment later. So its way is short, however far it has to go.
enum CursorGlide {
    /// The shortest and the longest a glide takes, in seconds.
    static let quickest = 0.08
    static let slowest = 0.16
    /// From this distance on, in points, a glide takes the longest.
    static let farthest = 900.0

    /// How long it takes to come into view, and to fade away once it is no longer used.
    static let fadeIn = 0.1
    static let fadeOut = 0.25
    /// It goes once Claude hasn't used it for this long, such as while Claude thinks or types.
    static let staysFor = 6.0

    /// How big the arrow is while it presses, seen from its tip.
    static let pressedScale = 0.88
    /// How long one press takes, down and up again.
    static let pressSeconds = 0.13

    /// How long the way from one place to another takes. None at all if it is there already.
    static func seconds(from start: CGPoint, to end: CGPoint) -> Double {
        let distance = Double(hypot(end.x - start.x, end.y - start.y))
        guard distance.isFinite, distance >= 1 else { return 0 }
        return quickest + (slowest - quickest) * min(distance / farthest, 1)
    }

    /// Where it first comes into view: a little to the lower right of its target, so that it
    /// glides the last bit the way the arrow points. On the other side where the edge of the
    /// display is too near. Measured from the display's top-left corner.
    static func entry(for target: CGPoint, on display: CGSize) -> CGPoint {
        CGPoint(x: target.x + entryReach.width < display.width ? target.x + entryReach.width : target.x - entryReach.width,
                y: target.y + entryReach.height < display.height ? target.y + entryReach.height : target.y - entryReach.height)
    }

    static let entryReach = CGSize(width: 40, height: 32)

    /// An animation in steps: a value for each step, and when it is reached, from 0 to 1 of `seconds`.
    struct Steps: Equatable {
        var values: [Double]
        var times: [Double]
        var seconds: Double
    }

    /// The arrow's size over a click: a press for each click of a double-click.
    static func press(times count: Int) -> Steps {
        let presses = min(max(count, 1), 3)
        var values = [1.0], times = [0.0]
        for press in 0..<presses {
            values += [pressedScale, 1]
            // Down quicker than up again.
            times += [(Double(press) + 0.4) / Double(presses), Double(press + 1) / Double(presses)]
        }
        return Steps(values: values, times: times, seconds: Double(presses) * pressSeconds)
    }

    /// The arrow's way over a drag, from the moment the button goes down, as shares of the way
    /// from where the drag begins (0) to where it ends (1). It may still be gliding to where the
    /// drag begins for `glideLeft` more seconds; it sets out once the button has been held for
    /// `hold`, as the drag itself does, and takes `travel`. The first value is where it is now.
    static func drag(glideLeft: Double, hold: Double, travel: Double) -> Steps {
        let there = max(glideLeft, 0)
        let sets = max(hold, there)
        let seconds = sets + max(travel, 0.01)
        return Steps(values: [0, 0, 0, 1], times: [0, there / seconds, sets / seconds, 1], seconds: seconds)
    }
}
