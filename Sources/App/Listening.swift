import AppKit
import Combine
import SwiftUI

// What goes with listening, besides the words: where it was started from, the sounds
// that say it starts and stops, and the dot at the top of the screen that shows it.

/// What started the listening going on.
enum VoiceSource: Equatable {
    /// The chat's microphone button. Listening ends after a pause.
    case microphoneButton
    /// The shortcut, held down. Listening ends when it is let go.
    case holdingShortcut
    /// A single press of the shortcut, or "Talk to Wingsuit" in the menu bar menu.
    /// Listening ends after a pause, or with another press.
    case pressOnce
    /// “Hey Wingsuit”: the listener takes down what follows, as for a single press of the shortcut.
    case wakeWord
    /// Listening on for a few seconds after a reply to something the user said. Nobody asked for it,
    /// so it gives way to whatever the user does, and ends quietly: typing ends it, and a press of the
    /// shortcut turns it into listening as after that press (see `PressWhileListeningOn`).
    case followUp

    /// Begun from anywhere, not from the chat: the chat can stay closed.
    var isFromAnywhere: Bool { self != .microphoneButton }

    /// Listening ends after a pause, and saying nothing is the way to change one's mind: nothing is said about it.
    var endsQuietlyWhenNothingIsSaid: Bool { self == .pressOnce || self == .wakeWord || self == .followUp }

    /// Pressing the shortcut sends what has been heard so far.
    var sendsWithShortcut: Bool { self == .pressOnce || self == .wakeWord }
}

/// Why voice can't work right now, as far as Wingsuit can tell.
enum VoiceProblem: Equatable {
    /// The microphone or Speech Recognition is turned off for Wingsuit in System Settings.
    case notAllowed
    /// Dictation was off when Wingsuit last listened. macOS recognises speech for apps only while it is on.
    case dictationOff
}

extension AppState {
    /// A single press of the shortcut talks. Otherwise the shortcut does what it does with "Press once
    /// to talk" off, since listening would only fail again: a tap opens the chat, and holding it down
    /// talks, or says why it can't.
    var pressOnceTalks: Bool { pressOnceToTalk && voiceProblem == nil }

    /// While Wingsuit listens, a press of the shortcut sends what was heard at once, as the chat's footnote says: after
    /// a single press of it, and after “Hey Wingsuit”, however the shortcut is set to work.
    var pressingShortcutSends: Bool {
        voiceSource.sendsWithShortcut && !pushToTalkActive && (pressOnceTalks || voiceSource == .wakeWord)
            && hotKeyWorks && !hotKeyIsSetAside
    }

    /// Two presses of the shortcut closer together than this, in seconds, are a double press.
    var doublePressInterval: Double { ShortcutPress.doublePressInterval(doubleClick: NSEvent.doubleClickInterval) }
}

// MARK: - Sounds

/// The soft sounds that say listening has started and stopped.
enum ListeningSound: String, Equatable {
    case start, stop

    /// One of macOS's own sounds, unlike the ones for Claude needing the user's OK (Tink) and being done (Glass).
    var soundName: String { self == .start ? "Pop" : "Bottle" }

    /// About how long it can be heard, in seconds. The microphone picks it up too.
    var length: Double { self == .start ? 0.3 : 0.35 }

    /// Soft: well below the sounds macOS itself plays.
    static let volume: Float = 0.3
}

@MainActor
enum ListeningSoundPlayer {
    private static var sounds: [ListeningSound: NSSound] = [:]

    /// Plays `sound`, except in the self-test's safe mode, which records sounds instead of playing them.
    static func play(_ sound: ListeningSound) {
        guard !SafeMode.isOn else { return }
        if sounds[sound] == nil {
            // A copy of its own, so its volume does not change the system sound's elsewhere.
            sounds[sound] = NSSound(named: NSSound.Name(sound.soundName))?.copy() as? NSSound
        }
        guard let player = sounds[sound] else { return }
        player.volume = ListeningSound.volume
        player.stop()
        player.play()
    }
}

// MARK: - The listening dot

/// A small dot at the top middle of the screen with the menu bar, where a notch would be. It shows
/// while Wingsuit is taking down what the user says, so they know when it can hear them. When every
/// display has Spaces of its own, each has a menu bar of its own too, and a dot.
@MainActor
final class ListeningDotController {
    static let diameter: CGFloat = 10

    /// What it shows.
    enum Mark {
        /// The dot, while Wingsuit listens.
        case dot
        /// An eye, while it watches the user do a task they teach it: the microphone is off then.
        case eye

