import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

// The Settings window, in tabs: General, Voice, Claude, Memory, Privacy and Saved, each in a
// file of its own (SettingsGeneral.swift and so on), under a row of tabs like the toolbar of
// any other Mac app's settings. It is light or dark as the Mac is, unlike the chat, which is
// always dark.

/// What the Settings window needs from parts of the app that show dialogs of their own.
struct SettingsActions {
    var chooseModel: (ModelOption) -> Void = { _ in }
    var chooseOtherModel: () -> Void = {}
    var opensAtLogin: () -> Bool = { false }
    var toggleOpenAtLogin: () -> Void = {}
    /// Shows the colour wheel, starting at the accent colour in use.
    var openColorWheel: (AccentColor) -> Void = { _ in }
    /// Asks before everything remembered is deleted, and answers true to go ahead.
    /// Nil: the usual question, in a dialog.
    var confirmForgetEverything: ((_ count: Int, _ answer: @escaping (Bool) -> Void) -> Void)?
    /// Asks before one memory is deleted, given its text, and answers true to go ahead.
    /// Nil: the usual question, in a dialog.
    var confirmDeleteMemory: ((_ text: String, _ answer: @escaping (Bool) -> Void) -> Void)?
}

final class SettingsWindow: NSWindow {
    /// Whether the window is on screen; dialogs opened from it leave the user there.
    static var isOpen: Bool {
        NSApp.windows.contains { $0 is SettingsWindow && $0.isVisible }
    }

    /// The tabs it shows. Its title is the tab on show, as in other Mac apps' settings.
    private(set) var tabs: SettingsTabSelection?
    private var tabWatch: AnyCancellable?

    func follow(_ tabs: SettingsTabSelection) {
        self.tabs = tabs
        tabWatch = tabs.$current.sink { [weak self] tab in self?.title = tab.title }
    }

    // MARK: As tall as the tab on show

    /// How tall the tabs and the settings of the tab on show would like to be, all of them in
    /// sight. Nil until known, and on macOS 14, which doesn't tell: the window is then as tall as
    /// the screen allows.
    private(set) var wantedHeight: CGFloat?
    /// For the snapshots and the self-test: as much height as a small screen would leave.
    /// Nil: as much as the window's own screen leaves.
    var heightLimit: CGFloat?

    /// The height for the window's contents: as tall as the tab on show would like, as far as
    /// the screen allows, never under the minimum. What doesn't fit scrolls.
    var fittingHeight: CGFloat {
        let limit = heightLimit ?? SettingsWindowController.contentSize(on: screen ?? NSScreen.main).height
        return max(SettingsWindowController.minimumHeight, min(limit, wantedHeight ?? limit))
    }

