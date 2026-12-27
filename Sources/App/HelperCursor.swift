import AppKit

// The cursors of those at work in the background while there are helpers: each in the window of its own app, in its own
// colour. As with Claude's cursor, nothing ever waits for them.

/// A place in a window that something is done at. All in points from the top-left corner of the main display.
struct HelperSpot: Equatable {
    /// Where a selection begins, if it is one.
    var from: CGPoint?
    var to: CGPoint
    /// The whole window, where it is now.
    var window: CGRect
    /// How many clicks. 0: it isn't one.
    var presses = 0
}

/// Shows where each of them is at work. A `worker` is 0 for the lead, or else a helper's id. None of these waits for anything,
/// and each is harmless for a worker that hasn't begun or has left.
@MainActor
protocol HelperCursors: AnyObject {
    /// It is in its app now. Nothing shows before the first `point`. Begun once more, it has left the app before.
    /// `seat`: nil for the lead, whose cursor has the accent colour. `label`: what is said beside it until the first `say`.
    /// Empty: nothing.
    func begin(_ worker: Int, seat: Int?, label: String, app: pid_t)
    func say(_ worker: Int, _ words: String)
    func point(_ worker: Int, at spot: HelperSpot)
    func leave(_ worker: Int)
    func leaveAll()
}

/// Shows them only where they are in nobody's way: over the window they work in, and only while that can be seen there. As soon as
/// anything else lies over it, it has moved, or the user is in that app, the cursor is gone. It is back the next time it is used.
@MainActor
final class HelperCursorController: HelperCursors {
    /// The lead's colour. Those of the helpers go by it, so that no two are alike.
    var accent = AccentColor.standard {
        didSet { if accent != oldValue { all.forEach { $0.cursor.accent = color(of: $0) } } }
    }
    /// The same two as for Claude's own cursor.
    var showsLabel = true {
        didSet { if showsLabel != oldValue { all.forEach(refreshLabel) } }
    }
    var labelScale: CGFloat = 1 {
        didSet { if labelScale != oldValue { all.forEach(refreshLabel) } }
    }
    /// The workers whose cursor can be seen at this moment.
    var showing: Set<Int> { Set(workers.filter { $0.value.cursor.isShowing }.keys) }

    /// The app the user is in. The self-test never looks at the real one.
    var usersApp: () -> pid_t? = { SafeMode.isOn ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// One of those at work, with a cursor of its own and the window that is drawn in.
    @MainActor
    private final class Worker {
        let seat: Int?
        let app: pid_t
        let cursor = ClaudeCursor()
        /// Lies over the app's window, a little larger, for what the arrow and its glow need at the edges.
        var glass: HelperCursorWindow?
        /// Where the app's window was when it was last pointed at.
        var place = CGRect.null
        /// Its number, once it has been met there.
        var number: CGWindowID?
        /// Goes up with every `point`, so that a selection that has been overtaken doesn't let go for the next one.
        var serial = 0

        init(seat: Int?, app: pid_t) {
            self.seat = seat
            self.app = app
        }

        /// The corner the cursor's view counts from.
        var origin: CGPoint { HelperCursorController.area(over: place).origin }
    }

    private var workers: [Int: Worker] = [:]
    /// Have left, and are fading away.
    private var leaving: [Worker] = []
    private var all: [Worker] { Array(workers.values) + leaving }
    private var watch: Task<Void, Never>?

    /// How far the cursor's window reaches beyond the app's.
    static let margin: CGFloat = 24
    /// How long a selection takes to be shown. It has been made by then.
    private static let dragSeconds = 0.25
    private static let secondsBetweenLooks = 0.1

    init() {}

    private func color(of worker: Worker) -> AccentColor { worker.seat.map { accent.helper(seat: $0) } ?? accent }

    // MARK: What they do

    func begin(_ worker: Int, seat: Int?, label: String, app: pid_t) {
        leave(worker)
        let new = Worker(seat: seat, app: app)
        new.cursor.accent = color(of: new)
        refreshLabel(new)
        new.cursor.onScreenChanged = { [weak self, weak new] in
            guard let new, !new.cursor.isOnScreen else { return }
            new.glass?.orderOut(nil)
            self?.leaving.removeAll { $0 === new }
        }
        new.cursor.begin()
        workers[worker] = new
        if !label.isEmpty { new.cursor.say(label) }
    }

    func say(_ worker: Int, _ words: String) {
        guard let worker = workers[worker] else { return }
        worker.cursor.reducesMotion = reducesMotion()
        worker.cursor.showsLabel = showsLabel    // also where the words before had no room
        worker.cursor.say(words)    // may bring it back to where it was
        showIfInSight(worker)
    }

    func point(_ worker: Int, at spot: HelperSpot) {
        guard let worker = workers[worker] else { return }
        let cursor = worker.cursor
        cursor.reducesMotion = reducesMotion()
        cursor.showsLabel = showsLabel
        worker.serial += 1
        worker.number = nil
        if worker.place != spot.window {
            cursor.leaveAtOnce()
            worker.place = spot.window
        }
        lay(worker, for: spot.to)
        let origin = worker.origin
        func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }

        guard let from = spot.from, !cursor.reducesMotion else { return go(worker, to: local(spot.to), presses: spot.presses) }
        cursor.go(to: local(from))
        // It may be that only the end of it is in sight.
        guard showIfInSight(worker) else { return go(worker, to: local(spot.to)) }
        cursor.drag(to: local(spot.to), after: 0, lasting: Self.dragSeconds)
        guard showIfInSight(worker) else { return }
        let serial = worker.serial
        Task { [weak worker] in
            await snooze(cursor.timeToArrival)
            guard let worker, worker.serial == serial else { return }
            cursor.letGo(at: cursor.view.tip)
        }
    }

