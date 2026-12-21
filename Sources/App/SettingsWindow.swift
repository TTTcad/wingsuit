import AppKit
import Carbon.HIToolbox
import SwiftUI

// The Settings window: the shortcut, the voice, the look, Claude's model, sounds,
// and opening at login. It looks like any other Mac app's settings, light or dark
// as the Mac is, unlike the chat, which is always dark.

/// What the Settings window needs from parts of the app that show dialogs of their own.
struct SettingsActions {
    var chooseModel: (ModelOption) -> Void = { _ in }
    var chooseOtherModel: () -> Void = {}
    var opensAtLogin: () -> Bool = { false }
    var toggleOpenAtLogin: () -> Void = {}
    /// Shows the colour wheel, starting at the accent colour in use.
    var openColorWheel: (AccentColor) -> Void = { _ in }
}

final class SettingsWindow: NSWindow {
    /// Whether the window is on screen; dialogs opened from it leave the user there.
    static var isOpen: Bool {
        NSApp.windows.contains { $0 is SettingsWindow && $0.isVisible }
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
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 520, height: 760)
    /// On a small screen the window is shorter, and its contents scroll.
    static let minimumHeight: CGFloat = 300
    static let styleMask: NSWindow.StyleMask = [.titled, .closable]

    /// The size of the window's contents on a screen, title bar not included.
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
    private let wheel = AccentWheel()
    private(set) var window: SettingsWindow?

    init(app: AppState, actions: SettingsActions) {
        self.app = app
        self.actions = actions
        recorder = ShortcutRecorder(app: app)
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible { fit(window) }
        app.makeWayForSettings()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> SettingsWindow {
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                                    styleMask: Self.styleMask, backing: .buffered, defer: false)
        window.title = "Wingsuit Settings"
        window.isReleasedWhenClosed = false
        var actions = self.actions
        actions.openColorWheel = { [wheel, app] current in
            wheel.open(from: current) { app.setAccent($0) }
        }
        window.contentView = Self.hostingView(SettingsView(app: app, recorder: recorder, actions: actions))
        window.setContentSize(Self.contentSize(on: NSScreen.main))
        window.delegate = self
        window.center()
        return window
    }

    /// The window takes the size it is given, not the one its contents would like.
    static func hostingView(_ view: SettingsView) -> NSHostingView<SettingsView> {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = [.minSize, .maxSize]
        return hosting
    }

