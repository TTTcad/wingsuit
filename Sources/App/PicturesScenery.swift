#if DEBUG
import AppKit
import SwiftUI

// What surrounds Wingsuit in the pictures for the README: a wallpaper and a few windows of apps that don't exist, all
// drawn from nothing but numbers. Everything in them is made up.

// MARK: - The wallpaper

/// A sky, a sun or a moon, and mountains in the mist: somewhere to fly a wingsuit. Its colours change from top to
/// bottom only, so that it makes small files, also as a GIF.
struct Wallpaper {
    enum Light { case day, dusk, night }

    var light: Light
    /// Where the sun or the moon is, as shares of the picture's width and height. Nil for none.
    var disc: CGPoint? = CGPoint(x: 0.8, y: 0.36)

    private typealias RGB = (red: Double, green: Double, blue: Double)

    private struct Ridge {
        /// How far down its feet are, and how far its highest peak reaches above them, as shares of the picture's height.
        var foot: Double
        var reach: Double
        /// Its outline from left to right: peaks and passes, measured in heights of the picture, and how high each is, from 0 to 1.
        var corners: [(x: Double, height: Double)]
    }

    private static let ridges: [Ridge] = [
        Ridge(foot: 0.70, reach: 0.27, corners: [(0, 0.42), (0.10, 0.62), (0.17, 0.50), (0.27, 0.74), (0.40, 0.36), (0.52, 0.55), (0.60, 0.46),
                                                 (0.75, 0.86), (0.81, 0.78), (0.90, 1.0), (1.02, 0.60), (1.09, 0.66), (1.24, 0.30), (1.38, 0.58),
                                                 (1.46, 0.50), (1.58, 0.70), (1.70, 0.42)]),
        Ridge(foot: 0.82, reach: 0.29, corners: [(0, 0.34), (0.12, 0.20), (0.26, 0.52), (0.33, 0.46), (0.47, 0.92), (0.52, 0.84), (0.66, 0.40),
                                                 (0.76, 0.48), (0.94, 0.14), (1.08, 0.40), (1.15, 0.36), (1.32, 0.76), (1.38, 0.68), (1.54, 0.26),
                                                 (1.70, 0.34)]),
        Ridge(foot: 0.95, reach: 0.27, corners: [(0, 0.60), (0.07, 0.68), (0.24, 0.26), (0.36, 0.40), (0.52, 0.12), (0.70, 0.52), (0.77, 0.46),
                                                 (0.93, 0.82), (1.00, 0.74), (1.18, 0.30), (1.30, 0.42), (1.46, 0.16), (1.60, 0.50), (1.70, 0.60)]),
        Ridge(foot: 1.06, reach: 0.26, corners: [(0, 0.86), (0.14, 0.60), (0.22, 0.64), (0.44, 0.22), (0.62, 0.36), (0.84, 0.10), (1.06, 0.42),
                                                 (1.14, 0.38), (1.34, 0.80), (1.42, 0.74), (1.58, 0.98), (1.70, 0.86)]),
    ]

    private struct Colors {
        var sky: [(at: Double, color: RGB)]
        var disc: RGB
        /// For each ridge, the furthest first: at its peak, and in the mist at its feet.
        var ridges: [(peak: RGB, mist: RGB)]
    }

