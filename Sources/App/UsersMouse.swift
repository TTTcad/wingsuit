import AppKit

/// What the user does with the mouse by their own hand while Claude works: the buttons they press,
/// and that they scroll. macOS passes it on the moment it happens, with Claude's own left out here.
///
/// That needs no permission. All that is kept is when the last press was and which window it was
/// in, by its number, until the request is over.
@MainActor
final class UsersMouse {
    /// Whose presses there have been, and whose button is down.
    private(set) var presses = MousePresses()
    /// Goes up as the user turns the wheel, or scrolls with their fingers.
    private(set) var scrolls = 0
    /// The window in front at a point on the screen, by its number. Supplied by `ToolRouter`.
    var windowInFront: (CGPoint) -> UInt32? = { _ in nil }

    /// Whether any button is down at this moment, whoever pressed it.
    private let aButtonIsDown: () -> Bool
    private var monitors: [Any] = []

    init(aButtonIsDown: @escaping () -> Bool) {
        self.aButtonIsDown = aButtonIsDown
    }

    // MARK: Watching

    /// For as long as a request goes on that lets Claude act. Never in the self-test's safe mode,
    /// which plays the user's part itself.
    func start() {
        stop()
        guard !SafeMode.isOn else { return }
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        // One for what goes to other apps, and one for Wingsuit's own windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event, isInWingsuit: false) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event, isInWingsuit: true) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        presses.forgetLast()
    }

    /// A press or a turn of the wheel that macOS has passed on. `isInWingsuit`: it went to one of Wingsuit's own windows.
    func saw(_ event: NSEvent, isInWingsuit: Bool) {
        if event.type == .scrollWheel {
            // What is left of a flick runs on by itself, in the window it was made in, and two fingers
            // that only rest on the trackpad scroll nothing.
            guard !InputController.isClaudes(event), event.momentumPhase.isEmpty,
                  event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
            scrolled()
        } else {
            guard !InputController.isSynthetic(event) else { return }
            if isInWingsuit {
                pressed(event.window is FloatingPanel ? .chat : .wingsuit)
            } else {
                let place = event.cgEvent?.location ?? Displays.globalPoint(fromAppKit: NSEvent.mouseLocation)
                pressed(.elsewhere(window: windowInFront(place)))
            }
        }
    }

    /// The user has pressed a button. (Safe mode's self-test hands these in, as macOS would.)
    func pressed(_ target: MousePresses.Target) {
        presses.userPressed(.init(target: target, at: Self.now()))
    }

    /// The user is scrolling.
    func scrolled() {
        scrolls += 1
    }

    // MARK: Claude's own button

    func claudePressed() { presses.claudePressed() }
    func claudeLetGo() { presses.claudeLetGo(at: Self.now()) }

    // MARK: Asking

    /// Looks at the buttons. True if any is down, one of Claude's included.
    @discardableResult
    func look() -> Bool {
        let isDown = aButtonIsDown()
        presses.look(aButtonIsDown: isDown, now: Self.now())
        return isDown
    }

    /// Whether the user is holding a button down.
    var holdsButton: Bool {
        let isDown = look()
        return presses.userHoldsOne(aButtonIsDown: isDown)
    }

    /// Whether a press of Claude's may still be down, or on its way: it takes a moment to get through.
    var claudesPressIsUnderWay: Bool {
        look()
        return presses.claudesIsUnderWay
    }

    /// Whether the user is in the middle of a click, a double-click or a drag of their own.
    var isClicking: Bool {
        holdsButton || presses.userJustPressedOne(now: Self.now())
    }

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }
}
