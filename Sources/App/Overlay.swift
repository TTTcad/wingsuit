import AppKit
import Combine
import SwiftUI

/// A circle Claude draws to show the user where to click.
struct HighlightItem: Identifiable, Equatable {
    let id = UUID()
    /// Position in points from the top-left corner of the display.
    var point: CGPoint
    var label: String
    /// Shown beside the circle when there is more than one.
    var number: Int?
    /// False when the step is something other than one click here, such as
    /// typing: clicking the spot then does not count as having done it.
    var clickCompletesStep = true
}

/// A brief ring where Claude has just clicked.
struct ClickRipple: Identifiable, Equatable {
    static let duration: TimeInterval = 0.55

    let id = UUID()
    var point: CGPoint
    var startedAt = Date()
}

/// Where a circle and its label go, shared by the drawing code and by the
/// code that keeps the floating bar out of their way.
enum HighlightGeometry {
    static let radius: CGFloat = 30
    static let smallestRadius: CGFloat = 13
    static let maximumLabelWidth: CGFloat = 300
    private static let edgeMargin: CGFloat = 10

    private static let labelFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 14, weight: .semibold)
        guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: rounded, size: 14) ?? base
    }()

    /// The width of a label's box, text and padding together.
    static func labelWidth(_ label: String) -> CGFloat {
        let text = (label as NSString).size(withAttributes: [.font: labelFont]).width
        return min(ceil(text) + 28, maximumLabelWidth)
    }

    /// The size of the ring. It shrinks near the edge of the screen, where the
    /// menu bar and the Dock are, so that the whole ring stays visible.
    static func ringRadius(for item: HighlightItem, in bounds: CGSize) -> CGFloat {
        let toEdge = min(item.point.x, item.point.y, bounds.width - item.point.x, bounds.height - item.point.y)
        return min(max(toEdge - 2, smallestRadius), radius)
    }

    /// The label sits under the circle, or above it near the bottom of the screen,
    /// and is nudged sideways so that it never runs off an edge.
    static func labelCenter(for item: HighlightItem, in bounds: CGSize) -> CGPoint {
        let half = labelWidth(item.label) / 2
        let ring = ringRadius(for: item, in: bounds)
        let below = item.point.y + ring + 30
        let above = item.point.y - ring - 30
        let y = below + 30 > bounds.height ? above : below
        let x = min(max(item.point.x, half + edgeMargin), max(bounds.width - half - edgeMargin, half + edgeMargin))
        return CGPoint(x: x, y: y)
    }

    /// The small number beside a circle, kept on screen even for a circle in a corner.
    static func badgeCenter(for item: HighlightItem, in bounds: CGSize) -> CGPoint {
        let ring = ringRadius(for: item, in: bounds)
        let x = item.point.x + ring - 4
        let y = item.point.y - ring + 4
        return CGPoint(x: min(max(x, 13), max(bounds.width - 13, 13)),
                       y: min(max(y, 13), max(bounds.height - 13, 13)))
    }

    /// Everything a circle occupies: the ring, its pulse and its label.
    static func occupiedRect(for item: HighlightItem, in bounds: CGSize) -> CGRect {
        let reach = radius * 2
        var rect = CGRect(x: item.point.x - reach, y: item.point.y - reach, width: reach * 2, height: reach * 2)
        if !item.label.isEmpty {
            let center = labelCenter(for: item, in: bounds)
            let width = labelWidth(item.label)
            rect = rect.union(CGRect(x: center.x - width / 2, y: center.y - 30, width: width, height: 60))
        }
        return rect
    }
}

@MainActor
final class OverlayModel: ObservableObject {
    @Published var highlights: [HighlightItem] = []
    @Published var ripples: [ClickRipple] = []
    /// A glow around the screen while Claude is in control.
    @Published var showsControlGlow = false
    @Published var accent = AccentColor.standard
    /// Chosen in Settings.
    @Published var glowStyle = GlowStyle.standard
    /// Reduce Motion is on in the accessibility settings: nothing in the glow moves.
    @Published var reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
}

/// A transparent, click-through window that covers one display. Circles, click
/// ripples, Claude's cursor and the "Claude is in control" glow are drawn in it.
@MainActor
final class OverlayController {
    static let highlightRadius = HighlightGeometry.radius

