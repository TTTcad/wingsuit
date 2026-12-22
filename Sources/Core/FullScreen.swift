import CoreGraphics
import Foundation

// An app in full screen: how Wingsuit can tell, what Claude is told about it, where the menu bar and
// the Dock come out, and pictures that come back with nothing on them.

/// Whether the app in front fills a display, so that there is no menu bar and no Dock to be seen.
enum FullScreen: Equatable {
    case no
    /// In full screen as macOS does it, or filling the screen while the menu bar hides itself: the menu bar
    /// and the Dock come out while the pointer is at the edge.
    case barsHidden
    /// Its window lies on top of the menu bar and the Dock, as some games do it: they don't come out.
    case barsCovered

    /// The layer the menu bar is drawn in; macOS calls it the main menu's window level.
    static let menuBarLayer = 24
    /// As far down as a menu bar reaches, beside a notch too. In full screen, a window begins below the notch.
    static let menuBarDepth: CGFloat = 60

    /// - Parameters:
    ///   - windows: those on the screen, front to back. Only their process, frame and layer are looked at.
    ///   - front: the process of the app in front.
    ///   - display: where the display is, in the same global points as the windows.
    ///   - hasMenuBar: whether it would have a menu bar at all: with one set of Spaces for all displays, only the main one does.
    static func look(_ windows: [WindowFacts], front: Int32?, display: CGRect, hasMenuBar: Bool = true) -> FullScreen {
        guard let front, !display.isEmpty else { return .no }
        let own = windows.filter { $0.isOnScreen && $0.processID == front && $0.frame.intersects(display) }
        if own.contains(where: { $0.layer > menuBarLayer && covers($0.frame, display) }) { return .barsCovered }
        guard hasMenuBar, !menuBarIsOut(windows, display: display) else { return .no }
        return own.contains { $0.layer >= 0 && isAsTall($0.frame, as: display) } ? .barsHidden : .no
    }

    /// Whether the menu bar shows on a display, all of it. In full screen macOS keeps its window above the
    /// top of the display, and lets it slide down from there.
    static func menuBarIsOut(_ windows: [WindowFacts], display: CGRect) -> Bool {
        windows.contains { window in
            window.isOnScreen && window.layer == menuBarLayer && window.frame.height <= menuBarDepth
                && window.frame.width >= display.width / 2 && window.frame.intersects(display)
                && window.frame.minY >= display.minY - 1
        }
    }

    private static func covers(_ frame: CGRect, _ display: CGRect) -> Bool {
        frame.insetBy(dx: -2, dy: -2).contains(display)
    }

    /// From the top, or from below a notch, down to the very bottom. Two apps can share the width side by side.
    private static func isAsTall(_ frame: CGRect, as display: CGRect) -> Bool {
        frame.minY <= display.minY + menuBarDepth && frame.maxY >= display.maxY - 2 && frame.width >= display.width / 5
    }

    /// The window level the chat needs to stay in sight: its usual one, unless a window of the app in front
    /// fills the display further up, as some games' do.
    /// - Parameters:
    ///   - usual: the chat's own level.
    ///   - highest: never above this one, where Wingsuit's circles and cursor are drawn.
    static func chatLevel(over windows: [WindowFacts], front: Int32?, display: CGRect, usual: Int, highest: Int) -> Int {
        let filling = windows.filter { $0.isOnScreen && $0.processID == front && $0.layer >= usual && covers($0.frame, display) }
        guard let top = filling.map(\.layer).max() else { return usual }
        return min(top + 1, highest)
    }

    // MARK: What Claude is told

    /// With the picture, the first time a request comes upon the app in full screen.
    /// - Parameter mayOperate: whether Claude may use the Mac itself. Otherwise it tells the user how.
    func note(app: String, mayOperate: Bool = true) -> String? {
        switch self {
        case .no: return nil
        case .barsHidden where mayOperate:
            return "\(app) is in full screen: its menu bar and the Dock are hidden. Use choose_menu for its menus and open_app to go to another app. If you do need the menu bar or the Dock itself, it slides out while the pointer is at the very top or bottom edge: move_mouse to the edge, and click there in the same do_actions list."
        case .barsHidden:
            return "\(app) is in full screen: its menu bar and the Dock are hidden until the user moves the pointer to the very top or bottom edge of the screen."
        case .barsCovered:
            return "\(app) covers the whole screen, the menu bar and the Dock too." + (mayOperate ? " Use choose_menu for its menus, if it has any, and open_app to go to another app." : "")
        }
    }
}

