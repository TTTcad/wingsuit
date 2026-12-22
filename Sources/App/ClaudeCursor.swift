import AppKit
import QuartzCore

/// Claude's own cursor: an arrow like the Mac's, in the accent colour, that shows where Claude
/// clicks, drags, scrolls and points. The user's own pointer stays theirs (PointerLending.swift).
///
/// It only shows what is done anyway: no click ever waits for it. It is there only while it is in
/// use, and goes when the request ends or is stopped, when Claude asks the user something, when
/// its display goes away, and when Claude hasn't pointed at anything for a few seconds.
@MainActor
final class ClaudeCursor {
    let view = ClaudeCursorView(frame: .zero)

    /// It shows, or is coming into view.
    private(set) var isShowing = false
    /// It has gone, but for a last moment in which it fades away.
    private(set) var isFading = false
    /// Whether there is anything of it to see.
    var isOnScreen: Bool { isShowing || isFading }
    /// Called as it comes on screen, before anything is drawn, and once it has gone altogether:
    /// the window it is drawn in comes and goes with it.
    var onScreenChanged: () -> Void = {}

    var accent = AccentColor.standard {
        didSet {
            // In its new colour at once if it shows, and otherwise the next time it does.
            if accent != oldValue, isOnScreen { prepare() }
        }
    }
    /// With Reduce Motion on, it appears at each spot rather than glide there, and doesn't press.
    var reducesMotion = false

    /// The one clock it has: until it goes by itself, or has faded away.
    private var clock: Task<Void, Never>?
    /// Goes up whenever the clock is set anew, so one that has been overtaken does nothing.
    private var serial = 0
    /// When it gets to where it is going, and when it goes unless it is used again, on Core Animation's clock.
    private var arrivesAt = 0.0
    private var goesAt = 0.0

    /// Has its picture ready, so that the first click of a request doesn't have to wait for it.
    func prepare() {
        let sharpest = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        view.picture = CursorPicture.of(accent, scale: max(sharpest, 2))
    }

    // MARK: What it shows

    /// Goes to a spot, measured from the top-left corner of the display. Coming into view, it
    /// appears nearby and glides the last bit. `limit`: the longest it may take, for something
    /// that starts there.
    func go(to spot: CGPoint, within limit: Double = CursorGlide.slowest) {
        let wasOnScreen = isOnScreen, wasShowing = isShowing
        isShowing = true
        isFading = false
        prepare()
        view.letGo()    // still pressed only if a drag was stopped
        if !wasOnScreen { onScreenChanged() }

        let from = wasOnScreen ? view.tipNow : CursorGlide.entry(for: spot, on: view.bounds.size)
        let way = CursorGlide.seconds(from: from, to: spot)
        if reducesMotion {
            view.move(to: spot, from: nil, seconds: 0)
            // It just fades in there, unless that is where it was.
            if !wasShowing || way > 0 { view.appear(from: 0) }
            arrivesAt = 0
        } else {
            let seconds = min(way, limit)
            view.move(to: spot, from: from, seconds: seconds)
            if !wasShowing { view.appear(from: wasOnScreen ? view.opacityNow : 0) }
            arrivesAt = CACurrentMediaTime() + seconds
        }
        stay()
    }

    /// How long until it is where it is going, in seconds.
    var timeToArrival: Double { max(arrivesAt - CACurrentMediaTime(), 0) }

    /// Presses, once for each click, as soon as it is there.
    func press(times: Int = 1) {
        guard isShowing else { return }
        if !reducesMotion { view.press(CursorGlide.press(times: times), after: timeToArrival) }
        stay()
    }

    /// The button is down for a drag: it stays pressed, and travels along to where the drag ends,
    /// setting out after `hold` seconds, as the drag does.
    func drag(to end: CGPoint, after hold: Double, lasting travel: Double) {
        guard isShowing, !reducesMotion else { return }
        let way = CursorGlide.drag(glideLeft: timeToArrival, hold: hold, travel: travel)
        view.drag(to: end, way)
        arrivesAt = CACurrentMediaTime() + way.seconds
        stay()
    }

    /// The button has been let go, at `spot`: where the drag was to end, or, had it been
    /// stopped, back where it began.
    func letGo(at spot: CGPoint) {
        guard isShowing else { return }
        view.letGo()
        if view.tip != spot { go(to: spot) }
        stay()
    }

