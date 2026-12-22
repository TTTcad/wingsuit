import AppKit
import SwiftUI

// Pictures of how much of the user's plan is used, in Settings, in the menu bar menu and in the chat, and of
// a search on the web. The numbers are made up.

extension Snapshots {
    static func renderUsage(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        renderUsageSettings(state, into: folder)
        renderUsageMenu(state, into: folder)
        renderLookingThingsUp(state, into: folder, defaults: defaults)
        state.planUsage.setForPreview(nil)
        state.setAccent(.standard)
        state.setStateForPreview()
    }

    // MARK: Settings › Claude

    private static func renderUsageSettings(_ state: AppState, into folder: URL) {
        let window = settingsWindow(state, recorder: ShortcutRecorder(app: state))
        defer { window.orderOut(nil) }

        /// As the line in the menu opens it: from whatever tab was on show, scrolled to the plan.
        func shoot(_ name: String, _ usage: PlanUsage?, _ appearance: NSAppearance.Name = .aqua) {
            state.settingsTabs.show(.general)
            state.planUsage.setForPreview(usage)
            settle(0.3)
            state.planUsage.wantsToBeShown = true
            state.settingsTabs.show(.claude)
            shootSettings(window, name, appearance, into: folder)
        }
        shoot("50-settings-plan-usage", sampleUsage(session: 45, week: 23, fable: 0.4))
        shoot("50a-settings-plan-usage-dark", sampleUsage(session: 45, week: 23, fable: 0.4), .darkAqua)
        shoot("50b-settings-plan-usage-warning", sampleUsage(session: 34, week: 82, fable: 61))
        shoot("50c-settings-plan-usage-warning-dark", sampleUsage(session: 34, week: 82, fable: 61), .darkAqua)
        shoot("50d-settings-plan-usage-critical", sampleUsage(session: 100, week: 91, fable: 78))
        shoot("50e-settings-plan-usage-critical-dark", sampleUsage(session: 100, week: 91, fable: 78), .darkAqua)
        // A plan with limits for the week only, as some have; and a warning beside an orange accent color.
        shoot("50f-settings-plan-usage-week-only", sampleUsage(session: nil, week: 23, fable: 3))
        state.setAccent(.orange)
        shoot("50g-settings-plan-usage-orange-accent", sampleUsage(session: 45, week: 82, fable: 8))
        state.setAccent(.standard)
        // Nothing known, or no plan with limits: no section.
        shoot("50h-settings-plan-usage-empty", nil)
        shoot("50i-settings-plan-usage-empty-dark", PlanUsage(), .darkAqua)
        // The same when Settings hasn't been open yet; then on a small screen.
        state.planUsage.setForPreview(sampleUsage(session: 45, week: 23, fable: 3))
        for (name, limit) in [("50l-settings-plan-usage-first-opened", nil), ("50m-settings-plan-usage-small-screen", 420)] as [(String, CGFloat?)] {
            state.planUsage.wantsToBeShown = true
            let first = settingsWindow(state, recorder: ShortcutRecorder(app: state))
            first.heightLimit = limit
            first.fitHeight(animated: false)
            shootSettings(first, name, .aqua, into: folder)
            first.orderOut(nil)
        }
        // As the tab opens otherwise, at its top; and while Claude works.
        let opened = settingsWindow(state, recorder: ShortcutRecorder(app: state))
        shootSettings(opened, "50j-settings-claude-as-it-opens", .aqua, into: folder)
        state.setStateForPreview(phase: .working)
        shootSettings(opened, "50k-settings-claude-while-busy-dark", .darkAqua, into: folder)
        opened.orderOut(nil)
        state.setStateForPreview()
        state.planUsage.setForPreview(nil)
    }