    private var colors: Colors {
        switch light {
        case .day:
            return Colors(sky: [(0, (0.60, 0.78, 0.98)), (0.45, (0.80, 0.86, 0.99)), (0.72, (0.99, 0.90, 0.86))], disc: (1, 0.97, 0.90),
                          ridges: [((0.71, 0.76, 0.95), (0.90, 0.88, 0.96)), ((0.56, 0.64, 0.91), (0.78, 0.80, 0.95)),
                                   ((0.42, 0.51, 0.84), (0.60, 0.67, 0.91)), ((0.29, 0.37, 0.70), (0.40, 0.48, 0.80))])
        case .dusk:
            return Colors(sky: [(0, (0.24, 0.27, 0.58)), (0.42, (0.47, 0.42, 0.76)), (0.72, (0.95, 0.66, 0.67))], disc: (1, 0.90, 0.78),
                          ridges: [((0.53, 0.43, 0.73), (0.78, 0.58, 0.74)), ((0.41, 0.36, 0.66), (0.58, 0.47, 0.72)),
                                   ((0.28, 0.27, 0.55), (0.41, 0.37, 0.65)), ((0.17, 0.18, 0.41), (0.25, 0.25, 0.51))])
        case .night:
            return Colors(sky: [(0, (0.06, 0.08, 0.19)), (0.45, (0.12, 0.15, 0.34)), (0.72, (0.27, 0.25, 0.50))], disc: (0.88, 0.89, 0.97),
                          ridges: [((0.17, 0.19, 0.41), (0.25, 0.25, 0.49)), ((0.12, 0.15, 0.34), (0.18, 0.20, 0.42)),
                                   ((0.08, 0.11, 0.26), (0.13, 0.15, 0.34)), ((0.05, 0.07, 0.17), (0.08, 0.10, 0.23))])
        }
    }

    func image(_ size: CGSize, scale: CGFloat) -> CGImage? {
        let colors = self.colors
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let wide = Double(width), high = Double(height)
        func use(_ color: RGB) { context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)) }
        // Row by row, each in one colour: macOS's own gradients are sprinkled with dots, which no file likes.
        func rows(from first: Int, _ color: (Double) -> RGB) {
            for y in max(first, 0)..<height {
                use(color(Double(y) / high))
                context.fill(CGRect(x: 0, y: height - 1 - y, width: width, height: 1))
            }
        }
        rows(from: 0) { Self.color(colors.sky, at: $0) }
        if let disc {
            let radius = 0.05 * high
            use(colors.disc)
            context.fillEllipse(in: CGRect(x: disc.x * wide - radius, y: high - disc.y * high - radius, width: radius * 2, height: radius * 2))
        }
        for (ridge, color) in zip(Self.ridges, colors.ridges) {
            let outline = CGMutablePath()
            outline.move(to: .zero)
            for x in stride(from: 0, through: wide + 2, by: 2) {
                outline.addLine(to: CGPoint(x: x, y: high - (ridge.foot - ridge.reach * Self.height(ridge.corners, at: x / high)) * high))
            }
            outline.addLine(to: CGPoint(x: wide + 2, y: 0))
            outline.closeSubpath()
            context.saveGState()
            context.addPath(outline)
            context.clip()
            let peak = ridge.foot - ridge.reach
            rows(from: Int(peak * high)) { Self.mixed(color.peak, color.mist, ($0 - peak) / ridge.reach) }
            context.restoreGState()
        }
        return context.makeImage()
    }

    private static func color(_ stops: [(at: Double, color: RGB)], at place: Double) -> RGB {
        for (before, after) in zip(stops, stops.dropFirst()) where place <= after.at {
            return mixed(before.color, after.color, (place - before.at) / (after.at - before.at))
        }
        return stops.last?.color ?? (0, 0, 0)
    }

    private static func mixed(_ first: RGB, _ second: RGB, _ share: Double) -> RGB {
        let share = min(max(share, 0), 1)
        return (first.red + (second.red - first.red) * share, first.green + (second.green - first.green) * share,
                first.blue + (second.blue - first.blue) * share)
    }

    /// How high an outline is at a place. Slopes are a little hollow, as mountains' are, and peaks a little round. A picture
    /// wider than the outline sees it again.
    private static func height(_ corners: [(x: Double, height: Double)], at place: Double) -> Double {
        guard let end = corners.last, end.x > 0 else { return 0 }
        func line(_ x: Double) -> Double {
            let x = x - end.x * (x / end.x).rounded(.down)
            for (before, after) in zip(corners, corners.dropFirst()) where x <= after.x {
                let share = (x - before.x) / (after.x - before.x)
                let bent = after.height > before.height ? pow(share, 1.22) : 1 - pow(1 - share, 1.22)
                return before.height + (after.height - before.height) * bent
            }
            return end.height
        }
        let round = 0.006
        return (line(place - round) + 2 * line(place) + line(place + round)) / 4
    }
}