    /// Fits the window to the screen it opens on, keeping its top edge where it was.
    private func fit(_ window: NSWindow) {
        let screen = window.screen ?? NSScreen.main
        let wanted = Self.contentSize(on: screen)
        guard window.contentRect(forFrameRect: window.frame).size != wanted else { return }
        let top = window.frame.maxY
        window.setContentSize(wanted)
        var frame = window.frame
        frame.origin.y = top - frame.height
        if let screen { frame = window.constrainFrameRect(frame, to: screen) }
        window.setFrame(frame, display: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Keys pressed elsewhere must not become the shortcut.
        recorder.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        recorder.cancel()
        wheel.close()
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
    @Published private(set) var isRecording = false
    /// The modifiers held down so far, shown while the user is pressing them.
    @Published private(set) var heldModifiers: NSEvent.ModifierFlags = []
    /// Why the keys just pressed can't be the shortcut.
    @Published private(set) var problem: String?

    private let app: AppState
    private let systemShortcuts: () -> [SystemShortcut]
    private var known: [SystemShortcut] = []
    private var monitor: Any?

    init(app: AppState, systemShortcuts: @escaping () -> [SystemShortcut] = { SystemShortcut.enabled() }) {
        self.app = app
        self.systemShortcuts = systemShortcuts
    }

    /// What Reset goes back to: the shortcut a new Mac would start with.
    var standard: HotKeyChoice { HotKeyChoice.firstAvailable(systemShortcuts: systemShortcuts()) }

    func start() {
        guard !isRecording else { return }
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
            if let problem = app.useRecordedHotKey(choice, systemShortcuts: known) {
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
        problem = app.useRecordedHotKey(standard, systemShortcuts: systemShortcuts())
    }

    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        heldModifiers = []
    }
}

// MARK: - The window's contents

struct SettingsView: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder
    let actions: SettingsActions
    @LocalState private var opensAtLogin = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    ShortcutField(app: app, recorder: recorder)
                }
                Picker("Voice language", selection: Binding(get: { app.voiceLanguage },
                                                            set: { app.setVoiceLanguage($0) })) {
                    ForEach(VoiceLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
                Toggle("Open the chat while I talk", isOn: Binding(get: { app.opensBarWhileTalking },
                                                                   set: { app.setOpensBarWhileTalking($0) }))
            } header: {
                Text("Talking to Wingsuit")
            } footer: {
                Text(app.opensBarWhileTalking
                     ? "Tap the shortcut to open Wingsuit. Hold it to talk, and the chat opens while you do."
                     : "Tap the shortcut to open Wingsuit. Hold it to talk: the chat stays closed, and opens only if Claude needs you.")
                    .settingsFootnote()
            }

            Section {
                Picker("Ask before acting", selection: Binding(get: { app.askLevel }, set: { app.setAskLevel($0) })) {
                    ForEach(AskLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                Toggle("Show me how: move on by itself", isOn: Binding(get: { app.advancesStepsByItself },
                                                                      set: { app.setAdvancesStepsByItself($0) }))
                    .help("Wingsuit watches what you do, and once a quick check with Claude shows the step is done, the next one follows. Next Step works too.")
            } header: {
                Text("While Claude helps")
            } footer: {
                Text([app.askLevel.detail, app.askLevelNote].compactMap { $0 }.joined(separator: " "))
                    .settingsFootnote()
            }

            Section {
                LabeledContent("Model") {
                    HStack(spacing: 8) {
                        Picker("Model", selection: modelSelection) {
                            ForEach(modelOptions) { option in
                                Text(option.mayCostExtra ? "\(option.title) (may use paid credits)" : option.title)
                                    .tag(option.id)
                            }
                            if !modelOptions.contains(where: { $0.id == app.modelID }) {
                                Text(app.modelTitle).tag(app.modelID)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button("Other…") { actions.chooseOtherModel() }
                    }
                }
                Picker("Thinking", selection: Binding(get: { app.effort }, set: { app.setEffort($0) })) {
                    ForEach(EffortLevel.allCases, id: \.self) { level in
                        Text("\(level.title): \(level.detail)").tag(level)
                    }
                }
            } header: {
                Text("Claude")
            } footer: {
                Text(app.isBusy ? "You can change these once Claude is done." : "Changing these starts a new conversation.")
                    .settingsFootnote()
            }
            .disabled(app.isBusy)

            Section("General") {
                LabeledContent("Accent color") {
                    AccentSwatches(selection: app.accent, choose: { app.setAccent($0) },
                                   openWheel: { actions.openColorWheel(app.accent) })
                }
                Toggle("Play a sound when Claude needs your OK", isOn: Binding(get: { app.playsApprovalSound },
                                                                               set: { app.setPlaysApprovalSound($0) }))
                Toggle("Play a sound when Claude is done", isOn: Binding(get: { app.playsDoneSound },
                                                                         set: { app.setPlaysDoneSound($0) }))
                Toggle("Open Wingsuit when you log in", isOn: Binding(get: { opensAtLogin }, set: { _ in
                    // It can show a dialog, so it waits until the switch has finished moving.
                    DispatchQueue.main.async {
                        actions.toggleOpenAtLogin()
                        opensAtLogin = actions.opensAtLogin()
                    }
                }))
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: SettingsWindowController.size.width)
        .frame(minHeight: SettingsWindowController.minimumHeight, idealHeight: SettingsWindowController.size.height,
               maxHeight: SettingsWindowController.size.height)
        .onAppear { opensAtLogin = actions.opensAtLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // It may have been changed in System Settings meanwhile.
            opensAtLogin = actions.opensAtLogin()
        }
    }

    private var modelOptions: [ModelOption] { ModelCatalog.options(listed: app.listedModels) }

    private var modelSelection: Binding<String> {
        Binding(get: { app.modelID }, set: { id in
            guard id != app.modelID, let option = modelOptions.first(where: { $0.id == id }) else { return }
            // A model that can cost extra is confirmed in a dialog first.
            DispatchQueue.main.async { actions.chooseModel(option) }
        })
    }
}

private extension View {
    func settingsFootnote() -> some View {
        font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The shortcut, shown in a field. Clicking it records a new one.
struct ShortcutField: View {
    @ObservedObject var app: AppState
    @ObservedObject var recorder: ShortcutRecorder

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 8) {
                if recorder.isRecording {
                    Button("Cancel") { recorder.cancel() }
                } else if app.hotKey != recorder.standard {
                    Button("Reset") { recorder.reset() }
                        .help("Go back to \(recorder.standard.title)")
                }
                Button {
                    if recorder.isRecording { recorder.cancel() } else { recorder.start() }
                } label: {
                    Text(fieldText)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(recorder.isRecording && recorder.heldModifiers.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .frame(minWidth: 140)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(recorder.isRecording ? app.accent.start : Color(nsColor: .separatorColor),
                                              lineWidth: recorder.isRecording ? 2 : 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recorder.isRecording ? "Press the new shortcut, or Esc to cancel" : "Click, then press the new shortcut")
                .accessibilityLabel(recorder.isRecording ? "Recording a new shortcut" : "Shortcut: \(app.hotKey.spokenName)")
                .accessibilityHint(recorder.isRecording ? "Press the new shortcut, or Escape to cancel" : "Records a new shortcut")
            }
            if let note {
                Text(note.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(note.isProblem ? Color.red : Color.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300, alignment: .trailing)
            }
        }
    }

    private var fieldText: String {
        guard recorder.isRecording else { return app.hotKey.title }
        if recorder.heldModifiers.isEmpty { return "Press the new shortcut" }
        return HotKeyChoice.symbols(of: recorder.heldModifiers) + "…"
    }

    private var note: (text: String, isProblem: Bool)? {
        if let problem = recorder.problem { return (problem, true) }
        if recorder.isRecording { return ("Use ⌃, ⌥ or ⌘ with a key, for example ⌃⌥Space. Esc cancels.", false) }
        if !app.hotKeyWorks { return ("Another app is using \(app.hotKey.title). Click to record a different one.", true) }
        return nil
    }
}

/// A row of round swatches, one per ready-made accent colour, and then the colour wheel
/// for a colour of one's own.
struct AccentSwatches: View {
    let selection: AccentColor
    let choose: (AccentColor) -> Void
    var openWheel: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text(selection.title)
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
            ForEach(AccentColor.allCases) { choice in
                Button { choose(choice) } label: {
                    swatch(Circle().fill(choice.gradient), selected: choice == selection)
                }
                .buttonStyle(.plain)
                .help(choice.title)
                .accessibilityLabel(choice.title)
                .accessibilityAddTraits(choice == selection ? .isSelected : [])
            }
            Button(action: openWheel) {
                // The wheel's colours, with the colour picked on it inside once there is one.
                swatch(ZStack {
                    Circle().fill(AngularGradient(colors: Self.wheelColors, center: .center))
                    if isOwnColor {
                        Circle().fill(selection.gradient).padding(3.5)
                    }
                }, selected: isOwnColor)
            }
            .buttonStyle(.plain)
            .help("Pick any color on the color wheel")
            .accessibilityLabel(isOwnColor ? "Your own color" : "Color wheel")
            .accessibilityHint("Opens the color wheel")
            .accessibilityAddTraits(isOwnColor ? .isSelected : [])
        }
    }

    private var isOwnColor: Bool {
        if case .custom = selection { return true }
        return false
    }

    private static let wheelColors: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 0.75, brightness: 1)
    }

    private func swatch(_ fill: some View, selected: Bool) -> some View {
        fill
            .frame(width: 18, height: 18)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? Color.primary.opacity(0.75) : Color.clear, lineWidth: 2))
            .contentShape(Circle())
    }
}

/// The Mac's colour panel, opened on its colour wheel to pick an accent colour of one's own.
@MainActor
final class AccentWheel: NSObject {
    private var choose: ((AccentColor) -> Void)?

    func open(from current: AccentColor, choose: @escaping (AccentColor) -> Void) {
        let panel = NSColorPanel.shared
        // Not listening yet, so the colour it starts at is not taken as a choice.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.mode = .wheel
        let start = current.pickedRGB
        panel.color = NSColor(srgbRed: start.red, green: start.green, blue: start.blue, alpha: 1)
        self.choose = choose
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let color = AccentColor(picked: sender.color) else { return }
        choose?(color)
    }

    /// Puts the panel away when the Settings window closes.
    func close() {
        guard choose != nil else { return }
        choose = nil
        guard NSColorPanel.sharedColorPanelExists else { return }
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
        NSColorPanel.shared.orderOut(nil)
    }
}