    let model = OverlayModel()
    /// Claude's own cursor, on top of everything else that is drawn.
    let cursor = ClaudeCursor()
    private var window: NSWindow?
    /// The display being drawn on.
    private(set) var displayID = CGMainDisplayID()
    /// Where that display was when the circles were drawn, and when Claude's cursor last went somewhere.
    private var boundsWhenDrawn = CGRect.null
    private var boundsWhenPointed = CGRect.null

    var windowNumber: Int? { window?.windowNumber }
    var hasHighlights: Bool { !model.highlights.isEmpty }
    /// The glow has been turned off and is fading out: the window stays up until it has.
    private(set) var glowIsFading = false
    /// Goes up whenever the glow is turned on or off, so a fade that has been overtaken leaves the window alone.
    private var glowSerial = 0
    /// Whether Claude has the screen, also where the user has turned the glow off.
    private var hasControl = false
    private var watchers: Set<AnyCancellable> = []

    init() {
        cursor.onScreenChanged = { [weak self] in self?.refreshVisibility() }
        // The cursor takes on the accent colour the moment it is chosen, as the rest does.
        model.$accent.sink { [weak self] accent in self?.cursor.accent = accent }.store(in: &watchers)
        model.$reducesMotion.sink { [weak self] reduces in self?.cursor.reducesMotion = reduces }.store(in: &watchers)
        // Reduce Motion can be switched on and off at any time. Each helper has one of these, and it goes with the helper.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    let reduces = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    if self?.model.reducesMotion != reduces { self?.model.reducesMotion = reduces }
                }
            }.store(in: &watchers)
    }

    /// The view the glow is drawn in, once the overlay has been shown. For the self-test.
    var glowViewForTesting: GlowLayerView? {
        func find(in view: NSView) -> GlowLayerView? {
            if let glow = view as? GlowLayerView { return glow }
            for subview in view.subviews { if let glow = find(in: subview) { return glow } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }

    /// Whether the overlay is on the screen, and lets every click through.
    var isShownClickThrough: Bool { window?.isVisible == true && window?.ignoresMouseEvents == true }

    /// Moves the drawing to another display. Circles belong to the display
    /// they were drawn on, so they do not come along, and nor does the cursor.
    func use(_ display: CGDirectDisplayID) {
        guard display != displayID else { return }
        displayID = display
        model.highlights = []
        model.ripples = []
        cursor.leaveAtOnce()
        refreshVisibility()
    }

    private func currentScreen() -> NSScreen? {
        Displays.screen(displayID) ?? NSScreen.screens.first
    }

    private func ensureWindow() -> NSWindow? {
        guard let screen = currentScreen() else { return nil }
        if let window {
            if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
            return window
        }
        let created = OverlayWindow(contentRect: screen.frame)
        created.contentView = OverlayContent(model: model, cursor: cursor.view, size: screen.frame.size)
        window = created
        return created
    }

    /// Shows the overlay only while there is something in it, a glow or a cursor fading out included.
    private func refreshVisibility() {
        let needed = !model.highlights.isEmpty || !model.ripples.isEmpty || model.showsControlGlow || glowIsFading
            || cursor.isOnScreen
        if needed {
            ensureWindow()?.orderFrontRegardless()
        } else {
            window?.orderOut(nil)
        }
    }

    /// A display was added, removed or changed. Returns true if circles were
    /// showing that no longer point at the right place; they have been removed.
    @discardableResult
    func screenParametersChanged() -> Bool {
        let isGone = Displays.screen(displayID) == nil
        if isGone { displayID = CGMainDisplayID() }
        let circlesAreOff = hasHighlights && (isGone || Displays.bounds(displayID) != boundsWhenDrawn)
        if circlesAreOff { clearHighlights() }
        // The cursor too would point at the wrong place. It comes back when it is used next.
        if isGone || Displays.bounds(displayID) != boundsWhenPointed { cursor.leaveAtOnce() }
        if let window, let screen = currentScreen() { window.setFrame(screen.frame, display: true) }
        return circlesAreOff
    }

    // MARK: What is drawn

    func showHighlights(_ items: [HighlightItem]) {
        boundsWhenDrawn = Displays.bounds(displayID)
        let numbered = items.count > 1
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
            model.highlights = items.enumerated().map { index, item in
                var item = item
                item.number = numbered ? index + 1 : nil
                return item
            }
        }
        refreshVisibility()
    }

    func clearHighlights() {
        guard !model.highlights.isEmpty else { return }
        model.highlights = []
        refreshVisibility()
    }

    /// The area each circle and its label take up, in AppKit's coordinates.
    func highlightAreas() -> [CGRect] {
        let bounds = Displays.bounds(displayID)
        return model.highlights.map { item in
            let local = HighlightGeometry.occupiedRect(for: item, in: bounds.size)
            return Displays.appKitRect(fromGlobal: local.offsetBy(dx: bounds.minX, dy: bounds.minY))
        }
    }

    /// The circle nearest to a point (in overlay coordinates) that contains it,
    /// or very nearly does.
    func highlight(containing point: CGPoint, tolerance: CGFloat = 16) -> HighlightItem? {
        func distance(_ item: HighlightItem) -> CGFloat { hypot(item.point.x - point.x, item.point.y - point.y) }
        return model.highlights
            .filter { distance($0) <= Self.highlightRadius + tolerance }
            .min { distance($0) < distance($1) }
    }

    /// Converts a point in AppKit's coordinates to the overlay's.
    func overlayPoint(fromAppKit point: CGPoint) -> CGPoint {
        let global = Displays.globalPoint(fromAppKit: point)
        let origin = Displays.bounds(displayID).origin
        return CGPoint(x: global.x - origin.x, y: global.y - origin.y)
    }

    /// Claude's cursor goes to a spot Claude is about to use, and says what for; see `ClaudeCursor.go`.
    func point(at spot: CGPoint, within limit: Double = CursorGlide.slowest, saying words: String? = nil) {
        boundsWhenPointed = Displays.bounds(displayID)
        cursor.go(to: spot, within: limit, saying: words)
    }

    /// Claude has clicked here, `times` in a row: its cursor presses, and a ring spreads, as the
    /// cursor gets there. The click itself was made without waiting for it.
    func clicked(at point: CGPoint, times: Int = 1) {
        let wait = cursor.timeToArrival
        cursor.press(times: times)
        guard wait > 0 else { return ripple(at: point) }
        let display = displayID
        Task { [weak self] in
            await snooze(wait)
            // Not on another display, where nothing was clicked.
            guard let self, self.displayID == display else { return }
            self.ripple(at: point)
        }
    }

    func ripple(at point: CGPoint) {
        let ripple = ClickRipple(point: point)
        model.ripples.append(ripple)
        refreshVisibility()
        Task { [weak self] in
            await snooze(0.7)
            guard let self else { return }
            self.model.ripples.removeAll { $0.id == ripple.id }
            self.refreshVisibility()
        }
    }

    /// Whether the edge of the screen may glow at all: the user can turn that off in Settings, also while Claude works.
    var allowsControlGlow = true {
        didSet { if allowsControlGlow != oldValue { showControlGlow(hasControl) } }
    }

    /// Whether Claude has the screen, which the glow says.
    func setControlGlow(_ on: Bool) {
        hasControl = on
        showControlGlow(on)
    }

    private func showControlGlow(_ wanted: Bool) {
        let on = wanted && allowsControlGlow
        guard model.showsControlGlow != on else { return }
        model.showsControlGlow = on
        glowSerial += 1
        // Turned off, it fades out as it faded in: the window it is drawn in stays until it has.
        glowIsFading = !on && window?.isVisible == true
        refreshVisibility()
        guard glowIsFading else { return }
        let serial = glowSerial
        Task { [weak self] in
            await snooze(GlowLayerView.fadeSeconds + 0.05)
            guard let self, self.glowSerial == serial else { return }
            self.glowIsFading = false
            self.refreshVisibility()
        }
    }
}

