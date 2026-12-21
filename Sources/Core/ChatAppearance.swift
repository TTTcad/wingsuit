import Foundation

// How the chat and the glow around the screen look, as chosen in Settings.

/// How big the chat and everything in it are drawn. Standard is the chat as it always was.
enum ChatSize: String, CaseIterable, Identifiable {
    case small, standard, large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .standard: return "Standard"
        case .large: return "Large"
        }
    }

    /// How much bigger or smaller than Standard the chat's width, text and spacing are.
    var scale: CGFloat {
        switch self {
        case .small: return 0.9
        case .standard: return 1
        case .large: return 1.15
        }
    }

    /// The chat's width at this size, from its width at Standard, in whole points.
    func width(standard: CGFloat) -> CGFloat {
        (standard * scale).rounded()
    }

    /// A font size given for Standard, at this size: to the nearest half point.
    func fontSize(_ standard: CGFloat) -> CGFloat {
        Self.fontSize(standard, scale: scale)
    }

    static func fontSize(_ standard: CGFloat, scale: CGFloat) -> CGFloat {
        (standard * scale * 2).rounded() / 2
    }
}

extension BarHome {
    /// The same place for the bar at another width: its middle stays where it was, so
    /// a bar the user put in the middle of the screen stays there, and one at an edge
    /// is kept on the screen as usual.
    func keepingCentre(from oldWidth: CGFloat, to newWidth: CGFloat) -> BarHome {
        BarHome(x: x + (oldWidth - newWidth) / 2, y: y, edge: edge)
    }
}

/// How the edge of the screen glows while Claude works.
enum GlowStyle: String, CaseIterable, Identifiable {
    /// A soft glow in the accent colour that gently brightens and dims: the look from the start.
    case soft
    /// A deeper glow that slowly breathes in and out.
    case pulse
    /// The colours of the rainbow, slowly travelling around the edge.
    case rainbow
    /// A thin, steady line in the accent colour. The least distracting.
    case line

    static let standard = GlowStyle.soft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Soft"
        case .pulse: return "Pulse"
        case .rainbow: return "Rainbow"
        case .line: return "Line"
        }
    }

    var detail: String {
        switch self {
        case .soft: return "A soft glow in your accent color that gently brightens and dims."
        case .pulse: return "A deeper glow that slowly breathes in and out."
        case .rainbow: return "The colors of the rainbow, slowly moving around the edge of the screen."
        case .line: return "A thin, steady line in your accent color. The least distracting."
        }
    }

    /// What it looks like. With Reduce Motion on, nothing in it moves.
    func look(reducesMotion: Bool) -> GlowLook {
        var look: GlowLook
        switch self {
        case .soft:
            look = GlowLook(depth: 34, glowOpacity: 0.8, glowBreath: .init(low: 0.55, high: 1, seconds: 2.8),
                            lineWidth: 2.5, lineOpacity: 0.9)
        case .pulse:
            look = GlowLook(depth: 64, glowOpacity: 0.6, glowBreath: .init(low: 0.12, high: 0.95, seconds: 5),
                            lineWidth: 2.5, lineOpacity: 0.7, lineBreath: .init(low: 0.3, high: 0.9, seconds: 5))
        case .rainbow:
            look = GlowLook(depth: 30, glowOpacity: 0.85, lineWidth: 3, lineOpacity: 1, turnSeconds: 16, isRainbow: true)
        case .line:
            look = GlowLook(depth: 0, glowOpacity: 0, lineWidth: 2, lineOpacity: 0.95)
        }
        if reducesMotion {
            look.glowBreath = nil
            look.lineBreath = nil
            look.turnSeconds = nil
        }
        return look
    }
}

/// The measurements of a glow. Opacities go from 0 to 1.
struct GlowLook: Equatable {
    /// Goes back and forth between two opacities, a whole breath in and out taking `seconds`.
    struct Breath: Equatable {
        var low: Double
        var high: Double
        var seconds: Double
    }

    /// How far the soft glow reaches in from the edge, in points. None at 0.
    var depth: Double
    /// The glow's opacity while it does not breathe.
    var glowOpacity: Double
    var glowBreath: Breath?
    /// The line right along the edge, in points.
    var lineWidth: Double
    var lineOpacity: Double
    var lineBreath: Breath?
    /// The colours go once around the screen in this many seconds. Nil: they stay where they are.
    var turnSeconds: Double?
    /// The colours of the rainbow instead of the accent colour.
    var isRainbow = false

    var moves: Bool { glowBreath != nil || lineBreath != nil || turnSeconds != nil }

    /// How many times a second a moving glow is drawn anew. The window server puts the whole
    /// screen together again each time, so no more often than such slow movements need: a breath
    /// as often as the glow from the start, the rainbow's turn a little more smoothly. Both go
    /// evenly into the 60 and 120 frames a second of Mac screens.
    static let breathFramesPerSecond = 15.0
    static let turnFramesPerSecond = 20.0

    /// The rainbow's colours in red, green and blue, in order around the screen. The first comes
    /// again at the end, so there is no seam where they meet.
    static let rainbow: [(red: Double, green: Double, blue: Double)] = [
        (1.00, 0.36, 0.45), (1.00, 0.60, 0.26), (1.00, 0.85, 0.30), (0.36, 0.86, 0.50),
        (0.26, 0.78, 1.00), (0.43, 0.48, 1.00), (0.78, 0.42, 1.00), (1.00, 0.36, 0.45),
    ]
}
