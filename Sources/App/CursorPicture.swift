import AppKit

/// The picture of Claude's cursor: the Mac's own arrow, in the accent colour, with a soft glow
/// around it. It is drawn once for each colour, and then only shown: moving it redraws nothing.
struct CursorPicture {
    let image: CGImage
    /// How big it is on the screen, in points.
    let size: CGSize
    /// The tip of the arrow, from the picture's top-left corner: the very spot it points to.
    let hotSpot: CGPoint
}

/// An arrow as the Mac draws it: black, with a white edge and a soft shadow.
struct ArrowPicture {
    let image: CGImage
    let size: CGSize
    let hotSpot: CGPoint

    /// The Mac's own, as sharp as `scale` pixels a point ask for. Nil if macOS has no picture of it.
    @MainActor
    static func system(scale: CGFloat) -> ArrowPicture? {
        let cursor = NSCursor.arrow
        let picture = cursor.image
        let size = picture.size
        guard size.width >= 4, size.height >= 4, size.width <= 512, size.height <= 512 else { return nil }
        let bitmaps = picture.representations.compactMap { $0 as? NSBitmapImageRep }.sorted { $0.pixelsWide < $1.pixelsWide }
        let sharpEnough = bitmaps.first { CGFloat($0.pixelsWide) >= size.width * scale - 0.5 } ?? bitmaps.last
        var whole = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        guard let image = sharpEnough?.cgImage ?? picture.cgImage(forProposedRect: &whole, context: nil, hints: nil) else { return nil }
        return ArrowPicture(image: image, size: size, hotSpot: cursor.hotSpot)
    }

    /// The same shape, drawn here, should macOS not have one to give.
    static func drawn(scale: CGFloat) -> ArrowPicture? {
        let size = CGSize(width: 28, height: 40)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Measured from the top left, like the screen.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        context.setLineJoin(.round)
        context.setLineWidth(2)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -scale), blur: 3 * scale, color: CGColor(gray: 0, alpha: 0.35))
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(shape)
        context.drawPath(using: .fillStroke)
        context.restoreGState()
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(shape)
        context.fillPath()
        return context.makeImage().map { ArrowPicture(image: $0, size: size, hotSpot: CGPoint(x: 5, y: 5)) }
    }

    /// The black part of the arrow, in points from the top left.
    private static let shape: CGPath = {
        let path = CGMutablePath()
        let right = CGPoint(x: 14.2, y: 13.95)
        path.move(to: CGPoint(x: 5, y: 10))
        path.addArc(tangent1End: CGPoint(x: 5, y: 4.62), tangent2End: right, radius: 0.12)    // the tip
        path.addArc(tangent1End: right, tangent2End: CGPoint(x: 10, y: 13.95), radius: 0.62)
        path.addLine(to: CGPoint(x: 10, y: 13.95))
        // The tail, with its round end.
        let lean = CGFloat.pi / 8
        path.addArc(center: CGPoint(x: 10.84, y: 18.7), radius: 1, startAngle: -lean, endAngle: .pi - lean, clockwise: false)
        path.addLine(to: CGPoint(x: 8, y: 14.75))
        path.addArc(tangent1End: CGPoint(x: 5, y: 17.33), tangent2End: CGPoint(x: 5, y: 10), radius: 0.65)
        path.closeSubpath()
        return path
    }()
}

extension CursorPicture {
    /// Room around the arrow for its glow, in points.
    static let margin: CGFloat = 16
    /// The glow, as blurred copies of the arrow: a tight one that sets it off from what is behind
    /// it, and a wide, fainter one. How far each reaches, in points, and how strong it is.
    private static let glows: [(reach: CGFloat, strength: CGFloat)] = [(4, 0.85), (13, 0.75)]

    private struct Key: Hashable {
        var accent: AccentColor
        var scale: CGFloat
    }

    @MainActor private static var known: [Key: CursorPicture] = [:]

