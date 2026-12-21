import CoreGraphics
import Foundation

/// Whether what is at a spot Claude means to act on looks different in a later picture.
///
/// With “Before every action”, the user is asked first, with the spots circled, and may
/// take a while to decide. Meanwhile a list can move down a row, or another window come
/// over the spot. What the user allowed is what was in the circle, so the action is only
/// done if that still looks the same. A blinking caret in a text field, a common place to
/// click, is no change; a row that moved, a sheet or a window is.
enum SpotCheck {
    /// How far around a spot is looked at, in points: the circle the user saw while deciding
    /// (the same as the radius of the circles drawn).
    static let reach: CGFloat = 30
    /// The share of the pixels around a spot that must change for it to count.
    static let shareNeeded = 0.08
    /// Fewer than this many pixels changed never counts: a caret on a big display.
    static let fewestNeeded = 6

    /// `spot`: in points from the display's top-left corner. `display`: its size in points.
    /// Pictures that can't be compared, as of displays of different sizes, count as changed.
    static func changed(_ before: ScreenSignature, _ after: ScreenSignature, at spot: CGPoint, on display: CGSize) -> Bool {
        let width = ScreenSignature.width
        let height = ScreenSignature.height
        guard before.pixels.count == width * height, after.pixels.count == width * height,
              display.width > 0, display.height > 0 else { return true }
        let x = Double(spot.x / display.width) * Double(width)
        let y = Double(spot.y / display.height) * Double(height)
        let reachX = Double(reach / display.width) * Double(width)
        let reachY = Double(reach / display.height) * Double(height)
        let left = max(Int((x - reachX).rounded(.down)), 0)
        let right = min(Int((x + reachX).rounded(.up)), width - 1)
        let top = max(Int((y - reachY).rounded(.down)), 0)
        let bottom = min(Int((y + reachY).rounded(.up)), height - 1)
        // A spot off the display has nothing around it to look at.
        guard left <= right, top <= bottom else { return false }
        let area = (right - left + 1) * (bottom - top + 1)
        let needed = max(fewestNeeded, Int((Double(area) * shareNeeded).rounded(.up)))
        var changed = 0
        for row in top...bottom {
            let start = row * width
            for column in left...right
            where abs(Int(before.pixels[start + column]) - Int(after.pixels[start + column])) > ScreenSignature.pixelThreshold {
                changed += 1
                if changed >= needed { return true }
            }
        }
        return false
    }
}