private final class OverlayWindow: NSWindow {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What fills the overlay: the glow, the rings and the circles, and Claude's cursor on top of them.
final class OverlayContent: NSView {
    init(model: OverlayModel, cursor: NSView, size: CGSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        for view in [NSHostingView(rootView: OverlayView(model: model)), cursor] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }
}

// MARK: - Drawing

struct OverlayView: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.clear

                ControlGlow(isOn: model.showsControlGlow, style: model.glowStyle, accent: model.accent,
                            reducesMotion: model.reducesMotion)
                    .frame(width: geometry.size.width, height: geometry.size.height)

                ForEach(model.ripples) { ripple in
                    RippleView(ripple: ripple)
                        .position(ripple.point)
                }

                ForEach(model.highlights) { item in
                    HighlightView(item: item, bounds: geometry.size)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .environment(\.accent, model.accent)
    }
}

// The moving parts below follow the clock instead of using repeating
// animations: a repeating animation also catches any change of position that
// happens while it starts, and would then move things back and forth for ever.
// (The glow around the screen moves only its opacity, with Core Animation: GlowLayer.swift.)

/// The glow is painted once into a small picture and stretched over the
/// screen. Being soft, it loses nothing by that, and showing one picture
/// costs far less than blurring a screen-sized shape many times a second.
@MainActor
enum GlowImage {
    /// How far the glow reaches in from the edge, in points, unless the style says otherwise.
    nonisolated static let depth: CGFloat = 34
    private struct Key: Hashable {
        var width: CGFloat
        var height: CGFloat
        var depth: Double
        /// Nil for a white one, whose colours come from elsewhere.
        var accent: AccentColor?
    }
    private static var cached: [Key: CGImage] = [:]

