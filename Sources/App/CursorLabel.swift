import AppKit
import QuartzCore

/// The picture of the label beside Claude's cursor: a small dark pill with a thin edge in the accent colour,
/// like the labels of the circles. Drawn once for each wording, and then only shown: moving it redraws nothing.
struct LabelPicture {
    let image: CGImage
    /// How big it is on the screen, in points.
    let size: CGSize

    /// At the Standard chat size. It follows the chat size chosen in Settings, as whoever finds the chat's
    /// text too small finds this too small as well.
    static let fontSize: CGFloat = 12
    static let padding = CGSize(width: 9, height: 4.5)
    static let radius: CGFloat = 9
    static let edge: CGFloat = 1.25

    private struct Key: Hashable {
        var words: String
        var accent: AccentColor
        var scale: CGFloat
        var pixels: CGFloat
    }

    @MainActor private static var known: [Key: LabelPicture] = [:]

    /// - Parameters:
    ///   - scale: of the chat size chosen in Settings.
    ///   - pixels: to a point, on the sharpest display.
    @MainActor
    static func of(_ words: String, accent: AccentColor, scale: CGFloat, pixels: CGFloat) -> LabelPicture? {
        let key = Key(words: words, accent: accent, scale: scale, pixels: pixels)
        if let picture = known[key] { return picture }
        guard let picture = make(words, accent: accent, scale: scale, pixels: pixels) else { return nil }
        if known.count >= 24 { known.removeAll() }
        known[key] = picture
        return picture
    }

    @MainActor private static var isWarm = false

    /// Has the font loaded, which takes a moment the first time: away from the main thread, so nothing waits for it.
    @MainActor
    static func warmUp() {
        guard !isWarm else { return }
        isWarm = true
        Task.detached(priority: .userInitiated) { _ = make("Clicking…", accent: .standard, scale: 1, pixels: 2) }
    }

    private static func make(_ words: String, accent: AccentColor, scale: CGFloat, pixels: CGFloat) -> LabelPicture? {
        let base = NSFont.systemFont(ofSize: fontSize * scale, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize * scale) } ?? base
        let line = NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: NSColor.white])
        let text = line.size()
        let size = CGSize(width: ceil(text.width + 2 * padding.width * scale), height: ceil(text.height + 2 * padding.height * scale))
        guard size.width < 2000, size.height < 200, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int((size.width * pixels).rounded(.up)), height: Int((size.height * pixels).rounded(.up)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: pixels, y: pixels)
        let radius = min(Self.radius * scale, size.height / 2), edge = Self.edge * scale
        let pill = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(pill)
        context.setFillColor(CGColor(gray: 0, alpha: 0.82))
        context.fillPath()

        // The edge lies inside, in the accent's two shades from the top left to the bottom right, as everywhere.
        let start = accent.startRGB, end = accent.endRGB
        let inner = CGPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: edge / 2, dy: edge / 2),
                           cornerWidth: radius - edge / 2, cornerHeight: radius - edge / 2, transform: nil)
        if let gradient = CGGradient(colorsSpace: space, colors: [
            CGColor(srgbRed: start.red, green: start.green, blue: start.blue, alpha: 1),
            CGColor(srgbRed: end.red, green: end.green, blue: end.blue, alpha: 1),
        ] as CFArray, locations: [0, 1]) {
            context.saveGState()
            context.addPath(inner.copy(strokingWithWidth: edge, lineCap: .round, lineJoin: .round, miterLimit: 10))
            context.clip()
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
            context.restoreGState()
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        line.draw(at: CGPoint(x: padding.width * scale, y: padding.height * scale))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { LabelPicture(image: $0, size: size) }
    }
}

/// The label beside Claude's cursor, as a layer of its own. It goes where the cursor goes, in the same time
/// and in the same way, and comes and goes with it.
@MainActor
final class CursorLabel {
    let layer = CALayer()
    private(set) var picture: LabelPicture?
    /// Its top-left corner and size once it is there, measured from the top left of the display.
    private(set) var frame = CGRect.zero
    /// How high the view it is in is: layers count from the bottom.
    var viewHeight: CGFloat = 0
    var pixels: CGFloat = 2

    private enum Keys {
        static let move = "move", fade = "fade"
        /// Core Animation keeps every transition under this one, whatever it is given.
        static let change = kCATransition
    }

    init() {
        layer.opacity = 0
        layer.contentsGravity = .resize
        layer.anchorPoint = CGPoint(x: 0, y: 1)    // its top-left corner
    }

    var isShown: Bool { layer.opacity > 0 && picture != nil }

    /// On a whole pixel, so that its words are sharp.
    private func place(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: (origin.x * pixels).rounded() / pixels, y: ((viewHeight - origin.y) * pixels).rounded() / pixels)
    }

    private func start(_ animation: CAAnimation, _ key: String) {
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.add(animation, forKey: key)
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Shows other words, or none. They fade into each other where it is seen, unless `atOnce`.
    func show(_ new: LabelPicture?, atOnce: Bool) {
        guard new?.image !== picture?.image else { return }
        let wasSeen = isShown
        picture = new
        withoutAnimation {
            layer.contents = new?.image
            layer.bounds = CGRect(origin: .zero, size: new?.size ?? .zero)
            layer.removeAnimation(forKey: Keys.change)
            guard wasSeen, new != nil, !atOnce else { return }
            let change = CATransition()
            change.type = .fade
            change.duration = 0.12
            layer.add(change, forKey: Keys.change)
        }
    }

    /// Where its corner is at this moment, on its way or not.
    var now: CGPoint {
        layer.animation(forKey: Keys.move) != nil ? layer.presentation()?.position ?? layer.position : layer.position
    }

    /// Goes to `frame`, in the time the cursor takes: from where it is now, or, where it first comes into
    /// view, from `origin`. With no time for it, it is there at once.
    func go(to frame: CGRect, from origin: CGPoint? = nil, seconds: Double, timing: CAMediaTimingFunction) {
        withoutAnimation {
            let from = origin.map(place) ?? now
            self.frame = frame
            layer.position = place(frame.origin)
            layer.removeAnimation(forKey: Keys.move)
            guard seconds > 0, picture != nil else { return }
            let glide = CABasicAnimation(keyPath: "position")
            glide.fromValue = NSValue(point: from)
            glide.toValue = NSValue(point: layer.position)
            glide.duration = seconds
            glide.timingFunction = timing
            start(glide, Keys.move)
        }
    }

    /// Travels along with a drag: a rest where it begins, then on to where it ends.
    func travel(to end: CGRect, _ way: CursorGlide.Steps) {
        withoutAnimation {
            let now = self.now, beginning = layer.position
            frame = end
            layer.position = place(end.origin)
            let travel = CAKeyframeAnimation(keyPath: "position")
            travel.values = [now, beginning, beginning, layer.position].map { NSValue(point: $0) }
            travel.keyTimes = way.times.map { NSNumber(value: $0) }
            travel.duration = way.seconds
            start(travel, Keys.move)
        }
    }

    /// Comes and goes with the cursor.
    func fade(from: Float, to: Float, seconds: Double) {
        withoutAnimation {
            layer.opacity = to
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = to
            fade.duration = seconds
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            start(fade, Keys.fade)
        }
    }

    /// Nothing of it is left.
    func clear() {
        withoutAnimation {
            layer.removeAllAnimations()
            layer.opacity = 0
        }
    }

    /// The view has another size.
    func layOut() {
        withoutAnimation { layer.position = place(frame.origin) }
    }

    /// For the self-test: the animations running now.
    var runningAnimations: Set<String> { Set(layer.animationKeys() ?? []) }
}
