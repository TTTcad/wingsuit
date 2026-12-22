import Foundation

/// The presses of the mouse buttons while Claude works: which are the user's, and which are Claude's.
///
/// macOS says at once whether a button is down, but not who pressed it. It could be told from when
/// the last press was, or from how many there have been, if macOS 27 didn't bring those up to date
/// only every half second, with the times rounded down to the half second before: a press the user
/// makes shows up late, and then looks older than one Claude made before it. So neither is used.
/// This goes by what is known the moment it happens: whether a button is down, what Claude itself
/// pressed and let go, and the user's own presses as macOS passes them on, one by one (`UsersMouse`).
///
/// Times are in seconds, by the time since the Mac was started.
struct MousePresses: Equatable {
    /// What the user pressed a button on.
    enum Target: Equatable {
        /// The chat.
        case chat
        /// Another window of Wingsuit's own, such as Settings, or its icon in the menu bar.
        case wingsuit
        /// Anything else: the window in front there, by its number, or nil where there is none, as on the desktop.
        case elsewhere(window: UInt32?)
    }

    /// One press of the user's.
    struct Press: Equatable {
        var target: Target
        var at: Double
    }

    /// The second click of a double-click of the user's comes within about this many seconds of the first.
    static let doubleClick = 0.25

    /// How long a press of Claude's and letting go of it may still be on their way, in seconds, unless
    /// they have been seen to get through: macOS can hold them up while it is busy.
    static let latestArrival = 0.5

    /// Claude's own presses, as far as they may still be under way.
    private struct Claudes: Equatable {
        /// How many haven't been seen yet: a button that goes down, and comes up again.
        var ahead = 0
        /// One of them is down, by the last look.
        var isDown = false
        /// When Claude let go of the last. Nil while it still holds it.
        var letGoAt: Double?
    }
    /// Nil once a button that is down can no longer be Claude's.
    private var claudes: Claudes?
    /// The user has pressed a button since Claude last did.
    private var userPressedSince = false
    /// macOS has shown a press of Claude's before, as a button that is down. Until it has, there is
    /// no telling whether it ever does, and nothing waits to see one.
    private var showsClaudes = false

    /// The user's last press, if they have made one since Claude's request began.
    private(set) var last: Press?
    /// How often they have pressed a button, wherever it was.
    private(set) var count = 0
    /// How often they have pressed one other than on the chat. The chat never takes the keyboard while
    /// Claude works; any other press may move it, and what Claude types would end up somewhere else.
    private(set) var countOffChat: UInt32 = 0

    // MARK: What happens

    /// The request is over, or a new one begins: a press from before says nothing about it.
    mutating func forgetLast() {
        last = nil
    }

    /// An event of Claude's that presses a button is going out.
    mutating func claudePressed() {
        claudes = Claudes(ahead: (claudes?.ahead ?? 0) + 1, isDown: claudes?.isDown ?? false)
        userPressedSince = false
    }

    /// An event of Claude's that lets go of it is going out.
    mutating func claudeLetGo(at time: Double) {
        claudes?.letGoAt = time
    }

    /// The user has pressed a button. Never told of Claude's own presses.
    mutating func userPressed(_ press: Press) {
        last = press
        count += 1
        userPressedSince = true
        if press.target != .chat { countOffChat &+= 1 }
    }

    /// The buttons have been looked at: is any of them down? A press of Claude's is over once it has
    /// been seen down, and then up. Up alone doesn't tell: maybe not even the press has got through.
    mutating func look(aButtonIsDown: Bool, now: Double) {
        guard var claudes else { return }
        if aButtonIsDown, !userPressedSince { showsClaudes = true }
        if claudes.isDown, !aButtonIsDown { claudes.ahead -= 1 }
        claudes.isDown = aButtonIsDown
        self.claudes = claudes
        if !aButtonIsDown, let letGoAt = claudes.letGoAt, claudes.ahead <= 0 || now - letGoAt > Self.latestArrival { self.claudes = nil }
    }

    /// Whether a press of Claude's is still down, or on its way.
    var claudesIsUnderWay: Bool { showsClaudes && claudes != nil }

    // MARK: Whose it is

    /// Whether the user is holding a button down, given whether any is down right now. One that is
    /// down is the user's, unless it can still be Claude's own.
    func userHoldsOne(aButtonIsDown: Bool) -> Bool {
        aButtonIsDown && (claudes == nil || userPressedSince)
    }

    /// Whether the user pressed a button so little before `now` that it may be the first of a
    /// double-click. Presses on Wingsuit's own windows don't count: Claude goes on right after Allow.
    func userJustPressedOne(now: Double) -> Bool {
        guard let last, case .elsewhere = last.target else { return false }
        return now - last.at < Self.doubleClick
    }
}