    private func go(_ worker: Worker, to spot: CGPoint, presses: Int = 0) {
        worker.cursor.go(to: spot)
        if showIfInSight(worker), presses > 0 { worker.cursor.press(times: presses) }
    }

    func leave(_ worker: Int) {
        guard let worker = workers.removeValue(forKey: worker) else { return }
        worker.serial += 1
        worker.cursor.leave()
        if worker.cursor.isOnScreen { leaving.append(worker) }
    }

    func leaveAll() {
        Array(workers.keys).forEach(leave)
    }

    /// The label as the user has it in Settings.
    private func refreshLabel(_ worker: Worker) {
        worker.cursor.labelScale = labelScale
        worker.cursor.showsLabel = showsLabel
        showIfInSight(worker)
    }

    // MARK: Where they show

    private static func area(over place: CGRect) -> CGRect { place.insetBy(dx: -margin, dy: -margin).integral }

    /// Has its window lie over the app's, there or not yet to be seen.
    private func lay(_ worker: Worker, for spot: CGPoint) {
        let area = Self.area(over: worker.place), frame = Displays.appKitRect(fromGlobal: area)
        let glass = worker.glass ?? HelperCursorWindow(contentRect: frame)
        if worker.glass == nil {
            worker.cursor.view.frame = NSRect(origin: .zero, size: frame.size)
            glass.contentView = worker.cursor.view
            worker.glass = glass
        } else if glass.frame != frame {
            glass.setFrame(frame, display: false)
        }
        // What is said beside it stays over the app's window, and on the display it is on.
        let display = Displays.all().map(Displays.bounds).first { $0.contains(spot) }
        let room = display.map(worker.place.intersection) ?? worker.place
        worker.cursor.view.labelRoom = room.offsetBy(dx: -area.minX, dy: -area.minY)
    }

    /// Shows what the cursor has just been told to, or takes it away before any of it has been seen.
    @discardableResult
    private func showIfInSight(_ worker: Worker) -> Bool {
        guard worker.cursor.isOnScreen else { return false }
        // In a very small window there may be room for the arrow alone.
        let view = worker.cursor.view
        if view.label.picture != nil, let room = view.labelRoom, !room.contains(view.label.frame) { worker.cursor.showsLabel = false }
        guard isInSight(worker) else {
            worker.cursor.leaveAtOnce()
            return false
        }
        if worker.glass?.isVisible == false { worker.glass?.orderFrontRegardless() }
        keepLooking()
        return true
    }

    /// Whether the window it works in is what is to be seen under its tip and under the corners of what is said beside it.
    private func isInSight(_ worker: Worker) -> Bool {
        guard usersApp() != worker.app else { return false }
        let view = worker.cursor.view, origin = worker.origin
        var spots = [view.tip]
        if view.label.picture != nil {
            let label = view.label.frame.insetBy(dx: 1, dy: 1)
            spots += [CGPoint(x: label.minX, y: label.minY), CGPoint(x: label.maxX, y: label.minY),
                      CGPoint(x: label.minX, y: label.maxY), CGPoint(x: label.maxX, y: label.maxY)]
        }
        let lookup = AppLookup.current
        return spots.allSatisfy { spot in
            guard let met = lookup.windows(at: CGPoint(x: spot.x + origin.x, y: spot.y + origin.y)).first, met.processID == worker.app else { return false }
            let isWhereItWas = Self.isAlike(met.frame, worker.place)
            if let number = worker.number, met.windowID == number { return isWhereItWas }
            // Not the window itself: a sheet or the like, if it lies within it.
            guard isWhereItWas else { return worker.place.insetBy(dx: -2, dy: -2).contains(met.frame) }
            guard worker.number == nil else { return false }    // another one in the very same place
            worker.number = met.windowID
            return true
        }
    }

    /// Accessibility and the window server can be a little apart.
    private static func isAlike(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.maxX - b.maxX) <= 2 && abs(a.maxY - b.maxY) <= 2
    }

    /// Looks again and again while there is one to be seen.
    private func keepLooking() {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while true {
                await snooze(Self.secondsBetweenLooks)
                guard let self else { return }
                for worker in self.all where worker.cursor.isOnScreen && !self.isInSight(worker) { worker.cursor.leaveAtOnce() }
                guard self.all.contains(where: \.cursor.isOnScreen) else {
                    self.watch = nil
                    return
                }
            }
        }
    }

    // MARK: For the self-test

    func cursorForTesting(_ worker: Int) -> ClaudeCursor? { workers[worker]?.cursor }
    func windowForTesting(_ worker: Int) -> NSWindow? { workers[worker]?.glass }
    /// Whether it still looks whether they are in sight.
    var isLooking: Bool { watch != nil }
}

/// A clear window that lets every click through, for one cursor. It is above the apps' windows and below the menus and the Dock.
/// Unlike the window Claude's own cursor is drawn in, it is in one Space only: that of the app's window.
private final class HelperCursorWindow: NSWindow {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.transient, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// It goes along with a window that reaches beyond the display.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
