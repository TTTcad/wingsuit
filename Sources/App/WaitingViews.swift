import AppKit
import SwiftUI

// What the chat and the menus show of what is waited for: small chips above the text field, a line once it has
// happened, and a part of the menu bar menu.

/// The chips above the text field, one for each thing waited for, each with a button that gives it up.
struct WaitingChipsRow: View {
    @ObservedObject var waiting: WaitingCenter
    @Environment(\.chatScale) private var scale

    var body: some View {
        if !waiting.waits.isEmpty {
            // The times go on by themselves, while somebody can see them.
            TimelineView(ChipsSchedule(waits: waiting.waits, isInSight: waiting.chatIsOpen)) { context in
                FlowLayout(spacing: 6 * scale) {
                    ForEach(waiting.waits) { wait in
                        WaitingChip(wait: wait, trouble: waiting.troubles[wait.id], hold: wait.watch == nil ? nil : waiting.hold,
                                    now: context.date) { waiting.stop(wait.id) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Waiting for")
        }
    }
}

/// When the chips are drawn anew: at once, and then only when one of them says something else.
struct ChipsSchedule: TimelineSchedule {
    let waits: [Wait]
    let isInSight: Bool

    func entries(from start: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { isInSight ? WaitWording.nextChange(of: waits, after: $0) : nil }
    }
}

extension WaitingCenter {
    /// Keeps up with whether the chat is open.
    func follow(_ panel: PanelController?) {
        chatIsOpen = panel?.isVisible ?? false
        panel?.onVisibilityChanged = { [weak self] isOpen in
            guard let self, self.chatIsOpen != isOpen else { return }
            self.chatIsOpen = isOpen
        }
    }
}

/// “Download in Safari 12 min”, with an eye, or “Oven 4:32”, with a clock.
struct WaitingChip: View {
    let wait: Wait
    let trouble: WatchTrouble?
    let hold: WaitHold?
    let now: Date
    let stop: () -> Void
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @LocalState private var hovering = false

    private var isPaused: Bool { wait.watch != nil && wait.happenedAt == nil && (trouble != nil || hold != nil) }

    var body: some View {
        let status = WaitWording.status(wait, trouble: trouble, hold: hold, now: now)
        HStack(spacing: 5 * scale) {
            HStack(spacing: 5 * scale) {
                Image(systemName: isPaused ? "eye.slash.fill" : WaitWording.symbol(wait))
                    .chatFont(10, weight: .semibold)
                    .foregroundStyle(isPaused ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(accent.gradient))
                    .frame(width: 15 * scale)
                Text(wait.name)
                    .chatFont(12, weight: .medium)
                    .foregroundStyle(Ink.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 190 * scale, alignment: .leading)
                Text(status)
                    .chatFont(11.5)
                    .monospacedDigit()
                    .foregroundStyle(isPaused ? AnyShapeStyle(Palette.warning.opacity(0.95)) : AnyShapeStyle(Ink.secondary))
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(wait.name), \(status)")
            .accessibilityHint(WaitWording.details(wait, trouble: trouble, hold: hold, now: now))
            Button(action: stop) {
                Image(systemName: "xmark")
                    .chatFont(8, weight: .bold)
                    .foregroundStyle(Color.white.opacity(hovering ? 0.95 : 0.55))
                    .frame(width: 15 * scale, height: 15 * scale)
                    .background(Circle().fill(Color.white.opacity(hovering ? 0.2 : 0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(WaitWording.stopTitle)
            .accessibilityLabel("\(WaitWording.stopTitle) for \(wait.name)")
        }
        .padding(.leading, 8 * scale)
        .padding(.trailing, 5 * scale)
        .padding(.vertical, 5 * scale)
        .background(Capsule(style: .circular).fill(accent.start.opacity(0.10)))
        .overlay(Capsule(style: .circular).strokeBorder(accent.start.opacity(0.26), lineWidth: 1))
        .fixedSize()
        .help(WaitWording.details(wait, trouble: trouble, hold: hold, now: now))
        .accessibilityElement(children: .contain)
    }
}

/// Has Claude do now what it didn't go on with by itself.
struct DoItNow {
    /// Not while Claude is busy with something else.
    var isAvailable = true
    /// Returns whether it has begun.
    let start: (_ request: String) -> Bool
}

private struct DoItNowKey: EnvironmentKey {
    static let defaultValue: DoItNow? = nil
}

extension EnvironmentValues {
    var doItNow: DoItNow? {
        get { self[DoItNowKey.self] }
        set { self[DoItNowKey.self] = newValue }
    }
}

/// A line in the conversation: what the user asked to be told, and in small, when and how it came. `offer`: what Claude
/// didn't go on with by itself, for a button to do.
struct ToldLine: View {
    let text: String
    let detail: String
    let symbol: String
    var offer: String?
    @Environment(\.accent) private var accent
    @Environment(\.chatScale) private var scale
    @Environment(\.doItNow) private var doItNow
    @LocalState private var wasTaken = false

    var body: some View {
        HStack(alignment: .top, spacing: 9 * scale) {
            Image(systemName: symbol)
                .chatFont(10.5, weight: .semibold)
                .foregroundStyle(accent.gradient)
                .frame(width: 22 * scale, height: 22 * scale)
                .background(Circle().fill(accent.start.opacity(0.15)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8 * scale) {
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(text)
                        .chatFont(13.5, weight: .medium)
                        .foregroundStyle(Ink.primary)
                        .textSelection(.enabled)
                    Text(detail)
                        .chatFont(11.5)
                        .foregroundStyle(Ink.secondary)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if let offer, let doItNow, !wasTaken {
                    Button(WaitWording.doItNow) { wasTaken = doItNow.start(offer) }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!doItNow.isAvailable)
                        .help("Asks Claude now: “\(ActionDescriber.preview(offer, limit: 200))”")
                }
            }
            .padding(.top, 2.5 * scale)
            Spacer(minLength: 24 * scale)
        }
    }
}

// MARK: - The menu bar menu

extension MenuController {
    /// “Waiting For”, with a line for each thing that is, and Stop Waiting. Nothing while nothing is waited for.
    static func addWaitingItems(to menu: NSMenu, waiting: WaitingCenter) {
        let waits = waiting.waits
        guard !waits.isEmpty else { return }
        let now = Date()
        menu.addItem(.sectionHeader(title: WaitWording.menuTitle))
        for wait in waits {
            let trouble = waiting.troubles[wait.id]
            let hold = wait.watch == nil ? nil : waiting.hold
            let status = WaitWording.status(wait, trouble: trouble, hold: hold, now: now)
            let item = NSMenuItem(title: "\(ActionDescriber.preview(wait.name, limit: 60))  —  \(status)", action: nil, keyEquivalent: "")
            let isPaused = wait.watch != nil && wait.happenedAt == nil && (trouble != nil || hold != nil)
            item.image = NSImage(systemSymbolName: isPaused ? "eye.slash" : WaitWording.symbol(wait), accessibilityDescription: nil)
            item.submenu = submenu(for: wait, details: WaitWording.details(wait, trouble: trouble, hold: hold, now: now), waiting: waiting)
            menu.addItem(item)
        }
        if waits.count > 1 {
            menu.addItem(ActionMenuItem(WaitWording.stopAllTitle) { [waiting] in _ = waiting.stopAll() })
        }
        menu.addItem(.separator())
    }

    /// What there is to say about it, and the way to give it up.
    private static func submenu(for wait: Wait, details: String, waiting: WaitingCenter) -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for line in details.split(separator: "\n") {
            let item = NSMenuItem(title: ActionDescriber.preview(String(line), limit: 90), action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        submenu.addItem(ActionMenuItem(WaitWording.stopTitle) { [waiting] in waiting.stop(wait.id) })
        return submenu
    }
}
