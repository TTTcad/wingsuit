#if DEBUG
import AppKit

/// Something to draw a made-up screen on, measured in points from its top left. It keeps where the things are that can be
/// clicked, so that what a picture shows and what a click there does can never differ. For StageMac.
@MainActor
final class StageCanvas {
    /// The screen that is drawn, whatever this Mac's own is.
    nonisolated static let size = CGSize(width: 1440, height: 900)
    /// Pixels for each point, as on a Retina display. Pictures are made smaller from that, as Claude's screenshots are.
    private static let scale: CGFloat = 2

    /// A place that does something, by name. Of several at a spot, the one drawn last is on top.
    struct Place {
        var name: String
        var frame: CGRect
    }

    private(set) var places: [Place] = []
    private let context: CGContext

    private init?() {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(Self.size.width * Self.scale), height: Int(Self.size.height * Self.scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: Self.scale, y: Self.scale)
        // From the top, like the screen.
        context.translateBy(x: 0, y: Self.size.height)
        context.scaleBy(x: 1, y: -1)
        self.context = context
    }

    static func drawn(_ draw: (StageCanvas) -> Void) -> StageCanvas? {
        guard let canvas = StageCanvas() else { return nil }
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas.context, flipped: true)
        defer { NSGraphicsContext.current = before }
        draw(canvas)
        return canvas
    }

    /// The picture, or the part of it in `area`, in so many pixels.
    func image(width: Int, height: Int, area: CGRect = CGRect(origin: .zero, size: size)) -> CGImage? {
        let scale = Self.scale
        let part = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
        guard let whole = context.makeImage()?.cropping(to: part), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let smaller = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        smaller.interpolationQuality = .high
        smaller.draw(whole, in: CGRect(x: 0, y: 0, width: width, height: height))
        return smaller.makeImage()
    }

    // MARK: Places

    func place(_ name: String, _ frame: CGRect) {
        places.append(Place(name: name, frame: frame))
    }

    func place(at point: CGPoint) -> Place? {
        places.last { $0.frame.contains(point) }
    }

    /// Gives the places drawn since there were `first` of them other names, such as with the app's before it.
    func rename(from first: Int, _ name: (String) -> String) {
        for index in places.indices.dropFirst(first) { places[index].name = name(places[index].name) }
    }

    // MARK: Shapes

    func fill(_ frame: CGRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
    }

    func outline(_ frame: CGRect, _ color: NSColor, radius: CGFloat = 0, width: CGFloat = 1) {
        color.setStroke()
        let path = NSBezierPath(roundedRect: frame.insetBy(dx: width / 2, dy: width / 2), xRadius: radius, yRadius: radius)
        path.lineWidth = width
        path.stroke()
    }

    func shape(_ points: [CGPoint], _ color: NSColor) {
        guard let first = points.first else { return }
        let path = NSBezierPath()
        path.move(to: first)
        for point in points.dropFirst() { path.line(to: point) }
        path.close()
        color.setFill()
        path.fill()
    }

    func shaded(_ frame: CGRect, from top: NSColor, to bottom: NSColor) {
        // Its angle counts in the canvas's own direction, from the top.
        NSGradient(starting: top, ending: bottom)?.draw(in: frame, angle: 90)
    }

    /// Whatever `draw` draws casts a shadow, as windows and menus do.
    func shadowed(_ blur: CGFloat, _ opacity: CGFloat, _ draw: () -> Void) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -blur * 0.4 * Self.scale), blur: blur * Self.scale, color: CGColor(gray: 0, alpha: opacity))
        draw()
        context.restoreGState()
    }

    func clipped(to frame: CGRect, radius: CGFloat = 0, _ draw: () -> Void) {
        context.saveGState()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).addClip()
        draw()
        context.restoreGState()
    }

    // MARK: Words and symbols

    /// Draws words with their top left at a place, on as many lines as `width` makes of them. Returns how big they are.
    @discardableResult
    func text(_ words: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .stageInk,
              width: CGFloat? = nil, lines: Int = 0, align: NSTextAlignment = .left, font: NSFont? = nil) -> CGSize {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineSpacing = size * 0.22
        style.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: words, attributes: [.font: font ?? NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
                                                                 .paragraphStyle: style])
        let line = ceil(text.size().height / CGFloat(max(words.components(separatedBy: "\n").count, 1)))
        let room = CGSize(width: width ?? 10_000, height: lines > 0 ? line * CGFloat(lines) + 1 : 10_000)
        let options: NSString.DrawingOptions = lines > 0 ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin]
        let used = text.boundingRect(with: room, options: options).size
        text.draw(with: CGRect(x: x, y: y, width: width ?? ceil(used.width) + 1, height: min(room.height, ceil(used.height) + 1)), options: options)
        return CGSize(width: ceil(used.width), height: ceil(used.height))
    }

    /// How wide words are on one line.
    static func width(_ words: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
        ceil((words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
    }

    /// An SF Symbol with its middle at a place.
    func symbol(_ name: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 15, weight: NSFont.Weight = .regular, color: NSColor = .stageSoft) {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        image.draw(in: CGRect(x: x - image.size.width / 2, y: y - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero,
                   operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Controls

    enum ButtonLook { case plain, main, off }

    func button(_ title: String, _ frame: CGRect, _ name: String, _ look: ButtonLook = .plain, size: CGFloat = 13) {
        fill(frame, look == .main ? .stageBlue : look == .off ? .stageBar : .white, radius: 6)
        if look != .main { outline(frame, .stageLine, radius: 6) }
        text(title, frame.minX, frame.midY - size * 0.62, size: size, weight: .medium, color: look == .main ? .white : look == .off ? .stageFaint : .stageInk,
             width: frame.width, align: .center)
        place(name, frame)
    }

    /// A field with what is written in it. The one with the keyboard has a caret, and shows what is selected.
    func field(_ field: StageField, _ frame: CGRect, _ name: String, hasKeyboard: Bool, hint: String = "", size: CGFloat = 13, isTall: Bool = false) {
        fill(frame, .white, radius: 6)
        outline(frame, hasKeyboard ? .stageBlue : .stageLine, radius: 6, width: hasKeyboard ? 2.5 : 1)
        let x = frame.minX + 10, y = isTall ? frame.minY + 9 : frame.midY - size * 0.62
        let width = isTall ? frame.width - 20 : nil
        if field.text.isEmpty {
            if !hint.isEmpty { text(hint, x, y, size: size, color: .stageFaint) }
            if hasKeyboard { fill(CGRect(x: x, y: y, width: 1.5, height: size * 1.25), .stageInk) }
        } else {
            if field.isSelected, hasKeyboard {
                let used = StageCanvas.width(field.text, size: size)
                fill(CGRect(x: x, y: y - 1, width: width.map { min($0, used) } ?? used, height: size * 1.4), .stagePicked)
            }
            let used = text(field.text, x, y, size: size, width: width)
            if hasKeyboard, !field.isSelected, !isTall { fill(CGRect(x: x + used.width + 1, y: y, width: 1.5, height: size * 1.25), .stageInk) }
        }
        place(name, frame)
    }
}

/// A text field on a made-up screen.
struct StageField {
    var text = ""
    var isSelected = false

    mutating func type(_ words: String) {
        text = isSelected ? words : text + words
        isSelected = false
    }

    mutating func erase() {
        text = isSelected ? "" : String(text.dropLast())
        isSelected = false
    }
}

extension NSColor {
    static let stageInk = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1)
    static let stageSoft = NSColor(srgbRed: 0.40, green: 0.42, blue: 0.48, alpha: 1)
    static let stageFaint = NSColor(srgbRed: 0.60, green: 0.62, blue: 0.67, alpha: 1)
    static let stageLine = NSColor(srgbRed: 0.85, green: 0.86, blue: 0.89, alpha: 1)
    static let stageBar = NSColor(srgbRed: 0.955, green: 0.958, blue: 0.97, alpha: 1)
    static let stagePicked = NSColor(srgbRed: 0.80, green: 0.88, blue: 1.0, alpha: 1)
    static let stageBlue = NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
    static let stageRed = NSColor(srgbRed: 0.93, green: 0.27, blue: 0.25, alpha: 1)
    static let stageGreen = NSColor(srgbRed: 0.22, green: 0.72, blue: 0.36, alpha: 1)
    static let stageOrange = NSColor(srgbRed: 0.97, green: 0.58, blue: 0.13, alpha: 1)
}
#endif