// MARK: - Windows

/// The colours of a made-up window, light or dark.
struct WindowColors {
    let isDark: Bool
    let window: Color
    let bar: Color
    let line: Color
    let text: Color
    let soft: Color
    let faint: Color
    let raised: Color
    let picked: Color
    let field: Color

    static let light = WindowColors(isDark: false, window: .white, bar: Color(red: 0.965, green: 0.967, blue: 0.978),
                                    line: Color(red: 0.89, green: 0.895, blue: 0.92), text: Color(red: 0.13, green: 0.14, blue: 0.19),
                                    soft: Color(red: 0.42, green: 0.44, blue: 0.51), faint: Color(red: 0.60, green: 0.62, blue: 0.68),
                                    raised: .white, picked: Color(red: 0.90, green: 0.93, blue: 1.0),
                                    field: Color(red: 0.68, green: 0.75, blue: 0.93))
    static let dark = WindowColors(isDark: true, window: Color(red: 0.125, green: 0.133, blue: 0.172), bar: Color(red: 0.160, green: 0.170, blue: 0.216),
                                   line: Color(red: 0.225, green: 0.238, blue: 0.294), text: Color(red: 0.93, green: 0.94, blue: 0.97),
                                   soft: Color(red: 0.67, green: 0.69, blue: 0.76), faint: Color(red: 0.51, green: 0.53, blue: 0.61),
                                   raised: Color(red: 0.185, green: 0.196, blue: 0.247), picked: Color(red: 0.21, green: 0.24, blue: 0.37),
                                   field: Color(red: 0.33, green: 0.38, blue: 0.56))
    /// The blue of buttons in these windows: not one of Wingsuit's own colours.
    static let button = Color(red: 0.27, green: 0.52, blue: 0.96)
}

/// A window with its three buttons and a title. Those of a window behind the one in use are grey, as macOS has it.
struct ExampleWindow<Content: View>: View {
    let title: String
    let colors: WindowColors
    var isInFront = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { button in
                        Circle().fill(isInFront ? Color(red: Double(button >> 16) / 255, green: Double(button >> 8 & 0xFF) / 255, blue: Double(button & 0xFF) / 255)
                            : colors.faint.opacity(0.42))
                            .frame(width: 11, height: 11)
                    }
                    Spacer()
                }
                .padding(.leading, 13)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(isInFront ? colors.text : colors.faint)
            }
            .frame(height: ExampleWindowMetrics.barHeight - 1)
            .background(colors.bar)
            Rectangle().fill(colors.line).frame(height: 1)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(colors.window)
        .clipShape(RoundedRectangle(cornerRadius: ExampleWindowMetrics.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ExampleWindowMetrics.radius, style: .continuous)
            .strokeBorder(colors.isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.10), lineWidth: 1))
    }
}

enum ExampleWindowMetrics {
    static let barHeight: CGFloat = 35
    static let radius: CGFloat = 13
}

/// The menu bar of a made-up app, with Wingsuit's own icon in it.
struct ExampleMenuBar: View {
    static let height: CGFloat = 26
    let app: String
    var menus = ["File", "Edit", "View"]
    var time = "Mon 9:41 AM"
    let activity: MenuController.Activity
    /// Light words for a dark wallpaper.
    let isDark: Bool

