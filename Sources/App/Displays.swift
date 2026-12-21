import AppKit

/// The displays connected to this Mac, and how their coordinates relate.
///
/// Three coordinate systems meet in this app:
/// - global points: the origin is the top-left corner of the main display and
///   y grows downward. Mouse events use these.
/// - AppKit points: the origin is the bottom-left corner of the main display
///   and y grows upward. Windows use these.
/// - overlay points: like global points, but measured from the top-left corner
///   of the display Claude is working on. Circles are drawn with these.
@MainActor
enum Displays {
    /// The main display first (the one with the menu bar), then the others from left to right.
    static func all() -> [CGDirectDisplayID] {
        let screens = NSScreen.screens
        guard let main = screens.first else { return [CGMainDisplayID()] }
        let others = screens.dropFirst().sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        return ([main] + others).map(\.displayID)
    }

    static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == id }
    }

    /// The given display while it is connected, otherwise the main one.
    static func connected(_ id: CGDirectDisplayID) -> CGDirectDisplayID {
        screen(id) == nil ? CGMainDisplayID() : id
    }

    /// Where a display is, in global points.
    static func bounds(_ id: CGDirectDisplayID) -> CGRect {
        CGDisplayBounds(id)
    }

    /// Height of the main display: the distance between the two origins.
    private static var mainHeight: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? CGDisplayBounds(CGMainDisplayID()).height
    }

    static func globalPoint(fromAppKit point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    static func appKitRect(fromGlobal rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}