    // MARK: How long it stays

    /// It has just been used: it stays for a while, unless it is told to go.
    func stay(_ seconds: Double = CursorGlide.staysFor) {
        guard isShowing else { return }
        goesAt = CACurrentMediaTime() + seconds
        setClock(seconds) { $0.leave() }
    }

    /// How much longer it stays unless it is used again, in seconds. For the self-test.
    var timeLeft: Double { isShowing ? max(goesAt - CACurrentMediaTime(), 0) : 0 }

    /// Fades away. Does nothing if it isn't there.
    func leave() {
        guard isShowing else { return }
        isShowing = false
        isFading = true
        view.disappear()
        setClock(CursorGlide.fadeOut + 0.05) { $0.leaveAtOnce() }
    }

    /// Gone this instant, as when the display it is on has gone or changed.
    func leaveAtOnce() {
        guard isOnScreen else { return }
        isShowing = false
        isFading = false
        serial += 1
        clock?.cancel()
        clock = nil
        view.clear()
        onScreenChanged()
    }

    private func setClock(_ seconds: Double, _ then: @escaping (ClaudeCursor) -> Void) {
        serial += 1
        clock?.cancel()
        let current = serial
        clock = Task { @MainActor [weak self] in
            await snooze(seconds)
            guard let self, self.serial == current else { return }
            then(self)
        }
    }
}

/// Draws the cursor as a layer of its own, above everything else in the overlay. Core Animation
/// moves it outside the app, so it glides smoothly whatever the app is busy with, and nothing is
/// redrawn on the way.
final class ClaudeCursorView: NSView {
    private let arrow = CALayer()
    /// Where the tip of the arrow is once it is there, in points from the view's top-left corner.
    private(set) var tip = CGPoint.zero