    var body: some View {
        HStack(spacing: 17) {
            Text(app).font(.system(size: 13, weight: .bold))
            ForEach(menus, id: \.self) { Text($0).font(.system(size: 13)) }
            Spacer()
            if let icon { Image(decorative: icon, scale: Self.sharpness).renderingMode(.template) }
            Text(time).font(.system(size: 13))
        }
        .foregroundStyle(isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.82))
        .padding(.horizontal, 16)
        .frame(height: Self.height)
    }

    /// The icon draws itself, but only for the screen it is on. Here it is drawn for a very sharp one, and made smaller.
    private static let sharpness: CGFloat = 8
    private var icon: CGImage? {
        let icon = MenuController.statusImage(activity), size = icon.size
        var whole = NSRect(origin: .zero, size: size)
        return icon.cgImage(forProposedRect: &whole, context: nil, hints: [.ctm: AffineTransform(scale: Self.sharpness)])
    }
}

// MARK: - A week

/// A week with a few things in it, one of which can be moved.
struct WeekWindow: View {
    enum Tint { case blue, violet, teal, amber, coral, pink }

    struct Entry {
        var title: String
        /// From 0 for Monday.
        var day: Int
        /// The hour it starts, and how many it takes.
        var start: Double
        var hours: Double
        var tint: Tint
    }

    static let size = CGSize(width: 580, height: 240)
    private static let firstHour = 9.0, hoursShown = 6
    private static let gutter: CGFloat = 46, header: CGFloat = 26, hour: CGFloat = 29
    private static let column = (size.width - gutter - 10) / 5
    private static let entries = [
        Entry(title: "Team call", day: 0, start: 9, hours: 1, tint: .blue), Entry(title: "Piano", day: 0, start: 12, hours: 1.5, tint: .violet),
        Entry(title: "Lunch", day: 1, start: 12, hours: 1, tint: .amber), Entry(title: "Book club", day: 2, start: 10, hours: 1.5, tint: .teal),
        Entry(title: "Yoga", day: 4, start: 9.5, hours: 1, tint: .teal), Entry(title: "Pick up cake", day: 4, start: 13, hours: 1, tint: .pink),
    ]
    /// The one that is moved: where it is at first, and where it goes.
    private static let before = Entry(title: "Dentist", day: 1, start: 9.5, hours: 1.5, tint: .coral)
    private static let after = Entry(title: "Dentist", day: 3, start: 9.5, hours: 1.5, tint: .coral)

    /// How far things have got.
    struct Progress: Equatable {
        /// How far it has been moved, from 0 to 1.
        var moved = 0.0
        /// It is held by the cursor: a trace of it stays behind.
        var isHeld = false
        /// A card tells about it once it has been moved.
        var showsCard = false
        var reminds = false
    }

    var colors: WindowColors
    var progress = Progress()

    // MARK: Where things are, from the window's top left

    private static func frame(_ entry: Entry) -> CGRect {
        CGRect(x: gutter + column * CGFloat(entry.day) + 3, y: ExampleWindowMetrics.barHeight + header + hour * CGFloat(entry.start - firstHour) + 1.5,
               width: column - 6, height: hour * CGFloat(entry.hours) - 3)
    }

    static func dentist(moved: Double) -> CGRect {
        let from = frame(before), to = frame(after)
        return from.offsetBy(dx: (to.minX - from.minX) * moved, dy: (to.minY - from.minY) * moved)
    }

    private static let card: CGRect = {
        let place = frame(after)
        return CGRect(x: (place.maxX - 217).rounded(), y: (place.maxY + 8).rounded(), width: 217, height: 86)
    }()
    /// The middle of the switch on the card.
    static let reminderSwitch = CGPoint(x: card.maxX - 29, y: card.maxY - 20)

    // MARK: Drawing

