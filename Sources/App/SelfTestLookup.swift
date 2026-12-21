import AppKit

// Which window a press at a spot would land in, asked of macOS itself about windows of the test's
// own. The off-limits apps and the check for Wingsuit's own windows go by it.

extension SelfTest {
    func testLookup() async {
        guard let screen = NSScreen.screens.first else { return check("a display is attached", false).ignored }
        // Small, in a corner, above whatever else is on the screen, and only for a moment.
        func window(_ frame: NSRect, _ color: NSColor = .systemTeal) -> NSWindow {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.hasShadow = false
            window.level = .screenSaver
            window.backgroundColor = color
            window.isOpaque = color.alphaComponent == 1
            return window
        }
        let corner = CGPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40)
        let below = window(NSRect(x: corner.x, y: corner.y, width: 60, height: 60))
        let over = NSRect(x: corner.x - 20, y: corner.y - 20, width: 160, height: 100)
        let passing = window(over)
        passing.ignoresMouseEvents = true
        // See-through but for a patch on its right, as Notification Centre's is but for the notification.
        let clear = window(over, .clear)
        let patch = NSBox(frame: NSRect(x: 100, y: 0, width: 60, height: 100))
        patch.boxType = .custom
        patch.borderWidth = 0
        patch.fillColor = .systemPink
        clear.contentView?.addSubview(patch)
        let covering = window(over)
        let all = [below, passing, clear, covering]
        defer { all.forEach { $0.orderOut(nil) } }

        let spot = Displays.globalPoint(fromAppKit: CGPoint(x: corner.x + 30, y: corner.y + 30))
        let onPatch = Displays.globalPoint(fromAppKit: CGPoint(x: corner.x + 110, y: corner.y + 30))
        /// The number of the window in front at a point. Every window of the test's counts as another
        /// app's, so that it ends there: what is behind them, the user's windows, is never looked at.
        func front(_ point: CGPoint) -> Int? { PressedWindows.live(at: point, me: -1).first.map { Int($0.windowID) } }
        /// A window counts once it has been drawn, which takes a moment.
        func isInFront(_ window: NSWindow, at point: CGPoint) async -> Bool { await waitUntil(1) { front(point) == window.windowNumber } }

        below.orderFrontRegardless()
        check("the window a press would land in is found", await isInFront(below, at: spot))
        let facts = PressedWindows.live(at: spot, me: -1).first
        check("with its place on the screen and its process", facts?.processID == getpid() && facts?.frame == Displays.appKitRect(fromGlobal: below.frame),
              otherwise: "\(String(describing: facts?.frame)) for \(Displays.appKitRect(fromGlobal: below.frame))")

        passing.orderFrontRegardless()
        _ = await waitUntil(1) { passing.occlusionState.contains(.visible) }
        await snooze(0.15)
        check("a window over it that lets presses through doesn't hide it, though its frame covers the spot",
              passing.isVisible && front(spot) == below.windowNumber, otherwise: "\(String(describing: front(spot))) for \(below.windowNumber)")
        passing.orderOut(nil)

        clear.orderFrontRegardless()
        check("a window that is see-through there takes the press only where it shows something", await isInFront(clear, at: onPatch)
                && front(spot) == below.windowNumber, otherwise: "\(String(describing: front(spot))) for \(below.windowNumber), \(String(describing: front(onPatch))) for \(clear.windowNumber)")
        clear.orderOut(nil)

        covering.orderFrontRegardless()
        check("an ordinary window over it takes the press instead", await isInFront(covering, at: spot))
    }
}

private extension Bool {
    /// For a check after which there is nothing more to do.
    var ignored: Void { () }
}
