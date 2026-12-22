import AppKit

/// Hides the user's pointer while Claude has it, so they don't see it jump to a click and back.
///
/// An app that isn't in front can only do that with a setting of its connection to the window
/// server that Apple has not made public, "SetsCursorInBackground". It is looked up as Wingsuit
/// runs: on a Mac without it the pointer is not hidden, and everything else works the same.
///
/// An app that opens a menu makes macOS show the pointer, and forget that it was hidden: then it is
/// hidden once more.
///
/// A pointer left hidden would be a disaster. So one small type has the only say, and hiding and
/// showing always balance. Whoever hides it must keep saying so: a clock on a thread of its own
/// shows it again a second after the last word, even if the rest of the app hangs. Quitting shows
/// it too (`PointerLending.giveBackNow`). And should Wingsuit crash, its connection to the window
/// server goes, and the hiding with it.
final class PointerCloak: @unchecked Sendable {
    /// What hides the pointer and shows it again.
    struct Calls {
        /// Says whether it did.
        var hide: () -> Bool
        var show: () -> Void
        /// The pointer has been showing for a while: takes back whatever hiding it needed.
        var settle: () -> Void = {}
        /// Whether the pointer shows on the screen right now, whoever hid it or showed it. False where there is no telling.
        var shows: () -> Bool = { false }
    }

    /// The longest the pointer stays hidden without another word, in seconds.
    static let lease = 1.0
    /// How often it is hidden in one go, at most: should an app keep showing it, that app has its way.
    static let mostHides = 4

    private struct State {
        var isHidden = false
        /// How often it has been hidden in this go. macOS counts, and it takes as many shows as hides.
        var hides = 0
        /// When it is shown again if nobody says otherwise.
        var until = 0.0
        /// Goes up each time it is hidden, so a clock left from an earlier time leaves it alone.
        var serial = 0
        var timesHidden = 0
        var timesShown = 0
        var timesShownByTheClock = 0
    }

    private let calls: Calls?
    private let state = Locked(State())
    private let clock = DispatchQueue(label: "wingsuit.pointer-cloak", qos: .userInteractive)

    /// `calls`: nil on a Mac that has no way to hide it.
    init(calls: Calls?) {
        self.calls = calls
    }

    deinit {
        state.withValue { _ = showNow(&$0) }
    }

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// Hides the pointer, or keeps it hidden, for `lease` more seconds at most.
    func hide() {
        guard let calls else { return }
        let started: Int? = state.withValue { state in
            state.until = Self.now() + Self.lease
            guard !state.isHidden, calls.hide() else { return nil }
            state.isHidden = true
            state.hides = 1
            state.serial += 1
            state.timesHidden += 1
            return state.serial
        }
        if let started { watch(started, after: Self.lease) }
    }

    /// Hides it once more if macOS has shown it meanwhile. Only while it is hidden anyway, and for no longer than that.
    func stayHidden() {
        guard let calls else { return }
        state.withValue { state in
            guard state.isHidden, state.hides < Self.mostHides, calls.shows(), calls.hide() else { return }
            state.hides += 1
        }
    }

    /// Shows it again. Does nothing unless it is hidden, so it can be asked for at any time.
    func show() {
        if let shown = state.withValue({ showNow(&$0) }) { letSettle(shown) }
    }

    /// Its serial, if it was hidden until now.
    private func showNow(_ state: inout State) -> Int? {
        guard state.isHidden else { return nil }
        state.isHidden = false
        state.timesShown += 1
        // One too many, as after a menu, does no harm. One too few would leave it hidden.
        for _ in 0..<max(state.hides, 1) { calls?.show() }
        state.hides = 0
        return state.serial
    }

    /// Unless it has been hidden again by then, nothing is kept up for it a while after it was shown.
    private func letSettle(_ serial: Int) {
        clock.asyncAfter(deadline: .now() + Self.lease) { [weak self] in
            self?.state.withValue { state in
                if !state.isHidden, state.serial == serial { self?.calls?.settle() }
            }
        }
    }

    private func watch(_ serial: Int, after wait: Double) {
        clock.asyncAfter(deadline: .now() + wait) { [weak self] in self?.look(serial) }
    }

    /// The clock's own look, away from the main thread.
    private func look(_ serial: Int) {
        var shown: Int?
        let left: Double? = state.withValue { state in
            guard state.isHidden, state.serial == serial else { return nil }
            let left = state.until - Self.now()
            if left > 0.001 { return left }
            state.timesShownByTheClock += 1
            shown = showNow(&state)
            return nil
        }
        if let left { watch(serial, after: left) }
        if let shown {
            Log.write("The pointer had been hidden for too long, and was shown again")
            letSettle(shown)
        }
    }

    var isHidden: Bool { state.withValue { $0.isHidden } }

    // MARK: For the self-test

    /// How often it was hidden and shown, and how often it took the clock to show it.
    var record: (hidden: Int, shown: Int, byTheClock: Int) {
        state.withValue { ($0.timesHidden, $0.timesShown, $0.timesShownByTheClock) }
    }
}

extension PointerCloak.Calls {
    /// In the self-test's safe mode the real pointer is left alone.
    static let pretend = PointerCloak.Calls(hide: { true }, show: {})

    /// The Mac's own, or nil if it lacks what they need.
    static let system: PointerCloak.Calls? = {
        typealias Connection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        typealias Shows = @convention(c) () -> Int32
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)    // RTLD_DEFAULT
        func find(_ names: [String]) -> UnsafeMutableRawPointer? {
            names.lazy.compactMap { dlsym(anywhere, $0) }.first
        }
        guard let connection = find(["CGSMainConnectionID", "SLSMainConnectionID"]).map({ unsafeBitCast($0, to: Connection.self) }),
              let setProperty = find(["CGSSetConnectionProperty", "SLSSetConnectionProperty"]).map({ unsafeBitCast($0, to: SetProperty.self) }) else {
            return nil
        }
        let shows = find(["CGCursorIsVisible"]).map { unsafeBitCast($0, to: Shows.self) }
        /// Said before every call: without it, macOS takes no notice of an app in the background.
        func allowInBackground(_ allow: Bool) -> Bool {
            let id = connection()
            return id != 0 && setProperty(id, id, "SetsCursorInBackground" as CFString, allow ? kCFBooleanTrue : kCFBooleanFalse) == 0
        }
        return PointerCloak.Calls(
            hide: {
                MouseCapture.overtake()
                return allowInBackground(true) && CGDisplayHideCursor(CGMainDisplayID()) == .success
            },
            show: {
                _ = allowInBackground(true)
                CGDisplayShowCursor(CGMainDisplayID())
                // The mouse moves the pointer, whatever came before: that is how things are, said once more.
                MouseCapture.reconnect()
            },
            // Kept up, Wingsuit's own windows could give the pointer their shape, such as the text
            // field's, while it is over another app's.
            settle: { _ = allowInBackground(false) },
            shows: { shows.map { $0() != 0 } ?? false })
    }()
}