    /// The glow in the accent's colours, from the top left to the bottom right.
    static func image(for size: CGSize, accent: AccentColor, depth: Double = Double(depth)) -> CGImage? {
        image(Key(width: size.width, height: size.height, depth: depth, accent: accent))
    }

    /// The glow in white, to let colours through where it is.
    static func mask(for size: CGSize, depth: Double) -> CGImage? {
        image(Key(width: size.width, height: size.height, depth: depth, accent: nil))
    }

    private static func image(_ key: Key) -> CGImage? {
        if let known = cached[key] { return known }
        guard let made = make(key) else { return nil }
        if cached.count >= 6 { cached.removeAll() }    // a few displays, styles and colours at most
        cached[key] = made
        return made
    }

    private static func make(_ key: Key) -> CGImage? {
        let scale = 0.5
        let width = Int((Double(key.width) * scale).rounded())
        let height = Int((Double(key.height) * scale).rounded())
        guard width >= 4, height >= 4, key.depth > 0 else { return nil }
        let reach = key.depth * scale

        // The same two colours as the rest of the app, or white.
        let white: AccentColor.RGB = (1, 1, 1)
        let start = key.accent?.startRGB ?? white
        let end = key.accent?.endRGB ?? white

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let distance = Double(min(min(x, width - 1 - x), min(y, height - 1 - y)))
                if distance >= reach { continue }
                let nearness = 1 - distance / reach
                let alpha = 0.60 * nearness * nearness    // bright at the edge, with a long soft tail
                let mix = (Double(x) / Double(width - 1) + Double(y) / Double(height - 1)) / 2
                let offset = (y * width + x) * 4
                // Stored with colour already multiplied by opacity.
                pixels[offset] = UInt8((start.red + (end.red - start.red) * mix) * alpha * 255)
                pixels[offset + 1] = UInt8((start.green + (end.green - start.green) * mix) * alpha * 255)
                pixels[offset + 2] = UInt8((start.blue + (end.blue - start.blue) * mix) * alpha * 255)
                pixels[offset + 3] = UInt8(alpha * 255)
            }
        }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// A ring that spreads out and fades where Claude has just clicked.
private struct RippleView: View {
    let ripple: ClickRipple
    @Environment(\.accent) private var accent
    @Environment(\.heldTime) private var heldTime

    var body: some View {
        TimelineView(.animation) { context in
            let elapsed = (heldTime ?? context.date).timeIntervalSince(ripple.startedAt)
            let progress = min(max(elapsed / ClickRipple.duration, 0), 1)
            let eased = 1 - (1 - progress) * (1 - progress)
            Circle()
                .strokeBorder(accent.gradient, lineWidth: 3)
                .frame(width: 56, height: 56)
                .scaleEffect(0.2 + 0.8 * eased)
                .opacity(1 - eased)
        }
    }
}

private struct HighlightView: View {
    let item: HighlightItem
    let bounds: CGSize
    @Environment(\.accent) private var accent
    @Environment(\.heldTime) private var heldTime