    /// The tab on show would like `height`, measured while the window was laid out.
    func want(height: CGFloat) {
        let height = height.rounded(.up)
        guard height != wantedHeight else { return }
        wantedHeight = height
        // Once that is over: resizing in the middle of it would lay the window out again inside it.
        // Before the window opens, `fitHeight` is called straight away instead.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitHeight(animated: self.isKeyWindow && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    /// Makes the window as tall as `fittingHeight`, keeping its top edge where it is.
    func fitHeight(animated: Bool) {
        let current = contentRect(forFrameRect: frame)
        let height = fittingHeight
        guard abs(current.height - height) >= 0.5 else { return }
        var target = frameRect(forContentRect: NSRect(x: 0, y: 0, width: current.width, height: height))
        target.origin = NSPoint(x: frame.minX, y: frame.maxY - target.height)
        if let screen { target = constrainFrameRect(target, to: screen) }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                animator().setFrame(target, display: true)
            }
        } else {
            setFrame(target, display: isVisible)
        }
    }

    /// The app has no menu bar of its own, so ⌘W is handled here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(SystemShortcut.relevantModifiers)
        // shortcutLetter also finds the W on layouts such as Greek, as the chat does.
        if flags == .command, AppState.shortcutLetter(event) == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌃Tab goes to the next tab and ⌃⇧Tab to the one before, as in any window with tabs, wherever
    /// the keyboard is in the window. While a shortcut is recorded, the recorder has the keys first.
    override func sendEvent(_ event: NSEvent) {
        if let steps = Self.tabSteps(event), let tabs {
            tabs.move(by: steps)
            return
        }
        super.sendEvent(event)
    }

    /// How many tabs a key moves along: 1 for ⌃Tab, -1 for ⌃⇧Tab, nil for any other key.
    static func tabSteps(_ event: NSEvent) -> Int? {
        guard event.type == .keyDown, Int(event.keyCode) == kVK_Tab else { return nil }
        switch event.modifierFlags.intersection(SystemShortcut.relevantModifiers) {
        case [.control]: return 1
        case [.control, .shift]: return -1
        default: return nil
        }
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// The most the tabs and what is in them take, title bar not included. Each tab makes the
    /// window as tall as it needs, up to this, or less on a small screen; what doesn't fit scrolls.
    static let size = NSSize(width: 520, height: 760)
    /// On a small screen the window is shorter, and its contents scroll; a tab with little in it
    /// makes it short too. Never shorter than this.
    static let minimumHeight: CGFloat = 220
    static let styleMask: NSWindow.StyleMask = [.titled, .closable]

    /// The most room for the window's contents on a screen, title bar not included.
    static func contentSize(on screen: NSScreen?) -> NSSize {
        contentSize(visibleHeight: screen?.visibleFrame.height)
    }

    /// `visibleHeight`: how much of the screen's height windows can use.
    static func contentSize(visibleHeight: CGFloat?) -> NSSize {
        guard let visibleHeight else { return size }
        let titleBar = NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: size), styleMask: styleMask).height - size.height
        let height = min(size.height, (visibleHeight - titleBar).rounded(.down))
        return NSSize(width: size.width, height: max(minimumHeight, height))
    }

    private let app: AppState
    private let actions: SettingsActions
    let recorder: ShortcutRecorder
    let selectionRecorder: ShortcutRecorder
    private let wheel = AccentWheel()
    private(set) var window: SettingsWindow?
    private var tabWatch: AnyCancellable?

    init(app: AppState, actions: SettingsActions) {
        self.app = app
        self.actions = actions
        recorder = ShortcutRecorder(app: app)
        selectionRecorder = ShortcutRecorder(app: app, target: .selection)
        super.init()
        tabWatch = app.settingsTabs.$current.sink { [weak self] tab in
            // The shortcuts are recorded only while their fields show: keys pressed on another
            // tab, such as in the field that adds a memory, must not become a shortcut.
            guard tab != .voice else { return }
            self?.recorder.cancel()
            self?.selectionRecorder.cancel()
        }
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible {
            // Up to date first, such as at another tab than when it closed, so it opens at the right height.
            window.contentView?.layoutSubtreeIfNeeded()
            window.fitHeight(animated: false)
        }
        // The apps that are open, for "Add App", are watched again if the window closed at Privacy.
        if app.settingsTabs.current == .privacy { app.offLimits.startWatchingRunningApps() }
        app.makeWayForSettings()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> SettingsWindow {
        var actions = self.actions
        actions.openColorWheel = { [wheel, app] current in
            wheel.open(from: current) { app.setAccent($0) }
        }
        let window = Self.makeWindow(app: app, view: SettingsView(app: app, recorder: recorder, actions: actions,
                                                                  selectionRecorder: selectionRecorder))
        window.delegate = self
        window.center()
        return window
    }

    /// A Settings window as the app shows it, not yet on screen, as tall as its tab would like;
    /// the snapshots and the self-test use it too.
    static func makeWindow(app: AppState, view: SettingsView) -> SettingsWindow {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask,
                                    backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // The row of tabs carries on from the title bar, as a toolbar does.
        window.titlebarAppearsTransparent = true
        var view = view
        view.wantsHeight = { [weak window] height in window?.want(height: height) }
        window.contentView = hostingView(view)
        window.follow(app.settingsTabs)
        window.contentView?.layoutSubtreeIfNeeded()
        window.fitHeight(animated: false)
        return window
    }

    /// The window takes the size it is given, not the one its contents would like.
    static func hostingView(_ view: SettingsView) -> NSHostingView<SettingsView> {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = [.minSize, .maxSize]
        return hosting
    }

    func windowDidResignKey(_ notification: Notification) {
        // Keys pressed elsewhere must not become the shortcut.
        recorder.cancel()
        selectionRecorder.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        recorder.cancel()
        selectionRecorder.cancel()
        wheel.close()
        // Closing doesn't take the tab away, so it doesn't stop watching by itself.
        app.offLimits.stopWatchingRunningApps()
        // Back to the app the user was in before, once the window has gone.
        DispatchQueue.main.async {
            guard !NSApp.windows.contains(where: { $0.isKeyWindow && $0.isVisible }) else { return }
            ActiveApp.giveBack()
        }
    }
}

// MARK: - Recording a new shortcut

/// Records the keys for a new shortcut: the user clicks the field and presses them.
/// The old shortcut is switched off meanwhile, so pressing it again is recorded too.
@MainActor
final class ShortcutRecorder: ObservableObject {
    /// Which shortcut it records.
    enum Target {
        /// The one that opens Wingsuit, and is held to talk.
        case main
        /// The one that asks about selected text.
        case selection
    }

    @Published private(set) var isRecording = false
    /// The modifiers held down so far, shown while the user is pressing them.
    @Published private(set) var heldModifiers: NSEvent.ModifierFlags = []
    /// Why the keys just pressed can't be the shortcut.
    @Published private(set) var problem: String?

    let target: Target
    private let app: AppState
    private let systemShortcuts: () -> [SystemShortcut]
    private var known: [SystemShortcut] = []
    private var monitor: Any?
    /// Only one shortcut is recorded at a time.
    private static weak var recording: ShortcutRecorder?

    init(app: AppState, target: Target = .main, systemShortcuts: @escaping () -> [SystemShortcut] = { SystemShortcut.enabled() }) {
        self.app = app
        self.target = target
        self.systemShortcuts = systemShortcuts
    }

