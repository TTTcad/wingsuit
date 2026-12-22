import AppKit
import SwiftUI

// Pictures of what was done instantly: in the chat, in the pill at the top of the screen, in the History window, and the
// examples in Settings. The switch itself is in the pictures of Settings › Claude.

extension Snapshots {
    static func renderInstantCommands(into folder: URL, defaults: UserDefaults) {
        renderInstantChat(into: folder, defaults: defaults)
        renderInstantPill(into: folder)
        renderInstantExamples(into: folder)
        renderInstantHistory(into: folder, defaults: defaults)
    }

    // MARK: The chat

    private static func renderInstantChat(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)

        let done = InstantRow(text: "Opened Notes. Volume 30%.", state: .done)
        let failed = InstantRow(text: "Wingsuit couldn’t open Blender.", state: .failed, forClaude: .init(words: "Open Blender", mode: .act))
        let scenes: [(String, AccentColor, ChatSize, [TranscriptItem.Kind])] = [
            ("50-instant-in-the-chat", .blue, .standard,
             [.user("Open Notes and set the volume to 30"), .instant(done), .user("What’s 15% of 80?"),
              .instant(InstantRow(text: "15% of 80 = 12.", state: .done)),
              .user("Open Blender"), .instant(failed)]),
            ("50b-instant-beside-claude", .orange, .standard,
             [.user("Find a banana bread recipe"), .action(title: "Opening Safari", symbol: "macwindow", state: .done),
              .assistant("Here’s a good one: it takes about an hour."),
              .user("How much battery do I have left?"),
              .instant(InstantRow(text: "Your battery is at 83% and charging, full in about 1 hour and 20 minutes. "
                                  + "You have 212 GB free of 995 GB.", state: .done)),
              .user("Open Photoshop"), .instant(.waiting)]),
            ("50c-instant-in-a-large-chat", .green, .large,
             [.user("Ouvre Safari"), .instant(InstantRow(text: "J’ai ouvert Safari.", state: .done)), .user("Open Blender"),
              .instant(failed)]),
        ]
        for (name, accent, size, rows) in scenes {
            state.setAccent(accent)
            state.setChatSize(size)
            state.setStateForPreview(items: rows)
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        state.setAccent(.standard)
        state.setChatSize(.standard)
        panel.hide()
    }

    // MARK: The pill

    private static func renderInstantPill(into folder: URL) {
        let pills: [(String, AccentColor, Bool)] = [
            ("Muted.", .blue, false), ("Opened Notes and Safari.", .purple, false),
            ("It’s 6:32 AM on Tuesday in Tokyo.", .orange, false), ("Zoom isn’t open.", .green, true),
            ("Your battery is at 83% and charging, full in about 1 hour and 20 minutes. You have 212 GB free of 995 GB.", .graphite, false),
        ]
        for (size, name) in [(ChatSize.standard, "51-instant-pill"), (.large, "51b-instant-pill-large")] { renderInstantPills(pills, size, name, into: folder) }
    }

    private static func renderInstantPills(_ pills: [(String, AccentColor, Bool)], _ size: ChatSize, _ name: String, into folder: URL) {
        let models = pills.map { text, accent, hasFailed -> InstantPillModel in
            let model = InstantPillModel()
            model.scale = size.scale
            (model.text, model.accent, model.hasFailed, model.reducesMotion) = (text, accent, hasFailed, true)
            model.isOn = true
            return model
        }
        // On a light and on a dark desktop, half and half.
        let view = HStack(spacing: 0) {
            ForEach([Color(white: 0.96), Color(red: 0.10, green: 0.11, blue: 0.14)], id: \.self) { backdrop in
                VStack(spacing: 16) {
                    ForEach(models.indices, id: \.self) { InstantPillView(model: models[$0]) }
                }
                .frame(width: 540 * size.scale)
                .padding(.vertical, 28)
                .background(backdrop)
            }
        }
        shoot(view, name, .aqua, into: folder)
    }

    // MARK: The examples in Settings

    private static func renderInstantExamples(into folder: URL) {
        shoot(InstantExamplesView(accent: .blue, hasTimers: true), "52-instant-examples", .aqua, into: folder)
        shoot(InstantExamplesView(accent: .pink, hasTimers: false), "52b-instant-examples-dark", .darkAqua, into: folder)
    }

    private static func shoot<Content: View>(_ view: Content, _ name: String, _ appearance: NSAppearance.Name, into folder: URL) {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        window.orderFrontRegardless()
        settle(0.4)
        write(compose(view: hosting, cornerRadius: 0, margin: 0, backdrop: .window(appearance)), to: folder.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }

    // MARK: The History window

    private static func renderInstantHistory(into folder: URL, defaults: UserDefaults) {
        let now = Date()
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        func minutesAgo(_ minutes: Double) -> Date { max(Calendar.current.startOfDay(for: now), now.addingTimeInterval(-minutes * 60)) }
        state.history.setEntriesForPreview([
            HistoryEntry(date: minutesAgo(2), text: "Open Notes and move it to the left half", mode: "act",
                         actions: [HistoryAction(text: "Opened Notes", symbol: "macwindow", state: .done),
                                   HistoryAction(text: "Moved the window to the left half", symbol: "macwindow", state: .done)],
                         spoken: true, instant: true),
            HistoryEntry(date: minutesAgo(9), text: "What’s 15% of 80?", mode: "act", reply: "15% of 80 = 12.", instant: true),
            HistoryEntry(date: minutesAgo(31), text: "Open Blender", mode: "act", outcome: .failed("Wingsuit couldn’t open Blender."),
                         actions: [HistoryAction(text: "Opened Blender", symbol: "macwindow", state: .failed)], instant: true),
            HistoryEntry(date: minutesAgo(55), text: "Find a banana bread recipe", mode: "act", model: "Sonnet 5.5",
                         reply: "Here’s a good one: it takes about an hour."),
        ])
        let selection = HistorySelection()
        let window = HistoryWindow(contentRect: NSRect(origin: .zero, size: HistoryWindowController.size),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: HistoryView(app: state, history: state.history, selection: selection, now: now))
        window.setContentSize(HistoryWindowController.size)
        window.orderFrontRegardless()
        for (name, appearance, index) in [("53-history-done-instantly", NSAppearance.Name.aqua, 0),
                                          ("53b-history-answered-instantly-dark", .darkAqua, 1),
                                          ("53c-history-instant-failed", .aqua, 2)] {
            window.appearance = NSAppearance(named: appearance)
            selection.id = state.history.entries[index].id
            settle(0.6)
            write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(appearance)),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        window.orderOut(nil)
        state.history.setEntriesForPreview([])
    }
}
