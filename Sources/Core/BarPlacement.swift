import Foundation

// Where the floating bar goes. This is plain geometry, kept apart from the
// window itself so that it can be tested. Coordinates are AppKit's: the origin
// is at the bottom-left and y grows upward.

/// The edge of the bar that stays where it is while the bar grows or shrinks.
enum BarEdge: String {
    case top, bottom
}

/// Where the user keeps the bar: its left side, and the edge that stays put.
struct BarHome: Equatable {
    var x: CGFloat
    /// Height of `edge` on the screen.
    var y: CGFloat
    var edge: BarEdge

    init(x: CGFloat, y: CGFloat, edge: BarEdge) {
        self.x = x
        self.y = y
        self.edge = edge
    }

    /// The form it is saved in, e.g. "430 28 bottom".
    var saved: String { "\(Double(x)) \(Double(y)) \(edge.rawValue)" }

    init?(saved: String) {
        let parts = saved.split(separator: " ")
        guard parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]),
              x.isFinite, y.isFinite, abs(x) < 1e6, abs(y) < 1e6,
              let edge = BarEdge(rawValue: String(parts[2])) else { return nil }
        self.init(x: CGFloat(x), y: CGFloat(y), edge: edge)
    }

    /// The bar's frame at this position, wherever that may be.
    func frame(size: CGSize) -> CGRect {
        CGRect(x: x, y: edge == .bottom ? y : y - size.height, width: size.width, height: size.height)
    }
}

/// Places the bar can step aside to while circles are on the screen, in order of preference.
enum BarSpot: CaseIterable {
    case topCentre, bottomCentre, bottomLeft, bottomRight, topLeft, topRight
}

enum BarPlacement {
    /// Space kept between the bar and the edges of the screen.
    static let margin: CGFloat = 12
    /// How far above the bottom of the usable screen the bar sits by default.
    static let bottomGap: CGFloat = 28
    /// Space kept between the bar and anything it steps aside for.
    static let clearance: CGFloat = 8

    /// Bottom centre: where the bar is until the user moves it.
    static func defaultHome(width: CGFloat, visible: CGRect) -> BarHome {
        BarHome(x: (visible.midX - width / 2).rounded(), y: visible.minY + bottomGap, edge: .bottom)
    }

    /// The home that matches where the bar has been put. In the upper half of
    /// the screen the top edge stays put, so the bar grows into the free space below.
    static func home(from frame: CGRect, visible: CGRect) -> BarHome {
        let edge: BarEdge = frame.midY > visible.midY ? .top : .bottom
        return BarHome(x: frame.minX, y: edge == .top ? frame.maxY : frame.minY, edge: edge)
    }

    /// The frame moved as little as possible so that all of it is usable. If the
    /// bar is too big to fit, its top left stays visible: that is where its header is.
    static func constrained(_ frame: CGRect, to visible: CGRect) -> CGRect {
        var result = frame
        result.origin.x = max(min(frame.minX, visible.maxX - margin - frame.width), visible.minX + margin)
        result.origin.y = min(max(frame.minY, visible.minY + margin), visible.maxY - margin - frame.height)
        return result
    }

    static func frame(home: BarHome, size: CGSize, visible: CGRect) -> CGRect {
        constrained(home.frame(size: size), to: visible)
    }

    static func frame(spot: BarSpot, size: CGSize, visible: CGRect) -> CGRect {
        let left = visible.minX + margin
        let right = visible.maxX - margin - size.width
        let centre = (visible.midX - size.width / 2).rounded()
        let bottom = visible.minY + bottomGap
        let top = visible.maxY - margin - size.height
        let origin: CGPoint
        switch spot {
        case .topCentre: origin = CGPoint(x: centre, y: top)
        case .bottomCentre: origin = CGPoint(x: centre, y: bottom)
        case .bottomLeft: origin = CGPoint(x: left, y: bottom)
        case .bottomRight: origin = CGPoint(x: right, y: bottom)
        case .topLeft: origin = CGPoint(x: left, y: top)
        case .topRight: origin = CGPoint(x: right, y: top)
        }
        return constrained(CGRect(origin: origin, size: size), to: visible)
    }

    /// Where the bar should be right now. `areas` are the parts of the screen it
    /// must not cover, and `current` is the spot it has already stepped aside to.
    /// A nil spot in the answer means the bar is at home.
    static func place(home: BarHome, size: CGSize, visible: CGRect, avoiding areas: [CGRect],
                      current: BarSpot?) -> (frame: CGRect, spot: BarSpot?) {
        let atHome = frame(home: home, size: size, visible: visible)
        guard !areas.isEmpty else { return (atHome, nil) }

        /// How much of the areas a frame would hide.
        func covered(_ frame: CGRect) -> CGFloat {
            let reach = frame.insetBy(dx: -clearance, dy: -clearance)
            return areas.reduce(0) { total, area in
                let overlap = area.intersection(reach)
                return overlap.isNull ? total : total + overlap.width * overlap.height
            }
        }

        // Once it has stepped aside it stays there while it can, so it does not hop about.
        if let current {
            let there = frame(spot: current, size: size, visible: visible)
            if covered(there) == 0 { return (there, current) }
        }
        var best: (frame: CGRect, spot: BarSpot?) = (atHome, nil)
        var least = covered(atHome)
        for spot in BarSpot.allCases {
            if least == 0 { break }
            let candidate = frame(spot: spot, size: size, visible: visible)
            let hidden = covered(candidate)
            if hidden < least {
                best = (candidate, spot)
                least = hidden
            }
        }
        return best
    }

    /// The screen a frame is mostly on, or nil if it is on none of them.
    static func screenIndex(for frame: CGRect, among screens: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}
