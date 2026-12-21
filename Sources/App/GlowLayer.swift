import AppKit
import QuartzCore
import SwiftUI

/// The glow around the edge of the screen while Claude works, in the style chosen in Settings.
///
/// Core Animation draws it, and moves it outside the app, so the app does no work for it
/// from one frame to the next: no redrawing, and no timer.
struct ControlGlow: NSViewRepresentable {
    var isOn: Bool
    var style: GlowStyle
    var accent: AccentColor
    var reducesMotion: Bool

    func makeNSView(context: Context) -> GlowLayerView { GlowLayerView(frame: .zero) }

    func updateNSView(_ view: GlowLayerView, context: Context) {
        view.update(isOn: isOn, style: style, accent: accent, reducesMotion: reducesMotion)
    }
}

final class GlowLayerView: NSView {
    private(set) var isOn = false
    private(set) var style = GlowStyle.standard
    private(set) var accent = AccentColor.standard
    private(set) var reducesMotion = false
    var look: GlowLook { style.look(reducesMotion: reducesMotion) }

    /// Fades in and out as a whole.
    private let container = CALayer()
    // In the accent colour: a glow painted once into a picture, and a line made of one strip per edge.
    private let glowLayer = CALayer()
    private let lineLayer = CALayer()
    private let strips = (0..<4).map { _ in CAGradientLayer() }
    // In the colours of the rainbow, which turn behind a mask of the glow and the line.
    private let rainbowLayer = CALayer()
    private let rainbowColors = CAGradientLayer()
    private let rainbowMask = CALayer()
    private let rainbowGlow = CALayer()
    private let rainbowLine = CAShapeLayer()
    /// Goes up with every fade, so a fade-out that has been overtaken leaves things alone.
    private var fadeSerial = 0

    /// How long it takes to fade in or out.
    static let fadeSeconds = 0.35

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()    // its layers are its own: nothing here is drawn by AppKit
        wantsLayer = true
        layer?.addSublayer(container)
        container.opacity = 0
        container.addSublayer(glowLayer)
        container.addSublayer(lineLayer)
        strips.forEach { lineLayer.addSublayer($0) }
        container.addSublayer(rainbowLayer)
        rainbowLayer.addSublayer(rainbowColors)
        rainbowLayer.mask = rainbowMask
        rainbowMask.addSublayer(rainbowGlow)
        rainbowMask.addSublayer(rainbowLine)

        glowLayer.contentsGravity = .resize
        rainbowGlow.contentsGravity = .resize
        rainbowColors.type = .conic
        rainbowColors.startPoint = CGPoint(x: 0.5, y: 0.5)
        rainbowColors.endPoint = CGPoint(x: 0.5, y: 0)
        rainbowColors.colors = GlowLook.rainbow.map { CGColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
        rainbowLine.fillColor = nil
        rainbowLine.strokeColor = CGColor(gray: 1, alpha: 1)
        for strip in strips {
            strip.startPoint = .zero
        }
        apply()
    }

    required init?(coder: NSCoder) { nil }

    /// Laid out like the rest of the interface, from the top left.
    override var isFlipped: Bool { true }

