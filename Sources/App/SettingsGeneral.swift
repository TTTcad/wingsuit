import AppKit
import SwiftUI

// Settings › General: how Wingsuit looks, its sounds and notifications, opening at login, and updates
// (SettingsUpdates.swift).

struct GeneralSettingsTab: View {
    @ObservedObject var app: AppState
    let actions: SettingsActions
    @LocalState private var opensAtLogin = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Form {
            Section("Appearance") {
                LabeledContent {
                    AccentSwatches(selection: app.accent, choose: { app.setAccent($0) },
                                   openWheel: { actions.openColorWheel(app.accent) })
                } label: {
                    Text("Accent color")
                    Text("Also colors Claude’s cursor.")
                }
                Toggle(isOn: Binding(get: { app.glowsWhileWorking }, set: { app.setGlowsWhileWorking($0) })) {
                    Text("Glow while Claude works")
                    Text("The edge of the screen glows for as long as Claude is using it.")
                }
                if app.glowsWhileWorking {
                    Picker(selection: Binding(get: { app.glowStyle }, set: { app.setGlowStyle($0) })) {
                        ForEach(GlowStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    } label: {
                        Text("Glow style")
                        Text(app.glowStyle.detail + (reducesMotion ? " With Reduce Motion on, it stays still." : ""))
                    }
                }
                Toggle(isOn: Binding(get: { app.showsWhatClaudeDoes }, set: { app.setShowsWhatClaudeDoes($0) })) {
                    Text("Show what Claude is doing beside its cursor")
                    Text("In a few words, such as “Opening Settings”.")
                }
                Picker("Chat size", selection: Binding(get: { app.chatSize }, set: { app.setChatSize($0) })) {
                    ForEach(ChatSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .help("How big the chat and its text are.")
            }

            Section("Sounds and notifications") {
                Toggle("Play a sound when Claude needs your OK", isOn: Binding(get: { app.playsApprovalSound },
                                                                               set: { app.setPlaysApprovalSound($0) }))
                Toggle("Play a sound when Claude is done", isOn: Binding(get: { app.playsDoneSound },
                                                                         set: { app.setPlaysDoneSound($0) }))
                NotificationSettingsRows(app: app, notifier: app.notifier)
            }

            Section {
                Toggle("Open Wingsuit when you log in", isOn: Binding(get: { opensAtLogin }, set: { _ in
                    // It can show a dialog, so it waits until the switch has finished moving.
                    DispatchQueue.main.async {
                        actions.toggleOpenAtLogin()
                        opensAtLogin = actions.opensAtLogin()
                    }
                }))
            }

            UpdatesSettingsSection(app: app, updater: app.updater, setup: app.setup)
        }
        .onAppear { opensAtLogin = actions.opensAtLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // It may have been changed in System Settings meanwhile.
            opensAtLogin = actions.opensAtLogin()
        }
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
        panel.opensWhereTheUserIs()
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