    /// What Reset goes back to: the shortcut a new Mac would start with.
    var standard: HotKeyChoice {
        switch target {
        case .main: return HotKeyChoice.firstAvailable(systemShortcuts: systemShortcuts())
        case .selection: return HotKeyChoice.standardForSelection(besides: app.hotKey, systemShortcuts: systemShortcuts())
        }
    }

    private func use(_ choice: HotKeyChoice, systemShortcuts: [SystemShortcut]) -> String? {
        switch target {
        case .main: return app.useRecordedHotKey(choice, systemShortcuts: systemShortcuts)
        case .selection: return app.useRecordedSelectionHotKey(choice, systemShortcuts: systemShortcuts)
        }
    }

    func start() {
        guard !isRecording else { return }
        if let other = Self.recording, other !== self { other.cancel() }
        Self.recording = self
        known = systemShortcuts()
        problem = nil
        heldModifiers = []
        isRecording = true
        app.setHotKeyAside(true)
        // The self-test hands its keys to `handle` itself.
        if monitor == nil, !SafeMode.isOn {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self else { return event }
                return MainActor.assumeIsolated { self.handle(event) } ? nil : event
            }
        }
    }

    /// Takes a key pressed while recording. Returns true if it was used up.
    @discardableResult
    func handle(_ event: NSEvent) -> Bool {
        // Keys that Claude presses while it works are not the user's choice.
        guard isRecording, !InputController.isClaudes(event) else { return false }
        let flags = event.modifierFlags.intersection(SystemShortcut.relevantModifiers)
        switch event.type {
        case .flagsChanged:
            heldModifiers = flags
            return false
        case .keyDown:
            if event.isARepeat { return true }
            if Int(event.keyCode) == kVK_Escape, flags.isEmpty {
                cancel()
                return true
            }
            let choice = HotKeyChoice(keyCode: UInt32(event.keyCode), modifiers: flags)
            if let problem = use(choice, systemShortcuts: known) {
                self.problem = problem
                heldModifiers = []
            } else {
                stopListening()
                problem = nil
            }
            return true
        default:
            return false
        }
    }

    /// Stops recording; the shortcut in use stays as it was.
    func cancel() {
        guard isRecording else { return }
        stopListening()
        problem = nil
        app.setHotKeyAside(false)
    }

    func reset() {
        cancel()
        problem = use(standard, systemShortcuts: systemShortcuts())
    }

    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        heldModifiers = []
        if Self.recording === self { Self.recording = nil }
    }
}

// MARK: - The window's contents

/// The row of tabs, and under it the settings of the tab on show.
struct SettingsView: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder
    let actions: SettingsActions
    /// Records the shortcut for selected text. Without one, its row is left out.
    var selectionRecorder: ShortcutRecorder?
    /// Told how tall the tabs and the settings of the tab on show would like to be; the window fits it.
    var wantsHeight: (@MainActor (CGFloat) -> Void)?
    @ObservedObject private var tabs: SettingsTabSelection

    init(app: AppState, recorder: ShortcutRecorder, actions: SettingsActions, selectionRecorder: ShortcutRecorder? = nil) {
        self.app = app
        self.recorder = recorder
        self.actions = actions
        self.selectionRecorder = selectionRecorder
        tabs = app.settingsTabs
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabBar(selection: tabs.current, accent: app.accent) { tabs.show($0) }
            Divider()
            page
                .formStyle(.grouped)
                .toggleStyle(.switch)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(FormHeightReader { height in
                    // The row of tabs, and the line under it.
                    wantsHeight?(SettingsTabBar.height + 1 + height)
                })
        }
        .frame(width: SettingsWindowController.size.width)
        .frame(minHeight: SettingsWindowController.minimumHeight, idealHeight: SettingsWindowController.size.height,
               maxHeight: SettingsWindowController.size.height)
        .onReceive(app.memory.$wantsToBeShown) { wanted in
            // Opened from the line in the chat that says Claude saved something; the tab scrolls to the top.
            guard wanted else { return }
            DispatchQueue.main.async { tabs.show(.memory) }
        }
    }

    /// The settings of the tab on show, each tab in its own file.
    @ViewBuilder
    private var page: some View {
        switch tabs.current {
        case .general:
            GeneralSettingsTab(app: app, actions: actions)
        case .voice:
            VoiceSettingsTab(app: app, recorder: recorder, selectionRecorder: selectionRecorder)
        case .claude:
            ClaudeSettingsTab(app: app, actions: actions)
        case .memory:
            MemorySettingsTab(memory: app.memory, actions: actions)
        case .privacy:
            PrivacySettingsTab(app: app)
        case .saved:
            SavedSettingsTab(app: app)
        }
    }
}

/// Reads how tall all the settings of a tab are, scrolled or not, whenever that changes. macOS 14
/// doesn't tell: the window stays as tall as the screen allows there.
private struct FormHeightReader: ViewModifier {
    let report: @MainActor (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { geometry in
                geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            }, action: { _, height in
                // Nothing laid out yet is no size to go by.
                if height > 0 { report(height) }
            })
        } else {
            content
        }
    }
}

extension View {
    /// A note under a section of Settings.
    func settingsFootnote() -> some View {
        font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
