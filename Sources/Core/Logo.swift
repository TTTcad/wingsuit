import CoreGraphics

/// The app's mark: a wingsuit flyer seen from below, with arm wings out to the
/// hands, a notch at each hip, and a leg wing between the feet.
///
/// The same outline is used for the app icon, the menu bar icon and the logo
/// in the chat, so it is defined once, here.
enum LogoGeometry {
    /// The outline inside `rect`, with y growing downward (the head is at the top).
    static func path(in rect: CGRect) -> CGPath {
        var place = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / side, y: rect.height / side)
        return shape.copy(using: &place) ?? shape
    }

    /// The outline is made once, in a square this many units wide.
    private static let side: CGFloat = 1000

    private static let shape: CGPath = {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }
        let path = CGMutablePath()

        // Head.
        let head = point(0.5, 0.13), radius = 0.085 * side
        path.addEllipse(in: CGRect(x: head.x - radius, y: head.y - radius, width: radius * 2, height: radius * 2))

        // Body: from the shoulders out along the arm wings to the hands, back in to
        // the hips, then down the leg wing to the feet, with a notch between them.
        path.move(to: point(0.5, 0.245))
        path.addQuadCurve(to: point(0.97, 0.43), control: point(0.76, 0.22))     // right arm wing, front edge
        path.addQuadCurve(to: point(0.58, 0.62), control: point(0.78, 0.47))     // right arm wing, back edge
        path.addQuadCurve(to: point(0.70, 0.95), control: point(0.70, 0.70))     // right leg wing
        path.addQuadCurve(to: point(0.5, 0.85), control: point(0.59, 0.86))      // between the feet
        path.addQuadCurve(to: point(0.30, 0.95), control: point(0.41, 0.86))
        path.addQuadCurve(to: point(0.42, 0.62), control: point(0.30, 0.70))     // left leg wing
        path.addQuadCurve(to: point(0.03, 0.43), control: point(0.22, 0.47))     // left arm wing, back edge
        path.addQuadCurve(to: point(0.5, 0.245), control: point(0.24, 0.22))     // left arm wing, front edge
        path.closeSubpath()

        // Centred in the square, its longer side filling 94% of it.
        let box = path.boundingBoxOfPath
        let scale = side * 0.94 / max(box.width, box.height)
        var fit = CGAffineTransform(translationX: side / 2, y: side / 2)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -box.midX, y: -box.midY)
        return path.copy(using: &fit) ?? path
    }()
}
