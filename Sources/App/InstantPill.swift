import AppKit
import SwiftUI

/// With the chat closed, a small pill at the top middle of the screen says what was done instantly, or the answer, and
/// fades by itself. It shows where the listening dot does, on the same screens and in the same colour; clicks go through
/// it, and it is never in pictures of the screen.
@MainActor
final class InstantPillController {
    /// Room around the pill for its shadow.
    static let shadowRoom: CGFloat = 16

    let model = InstantPillModel()
    private var windows: [InstantPillWindow] = []
    /// Goes up whenever the pill is to show or go, so a late fade can tell it is out of date.
    private var serial = 0
    private(set) var isShowing = false

    /// Stands in for the screens, and for whether each display has Spaces of its own. For the self-test.
    var screensForTesting: (screens: [ListeningDotController.Screen], separateSpaces: Bool)?
    /// Where the pills are, without the room for their shadow. For the self-test.
    var frames: [CGRect] { windows.map { $0.frame.insetBy(dx: Self.shadowRoom, dy: Self.shadowRoom) } }
    var windowNumbers: [Int] { windows.map(\.windowNumber) }

    /// Says `text` for `seconds`. `hasFailed`: something came to nothing.
    /// `scale`: that of the chat, as chosen in Settings.
    func show(_ text: String, seconds: Double, hasFailed: Bool, accent: AccentColor, scale: CGFloat = 1) {
        serial += 1
        let current = serial
        model.reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.accent = accent
        model.scale = scale
        model.text = text
        model.hasFailed = hasFailed
        place()
        isShowing = true
        // Drawn once while it can't be seen, so that it fades in the first time too.
        windows.forEach { $0.orderFrontRegardless() }
        model.isOn = true
        Task { [weak self] in
            await snooze(seconds)
            guard let self, self.serial == current else { return }
            self.hide()
        }
    }

    func hide() {
        guard isShowing else { return }
        isShowing = false
        serial += 1
        let current = serial
        model.isOn = false
        Task { [weak self] in
            await snooze(InstantPillView.fadeDuration + 0.07)
            guard let self, self.serial == current else { return }
            self.windows.forEach { $0.orderOut(nil) }
        }
    }

    private func place() {
        let screens = screensForTesting?.screens ?? ListeningDotController.currentScreens()
        let separateSpaces = screensForTesting?.separateSpaces ?? NSScreen.screensHaveSeparateSpaces
        let shown = screens[ListeningDotPlacement.screensWithDot(count: screens.count, separateSpaces: separateSpaces)]
        while windows.count < shown.count { windows.append(makeWindow()) }
        while windows.count > shown.count { windows.removeLast().orderOut(nil) }
        for (window, screen) in zip(windows, shown) {
            guard let content = window.contentView else { continue }
            content.layoutSubtreeIfNeeded()
            let size = content.fittingSize
            let frame = InstantPillPlacement.frame(size: CGSize(width: size.width - 2 * Self.shadowRoom, height: size.height - 2 * Self.shadowRoom),
                                                   screen: screen.frame, menuBarHeight: screen.menuBarHeight, notchHeight: screen.notchHeight,
                                                   dotDiameter: ListeningDotController.diameter,
                                                   fallbackMenuBarHeight: max(NSStatusBar.system.thickness, 24))
            window.setFrame(frame.insetBy(dx: -Self.shadowRoom, dy: -Self.shadowRoom), display: true)
        }
    }

    private func makeWindow() -> InstantPillWindow {
        let window = InstantPillWindow()
        window.contentView = NSHostingView(rootView: InstantPillView(model: model).padding(Self.shadowRoom))
        return window
    }

    /// Reads `text` out to those who use VoiceOver: a pill that fades, or a new line in the chat, is easy to miss.
    static func announce(_ text: String) {
        guard !SafeMode.isOn, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

@MainActor
final class InstantPillModel: ObservableObject {
    @Published var text = ""
    @Published var isOn = false
    @Published var hasFailed = false
    @Published var accent = AccentColor.standard
    /// How much larger than at the Standard chat size.
    @Published var scale: CGFloat = 1
    /// With Reduce Motion on, it only fades.
    @Published var reducesMotion = false
}

/// Never takes the keyboard or the mouse, as the listening dot doesn't.
private final class InstantPillWindow: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .screenSaver    // as the listening dot, above games that fill the screen
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        // Not in the pictures other apps take of the screen either, nor in what is shown in a call.
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct InstantPillView: View {
    @ObservedObject var model: InstantPillModel

    static let fadeDuration = 0.2
    /// The words take up at most this much of a line, in points; longer ones go on the next.
    static let widestText: CGFloat = 440

    /// As wide as the words on one line, as far as there is room.
    private var textWidth: CGFloat {
        let width = (model.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13 * model.scale, weight: .medium)]).width
        return min(ceil(width) + 1, Self.widestText * model.scale)
    }

    var body: some View {
        let scale = model.scale
        // Half the height of one line, so that its ends are round; and circular, as the continuous kind has flat bits there.
        let shape = RoundedRectangle(cornerRadius: 16 * scale, style: .circular)
        HStack(alignment: .firstTextBaseline, spacing: 7 * scale) {
            Image(systemName: model.hasFailed ? "bolt.slash.fill" : InstantWording.symbol)
                .font(.system(size: 11 * scale, weight: .semibold))
                .foregroundStyle(model.hasFailed ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(model.accent.gradient))
            Text(model.text)
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: textWidth, alignment: .leading)
        }
        .padding(.horizontal, 14 * scale)
        .padding(.vertical, 8 * scale)
        .background(shape.fill(Color(red: 0.09, green: 0.095, blue: 0.115).opacity(0.94)))
        .overlay(shape.strokeBorder(model.accent.start.opacity(0.55), lineWidth: 1))
        // Its colour glows softly around it, as the dot's does.
        .shadow(color: model.accent.start.opacity(0.35), radius: 9)
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        .scaleEffect(model.isOn || model.reducesMotion ? 1 : 0.94, anchor: .top)
        .opacity(model.isOn ? 1 : 0)
        .animation(.easeOut(duration: Self.fadeDuration), value: model.isOn)
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}