    private var diameter: CGFloat { HighlightGeometry.ringRadius(for: item, in: bounds) * 2 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // A ring that keeps spreading outward, to catch the eye.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let time = (heldTime ?? context.date).timeIntervalSinceReferenceDate
                let progress = (time / 1.3).truncatingRemainder(dividingBy: 1)
                let eased = 1 - (1 - progress) * (1 - progress)
                Circle()
                    .stroke(accent.start, lineWidth: 3)
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1 + 0.9 * eased)
                    .opacity(0.7 * (1 - eased))
                    .position(item.point)
            }

            // The ring itself, with a dark outline so it shows on any background.
            Circle()
                .stroke(Color.black.opacity(0.45), lineWidth: 7)
                .frame(width: diameter, height: diameter)
                .position(item.point)
            Circle()
                .stroke(accent.gradient, lineWidth: 4)
                .frame(width: diameter, height: diameter)
                .shadow(color: accent.start.opacity(0.8), radius: 8)
                .position(item.point)

            if let number = item.number {
                Text("\(number)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(accent.gradient))
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
                    .position(HighlightGeometry.badgeCenter(for: item, in: bounds))
            }

            if !item.label.isEmpty {
                Text(item.label)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.black.opacity(0.82))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(accent.gradient, lineWidth: 1.5)
                    )
                    .frame(maxWidth: HighlightGeometry.maximumLabelWidth)
                    .position(HighlightGeometry.labelCenter(for: item, in: bounds))
            }
        }
    }
}

/// Colours shared by the floating bar and the overlay.
enum Palette {
    static let danger = Color(red: 1.00, green: 0.38, blue: 0.40)
    static let warning = Color(red: 1.00, green: 0.75, blue: 0.30)
    static let success = Color(red: 0.36, green: 0.86, blue: 0.58)
}

/// The colour of the chat's buttons, of the user's own messages and of the circles
/// on screen: always two shades that blend into each other. Chosen in Settings, from
/// six ready-made ones or on the colour wheel. Every pair is about as dark as the
/// first, so white text stays as easy to read.
enum AccentColor: Hashable, Identifiable, CaseIterable {
    case blue, purple, pink, orange, green, graphite
    /// A colour of the user's own, picked on the colour wheel, as 0xRRGGBB.
    case custom(Int)

    static let standard = AccentColor.blue

    /// The ready-made ones.
    static var allCases: [AccentColor] { [.blue, .purple, .pink, .orange, .green, .graphite] }

    var id: String { rawValue }

    /// How it is saved: a ready-made one's name, or "custom-" and the colour picked, like "custom-3A7BD5".
    var rawValue: String {
        switch self {
        case .blue: return "blue"
        case .purple: return "purple"
        case .pink: return "pink"
        case .orange: return "orange"
        case .green: return "green"
        case .graphite: return "graphite"
        case .custom(let picked): return String(format: "custom-%06X", picked & 0xFFFFFF)
        }
    }

    init?(rawValue: String) {
        if let readyMade = Self.allCases.first(where: { $0.rawValue == rawValue }) {
            self = readyMade
            return
        }
        let digits = rawValue.dropFirst("custom-".count)
        guard rawValue.hasPrefix("custom-"), digits.count == 6, digits.allSatisfy(\.isHexDigit),
              let picked = Int(digits, radix: 16) else { return nil }
        self = .custom(picked)
    }

