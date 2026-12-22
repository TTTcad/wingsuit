import AppKit
import Combine
import SwiftUI

// How much of the user's Claude plan is used, where it shows: a section of Settings › Claude, and a line in
// the menu bar menu that leads there. And the switch beside it for looking things up on the web.

// MARK: - Settings › Claude

/// “Look things up on the web”.
struct WebLookupToggle: View {
    @ObservedObject var app: AppState

    var body: some View {
        Toggle(isOn: Binding(get: { app.looksThingsUp }, set: { app.setLooksThingsUp($0) })) {
            Text(WebLookup.settingTitle)
            Text(WebLookup.settingDetail + (app.isBusy ? " You can change this once Claude is done."
                                            : " Changing this starts a new conversation."))
        }
        .disabled(app.isBusy)
    }
}

/// A slim bar for each limit of the plan, as the server sends them. Nothing at all while there is nothing to show.
struct PlanUsageSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var store: PlanUsageStore

    /// Settings scrolls here when the line in the menu is clicked.
    static let anchor = "planUsage"

    var body: some View {
        let now = Date()
        if let usage = store.shown(at: now) {
            Section {
                ForEach(Array(usage.meters.enumerated()), id: \.offset) { _, meter in
                    PlanUsageRow(meter: meter, accent: app.accent, now: now)
                }
            } header: {
                Text(PlanUsageWording.sectionTitle)
            } footer: {
                Text(PlanUsageWording.footnote(usage))
                    .settingsFootnote()
                    .id(Self.anchor)
            }
        }
    }
}

/// “This week, all models”, how much of it is used and when it starts again, and the bar.
struct PlanUsageRow: View {
    let meter: PlanUsage.Meter
    let accent: AccentColor
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(PlanUsageWording.title(meter))
                Spacer(minLength: 8)
                // Never by its color alone.
                if meter.severity != .normal {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PlanUsageBar.color(meter.severity, accent: accent))
                }
                Text(PlanUsageWording.detail(meter, now: now))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            PlanUsageBar(fraction: meter.fraction, severity: meter.severity, accent: accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanUsageWording.spoken(meter, now: now))
    }
}

/// How much is used, as a slim bar in the accent color, or in orange or red once the server warns. What is
/// left has a lighter shade of the same color.
struct PlanUsageBar: View {
    let fraction: Double
    let severity: PlanUsage.Meter.Severity
    let accent: AccentColor
    static let height: CGFloat = 5

    var body: some View {
        let color = Self.color(severity, accent: accent)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.18))
                if fraction > 0 {
                    // However little it is, a round dot of it shows.
                    Capsule().fill(severity == .normal ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(color))
                        .frame(width: max(Self.height, proxy.size.width * fraction))
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    static func color(_ severity: PlanUsage.Meter.Severity, accent: AccentColor) -> Color {
        switch severity {
        case .normal: return accent.start
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

/// Around the settings of the Claude tab: asks how much of the plan is used when they come into view, and scrolls
/// to it when the line in the menu was clicked.
struct ShowsPlanUsage: ViewModifier {
    let app: AppState

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onAppear { app.refreshPlanUsage() }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
                    // Settings, opened again at this tab or come back to.
                    if notification.object is SettingsWindow { app.refreshPlanUsage() }
                }
                .onReceive(app.planUsage.$wantsToBeShown) { wanted in
                    guard wanted else { return }
                    DispatchQueue.main.async {
                        // The last thing in the tab, so this goes to the very end.
                        proxy.scrollTo(PlanUsageSection.anchor, anchor: .top)
                        app.planUsage.wantsToBeShown = false
                    }
                }
        }
    }
}

// MARK: - The menu bar menu

extension MenuController {
    /// “23% of this week used”: the limit that matters most now, with all of them when the pointer rests on it.
    /// Clicking it opens Settings at Plan usage. Nil while there is nothing to show.
    static func planUsageItem(app: AppState, openSettings: @escaping () -> Void) -> NSMenuItem? {
        // The menu is opening. The answer comes a moment later, while it is open.
        app.refreshPlanUsage()
        guard let title = app.planUsageMenuTitle(app.planUsage.usage) else { return nil }
        let item = ActionMenuItem(title) { [app] in
            app.planUsage.wantsToBeShown = true
            app.settingsTabs.show(.claude)
            openSettings()
        }
        item.toolTip = planUsageToolTip(app.planUsage.usage)
        // The item keeps what follows the news for it, so that ends with the item. With nothing to show any more, it
        // stays as it is until the menu opens again: the items under it would move while the pointer is on its way.
        item.representedObject = app.planUsage.$usage.dropFirst().sink { [weak app, weak item] usage in
            guard let title = app?.planUsageMenuTitle(usage) else { return }
            item?.title = title
            item?.toolTip = planUsageToolTip(usage)
        }
        return item
    }

    private static func planUsageToolTip(_ usage: PlanUsage?) -> String? {
        let now = Date()
        return usage?.current(at: now).meters.map { PlanUsageWording.line($0, now: now) }.joined(separator: "\n")
    }
}