        @MainActor var diameter: CGFloat { self == .dot ? ListeningDotController.diameter : 17 }
    }

    let mark: Mark

    init(mark: Mark = .dot) {
        self.mark = mark
    }

    /// Room around the dot for its glow and for it to swell with the voice.
    static let windowSize = CGSize(width: 40, height: 40)
    static let fadeDuration = 0.18

    /// A screen, as far as the dot is concerned. AppKit's coordinates: y grows upward.
    struct Screen: Equatable {
        var frame: CGRect
        /// How tall its menu bar is, as far as can be told from the space it takes up.
        var menuBarHeight: CGFloat
        /// How far its notch reaches down from the top; 0 without one.
        var notchHeight: CGFloat
    }

    let model = ListeningDotModel()
    /// One for each screen with a dot, the first for the screen with the menu bar.
    private var windows: [ListeningDotWindow] = []
    private var watchers: Set<AnyCancellable> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var wantsShowing = false
    /// Goes up whenever the dot is to show or go, so a late fade-out can tell it is out of date.
    private var serial = 0

    /// Stands in for the screens, and for whether each display has Spaces of its own. For the self-test.
    var screensForTesting: (screens: [Screen], separateSpaces: Bool)? {
        didSet { place() }
    }

    /// Its windows, to be left out of Wingsuit's own pictures of the screen.
    var windowNumbers: [Int] { windows.map(\.windowNumber) }
    /// The dot is on screen, or on its way. For the self-test.
    var isShowing: Bool { wantsShowing && !windows.isEmpty && windows.allSatisfy(\.isVisible) }
    /// Where its windows are, with the dot in the middle of each. For the self-test.
    var frames: [CGRect] { windows.map(\.frame) }
    /// The window on the screen with the menu bar, whether it is on screen or not. For the self-test.
    var windowForTesting: NSWindow? { windows.first }

    /// Shows the dot while `app` listens, in its colour, swelling gently with the voice. That includes the
    /// moments after “Hey Wingsuit” while Claude works, when “stop” may follow.
    func follow(_ app: AppState) {
        guard watchers.isEmpty else { return }
        follow(app.$voiceState.map { $0 == .starting || $0 == .listening }
            .combineLatest(app.wakeListener.$awaitsStopWord)
            .map { $0 || $1 }, accent: app.$accent)
        app.$voiceLevel
            .sink { [weak self] level in
                guard let self, self.wantsShowing else { return }
                self.model.level = level
            }
            .store(in: &watchers)
    }

    /// Shows while `isOn` says so, in the colour `accent` gives.
    func follow(_ isOn: some Publisher<Bool, Never>, accent: some Publisher<AccentColor, Never>) {
        guard watchers.isEmpty else { return }
        isOn.removeDuplicates()
            .sink { [weak self] on in self?.setShowing(on) }
            .store(in: &watchers)
        accent
            .sink { [weak self] accent in self?.model.accent = accent }
            .store(in: &watchers)

        model.reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Made now, and drawn while it is not showing, so that it fades in the first time as well.
        place()
        let screens = NotificationCenter.default
        observers.append((screens, screens.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                       object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }))
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                           object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        }))
    }

    private func setShowing(_ on: Bool) {
        guard on != wantsShowing else { return }
        wantsShowing = on
        serial += 1
        if on {
            model.level = 0
            place()
            for window in windows { window.orderFrontRegardless() }
            model.isOn = true    // it fades in from how it was last drawn: gone
        } else {
            model.isOn = false
            model.level = 0
            let current = serial
            Task { [weak self] in
                await snooze(Self.fadeDuration + 0.07)
                guard let self, !self.wantsShowing, self.serial == current else { return }
                for window in self.windows { window.orderOut(nil) }
            }
        }
    }

    private func makeWindow() -> ListeningDotWindow {
        let created = ListeningDotWindow(contentRect: CGRect(origin: .zero, size: Self.windowSize))
        let hosting: NSView = switch mark {
        case .dot: NSHostingView(rootView: ListeningDotView(model: model))
        case .eye: NSHostingView(rootView: WatchingEyeView(model: model))
        }
        hosting.frame = CGRect(origin: .zero, size: Self.windowSize)
        hosting.autoresizingMask = [.width, .height]
        created.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return created
    }

    /// At the top middle of the screen with the menu bar, or of each screen with one: in the middle
    /// of the menu bar, or just below the notch, where it can be seen.
    private func place() {
        let screens = screensForTesting?.screens ?? Self.currentScreens()
        let separateSpaces = screensForTesting?.separateSpaces ?? NSScreen.screensHaveSeparateSpaces
        let withDot = ListeningDotPlacement.screensWithDot(count: screens.count, separateSpaces: separateSpaces)
        while windows.count < withDot.count { windows.append(makeWindow()) }
        while windows.count > withDot.count { windows.removeLast().orderOut(nil) }

        let size = Self.windowSize
        for (window, screen) in zip(windows, screens[withDot]) {
            let center = ListeningDotPlacement.center(screen: screen.frame, menuBarHeight: screen.menuBarHeight,
                                                      notchHeight: screen.notchHeight, dotDiameter: mark.diameter,
                                                      fallbackMenuBarHeight: max(NSStatusBar.system.thickness, 24))
            let frame = CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                               width: size.width, height: size.height)
            if window.frame != frame { window.setFrame(frame, display: false) }
            // A screen that has just come along shows the dot too.
            if wantsShowing, !window.isVisible { window.orderFrontRegardless() }
        }
    }

    static func currentScreens() -> [Screen] {
        NSScreen.screens.map { screen in
            Screen(frame: screen.frame, menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY,
                   notchHeight: screen.safeAreaInsets.top)
        }
    }
}

