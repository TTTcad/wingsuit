import AppKit

// Things that keep Claude's actions where they belong: the pointer left to rest under the
// floating bar, where the keys of a list go, how the screen looked at the circled spots
// while the user decided, and the user's own clicks and keys.

/// The pointer an action has put somewhere to rest: whether the user has taken the mouse since.
@MainActor
final class PointerRest {
    /// How often the pointer is looked at while it rests.
    static let lookInterval = 0.025
    /// How far the pointer may be from where it was put and still be there: where it lands is rounded.
    static let tolerance: CGFloat = 2
    /// The pointer is put there at once, so after this long it has got there. Seen elsewhere from
    /// then on, the user has taken the mouse, even if it was never seen there: a hand already on
    /// the way to Stop moves it on before it is first looked at.
    static let arrivalTime = 0.15

    let point: CGPoint
    private let since = ProcessInfo.processInfo.systemUptime
    private var arrived = false
    /// The pointer has been there, and has gone from there since.
    private(set) var left = false

    /// Made just before the pointer is put at `point`.
    init(at point: CGPoint) {
        self.point = point
    }

    /// Takes in where the pointer is now. True once it has been where it was put, and has gone from there.
    func hasLeft(at location: CGPoint) -> Bool {
        guard !left else { return true }
        if hypot(location.x - point.x, location.y - point.y) <= Self.tolerance {
            arrived = true
        } else if arrived || ProcessInfo.processInfo.systemUptime - since >= Self.arrivalTime {
            left = true
        }
        return left
    }
}

/// Looks again and again at where the keys of a list of actions would go, and holds on to
/// the first sign that it is no longer where the list means them to go.
///
/// Looked at only as the next keys go, a click somewhere else in the same app, made during a
/// wait, would be judged by where the pointer is then: on the floating bar, about to press Stop,
/// it would pass for a click on the bar. Looked at all along, it is judged where it was made.
@MainActor
final class KeysWatch {
    static let lookInterval = 0.05

    private let watch: () -> Bool
    private(set) var moved = false
    private var looking: Task<Void, Never>?

    /// `watch`: true once keys would no longer go where they should (`ToolRouter.watchingFocus`).
    init(_ watch: @escaping () -> Bool) {
        self.watch = watch
        looking = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, !self.check() else { return }
                await snooze(Self.lookInterval)
            }
        }
    }

    /// True once keys would no longer go where they should. Looks once more now.
    func check() -> Bool {
        if !moved, watch() { moved = true }
        return moved
    }

    /// No longer looked at: an action of the list put the keyboard somewhere, or the list is over.
    func stop() {
        looking?.cancel()
        looking = nil
    }
}

/// Counts the clicks and key presses of the user's own hands while Claude works, to tell
/// what Claude did from what the user did. Wingsuit's own clicks and keys are left out.
@MainActor
final class UserInputWatch {
    private(set) var count = 0
    private var monitor: Any?

    /// Starts counting. Only once Wingsuit may control the Mac: without that permission
    /// macOS passes on no keys, and must not ask the user about it. Never in the self-test's
    /// safe mode, which replaces the count with one of its own.
    func start() {
        // Started again for every request: macOS passes keys on only to those who started
        // to listen after the permission was given.
        stop()
        guard !SafeMode.isOn, InputController.hasPermission else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .flagsChanged]
        ) { [weak self] event in
            guard let self, !InputController.isSynthetic(event) else { return }
            self.count &+= 1
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// How things stood at the spots of an action at one moment: the screen there, the window in
/// front at each, and the app in front.
struct SpotsLook {
    /// The window in front at a spot, by its number and frame.
    struct Window: Equatable {
        let number: UInt32
        let frame: CGRect
    }

    var picture: ScreenSignature?
    var windows: [Window?]
    /// The app in front, unless it is Wingsuit itself: a click on its notification about the
    /// question brings it forward, which changes nothing at the spots.
    var front: String?
}

/// How things stood at the spots while the user decided: as the question came up, and a moment
/// later, unless the user had answered by then.
struct SpotsAsked {
    var first: SpotsLook
    var second: SpotsLook?
}

extension ToolRouter {
    static let changedWhileDeciding = "Not done: the screen changed at the circled spot while the user was deciding, so it may no longer be what they allowed. If it is still right, do it again with positions from this screenshot; the user will be asked again."

    /// How things stand at the spots now. The picture leaves the pointer out, as moving it to
    /// answer changes nothing; without a picture, the windows and the app in front still tell.
    func lookAtSpots(_ spots: [CGPoint], stopped: @escaping () -> Bool) async -> SpotsLook {
        let picture = try? await glance(at: displayID, as: lastMapping, stopped: stopped)
        let lookup = AppLookup.current
        let me = ProcessInfo.processInfo.processIdentifier
        // Wingsuit's own windows, such as the bar asking the question and its circles, don't count.
        let windows = lookup.windowsInFront().filter { $0.processID != me }
        let front = lookup.frontmostApp()?.bundleID
        return SpotsLook(picture: picture.map { ScreenSignature($0.image) },
                         windows: spots.map { spot in
                             windows.first { $0.frame.contains(spot) }.map { SpotsLook.Window(number: $0.windowID, frame: $0.frame) }
                         },
                         front: front == Bundle.main.bundleIdentifier ? nil : front)
    }

    /// While the user decides: how things stand at the spots as the question comes up, and again
    /// a moment later unless the user has answered by then, to know which spots change by
    /// themselves, such as a video playing. Nil once cancelled before the first look.
    func watchingSpots(_ spots: [CGPoint], answered: AnswerFlag,
                       stopped: @escaping () -> Bool) -> Task<SpotsAsked?, Never> {
        Task { @MainActor in
            guard !Task.isCancelled else { return nil }
            let first = await self.lookAtSpots(spots, stopped: stopped)
            let deadline = Date().addingTimeInterval(Self.secondLookAfter)
            while Date() < deadline {
                if answered.isSet || stopped() || Task.isCancelled { return SpotsAsked(first: first) }
                await snooze(0.02)
            }
            return SpotsAsked(first: first, second: await self.lookAtSpots(spots, stopped: stopped))
        }
    }

    /// How long after the question comes up the spots are looked at again.
    static let secondLookAfter = 0.3

    /// Whether the user could no longer be sure of what they allowed: at a spot, the screen
    /// looks different, another window is in front, or another app is.
    func spotsChanged(_ spots: [CGPoint], while asked: SpotsAsked, now: SpotsLook) -> Bool {
        let then = asked.second ?? asked.first
        if let before = then.front, let after = now.front, before != after { return true }
        if then.windows != now.windows { return true }
        guard let before = then.picture, let after = now.picture else { return false }
        let bounds = Displays.bounds(displayID)
        for spot in spots {
            let place = CGPoint(x: spot.x - bounds.minX, y: spot.y - bounds.minY)
            // A spot that changes by itself, such as a video playing, can't be judged by its look.
            if let first = asked.first.picture, let second = asked.second?.picture,
               SpotCheck.changed(first, second, at: place, on: bounds.size) { continue }
            if SpotCheck.changed(before, after, at: place, on: bounds.size) { return true }
        }
        return false
    }
}

/// Set once, when something has happened: here, once the user has answered.
@MainActor
final class AnswerFlag {
    private(set) var isSet = false
    func set() { isSet = true }
}