    var body: some View {
        ExampleWindow(title: "This week", colors: colors) {
            ZStack(alignment: .topLeading) {
                Color.clear
                grid
                ForEach(Array(Self.entries.enumerated()), id: \.offset) { block($0.element, Self.frame($0.element)) }
                if progress.isHeld { block(Self.before, Self.frame(Self.before)).opacity(0.28) }
                block(progress.moved >= 1 ? Self.after : Self.before, Self.dentist(moved: progress.moved), bell: progress.reminds)
                    .shadow(color: .black.opacity(progress.isHeld ? 0.32 : 0), radius: progress.isHeld ? 7 : 0, y: progress.isHeld ? 4 : 0)
                if progress.showsCard { cardAboutIt }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private static func title(ofHour hour: Double) -> String {
        let whole = Int(hour), minutes = Int((hour - Double(whole)) * 60)
        return "\(whole > 12 ? whole - 12 : whole)" + (minutes > 0 ? ":\(minutes)" : "") + (whole < 12 ? " AM" : " PM")
    }

    private var grid: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(["Mon", "Tue", "Wed", "Thu", "Fri"].enumerated()), id: \.offset) { day in
                let x = Self.gutter + Self.column * CGFloat(day.offset)
                Text(day.element).font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.soft)
                    .frame(width: Self.column, height: Self.header).offset(x: x)
                Rectangle().fill(colors.line).frame(width: 1, height: Self.hour * 7).offset(x: x, y: Self.header)
            }
            ForEach(0..<Self.hoursShown, id: \.self) { index in
                let y = Self.header + Self.hour * CGFloat(index)
                Rectangle().fill(colors.line).frame(width: Self.size.width - Self.gutter, height: 1).offset(x: Self.gutter, y: y)
                Text(Self.title(ofHour: Self.firstHour + Double(index))).font(.system(size: 10)).foregroundStyle(colors.faint)
                    .frame(width: Self.gutter - 7, alignment: .trailing).offset(y: y + 3)
            }
        }
    }

    private func block(_ entry: Entry, _ frame: CGRect, bell: Bool = false) -> some View {
        let look = shade(entry.tint)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.system(size: 11.5, weight: .semibold))
                if entry.tint == .coral { Text(Self.title(ofHour: entry.start)).font(.system(size: 9.5, weight: .medium)).opacity(0.88) }
            }
            Spacer(minLength: 0)
            if bell { Image(systemName: "bell.fill").font(.system(size: 9.5, weight: .semibold)).padding(.top, 2) }
        }
        .foregroundStyle(look.text)
        .padding(.horizontal, 7)
        .padding(.vertical, 4.5)
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.fill))
        .offset(x: frame.minX, y: frame.minY - ExampleWindowMetrics.barHeight)
    }

    /// The one that is moved stands out, and the others stay in the background.
    private func shade(_ tint: Tint) -> (fill: Color, text: Color) {
        let hue: (Double, Double, Double)
        switch tint {
        case .coral: return (Color(red: 0.95, green: 0.38, blue: 0.33), .white)
        case .blue: hue = (0.27, 0.52, 0.96)
        case .violet: hue = (0.55, 0.42, 0.93)
        case .teal: hue = (0.10, 0.62, 0.60)
        case .amber: hue = (0.86, 0.56, 0.10)
        case .pink: hue = (0.88, 0.32, 0.60)
        }
        func mixed(with other: (Double, Double, Double), _ share: Double) -> Color {
            Color(red: hue.0 + (other.0 - hue.0) * share, green: hue.1 + (other.1 - hue.1) * share, blue: hue.2 + (other.2 - hue.2) * share)
        }
        return colors.isDark ? (mixed(with: (0.125, 0.133, 0.172), 0.70), mixed(with: (1, 1, 1), 0.62))
            : (mixed(with: (1, 1, 1), 0.82), mixed(with: (0, 0, 0), 0.38))
    }

    private var cardAboutIt: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.after.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(colors.text)
            Text("Thursday, 9:30 – 11:00 AM").font(.system(size: 11)).foregroundStyle(colors.soft).padding(.top, 2)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Image(systemName: "bell").font(.system(size: 10.5, weight: .medium)).foregroundStyle(colors.soft)
                Text("Remind me 1 hour before").font(.system(size: 11)).foregroundStyle(colors.text).fixedSize()
                Spacer(minLength: 0)
                Capsule().fill(progress.reminds ? Color(red: 0.20, green: 0.74, blue: 0.40) : colors.faint.opacity(0.55))
                    .frame(width: 28, height: 17)
                    .overlay(Circle().fill(.white).frame(width: 13, height: 13).offset(x: progress.reminds ? 5.5 : -5.5))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 15)
        .padding(.vertical, 11)
        .frame(width: Self.card.width, height: Self.card.height)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(colors.raised)
            .shadow(color: .black.opacity(colors.isDark ? 0.5 : 0.24), radius: 11, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(colors.line, lineWidth: 1))
        .offset(x: Self.card.minX, y: Self.card.minY - ExampleWindowMetrics.barHeight)
    }
}