final class ListeningDotModel: ObservableObject {
    @Published var isOn = false
    /// How loud the user is, from 0 to 1.
    @Published var level: Float = 0
    @Published var accent = AccentColor.standard
    /// With Reduce Motion on, the dot only fades in and out, and does not swell.
    @Published var reducesMotion = false
}

/// Never takes the keyboard or the mouse, and is not one of the windows Command-` goes through.
private final class ListeningDotWindow: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        // Above the menu bar, and over apps in full screen, on every Space: also over the games that fill
        // the screen with a window above the menu bar.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct ListeningDotView: View {
    @ObservedObject var model: ListeningDotModel

    var body: some View {
        let diameter = ListeningDotController.diameter
        let level = CGFloat(min(max(model.level.isFinite ? model.level : 0, 0), 1))
        let swell = model.reducesMotion ? 1 : 1 + 0.3 * level
        ZStack {
            // A soft glow in the accent colour, which reads on light, dark and colourful menu bars alike.
            Circle()
                .fill(RadialGradient(colors: [model.accent.start.opacity(0.75), model.accent.start.opacity(0)],
                                     center: .center, startRadius: diameter / 2 - 1, endRadius: diameter / 2 + 8))
                .frame(width: diameter + 16, height: diameter + 16)
                .opacity(0.7 + 0.3 * Double(level))
            Circle()
                .fill(model.accent.gradient)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.92), lineWidth: 1.25))
                .frame(width: diameter, height: diameter)
                // A hairline outside the white ring, for a light menu bar.
                .background(Circle().fill(Color.black.opacity(0.3)).frame(width: diameter + 1.2, height: diameter + 1.2))
        }
        .scaleEffect(model.isOn ? swell : (model.reducesMotion ? 1 : 0.4))
        .opacity(model.isOn ? 1 : 0)
        .animation(.easeOut(duration: ListeningDotController.fadeDuration), value: model.isOn)
        .animation(model.reducesMotion ? nil : .easeOut(duration: 0.12), value: model.level)
        .frame(width: ListeningDotController.windowSize.width, height: ListeningDotController.windowSize.height)
        .accessibilityHidden(true)
    }
}

/// An eye in place of the dot, just as large as what a menu bar has room for. It keeps still.
struct WatchingEyeView: View {
    @ObservedObject var model: ListeningDotModel

    var body: some View {
        let diameter = ListeningDotController.Mark.eye.diameter
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [model.accent.start.opacity(0.7), model.accent.start.opacity(0)],
                                     center: .center, startRadius: diameter / 2 - 1, endRadius: diameter / 2 + 7))
                .frame(width: diameter + 14, height: diameter + 14)
            Circle()
                .fill(model.accent.gradient)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.92), lineWidth: 1.25))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color.black.opacity(0.3)).frame(width: diameter + 1.2, height: diameter + 1.2))
            Image(systemName: "eye.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
        }
        .scaleEffect(model.isOn || model.reducesMotion ? 1 : 0.4)
        .opacity(model.isOn ? 1 : 0)
        .animation(.easeOut(duration: ListeningDotController.fadeDuration), value: model.isOn)
        .frame(width: ListeningDotController.windowSize.width, height: ListeningDotController.windowSize.height)
        .accessibilityHidden(true)
    }
}