/// Whether a display is sliding from one Space to another, by what macOS says from one moment to the next. A
/// slide takes a second at most. Should macOS go on about one for longer, it isn't believed any more until it
/// has said no once: a picture may wait for a slide, but never again and again for nothing.
struct SlideWatch: Equatable {
    /// Longer than any slide takes, in seconds.
    static let longest = 2.5
    /// Asked again after a longer break than this, it can be another slide.
    static let newSlideAfter = 1.0

    private var since: Double?
    private var askedAt = -Double.infinity
    private var isBelieved = true

    /// - Parameters:
    ///   - says: what macOS says now.
    ///   - now: in seconds, on a clock that only goes forward.
    mutating func isSliding(_ says: Bool, at now: Double) -> Bool {
        defer { askedAt = now }
        guard says else {
            since = nil
            isBelieved = true
            return false
        }
        guard isBelieved else { return false }
        if since == nil || now - askedAt > Self.newSlideAfter { since = now }
        isBelieved = now - (since ?? now) < Self.longest
        return isBelieved
    }
}

/// The edges of a display, where the menu bar and the Dock come out when they are hidden.
enum ScreenEdge: Equatable {
    case top, bottom, left, right

    /// How near to an edge, in points, a place counts as right at it. Claude aims with the pixels of a
    /// smaller picture, and macOS lets the bars out only at the very edge.
    static let reach: CGFloat = 3

    /// The edge a place on a display is at. Top and bottom first: that is where the bars usually are.
    static func at(_ point: CGPoint, of display: CGRect) -> ScreenEdge? {
        guard display.insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        if point.y <= display.minY + reach { return .top }
        if point.y >= display.maxY - 1 - reach { return .bottom }
        if point.x <= display.minX + reach { return .left }
        if point.x >= display.maxX - 1 - reach { return .right }
        return nil
    }

    /// How far from the corners the pointer stays there: right in one, it could set off what the user has
    /// chosen for it in macOS, such as Mission Control or the screen saver. The bars come out all the same.
    static let cornerRoom: CGFloat = 12

    /// The place itself, moved to the very edge.
    func place(near point: CGPoint, of display: CGRect) -> CGPoint {
        func outOfCorners(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            high - low > 2 * Self.cornerRoom ? min(max(value, low + Self.cornerRoom), high - Self.cornerRoom) : value
        }
        let x = outOfCorners(point.x, display.minX, display.maxX), y = outOfCorners(point.y, display.minY, display.maxY)
        switch self {
        case .top: return CGPoint(x: x, y: display.minY)
        case .bottom: return CGPoint(x: x, y: display.maxY - 1)
        case .left: return CGPoint(x: display.minX, y: y)
        case .right: return CGPoint(x: display.maxX - 1, y: y)
        }
    }

    /// Which way a hand pushes the mouse against it, in points for each small movement. In full screen
    /// the Dock comes out only when the pointer, at the edge already, is pushed further.
    var push: MouseSteps.Step {
        switch self {
        case .top: return MouseSteps.Step(dx: 0, dy: -8)
        case .bottom: return MouseSteps.Step(dx: 0, dy: 8)
        case .left: return MouseSteps.Step(dx: -8, dy: 0)
        case .right: return MouseSteps.Step(dx: 8, dy: 0)
        }
    }

    /// The small movements of one push, and the rest before the second one.
    static let pushMoves = 6
    static let pushes = 2
    static let betweenPushes = 0.12
    /// How long the menu bar gets to slide out before it is taken that it won't.
    static let longestSlide = 1.2
}

/// A picture of the screen with nothing on it.
enum EmptyPicture: Equatable {
    case black
    /// All in one colour.
    case plain

    /// Of so few in every ten thousand pixels it doesn't matter what is there: the pointer, or a dot in a
    /// corner. Any less would miss them, and any more could miss a line of text on an empty screen.
    private static let specks = 3

    /// - Parameter pixels: the brightness of each pixel of a small copy, from 0 to 255.
    static func look(_ pixels: [UInt8]) -> EmptyPicture? {
        guard !pixels.isEmpty else { return nil }
        var counts = [Int](repeating: 0, count: 256)
        for pixel in pixels { counts[Int(pixel)] += 1 }
        let enough = pixels.count - pixels.count * specks / 10_000
        if counts[0...9].reduce(0, +) >= enough { return .black }
        // One colour, give or take a little noise.
        for low in 0...(255 - 3) where counts[low...(low + 3)].reduce(0, +) >= enough { return .plain }
        return nil
    }

    /// What Claude is told with such a picture. It holds as well for a screen that really has next to nothing on it.
    var note: String {
        let what = self == .black ? "all black" : "all one color"
        return "This picture is \(what), or very nearly. If you expected more, the app may still be starting: wait a moment and look once more. Some apps keep what they show out of pictures, as some games and protected videos do. If it stays that way, tell the user that you can't see what is there, and don't guess."
    }
}