// MARK: - Mail

/// A message, with an answer being written under it.
struct InboxWindow: View {
    static let size = CGSize(width: 640, height: 330)
    private static let listWidth: CGFloat = 196
    /// The field the answer goes in, from the window's top left.
    static let reply = CGRect(x: listWidth + 21, y: size.height - 120, width: size.width - listWidth - 41, height: 100)

    var colors: WindowColors
    var answer: String

    private struct Message {
        var from: String
        var subject: String
        var time: String
        var tint: Color
    }
    private static let messages = [
        Message(from: "Sam", subject: "Dinner on Friday?", time: "9:24", tint: Color(red: 0.95, green: 0.45, blue: 0.36)),
        Message(from: "Book club", subject: "Next month’s pick", time: "8:02", tint: Color(red: 0.13, green: 0.63, blue: 0.60)),
        Message(from: "Maya", subject: "Photos from the lake", time: "Sun", tint: Color(red: 0.55, green: 0.42, blue: 0.93)),
        Message(from: "Library", subject: "Your book is ready", time: "Sat", tint: Color(red: 0.27, green: 0.52, blue: 0.96)),
    ]

    var body: some View {
        ExampleWindow(title: "Inbox", colors: colors) {
            HStack(spacing: 0) {
                VStack(spacing: 2) {
                    ForEach(Array(Self.messages.enumerated()), id: \.offset) { row($0.element, isOpen: $0.offset == 0) }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(width: Self.listWidth)
                .background(colors.bar.opacity(0.7))
                Rectangle().fill(colors.line).frame(width: 1)
                openMessage
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func initial(_ message: Message, _ size: CGFloat) -> some View {
        Circle().fill(message.tint).frame(width: size, height: size)
            .overlay(Text(message.from.prefix(1)).font(.system(size: size * 0.46, weight: .semibold, design: .rounded)).foregroundStyle(.white))
    }

    private func row(_ message: Message, isOpen: Bool) -> some View {
        HStack(spacing: 9) {
            initial(message, 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.from).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(colors.text)
                    Spacer(minLength: 0)
                    Text(message.time).font(.system(size: 10.5)).foregroundStyle(colors.faint)
                }
                Text(message.subject).font(.system(size: 11.5)).foregroundStyle(colors.soft).lineLimit(1)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOpen ? colors.picked : .clear))
    }

    private var openMessage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.messages[0].subject).font(.system(size: 17, weight: .semibold)).foregroundStyle(colors.text)
            HStack(spacing: 8) {
                initial(Self.messages[0], 22)
                Text("Sam").font(.system(size: 12.5, weight: .medium)).foregroundStyle(colors.text)
                Text("to me").font(.system(size: 12)).foregroundStyle(colors.faint)
            }
            .padding(.top, 9)
            Text("Hi! We’re having a few friends over on Friday at seven. Can you make it? There will be far too much pasta.")
                .font(.system(size: 13)).lineSpacing(3).foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 11)
            Spacer(minLength: 0)
            field
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var field: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(colors.raised)
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(colors.field, lineWidth: 1.5)
            HStack(spacing: 1) {
                Text(answer).font(.system(size: 13)).foregroundStyle(colors.text)
                Rectangle().fill(colors.text).frame(width: 1.5, height: 16)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Text("Send").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(Capsule().fill(WindowColors.button))
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(height: Self.reply.height)
    }
}
#endif
