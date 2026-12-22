import AppKit

/// Whether the app in front has taken over the mouse, as many games do: they hide the pointer, tell macOS that
/// the mouse no longer moves it, and go only by how far the mouse moves.
///
/// After putting the pointer back, Wingsuit tells macOS that the mouse moves the pointer, or else the mouse
/// would stand still for a moment. In the middle of such a game that could undo what the game has asked for,
/// and the pointer would wander off behind it. So it is only said while the pointer shows: a click of Claude's may
/// just have started the game.
enum MouseCapture {
    private typealias IsVisible = @convention(c) () -> Int32
    private typealias SetInterval = @convention(c) (Double) -> Int32
    private static let anywhere = UnsafeMutableRawPointer(bitPattern: -2)    // RTLD_DEFAULT

    /// macOS still tells whether the pointer shows, though the call is no longer in its headers for Swift.
    private static let isVisible: IsVisible? = dlsym(anywhere, "CGCursorIsVisible").map { unsafeBitCast($0, to: IsVisible.self) }

    /// Lets the mouse move on at once after the pointer has been put somewhere, also where `reconnect` isn't said.
    private static let withoutDelay: Void = {
        guard let set = dlsym(anywhere, "CGSetLocalEventsSuppressionInterval") else { return }
        _ = unsafeBitCast(set, to: SetInterval.self)(0)
    }()

    /// What this asks and tells macOS. The self-test puts in its own.
    struct Calls {
        /// Whether the pointer shows.
        var shows: () -> Bool
        /// Has the mouse move the pointer.
        var connect: () -> Void
        /// Has the pointer hidden until the mouse moves, as macOS does while somebody types.
        var hideUntilMoved: () -> Void = {}
    }
    private static let live = Calls(shows: { isVisible.map { $0() != 0 } ?? true }, connect: { CGAssociateMouseAndMouseCursorPosition(1) },
                                    // From an app in the background, that takes what the pointer's cloak has set just now.
                                    hideUntilMoved: { DispatchQueue.main.async { NSCursor.setHiddenUntilMouseMoves(true) } })
    /// Used instead of the Mac's own while set, by the self-test.
    static var override: Calls?
    private static var calls: Calls { override ?? live }

    private static let pointerIsHidden = Locked(false)

    /// Whether the app in front hid the pointer when it was last looked at: as Claude borrowed it, or once Wingsuit had
    /// let it show again. Games do that that have taken over the mouse.
    static var appHidesPointer: Bool { pointerIsHidden.withValue { $0 } }

    /// Whether that is still so. (While Wingsuit hides the pointer itself, there is no telling, and what was seen last counts.)
    static var appStillHidesPointer: Bool { appHidesPointer && !calls.shows() }

    /// Looks whether the pointer shows, just before Claude borrows it. Not while Wingsuit hides it itself.
    @MainActor
    static func look() {
        guard !SafeMode.isOn else { return }
        withoutDelay
        overtake()
        let hidden = !calls.shows()
        pointerIsHidden.withValue { $0 = hidden }
    }

    // MARK: Once Wingsuit lets the pointer show again

    private static let queue = DispatchQueue(label: "wingsuit.mouse-capture", qos: .userInteractive)
    /// Goes up whenever things change, so that looks begun before that end there.
    private static let serial = Locked(0)

    /// Wingsuit is about to hide the pointer, or to look anew: the looks still going on would only see that.
    static func overtake() { serial.withValue { $0 += 1 } }

    /// Says that the mouse moves the pointer, as soon as it shows. Never while it stays hidden: whatever hides it then is an
    /// app, whether since before Claude borrowed the pointer or only since a moment ago. Hidden because somebody types, it
    /// is to show again as soon as the mouse moves: see `PointerAfterwards`. For when Wingsuit has just let it show again, or
    /// doesn't hide it at all.
    static func reconnect() {
        look(calls, PointerAfterwards(), turn: serial.withValue { $0 += 1; return $0 })
    }

    private static func look(_ calls: Calls, _ afterwards: PointerAfterwards, turn: Int) {
        guard serial.withValue({ $0 }) == turn else { return }
        var afterwards = afterwards
        let step = afterwards.next(shows: calls.shows())
        switch step {
        case .connect:
            pointerIsHidden.withValue { $0 = false }
            calls.connect()
        case .look(let wait):
            queue.asyncAfter(deadline: .now() + wait) { [afterwards] in look(calls, afterwards, turn: turn) }
        case .hideUntilMoved:
            pointerIsHidden.withValue { $0 = true }
            calls.hideUntilMoved()
        }
    }
}