    /// The limits as the server sends them, with its own reading of how serious each is.
    private static func sampleUsage(session: Double?, week: Double?, fable: Double?) -> PlanUsage {
        let calendar = Calendar.current
        let now = Date()
        // The session ends within hours, and the week on the fourth morning from now, at ten.
        let soon = now.addingTimeInterval(2 * 3600 + 10 * 60)
        let morning = calendar.date(byAdding: .day, value: 4, to: now)
            .flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) } ?? now.addingTimeInterval(4 * 86_400)
        func meter(_ kind: String, _ span: PlanUsage.Meter.Span, _ scope: PlanUsage.Meter.Scope, _ used: Double, _ resets: Date) -> PlanUsage.Meter {
            PlanUsage.Meter(kind: kind, span: span, scope: scope, percent: Int(used), fraction: used / 100,
                            severity: used >= 90 ? .critical : used >= 75 ? .warning : .normal, resetsAt: resets)
        }
        return PlanUsage(meters: [session.map { meter("session", .session, .everything, $0, soon) },
                                  week.map { meter("weekly_all", .week, .everything, $0, morning) },
                                  fable.map { meter("weekly_scoped", .week, .model("Fable"), $0, morning) }].compactMap { $0 })
    }

    // MARK: The menu

    /// The menu bar menu can't be drawn into a picture, so its items are set out here the way a menu does: with
    /// little used, with a warning, and with nothing known.
    private static func renderUsageMenu(_ state: AppState, into folder: URL) {
        func titles(_ usage: PlanUsage?) -> [MenuPicture.Row] {
            state.planUsage.setForPreview(usage)
            return MenuPicture.rows(of: state)
        }
        let shown = [titles(sampleUsage(session: nil, week: 23, fable: 3)), titles(sampleUsage(session: 45, week: 82, fable: 61)), titles(nil)]
        state.planUsage.setForPreview(nil)
        renderMenus(shown, names: (light: "51-menu-plan-usage", dark: "51a-menu-plan-usage-dark"), into: folder)
    }

    /// Menus side by side, each by its rows, in light and dark.
    static func renderMenus(_ shown: [[MenuPicture.Row]], names: (light: String, dark: String), into folder: URL) {
        for (name, scheme, backdrop) in [(names.light, ColorScheme.light, NSAppearance.Name.aqua), (names.dark, .dark, .darkAqua)] {
            let view = NSHostingView(rootView: HStack(alignment: .top, spacing: 24) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, rows in MenuPicture(rows: rows) }
            }.padding(24).environment(\.colorScheme, scheme))
            view.appearance = NSAppearance(named: backdrop)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: backdrop)
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.contentView = view
            window.orderFrontRegardless()
            settle(0.3)
            write(compose(view: view, cornerRadius: 0, margin: 0, backdrop: .window(backdrop)), to: folder.appendingPathComponent("\(name).png"))
            window.orderOut(nil)
        }
    }

    // MARK: The chat

    private static func renderLookingThingsUp(_ state: AppState, into folder: URL, defaults: UserDefaults) {
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)
        defer {
            panel.hide()
            state.panel = nil
        }
        func shoot(_ name: String) {
            // Whatever this Mac allows the build that draws these.
            ready(state)
            settle(0.5)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }

        let question = "Will it rain in Lisbon tomorrow?"
        let search = ActionDescriber.describe(toolName: WebLookup.toolName, input: ["query": "Lisbon weather forecast tomorrow"])
        let answer = "No, it stays dry in Lisbon tomorrow, with sun and a high of 17 degrees, according to the Portuguese weather service."
        state.setStateForPreview(items: [.user(question), .action(title: search.title, symbol: search.symbol, state: .running)], mode: .answer,
                                 phase: .working, statusLine: search.title + "…", resolvedModel: "claude-sonnet-5-5")
        shoot("52-chat-searching-the-web")
        let answered: [TranscriptItem.Kind] = [.user(question), .action(title: search.title, symbol: search.symbol, state: .done), .assistant(answer)]
        state.setStateForPreview(items: answered, mode: .answer, resolvedModel: "claude-sonnet-5-5")
        shoot("52a-chat-searched-the-web")

        // A reply that came with a list of sources all the same, and a limit that is close to being used up.
        let opening = "When does the museum open tomorrow?"
        let listed = WebLookup.plainReply("""
        The museum opens at 10 tomorrow, and closes at 6.

        Sources:
        - [Opening hours](https://www.museum.example/visit)
        - [City guide](https://guide.example/museum)
        """, to: opening)
        let search2 = ActionDescriber.describe(toolName: WebLookup.toolName, input: ["query": "city museum opening hours"])
        let close = sampleUsage(session: nil, week: 82, fable: nil).meters[0]
        state.setStateForPreview(items: [.user(opening),
                                         .action(title: search2.title, symbol: search2.symbol, state: .done), .assistant(listed),
                                         .note(PlanUsageWording.warning(close, now: Date()))], resolvedModel: "claude-sonnet-5-5")
        shoot("52b-chat-plan-warning")

        // Asked for a link, with the list of sources the tool orders: every address is there, however long.
        let wanted = "What’s the link to renew my passport?"
        let search3 = ActionDescriber.describe(toolName: WebLookup.toolName, input: ["query": "renew passport online"])
        let link = WebLookup.plainReply("""
        Here’s the page to renew it: [Renew your passport](https://www.passports.example/en/services/renew-an-adult-passport/apply-online.html)

        Sources:
        - [Renew your passport](https://www.passports.example/en/services/renew-an-adult-passport/apply-online.html)
        - [Fees](https://www.passports.example/en/services/fees.html)
        """, to: wanted)
        for (name, size) in [("52d-chat-link", ChatSize.standard), ("52e-chat-link-small", .small)] {
            state.setChatSize(size)
            state.setStateForPreview(items: [.user(wanted), .action(title: search3.title, symbol: search3.symbol, state: .done), .assistant(link)],
                                     mode: .answer, resolvedModel: "claude-sonnet-5-5")
            shoot(name)
        }

        // Turned away, with when Claude can go on; at the large chat size.
        state.setChatSize(.large)
        let resets = sampleUsage(session: 100, week: nil, fable: nil).meters[0].resetsAt.map { ResetTime.words($0, now: Date()) }
        state.setStateForPreview(items: answered + [.user("And on Sunday?"),
                                                    .problem(ClaudeFailure.classify("You've hit your session limit · resets 3:45pm", limitResets: resets).message)],
                                 mode: .answer, resolvedModel: "claude-sonnet-5-5")
        shoot("52c-chat-limit-reached-large")
        state.setChatSize(.standard)
        state.setStateForPreview()
    }
}

