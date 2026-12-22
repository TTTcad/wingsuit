import CoreGraphics

/// Where the pill goes that says what was done instantly while the chat is closed: at the top middle of a screen, just
/// below the menu bar or the notch, and clear of the listening dot, which may show again right after. AppKit's
/// coordinates: y grows upward.
enum InstantPillPlacement {
    /// Room above the pill, in points.
    static let gap: CGFloat = 8
    /// Room left and right of it on a small screen.
    static let margin: CGFloat = 20

    static func frame(size: CGSize, screen: CGRect, menuBarHeight: CGFloat, notchHeight: CGFloat, dotDiameter: CGFloat,
                      fallbackMenuBarHeight: CGFloat = 24) -> CGRect {
        let above: CGFloat
        if notchHeight > 0 {
            // The dot hangs below the notch.
            above = notchHeight + ListeningDotPlacement.gapBelowNotch + dotDiameter
        } else {
            above = menuBarHeight >= ListeningDotPlacement.shortestMenuBar ? menuBarHeight : fallbackMenuBarHeight
        }
        let width = min(size.width, screen.width - 2 * margin)
        return CGRect(x: (screen.midX - width / 2).rounded(), y: (screen.maxY - above - gap - size.height).rounded(),
                      width: width, height: size.height)
    }
}