    /// Never in the way of a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        apply()
    }

    func update(isOn: Bool, style: GlowStyle, accent: AccentColor, reducesMotion: Bool) {
        let looksDifferent = style != self.style || accent != self.accent || reducesMotion != self.reducesMotion
        let switched = isOn != self.isOn
        self.style = style
        self.accent = accent
        self.reducesMotion = reducesMotion
        self.isOn = isOn
        if looksDifferent { apply() }
        if switched {
            fade(in: isOn)
        } else if looksDifferent, isOn {
            startMoving()
        }
    }

    // MARK: What it looks like

    /// Sizes, colours and opacities, without any animation.
    private func apply() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let look = self.look
        let size = bounds.size
        let frame = CGRect(origin: .zero, size: size)
        container.frame = frame
        lineLayer.frame = frame
        glowLayer.frame = frame
        rainbowLayer.frame = frame
        rainbowMask.frame = frame
        rainbowGlow.frame = frame
        rainbowLine.frame = frame

        let hasGlow = look.depth > 0 && look.glowOpacity > 0
        glowLayer.isHidden = look.isRainbow || !hasGlow
        lineLayer.isHidden = look.isRainbow
        rainbowLayer.isHidden = !look.isRainbow

        if look.isRainbow {
            rainbowGlow.isHidden = !hasGlow
            rainbowGlow.contents = hasGlow ? GlowImage.mask(for: size, depth: look.depth) : nil
            rainbowGlow.opacity = Float(look.glowOpacity)
            let width = CGFloat(look.lineWidth)
            rainbowLine.lineWidth = width
            rainbowLine.path = size.width > width && size.height > width
                ? CGPath(rect: frame.insetBy(dx: width / 2, dy: width / 2), transform: nil) : nil
            rainbowLine.opacity = Float(look.lineOpacity)
            // Big enough to cover the screen however far it has turned.
            let side = ceil(hypot(size.width, size.height))
            rainbowColors.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            rainbowColors.position = CGPoint(x: size.width / 2, y: size.height / 2)
        } else {
            glowLayer.contents = hasGlow ? GlowImage.image(for: size, accent: accent, depth: look.depth) : nil
            glowLayer.opacity = Float(look.glowOpacity)
            lineLayer.opacity = Float(look.lineOpacity)
            layOutStrips(width: CGFloat(look.lineWidth), in: size)
        }
    }

    /// The line along the edge, one strip per side, in the colours of the accent's gradient,
    /// which runs from the top left to the bottom right as everywhere else.
    private func layOutStrips(width: CGFloat, in size: CGSize) {
        let side = max(size.height - 2 * width, 0)
        let frames = [
            CGRect(x: 0, y: 0, width: size.width, height: width),                          // top
            CGRect(x: 0, y: size.height - width, width: size.width, height: width),        // bottom
            CGRect(x: 0, y: width, width: width, height: side),                            // left
            CGRect(x: size.width - width, y: width, width: width, height: side),           // right
        ]
        // Where along the gradient each strip starts and ends.
        let spans: [(from: Double, to: Double, across: Bool)] = [(0, 0.5, true), (0.5, 1, true), (0, 0.5, false), (0.5, 1, false)]
        for (index, strip) in strips.enumerated() {
            strip.frame = frames[index]
            let span = spans[index]
            strip.colors = [color(at: span.from), color(at: span.to)]
            strip.endPoint = span.across ? CGPoint(x: 1, y: 0) : CGPoint(x: 0, y: 1)
        }
    }

    private func color(at mix: Double) -> CGColor {
        let start = accent.startRGB, end = accent.endRGB
        return CGColor(srgbRed: start.red + (end.red - start.red) * mix, green: start.green + (end.green - start.green) * mix,
                       blue: start.blue + (end.blue - start.blue) * mix, alpha: 1)
    }

    // MARK: Moving

    private func fade(in comesIn: Bool) {
        fadeSerial += 1
        let serial = fadeSerial
        if comesIn { startMoving() }
        let from = container.presentation()?.opacity ?? container.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.opacity = comesIn ? 1 : 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = container.opacity
        fade.duration = Self.fadeSeconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        container.add(fade, forKey: "fade")
        CATransaction.commit()
        guard !comesIn else { return }
        Task { [weak self] in
            await snooze(Self.fadeSeconds + 0.05)
            guard let self, self.fadeSerial == serial, !self.isOn else { return }
            self.stopMoving()
        }
    }

    /// The breathing and turning of the chosen style, if it has any.
    private func startMoving() {
        stopMoving()
        let look = self.look
        if let breath = look.glowBreath { (look.isRainbow ? rainbowGlow : glowLayer).add(Self.breathing(breath), forKey: "breath") }
        if let breath = look.lineBreath { (look.isRainbow ? rainbowLine : lineLayer).add(Self.breathing(breath), forKey: "breath") }
        if let seconds = look.turnSeconds {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 2 * Double.pi
            turn.duration = seconds
            turn.repeatCount = .infinity
            turn.timingFunction = CAMediaTimingFunction(name: .linear)
            turn.preferredFrameRateRange = Self.frameRates(upTo: GlowLook.turnFramesPerSecond)
            rainbowColors.add(turn, forKey: "turn")
        }
    }

    private func stopMoving() {
        for layer in [glowLayer, lineLayer, rainbowGlow, rainbowLine] { layer.removeAnimation(forKey: "breath") }
        rainbowColors.removeAnimation(forKey: "turn")
    }

    private static func breathing(_ breath: GlowLook.Breath) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = breath.low
        animation.toValue = breath.high
        animation.duration = breath.seconds / 2
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.preferredFrameRateRange = Self.frameRates(upTo: GlowLook.breathFramesPerSecond)
        return animation
    }

    /// As often as `most` frames a second, and fewer if the screen is busy.
    private static func frameRates(upTo most: Double) -> CAFrameRateRange {
        CAFrameRateRange(minimum: Float(most / 2), maximum: Float(most), preferred: Float(most))
    }

    // MARK: For the self-test

    /// The animations running now, by name: "breath", "turn" and "fade".
    var runningAnimations: Set<String> {
        let layers: [CALayer] = [container, glowLayer, lineLayer, rainbowGlow, rainbowLine, rainbowColors]
        return Set(layers.flatMap { $0.animationKeys() ?? [] })
    }

    /// The most frames a second each breathing or turning part asks for: 0 for one that asks
    /// for none, which leaves it to the screen, as often as 120 a second.
    var frameRates: [(name: String, most: Float)] {
        let layers: [CALayer] = [glowLayer, lineLayer, rainbowGlow, rainbowLine, rainbowColors]
        return layers.flatMap { layer in
            (layer.animationKeys() ?? []).map { ($0, layer.animation(forKey: $0)?.preferredFrameRateRange.maximum ?? 0) }
        }
    }

    /// What shows, once any fade is over: the glow's opacity, and the line's.
    var shownOpacities: (container: Float, glow: Float, line: Float) {
        let look = self.look
        if look.isRainbow {
            return (container.opacity, rainbowGlow.isHidden ? 0 : rainbowGlow.opacity, rainbowLine.opacity)
        }
        return (container.opacity, glowLayer.isHidden ? 0 : glowLayer.opacity, lineLayer.isHidden ? 0 : lineLayer.opacity)
    }
}
