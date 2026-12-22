import AppKit
import SwiftUI

// Pictures of the label beside Claude's cursor: its words, its colours and sizes, and where it goes near the edges.

extension Snapshots {
    static func renderLabel(into folder: URL) {
        renderLabelColors(into: folder)
        renderLabelInOverlay(into: folder)
    }

    /// Cursor and label together in each accent colour, on white, on a light and a dark window and on two
    /// colourful pictures; then at the small and the large chat size, and beside a circle's label to compare with.
    private static func renderLabelColors(into folder: URL) {
        let scale: CGFloat = 3
        let rows: [(accent: AccentColor, words: String, size: ChatSize)] = [
            (.blue, "Opening Settings", .standard), (.purple, "Typing…", .standard), (.pink, "Pressing ⌘S", .standard), (.orange, "Ouverture des réglages", .standard),
            (.green, "Choosing Export As…", .standard), (.graphite, "設定を開いています", .standard), (.custom(0xFFD60A), "Holding W and Space", .standard),
            (.blue, "Opening Settings", .small), (.blue, "Opening Settings", .large),
        ]
        let backdrops: [[NSColor]] = [
            [.white], [NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)], [NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)],
            [NSColor(srgbRed: 0.98, green: 0.62, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.86, green: 0.36, blue: 0.62, alpha: 1), NSColor(srgbRed: 0.30, green: 0.52, blue: 0.95, alpha: 1)],
            [NSColor(srgbRed: 0.33, green: 0.60, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.25, green: 0.72, blue: 0.52, alpha: 1)],
        ]
        let cell = CGSize(width: 200, height: 62)
        let size = CGSize(width: cell.width * CGFloat(backdrops.count), height: cell.height * CGFloat(rows.count))
        guard let canvas = makeCanvas(size: size, scale: scale) else { return }
        draw(into: canvas) {
            for (column, colors) in backdrops.enumerated() {
                let band = NSRect(x: CGFloat(column) * cell.width, y: 0, width: cell.width, height: size.height)
                if colors.count == 1 { colors[0].setFill(); band.fill() } else { NSGradient(colors: colors)?.draw(in: band, angle: -90) }
                for (row, look) in rows.enumerated() {
                    // Measured from the top left of the cell, as the overlay does from that of the display.
                    let corner = CGPoint(x: band.minX, y: size.height - CGFloat(row) * cell.height)
                    let tip = CGPoint(x: 22, y: 12)
                    if let label = LabelPicture.of(look.words, accent: look.accent, scale: look.size.scale, pixels: scale) {
                        let frame = LabelPlace.frame(tip: tip, size: label.size, display: cell)
                        put(label.image, in: CGRect(x: corner.x + frame.minX, y: corner.y - frame.maxY, width: frame.width, height: frame.height))
                    }
                    if let arrow = CursorPicture.of(look.accent, scale: scale) {
                        put(arrow.image, in: CGRect(x: corner.x + tip.x - arrow.hotSpot.x, y: corner.y - tip.y - (arrow.size.height - arrow.hotSpot.y),
                                                    width: arrow.size.width, height: arrow.size.height))
                    }
                }
            }
        }
        write(canvas, to: folder.appendingPathComponent("29f-label-colors.png"))
    }

    private static func put(_ image: CGImage, in frame: CGRect) {
        NSGraphicsContext.current?.cgContext.draw(image, in: frame)
    }

    /// The overlay as it is while Claude works, with the glow: in the middle, on light and dark, and in the corners.
    private static func renderLabelInOverlay(into folder: URL) {
        let size = NSSize(width: 1440, height: 900)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let model = OverlayModel()
        let cursor = ClaudeCursor()
        let content = OverlayContent(model: model, cursor: cursor.view, size: size)
        window.contentView = content
        window.orderFrontRegardless()
        model.showsControlGlow = true
        model.highlights = [HighlightItem(point: CGPoint(x: 240, y: 160), label: "A circle’s label, to compare", number: nil)]

        for (name, accent, spot, words) in [("29g-label-on-light", AccentColor.blue, CGPoint(x: 420, y: 380), "Opening Settings"),
                                            ("29h-label-on-dark", .pink, CGPoint(x: 1040, y: 520), "Choosing Export As…"),
                                            ("29i-label-in-the-corner", .green, CGPoint(x: 1428, y: 886), "Looking for the recipe"),
                                            ("29j-label-at-the-right-edge", .orange, CGPoint(x: 1395, y: 300), "Pressing ⌘S"),
                                            ("29k-label-too-long", .blue, CGPoint(x: 560, y: 640), "Opening the settings of the printer in the office upstairs")] {
            model.accent = accent
            cursor.accent = accent
            cursor.go(to: spot, saying: ActionLabel.cleaned(words))
            settle(0.4)
            write(compose(view: content, cornerRadius: 0, margin: 0, backdrop: .desktop), to: folder.appendingPathComponent("\(name).png"))
        }
        cursor.leaveAtOnce()
        window.orderOut(nil)
    }
}
