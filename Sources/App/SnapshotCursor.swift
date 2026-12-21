import AppKit
import SwiftUI

// Pictures of Claude's own cursor, for a look at its shape, its colours and its glow.

extension Snapshots {
    static func renderCursor(into folder: URL) {
        renderCursorColors(into: folder, scale: 4, name: "29-claudes-cursor")
        // As big as it is on the screen.
        renderCursorColors(into: folder, scale: 2, name: "29a-claudes-cursor-real-size")
        renderCursorInOverlay(into: folder)
        renderDrawnArrow(into: folder)
    }

    /// The Mac's own arrow, then Claude's in each accent colour, two of them from the colour wheel:
    /// on white, on a light and a dark window, and on two colourful pictures.
    private static func renderCursorColors(into folder: URL, scale: CGFloat, name: String) {
        let accents: [AccentColor?] = [nil] + AccentColor.allCases + [.custom(0xFFD60A), .custom(0x101820)]
        let backdrops: [[NSColor]] = [
            [.white], [NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)], [NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)],
            [NSColor(srgbRed: 0.98, green: 0.62, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.86, green: 0.36, blue: 0.62, alpha: 1),
             NSColor(srgbRed: 0.30, green: 0.52, blue: 0.95, alpha: 1)],
            [NSColor(srgbRed: 0.33, green: 0.60, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.25, green: 0.72, blue: 0.52, alpha: 1)],
        ]
        let cell = CGSize(width: 60, height: 56)
        let size = CGSize(width: cell.width * CGFloat(accents.count), height: cell.height * CGFloat(backdrops.count))
        guard let canvas = makeCanvas(size: size, scale: scale) else { return }
        draw(into: canvas) {
            for (row, colors) in backdrops.enumerated() {
                let band = NSRect(x: 0, y: size.height - CGFloat(row + 1) * cell.height, width: size.width, height: cell.height)
                NSGraphicsContext.saveGraphicsState()
                band.clip()
                if colors.count == 1 { colors[0].setFill(); band.fill() } else { NSGradient(colors: colors)?.draw(in: band, angle: 0) }
                for (column, accent) in accents.enumerated() {
                    let tip = CGPoint(x: CGFloat(column) * cell.width + 24, y: band.maxY - 18)
                    if let accent {
                        CursorPicture.of(accent, scale: scale).map { put($0.image, size: $0.size, hotSpot: $0.hotSpot, tip: tip) }
                    } else {
                        ArrowPicture.system(scale: scale).map { put($0.image, size: $0.size, hotSpot: $0.hotSpot, tip: tip) }
                    }
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        write(canvas, to: folder.appendingPathComponent("\(name).png"))
    }

    /// Draws a cursor with its tip at a place, counted from the bottom.
    private static func put(_ image: CGImage, size: CGSize, hotSpot: CGPoint, tip: CGPoint) {
        NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: tip.x - hotSpot.x, y: tip.y - (size.height - hotSpot.y),
                                                                    width: size.width, height: size.height))
    }

    /// The overlay as it is just after a click, on light and on dark: the glow, the ring, and the cursor on top.
    private static func renderCursorInOverlay(into folder: URL) {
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

        for (name, accent, spot) in [("29b-claudes-cursor-on-light", AccentColor.blue, CGPoint(x: 420, y: 380)),
                                     ("29c-claudes-cursor-on-dark", .pink, CGPoint(x: 1040, y: 520)),
                                     ("29d-claudes-cursor-in-the-corner", .green, CGPoint(x: 1428, y: 886))] {
            model.accent = accent
            cursor.accent = accent
            cursor.go(to: spot)
            settle(0.4)
            model.ripples = [ClickRipple(point: spot)]
            settle(0.12)
            write(compose(view: content, cornerRadius: 0, margin: 0, backdrop: .desktop), to: folder.appendingPathComponent("\(name).png"))
        }
        cursor.leaveAtOnce()
        window.orderOut(nil)
    }

    /// The arrow Wingsuit draws itself should macOS have none to give, beside the Mac's: plain, then in the accent colour.
    private static func renderDrawnArrow(into folder: URL) {
        let scale: CGFloat = 8
        guard let own = ArrowPicture.system(scale: scale), let drawn = ArrowPicture.drawn(scale: scale),
              let canvas = makeCanvas(size: CGSize(width: 240, height: 56), scale: scale) else { return }
        draw(into: canvas) {
            NSColor(srgbRed: 0.62, green: 0.76, blue: 0.92, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 240, height: 56).fill()
            for (column, arrow) in [own, drawn].enumerated() {
                let x = CGFloat(column) * 60 + 24
                put(arrow.image, size: arrow.size, hotSpot: arrow.hotSpot, tip: CGPoint(x: x, y: 38))
                CursorPicture.make(arrow, accent: .purple, scale: scale).map {
                    put($0.image, size: $0.size, hotSpot: $0.hotSpot, tip: CGPoint(x: x + 120, y: 38))
                }
            }
        }
        write(canvas, to: folder.appendingPathComponent("29e-claudes-cursor-drawn-by-wingsuit.png"))
    }
}
