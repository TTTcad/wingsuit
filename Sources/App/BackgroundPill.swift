import AppKit
import Combine
import SwiftUI

// While Claude works in the background, nothing glows and no cursor shows over the app the user is in. A small pill at
// the top of the screen, in the menu bar, says that Claude is at work, from the moment it begins, and where. Where it would
// lie over an app instead, as below a notch or in full screen, it says so once, and then leaves that alone.

/// Where the pill goes: in the middle of the menu bar, or just below the notch, as the listening dot does.
enum BackgroundPillPlacement {
    /// How tall it is at the Standard chat size.
    static let height: CGFloat = 21

    /// How much bigger or smaller than that it is drawn. In a menu bar it never gets taller than that is.
    static func scale(chosen: CGFloat, menuBarHeight: CGFloat, notchHeight: CGFloat) -> CGFloat {
        guard notchHeight <= 0 else { return chosen }
        let bar = menuBarHeight >= ListeningDotPlacement.shortestMenuBar ? menuBarHeight : 24
        return min(chosen, max(bar - 2, 12) / height)
    }

    /// Its frame, in AppKit's coordinates, on whole points.
    static func frame(size: CGSize, screen: CGRect, menuBarHeight: CGFloat, notchHeight: CGFloat) -> CGRect {
        let center = ListeningDotPlacement.center(screen: screen, menuBarHeight: menuBarHeight, notchHeight: notchHeight, dotDiameter: size.height)
        return CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    /// Whether there is a menu bar for it to be in. Below a notch, or with a menu bar that hides itself, it lies over the top
    /// of the window in front, such as the address field of a browser.
    static func isInMenuBar(menuBarHeight: CGFloat, notchHeight: CGFloat) -> Bool {
        notchHeight <= 0 && menuBarHeight >= ListeningDotPlacement.shortestMenuBar
    }

    /// Whether the pointer is so near that the pill gets out of its way: the user wants what is behind it.
    static func isInTheWay(_ frame: CGRect, of pointer: CGPoint) -> Bool {
        frame.insetBy(dx: -18, dy: -10).contains(pointer)
    }
}

final class BackgroundPillModel: ObservableObject {
    @Published var isOn = false
    @Published var isInTheWay = false
    /// Something else shows in the same place for a moment.
    @Published var isAside = false
    @Published var accent = AccentColor.standard
}

struct BackgroundPillView: View {
    /// What it says. Not in the model: its window is made as wide as the words need, at once.
    let words: String
    @ObservedObject var model: BackgroundPillModel
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 6 * scale) {
            LogoMark()
                .fill(model.accent.gradient)
                .frame(width: 10.5 * scale, height: 10.5 * scale)
            Text(words)
                .font(.system(size: 11.5 * scale, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 9 * scale)
        .padding(.trailing, 11 * scale)
        .frame(height: BackgroundPillPlacement.height * scale)
        .background(Capsule().fill(Color.black.opacity(0.82)))
        .overlay(Capsule().strokeBorder(model.accent.gradient, lineWidth: 1))
        .opacity(model.isOn && !model.isAside ? model.isInTheWay ? 0.08 : 1 : 0)
        .animation(.easeOut(duration: BackgroundPillController.fadeDuration), value: model.isOn && !model.isAside)
        .animation(.easeOut(duration: 0.12), value: model.isInTheWay)
        .accessibilityHidden(true)    // the menu bar icon says the same
    }
}

/// Shows the pill while Claude works in the background. Clicks go through it, and it makes way for the pointer, and for
/// the listening dot, which shows in the same place.
@MainActor
final class BackgroundPillController {
    static let fadeDuration = 0.18

    let model = BackgroundPillModel()
    private var windows: [BackgroundPillWindow] = []
    private var chosenScale: CGFloat = 1
    private var watchers: Set<AnyCancellable> = []
    private var observer: NSObjectProtocol?
    private var wantsShowing = false
    /// What it says, also while it fades out.
    private(set) var words = ""
    /// Goes up whenever it is to show or go, so a late fade-out can tell it is out of date.
    private var serial = 0
    private var looking: Task<Void, Never>?

    /// Where the pointer is, in AppKit's coordinates. The self-test puts in a place of its own.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// Whether the app in front fills a screen, by that screen's frame.
    var isFilled: (CGRect) -> Bool = { frame in
        guard let display = NSScreen.screens.first(where: { $0.frame == frame })?.displayID else { return false }
        return FrontApp.fillsScreen(display) != .no
    }
    /// How long it shows over an app, in seconds, and since when it says what it says now.
    var showsOverAppsFor = 3.0
    private var saysSince = 0.0
    private var asideUntil = 0.0
    /// Stands in for the screens, and for whether each display has Spaces of its own. For the self-test.
    var screensForTesting: (screens: [ListeningDotController.Screen], separateSpaces: Bool)? { didSet { place() } }
    var isShowing: Bool { wantsShowing && !windows.isEmpty && windows.allSatisfy(\.isVisible) }
    var frames: [CGRect] { windows.map(\.frame) }
    /// How much of it shows on each screen, from 0 to 1.
    var shades: [CGFloat] { windows.map(\.alphaValue) }
    var windowForTesting: NSWindow? { windows.first }