    /// A colour picked on the wheel. Patterns, which have no red, green and blue, are not colours to pick.
    init?(picked color: NSColor) {
        guard color.type != .pattern, let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        self = .custom(byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent))
    }

    var title: String {
        switch self {
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .orange: return "Orange"
        case .green: return "Green"
        case .graphite: return "Graphite"
        case .custom: return "Custom"
        }
    }

    typealias RGB = (red: Double, green: Double, blue: Double)

    /// The colour as it was picked, for the colour wheel to start from.
    var pickedRGB: RGB {
        guard case .custom(let picked) = self else { return startRGB }
        return (Double(picked >> 16 & 0xFF) / 255, Double(picked >> 8 & 0xFF) / 255, Double(picked & 0xFF) / 255)
    }

    /// The first shade, at the top left.
    var startRGB: RGB {
        switch self {
        case .blue: return (0.30, 0.78, 1.00)
        case .purple: return (0.72, 0.50, 1.00)
        case .pink: return (1.00, 0.42, 0.66)
        case .orange: return (1.00, 0.60, 0.26)
        case .green: return (0.26, 0.84, 0.62)
        case .graphite: return (0.66, 0.70, 0.78)
        case .custom: return Self.readable(Self.visible(pickedRGB, atLeast: Self.darkestStart), darkerThan: 0.55)
        }
    }

    /// The second shade, at the bottom right.
    var endRGB: RGB {
        switch self {
        case .blue: return (0.54, 0.42, 1.00)
        case .purple: return (0.47, 0.32, 0.98)
        case .pink: return (0.78, 0.36, 1.00)
        case .orange: return (0.98, 0.36, 0.38)
        case .green: return (0.14, 0.66, 0.78)
        case .graphite: return (0.44, 0.48, 0.56)
        case .custom:
            // Like the ready-made ones: turned a little toward the next hue, and darker.
            let shade = Self.hsb(of: Self.visible(pickedRGB, atLeast: Self.darkestStart))
            let turned = Self.rgb(hue: (shade.hue + 0.07).truncatingRemainder(dividingBy: 1),
                                  saturation: min(1, shade.saturation * 1.05), brightness: shade.brightness * 0.8)
            return Self.readable(Self.visible(turned, atLeast: Self.darkestEnd), darkerThan: 0.40)
        }
    }

    /// How light a colour looks, from 0 (black) to 1 (white).
    static func luminance(_ color: RGB) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    /// `color`, darkened just enough for white text on it to stay easy to read.
    private static func readable(_ color: RGB, darkerThan limit: Double) -> RGB {
        guard luminance(color) > limit else { return color }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if luminance(scaled(color, middle)) > limit { high = middle } else { low = middle }
        }
        return scaled(color, low)
    }

    /// How dark a colour picked on the wheel may be, as `luminance` measures it. Darker
    /// ones would vanish against the dark chat. The ready-made colours are all lighter.
    static let darkestStart = 0.15
    static let darkestEnd = 0.10

    /// `color`, made lighter if it is darker than `floor`: brighter first, keeping
    /// its hue, and paler only if that is not enough, as with pure blue.
    private static func visible(_ color: RGB, atLeast floor: Double) -> RGB {
        guard luminance(color) < floor else { return color }
        /// The least change, from 0 to 1, that makes the colour light enough.
        func least(_ change: (Double) -> RGB) -> RGB {
            var low = 0.0, high = 1.0
            for _ in 0..<30 {
                let middle = (low + high) / 2
                if luminance(change(middle)) >= floor { high = middle } else { low = middle }
            }
            return change(high)
        }
        let brightest = max(color.red, color.green, color.blue)
        let brightened = brightest > 0 ? scaled(color, 1 / brightest) : color
        if brightest > 0, luminance(brightened) >= floor {
            return least { scaled(color, 1 + $0 * (1 / brightest - 1)) }
        }
        return least { mixed(brightened, with: (1, 1, 1), $0) }
    }

    private static func mixed(_ color: RGB, with other: RGB, _ amount: Double) -> RGB {
        (color.red + (other.red - color.red) * amount,
         color.green + (other.green - color.green) * amount,
         color.blue + (other.blue - color.blue) * amount)
    }

    private static func scaled(_ color: RGB, _ factor: Double) -> RGB {
        (color.red * factor, color.green * factor, color.blue * factor)
    }

    private static func hsb(of color: RGB) -> (hue: Double, saturation: Double, brightness: Double) {
        let brightest = max(color.red, color.green, color.blue), darkest = min(color.red, color.green, color.blue)
        let range = brightest - darkest
        var hue = 0.0
        if range > 0 {
            if brightest == color.red {
                hue = ((color.green - color.blue) / range).truncatingRemainder(dividingBy: 6)
            } else if brightest == color.green {
                hue = (color.blue - color.red) / range + 2
            } else {
                hue = (color.red - color.green) / range + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, brightest > 0 ? range / brightest : 0, brightest)
    }

    private static func rgb(hue: Double, saturation: Double, brightness: Double) -> RGB {
        let sector = hue * 6, whole = floor(sector), part = sector - whole
        let low = brightness * (1 - saturation)
        let falling = brightness * (1 - saturation * part), rising = brightness * (1 - saturation * (1 - part))
        switch Int(whole) % 6 {
        case 0: return (brightness, rising, low)
        case 1: return (falling, brightness, low)
        case 2: return (low, brightness, rising)
        case 3: return (low, falling, brightness)
        case 4: return (rising, low, brightness)
        default: return (brightness, low, falling)
        }
    }

    var start: Color { Color(red: startRGB.red, green: startRGB.green, blue: startRGB.blue) }
    var end: Color { Color(red: endRGB.red, green: endRGB.green, blue: endRGB.blue) }

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct AccentKey: EnvironmentKey {
    static let defaultValue = AccentColor.standard
}

extension EnvironmentValues {
    /// The accent colour chosen in Settings. Views that use it are drawn again when it changes.
    var accent: AccentColor {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}
