import Foundation

/// Screenshot sizing.
///
/// Claude downsizes any image above its limits before looking at it, which
/// would silently shift every coordinate it reports. Screenshots are therefore
/// sent at a size that needs no further resizing on any Claude model, and
/// coordinates are converted back to screen points here.
enum ImageSizing {
    /// Limits that hold for every Claude model (the standard vision tier).
    static let maxEdge = 1568
    static let maxVisualTokens = 1568

    /// What a screenshot may cost, out of those tokens. A picture of the whole
    /// limit's size takes Claude longer to read, and small text stays legible at
    /// about two-thirds of it: a 1440×900 screen comes out at 1148×718 pixels.
    static let screenshotTokens = 1080

    /// The size a screenshot of a screen of `width`×`height` pixels is sent at.
    /// It has the screen's shape, and Claude does not resize it.
    static func screenshotSize(width: Int, height: Int) -> (width: Int, height: Int) {
        modelSize(width: width, height: height, maxEdge: maxEdge, maxTokens: screenshotTokens)
    }

    /// How many of Claude's image tokens a picture of this size takes.
    static func tokens(width: Int, height: Int) -> Int {
        ((width + 27) / 28) * ((height + 27) / 28)
    }

    static func fits(width: Int, height: Int, maxEdge: Int, maxTokens: Int) -> Bool {
        let columns = (width + 27) / 28
        let rows = (height + 27) / 28
        return columns * 28 <= maxEdge && rows * 28 <= maxEdge && columns * rows <= maxTokens
    }

    /// The largest size with the same shape that Claude will not resize.
    /// Never larger than the input.
    static func modelSize(width: Int, height: Int,
                          maxEdge: Int = ImageSizing.maxEdge,
                          maxTokens: Int = ImageSizing.maxVisualTokens) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (max(width, 1), max(height, 1)) }
        if fits(width: width, height: height, maxEdge: maxEdge, maxTokens: maxTokens) {
            return (width, height)
        }
        if height > width {
            let flipped = modelSize(width: height, height: width, maxEdge: maxEdge, maxTokens: maxTokens)
            return (flipped.height, flipped.width)
        }

        let aspect = Double(width) / Double(height)
        func heightFor(_ candidate: Int) -> Int {
            max(Int((Double(candidate) / aspect).rounded(.toNearestOrEven)), 1)
        }

        var low = 1          // always fits
        var high = width     // never fits
        while low + 1 < high {
            let middle = (low + high) / 2
            if fits(width: middle, height: heightFor(middle), maxEdge: maxEdge, maxTokens: maxTokens) {
                low = middle
            } else {
                high = middle
            }
        }
        return (low, heightFor(low))
    }
}

/// Converts between pixels of a screenshot and points on the screen.
///
/// Screen points use the global coordinate space that mouse events use: the
/// origin is the top-left corner of the main display and y grows downward.
/// A small grey copy of a screenshot, enough to tell whether anything on the
/// screen has changed since another one.
struct ScreenSignature: Equatable {
    static let width = 480
    static let height = 300
    /// How much a pixel must change to count, out of 255.
    static let pixelThreshold = 12
    /// How many pixels must change. A couple of typed letters is enough.
    static let changedPixelsNeeded = 3
    /// How many pixels must change for something to have appeared, such as a window, a
    /// dialog or a page, and not only moved by itself, such as a blinking caret, a clock
    /// or a spinner: a thousandth of the screen.
    static let appearedPixelsNeeded = width * height / 1000

    /// One byte of brightness per pixel, row by row.
    let pixels: [UInt8]

    init(pixels: [UInt8]) {
        self.pixels = pixels
    }

    /// Whether at least `needed` pixels have changed.
    func differs(from other: ScreenSignature, byAtLeast needed: Int = ScreenSignature.changedPixelsNeeded) -> Bool {
        guard pixels.count == other.pixels.count else { return true }
        var changed = 0
        for index in pixels.indices where abs(Int(pixels[index]) - Int(other.pixels[index])) > Self.pixelThreshold {
            changed += 1
            if changed >= needed { return true }
        }
        return false
    }
}

struct ScreenMapping: Equatable {
    var imageWidth: Int
    var imageHeight: Int
    var displayX: Double
    var displayY: Double
    var displayWidth: Double
    var displayHeight: Double

    /// Whether this still describes a display that is now at `bounds`.
    func covers(_ bounds: CGRect) -> Bool {
        abs(displayX - Double(bounds.minX)) < 0.5 && abs(displayY - Double(bounds.minY)) < 0.5
            && abs(displayWidth - Double(bounds.width)) < 0.5 && abs(displayHeight - Double(bounds.height)) < 0.5
    }

    /// How far outside the image a coordinate may fall and still be accepted (it is clamped).
    static let edgeTolerance = 2.0

    func contains(imageX: Double, imageY: Double) -> Bool {
        let tolerance = Self.edgeTolerance
        return imageX >= -tolerance && imageY >= -tolerance
            && imageX <= Double(imageWidth) + tolerance
            && imageY <= Double(imageHeight) + tolerance
    }

    func screenPoint(imageX: Double, imageY: Double) -> (x: Double, y: Double) {
        let clampedX = min(max(imageX, 0), Double(imageWidth))
        let clampedY = min(max(imageY, 0), Double(imageHeight))
        let x = displayX + clampedX * displayWidth / Double(max(imageWidth, 1))
        let y = displayY + clampedY * displayHeight / Double(max(imageHeight, 1))
        // Keep the point on the display: the far edges belong to the next display.
        return (min(max(x, displayX), displayX + max(displayWidth - 1, 0)),
                min(max(y, displayY), displayY + max(displayHeight - 1, 0)))
    }

    func imagePoint(screenX: Double, screenY: Double) -> (x: Double, y: Double) {
        ((screenX - displayX) * Double(imageWidth) / max(displayWidth, 1),
         (screenY - displayY) * Double(imageHeight) / max(displayHeight, 1))
    }
}