    var picture: CursorPicture? {
        didSet { if picture?.image !== oldValue?.image { showPicture() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()    // its layers are its own: nothing here is drawn by AppKit
        wantsLayer = true
        arrow.opacity = 0
        arrow.contentsGravity = .resize
        layer?.addSublayer(arrow)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    /// Never in the way of a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        withoutAnimation { arrow.position = place(tip) }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Starts an animation now, or in `wait` seconds. It says so itself, rather than begin once
    /// the screen is next put together: so it is over in time, and `tipNow` is right, also while the app is busy.
    private func start(_ animation: CAAnimation, _ key: String, after wait: Double = 0) {
        animation.beginTime = arrow.convertTime(CACurrentMediaTime(), from: nil) + wait
        arrow.add(animation, forKey: key)
    }

    /// The layer turns, grows and is placed around the tip of the arrow, which is always right at the spot.
    private func showPicture() {
        withoutAnimation {
            guard let picture else { return arrow.contents = nil }
            arrow.contents = picture.image
            arrow.bounds = CGRect(origin: .zero, size: picture.size)
            arrow.anchorPoint = CGPoint(x: picture.hotSpot.x / picture.size.width, y: 1 - picture.hotSpot.y / picture.size.height)
            arrow.position = place(tip)
        }
    }

    /// A spot from the top left, in the layer, which counts from the bottom. On a whole pixel, so the arrow is sharp.
    private func place(_ spot: CGPoint) -> CGPoint {
        let scale = window?.backingScaleFactor ?? 2
        return CGPoint(x: (spot.x * scale).rounded() / scale, y: ((bounds.height - spot.y) * scale).rounded() / scale)
    }

    /// Where the tip is at this moment, on its way or not.
    var tipNow: CGPoint {
        guard arrow.animation(forKey: Keys.move) != nil, let now = arrow.presentation()?.position else { return tip }
        return CGPoint(x: now.x, y: bounds.height - now.y)
    }

    /// How much of it shows at this moment, from 0 to 1.
    var opacityNow: Float {
        arrow.animation(forKey: Keys.fade) != nil ? arrow.presentation()?.opacity ?? arrow.opacity : arrow.opacity
    }

    private enum Keys {
        static let move = "move", fade = "fade", press = "press"
    }

    /// Glides to a spot, slowing down towards the end; with no `start`, or no time for it, it is there at once.
    func move(to spot: CGPoint, from start: CGPoint?, seconds: Double) {
        withoutAnimation {
            tip = spot
            arrow.position = place(spot)
            arrow.removeAnimation(forKey: Keys.move)
            guard let start, seconds > 0 else { return }
            let glide = CABasicAnimation(keyPath: "position")
            glide.fromValue = NSValue(point: place(start))
            glide.toValue = NSValue(point: arrow.position)
            glide.duration = seconds
            glide.timingFunction = Self.slowingDown
            self.start(glide, Keys.move)
        }
    }

    private static let slowingDown = CAMediaTimingFunction(controlPoints: 0.2, 0.75, 0.3, 1)

    /// Comes into view.
    func appear(from opacity: Float) {
        fade(from: opacity, to: 1, seconds: CursorGlide.fadeIn)
    }

    /// Fades away, from however much of it shows.
    func disappear() {
        fade(from: opacityNow, to: 0, seconds: CursorGlide.fadeOut)
    }

    /// The layer itself is as it will be from the start, and only the way there is animated: whatever
    /// becomes of the app meanwhile, a cursor that has been told to go is gone.
    private func fade(from: Float, to: Float, seconds: Double) {
        withoutAnimation {
            arrow.opacity = to
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = to
            fade.duration = seconds
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            start(fade, Keys.fade)
        }
    }

    /// Presses and comes back up, once it has got where it is going in `wait` seconds.
    func press(_ steps: CursorGlide.Steps, after wait: Double) {
        withoutAnimation {
            let press = CAKeyframeAnimation(keyPath: "transform.scale")
            press.values = steps.values
            press.keyTimes = steps.times.map { NSNumber(value: $0) }
            press.duration = steps.seconds
            arrow.transform = CATransform3DIdentity
            start(press, Keys.press, after: wait)
        }
    }

    /// Stays pressed, and travels to where the drag ends.
    func drag(to end: CGPoint, _ way: CursorGlide.Steps) {
        withoutAnimation {
            let now = place(tipNow), beginning = place(tip)
            tip = end
            arrow.position = place(end)
            let travel = CAKeyframeAnimation(keyPath: "position")
            // From where it is now to where the drag begins, a moment's rest there, then along with the drag.
            travel.values = [now, beginning, beginning, arrow.position].map { NSValue(point: $0) }
            travel.keyTimes = way.times.map { NSNumber(value: $0) }
            travel.duration = way.seconds
            start(travel, Keys.move)

            arrow.transform = CATransform3DMakeScale(CursorGlide.pressedScale, CursorGlide.pressedScale, 1)
            let press = CABasicAnimation(keyPath: "transform.scale")
            press.fromValue = 1
            press.duration = max(way.times[2] * way.seconds, 0.01)
            start(press, Keys.press)
        }
    }

    /// Comes back up after a drag.
    func letGo() {
        guard !CATransform3DIsIdentity(arrow.transform) else { return }
        withoutAnimation {
            arrow.transform = CATransform3DIdentity
            let release = CABasicAnimation(keyPath: "transform.scale")
            release.fromValue = CursorGlide.pressedScale
            release.duration = CursorGlide.pressSeconds / 2
            start(release, Keys.press)
        }
    }

    /// Nothing of it is left.
    func clear() {
        withoutAnimation {
            arrow.removeAllAnimations()
            arrow.opacity = 0
            arrow.transform = CATransform3DIdentity
        }
    }

    // MARK: For the self-test

    /// The animations running now, by name: "move", "fade" and "press".
    var runningAnimations: Set<String> { Set(arrow.animationKeys() ?? []) }

    /// How much of it shows, once any fade is over.
    var shownOpacity: Float { arrow.opacity }

    /// Whether it is as big as the Mac's arrow, once any press is over.
    var isPressed: Bool { !CATransform3DIsIdentity(arrow.transform) }

    /// The tip's place on the screen, in global points, worked out through every layer and view it is in.
    var tipOnScreen: CGPoint? {
        guard let window, let layer else { return nil }
        let inView = convertFromLayer(layer.convert(arrow.position, from: arrow.superlayer))
        return Displays.globalPoint(fromAppKit: window.convertPoint(toScreen: convert(inView, to: nil)))
    }
}