    func follow(_ app: AppState) {
        guard watchers.isEmpty else { return }
        app.$accent.sink { [weak self] accent in self?.model.accent = accent }.store(in: &watchers)
        app.$chatSize.sink { [weak self] size in
            self?.chosenScale = size.scale
            self?.place()
        }.store(in: &watchers)
        // The listening dot shows in the very same place, and is what matters then.
        let hears = app.$voiceState.map { $0 == .starting || $0 == .listening }.combineLatest(app.wakeListener.$awaitsStopWord).map { $0 || $1 }
        app.$backgroundApp.combineLatest(app.$leavesScreenToUser, app.$needsScreen, hears)
            .combineLatest(app.$helpers)
            .map { claude, helpers -> String? in
                let (name, isOn, needsScreen, hears) = claude
                if hears || !isOn && helpers.isEmpty { return nil }
                return needsScreen ? BackgroundWording.needsScreen : HelperWording.pill(HelperOnShow.apps(name, helpers))
            }
            .removeDuplicates()
            .sink { [weak self] words in self?.show(words) }
            .store(in: &watchers)
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    /// Says that Claude works in the background, and where, or, with nil, no longer does.
    func show(_ text: String?) {
        serial += 1
        if let text {
            // Before it shows, so that it never shows what it said before.
            words = text
            wantsShowing = true
            saysSince = ProcessInfo.processInfo.systemUptime
            for window in windows { window.setQuiet(false, atOnce: true) }
            place()
            for window in windows { window.orderFrontRegardless() }
            model.isOn = true
            makeWayForPointer()
        } else {
            guard wantsShowing else { return }
            wantsShowing = false
            model.isOn = false
            looking?.cancel()
            looking = nil
            let current = serial
            Task { [weak self] in
                await snooze(Self.fadeDuration + 0.07)
                guard let self, !self.wantsShowing, self.serial == current else { return }
                for window in self.windows { window.orderOut(nil) }
            }
        }
    }

    /// Leaves its place at the top of the screen to something else for so many seconds, such as what else is said there.
    func giveWay(for seconds: Double) {
        asideUntil = max(asideUntil, ProcessInfo.processInfo.systemUptime + seconds)
        model.isAside = true
    }

    /// Looks where the pointer is a few times a second, for as long as the pill shows.
    private func makeWayForPointer() {
        guard looking == nil else { return }
        looking = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self, self.wantsShowing else { return }
                if round % 5 == 0 { self.leaveAppsAlone() }
                round += 1
                let pointer = self.pointer()
                let isInTheWay = self.windows.contains { BackgroundPillPlacement.isInTheWay($0.frame, of: pointer) }
                if self.model.isInTheWay != isInTheWay { self.model.isInTheWay = isInTheWay }
                if self.model.isAside, ProcessInfo.processInfo.systemUptime >= self.asideUntil { self.model.isAside = false }
                await snooze(0.1)
            }
        }
    }

    /// Once it has been said for a moment that Claude works there, nothing lies over a window, a film or a game any more. The
    /// menu bar icon still says it.
    private func leaveAppsAlone() {
        let hasBeenSaid = ProcessInfo.processInfo.systemUptime - saysSince >= showsOverAppsFor
        for window in windows { window.setQuiet(hasBeenSaid && (!window.isInMenuBar || isFilled(window.screenFrame))) }
    }

    private func place() {
        guard wantsShowing || !windows.isEmpty else { return }
        let screens = screensForTesting?.screens ?? ListeningDotController.currentScreens()
        let separateSpaces = screensForTesting?.separateSpaces ?? NSScreen.screensHaveSeparateSpaces
        // As the listening dot: on every screen with a menu bar.
        let with = ListeningDotPlacement.screensWithDot(count: screens.count, separateSpaces: separateSpaces)
        while windows.count < with.count { windows.append(BackgroundPillWindow()) }
        while windows.count > with.count { windows.removeLast().orderOut(nil) }
        for (window, screen) in zip(windows, screens[with]) {
            let scale = BackgroundPillPlacement.scale(chosen: chosenScale, menuBarHeight: screen.menuBarHeight, notchHeight: screen.notchHeight)
            let view = BackgroundPillView(words: words, model: model, scale: scale)
            let hosting: NSHostingView<BackgroundPillView>
            if let known = window.contentView as? NSHostingView<BackgroundPillView> {
                hosting = known
                hosting.rootView = view
            } else {
                hosting = NSHostingView(rootView: view)
                window.contentView = hosting
            }
            let size = hosting.fittingSize
            let frame = BackgroundPillPlacement.frame(size: CGSize(width: ceil(size.width), height: ceil(size.height)), screen: screen.frame,
                                                      menuBarHeight: screen.menuBarHeight, notchHeight: screen.notchHeight)
            if window.frame != frame { window.setFrame(frame, display: true) }
            window.screenFrame = screen.frame
            window.isInMenuBar = BackgroundPillPlacement.isInMenuBar(menuBarHeight: screen.menuBarHeight, notchHeight: screen.notchHeight)
            // A screen that has just come along shows it too.
            if wantsShowing, !window.isVisible { window.orderFrontRegardless() }
        }
    }
}

/// Never takes the keyboard or the mouse, and is not one of the windows Command-` goes through.
private final class BackgroundPillWindow: NSPanel {
    /// The screen it is on, and whether it is in the menu bar there.
    var screenFrame = CGRect.zero
    var isInMenuBar = true
    private var isQuiet = false

    /// Fades out, or back in.
    func setQuiet(_ quiet: Bool, atOnce: Bool = false) {
        guard quiet != isQuiet else { return }
        isQuiet = quiet
        NSAnimationContext.runAnimationGroup { context in
            context.duration = atOnce ? 0 : 0.4
            animator().alphaValue = quiet ? 0 : 1
        }
    }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 160, height: 22), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        // Above the menu bar, and over apps in full screen, on every Space: also over the games that fill the screen with a
        // window above the menu bar, as the listening dot.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        // What Claude does for the user is none of the business of those they share the screen with, as in a call.
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