    /// The cursor in the accent's colours, sharp at `scale` pixels a point.
    @MainActor
    static func of(_ accent: AccentColor, scale: CGFloat) -> CursorPicture? {
        let key = Key(accent: accent, scale: scale)
        if let picture = known[key] { return picture }
        // Should the Mac's own arrow turn out to be empty, the one drawn here is not.
        guard let picture = ArrowPicture.system(scale: scale).flatMap({ make($0, accent: accent, scale: scale) })
                ?? ArrowPicture.drawn(scale: scale).flatMap({ make($0, accent: accent, scale: scale) }) else { return nil }
        if known.count >= 4 { known.removeAll() }    // the colour wheel tries many
        known[key] = picture
        return picture
    }

    /// What is black in the arrow becomes the accent's gradient, from the top left to the bottom
    /// right as everywhere else; what is white stays white; and how see-through it is stays as it
    /// was. So its own soft shadow turns into a faint one in the accent colour. The glow goes behind.
    static func make(_ arrow: ArrowPicture, accent: AccentColor, scale: CGFloat) -> CursorPicture? {
        let size = CGSize(width: arrow.size.width + 2 * margin, height: arrow.size.height + 2 * margin)
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        let place = CGRect(x: margin * scale, y: margin * scale, width: arrow.size.width * scale, height: arrow.size.height * scale)
        guard let plain = pixels(width, height, { $0.draw(arrow.image, in: place) }),
              let glowing = pixels(width, height, { context in
                  // Only its shadows are wanted, so the arrow itself is drawn beside the picture.
                  for glow in glows {
                      context.setShadow(offset: CGSize(width: width, height: 0), blur: glow.reach * scale,
                                        color: CGColor(gray: 1, alpha: glow.strength))
                      context.draw(arrow.image, in: place.offsetBy(dx: -CGFloat(width), dy: 0))
                  }
              }),
              let solid = solidPart(of: plain, width, height) else { return nil }

        let start = accent.startRGB, end = accent.endRGB
        var mixed = [UInt8](repeating: 0, count: plain.count)
        mixed.withUnsafeMutableBufferPointer { mixed in
            for y in 0..<height {
                let down = (Double(y) - Double(solid.minY)) / Double(solid.height)
                for x in 0..<width {
                    let offset = (y * width + x) * 4
                    let alpha = Double(plain[offset + 3]) / 255
                    let glow = Double(glowing[offset + 3]) / 255 * (1 - alpha)    // behind the arrow
                    guard alpha > 0 || glow > 0 else { continue }
                    let across = (Double(x) - Double(solid.minX)) / Double(solid.width)
                    let mix = min(max((across + down) / 2, 0), 1)
                    // Stored with colour already multiplied by opacity: how light it is without that.
                    let light = alpha > 0 ? min(Double(plain[offset]) + Double(plain[offset + 1]) + Double(plain[offset + 2]), 765 * alpha) / (765 * alpha) : 0
                    func channel(_ from: Double, _ to: Double) -> UInt8 {
                        let color = from + (to - from) * mix
                        return UInt8(min(max((color + (1 - color) * light) * alpha + color * glow, 0), 1) * 255 + 0.5)
                    }
                    mixed[offset] = channel(start.red, end.red)
                    mixed[offset + 1] = channel(start.green, end.green)
                    mixed[offset + 2] = channel(start.blue, end.blue)
                    mixed[offset + 3] = UInt8(min(alpha + glow, 1) * 255 + 0.5)
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(mixed) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CursorPicture(image: image, size: size, hotSpot: CGPoint(x: arrow.hotSpot.x + margin, y: arrow.hotSpot.y + margin))
    }

    /// Draws a picture and gives its bytes: red, green, blue and opacity, row by row from the top.
    private static func pixels(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) -> [UInt8]? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            draw(context)
            return true
        }
        return drawn ? bytes : nil
    }

    /// The part of a picture that can't be seen through: the arrow, without its shadow.
    private static func solidPart(of bytes: [UInt8], _ width: Int, _ height: Int) -> CGRect? {
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 200 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