/// The items of a menu, set out the way macOS draws one.
struct MenuPicture: View {
    struct Row {
        var title: String
        var isSeparator: Bool
        var isEnabled: Bool
        var hasSubmenu: Bool
        var toolTip: String?
    }

    /// Those of the menu bar menu, as it would open now.
    static func rows(of state: AppState) -> [Row] {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let maker = MenuController(app: state)
        maker.fillMainMenu(menu)
        return withExtendedLifetime(maker) {
            menu.items.map { Row(title: $0.title, isSeparator: $0.isSeparatorItem, isEnabled: $0.isEnabled, hasSubmenu: $0.hasSubmenu,
                                 toolTip: $0.representedObject == nil ? nil : $0.toolTip) }
        }
    }

    let rows: [Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if row.isSeparator {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 5)
                } else {
                    HStack(spacing: 12) {
                        Text(row.title).opacity(row.isEnabled ? 1 : 0.35)
                        Spacer(minLength: 0)
                        if row.hasSubmenu { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).opacity(0.6) }
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 14)
                    .frame(height: 22)
                    if let toolTip = row.toolTip {
                        Text(toolTip)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                            .padding(.horizontal, 18)
                            .padding(.bottom, 4)
                    }
                }
            }
        }
        .padding(.vertical, 5)
        .frame(width: 330)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }
}
