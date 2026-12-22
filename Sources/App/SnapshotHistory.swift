import AppKit
import SwiftUI

// Pictures of the History window, the parts of Settings for saved requests, history and
// notifications, the saved requests in the empty chat, and the dialog that saves one.

extension Snapshots {
    static func renderHistory(into folder: URL, defaults: UserDefaults) {
        let now = Date()
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        state.history.setEntriesForPreview(sampleHistory(now: now))
        state.savedRequests.setItemsForPreview(sampleSavedRequests)

        renderHistoryWindow(state, now: now, into: folder)
        renderHistorySettings(state, into: folder)
        renderSavedChips(state, into: folder, defaults: defaults)
        renderSaveDialog(into: folder)

        state.history.setEntriesForPreview([])
        state.savedRequests.setItemsForPreview([])
    }

    // MARK: The History window

    private static func renderHistoryWindow(_ state: AppState, now: Date, into folder: URL) {
        let selection = HistorySelection()
        let window = HistoryWindow(contentRect: NSRect(origin: .zero, size: HistoryWindowController.size),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: HistoryView(app: state, history: state.history, selection: selection, now: now))
        window.setContentSize(HistoryWindowController.size)
        window.orderFrontRegardless()

        let entries = state.history.entries
        let shots: [(String, NSAppearance.Name, Int)] = [
            ("26-history-light", .aqua, 0),
            ("27-history-dark", .darkAqua, 0),
            ("26b-history-did-not-finish", .aqua, 2),
            ("27b-history-failed-dark", .darkAqua, 4),
            // Said out loud, with things attached: the facts wrap onto a second line.
            ("26f-history-spoken-with-attachments", .aqua, 7),
            // With what the user added while Claude was working on it.
            ("26h-history-with-additions", .aqua, 8),
            ("27h-history-with-additions-dark", .darkAqua, 8),
        ]
        for (name, appearance, index) in shots where entries.indices.contains(index) {
            window.appearance = NSAppearance(named: appearance)
            selection.id = entries[index].id
            settle(0.6)
            write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(appearance)),
                  to: folder.appendingPathComponent("\(name).png"))
        }

        // Off, with what was kept before.
        window.appearance = NSAppearance(named: .aqua)
        selection.id = entries.first?.id
        state.history.setOn(false)
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("26c-history-off.png"))

        // Nothing kept.
        let kept = state.history.entries
        state.history.setEntriesForPreview([])
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("26d-history-off-empty.png"))
        state.history.setOn(true)
        window.appearance = NSAppearance(named: .darkAqua)
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.darkAqua)),
              to: folder.appendingPathComponent("26e-history-empty-dark.png"))
        // Nothing kept but a copy of an earlier history file, which can be deleted from here.
        state.history.setKeptCopiesForPreview(true)
        window.appearance = NSAppearance(named: .aqua)
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("26g-history-empty-copy-kept.png"))
        state.history.setKeptCopiesForPreview(false)
        state.history.setEntriesForPreview(kept)
        window.orderOut(nil)
    }

    // MARK: Settings

    /// The Saved tab, light and dark, the notification switch when macOS doesn't allow them, and
    /// Saved and Privacy while Claude works, and with nothing saved and the history off.
    private static func renderHistorySettings(_ state: AppState, into folder: URL) {
        let window = settingsWindow(state, recorder: ShortcutRecorder(app: state))

        state.settingsTabs.show(.saved)
        shootSettings(window, "22f-settings-saved", .aqua, into: folder)
        shootSettings(window, "23f-settings-saved-dark", .darkAqua, into: folder)

        // Notifications turned off for Wingsuit in System Settings.
        state.notifier.setPermissionForPreview(.denied)
        state.settingsTabs.show(.general)
        shootSettings(window, "28a-settings-notifications-off", .aqua, into: folder)

        // While Claude is busy, the dialogs wait; and macOS couldn't ask about notifications.
        state.notifier.setPermissionForPreview(.unavailable)
        state.setStateForPreview(phase: .working)
        shootSettings(window, "28b-settings-notifications-unavailable-dark", .darkAqua, into: folder)
        state.settingsTabs.show(.saved)
        shootSettings(window, "28c-settings-saved-while-busy", .aqua, into: folder)
        state.settingsTabs.show(.privacy)
        shootSettings(window, "28d-settings-history-while-busy", .aqua, into: folder)
        state.setStateForPreview()
        state.notifier.setPermissionForPreview(.unknown)

        // None saved yet, history off.
        let saved = state.savedRequests.items
        state.savedRequests.setItemsForPreview([])
        state.history.setOn(false)
        shootSettings(window, "28e-settings-history-off", .aqua, into: folder)
        state.settingsTabs.show(.saved)
        shootSettings(window, "28f-settings-none-saved", .aqua, into: folder)
        state.history.setOn(true)
        state.savedRequests.setItemsForPreview(saved)
        window.orderOut(nil)
    }

    // MARK: The chat

    private static func renderSavedChips(_ state: AppState, into folder: URL, defaults: UserDefaults) {
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        state.setStateForPreview()
        panel.show(focus: false)
        settle(0.6)
        write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
              to: folder.appendingPathComponent("30-welcome-saved-requests.png"))
        // The chips follow the chat size, as the examples they stand in for do.
        state.setChatSize(.large)
        settle(0.6)
        write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
              to: folder.appendingPathComponent("30z-welcome-saved-requests-large.png"))
        state.setChatSize(.standard)
        // Do Again on a request that had attachments: its words wait in the chat, in the mode it was asked in,
        // and the chat says what to attach again.
        state.setStateForPreview(mode: .act, hint: Hint(text: RedoWording.attachAgain(AttachedKinds(files: 2), count: 2,
                                                                                         selectionShortcut: nil)))
        state.putInTextField("Which of these two leases has the lower total cost?", mode: .answer)
        settle(0.6)
        write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
              to: folder.appendingPathComponent("30y-chat-do-again-attach-again.png"))
        state.setStateForPreview()
        panel.hide()
        state.panel = nil
    }

    private static func renderSaveDialog(into folder: URL) {
        let shots: [(String, SavedRequestDraft)] = [
            ("31-save-request-dialog", SavedRequestDraft(purpose: .save, name: "Tidy my Downloads",
                                                         text: "Tidy my Downloads folder: put screenshots in a Screenshots folder and delete old installers",
                                                         mode: .act)),
            ("31b-edit-saved-request-dialog", SavedRequestDraft(purpose: .edit, name: "Morning news",
                                                                text: "Open my three favorite news sites in Safari", mode: .act)),
            ("31c-add-saved-request-dialog", SavedRequestDraft(purpose: .add, name: "", text: "", mode: .act)),
            ("31d-edit-taught-request-dialog", SavedRequestDraft(purpose: .edit, name: "Weekly report", text: taughtRequest, mode: .act)),
            ("31e-edit-long-request-dialog", SavedRequestDraft(purpose: .edit, name: "Weekly report and what comes after it",
                                                               text: taughtRequest + "\n" + (6...16).map { "\($0). Then do the next thing, and look whether it worked." }.joined(separator: "\n"),
                                                               mode: .act)),
        ]
        var alerts = shots.map { name, draft in (name, HistoryDialogs.makeSavedRequestAlert(draft).0) }
        // Turning history off: both buttons turn it off, as the title says.
        alerts.append(("31h-turn-off-history-dialog", HistoryDialogs.makeTurnOffHistoryAlert(8)))
        alerts.append(("31f-edit-taught-request-dialog-dark", HistoryDialogs.makeSavedRequestAlert(shots[3].1).0))
        for (name, alert) in alerts {
            let look = name.hasSuffix("dark") ? NSAppearance.Name.darkAqua : .aqua
            alert.window.appearance = NSAppearance(named: look)
            alert.layout()
            alert.window.alphaValue = 0
            alert.window.orderFrontRegardless()
            settle(0.4)
            write(compose(view: alert.window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(look)),
                  to: folder.appendingPathComponent("\(name).png"))
            alert.window.orderOut(nil)
        }
    }

    // MARK: Samples

    private static let sampleSavedRequests: [SavedRequest] = [
        SavedRequest(name: "Tidy my Downloads", text: "Tidy my Downloads folder: put screenshots in a Screenshots folder and delete old installers", mode: "act"),
        SavedRequest(name: "Morning news", text: "Open my three favorite news sites in Safari", mode: "act"),
        SavedRequest(name: "Show me how to share my screen in FaceTime", text: "Show me how to share my screen in FaceTime", mode: "guide"),
    ]

    private static func sampleHistory(now: Date) -> [HistoryEntry] {
        let calendar = Calendar.current
        func at(daysAgo: Int, hour: Int, minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        // Today's are earlier than now, whatever the time.
        func earlierToday(minutes: Int) -> Date {
            max(calendar.startOfDay(for: now), now.addingTimeInterval(Double(-minutes * 60)))
        }
        func tool(_ name: String, _ input: String) -> (String, JSONValue) {
            (ToolCatalog.qualifiedPrefix + name, (try? JSONValue.parse(Data(input.utf8))) ?? .null)
        }
        /// The last action of a request that didn't end well is still under way when it ends.
        func entry(_ text: String, mode: String, date: Date, model: String = "Sonnet 5.6", spoken: Bool = false,
                   attached: AttachedKinds = AttachedKinds(), additions: [String] = [],
                   actions: [(String, JSONValue)], failing: Set<Int> = [], approval: HistoryApproval? = nil,
                   outcome: RequestOutcome, reply: String) -> HistoryEntry {
            var draft = HistoryDraft(text: text, mode: mode, date: date, spoken: spoken, attachments: attached.total, attached: attached)
            for (index, action) in actions.enumerated() {
                if index == actions.count - 1, let approval { draft.approvalAnswered(approval) }
                draft.actionStarted(id: "\(index)", toolName: action.0, input: action.1)
                if failing.contains(index) {
                    draft.actionEnded(id: "\(index)", state: .failed)
                } else if outcome.isDone || index < actions.count - 1 {
                    draft.actionEnded(id: "\(index)", state: .done)
                }
            }
            for text in additions { draft.added(text) }
            return draft.finish(outcome: outcome, reply: reply, model: model)
        }
        return [
            entry("Tidy my Downloads folder: put screenshots in a Screenshots folder and delete old installers", mode: "act",
                  date: earlierToday(minutes: 12),
                  actions: [tool("screenshot", "{}"), tool("open_app", #"{"name":"Finder"}"#),
                            tool("press_key", #"{"keys":"opt+cmd+l"}"#), tool("choose_menu", #"{"path":["File","New Folder"],"label":"Making a new folder"}"#),
                            tool("type_text", #"{"text":"Screenshots","press_enter":true}"#),
                            tool("drag", #"{"from_x":300,"from_y":400,"to_x":420,"to_y":300,"label":"Moving the pictures"}"#),
                            tool("click", #"{"x":512,"y":388,"modifiers":["cmd"],"label":"Picking the old installers"}"#), tool("press_key", #"{"keys":"cmd+delete"}"#)],
                  outcome: .done,
                  reply: "Your Downloads folder is tidy: 14 screenshots are in the new Screenshots folder, and 3 old installers are in the Trash."),
            entry("What’s the weather this weekend?", mode: "answer", date: earlierToday(minutes: 47), actions: [], outcome: .done,
                  reply: "Saturday looks sunny with a high of 61°F. Sunday brings showers in the afternoon, so plan anything outdoors for the morning."),
            entry("Send the report PDF to Maya", mode: "act", date: earlierToday(minutes: 95),
                  actions: [tool("open_app", #"{"name":"Mail"}"#), tool("click", #"{"x":40,"y":60}"#),
                            tool("type_text", #"{"text":"Maya"}"#), tool("click", #"{"x":300,"y":200}"#)],
                  approval: .allowed,
                  outcome: .didNotFinish("Stopped, because your Mac was locked."),
                  reply: "I started a new message to Maya and was about to attach the report."),
            entry("Show me how to turn on Dark Mode", mode: "guide", date: at(daysAgo: 1, hour: 16, minute: 5),
                  actions: [tool("highlight", #"{"items":[{"x":20,"y":10,"label":"Apple menu"}]}"#),
                            tool("highlight", #"{"items":[{"x":200,"y":300,"label":"Appearance"},{"x":260,"y":340,"label":"Dark"}]}"#)],
                  outcome: .done, reply: "Click Dark, at the top of Appearance. That’s it: your Mac is in Dark Mode now."),
            entry("Book a table for two at Luigi’s on Friday", mode: "act", date: at(daysAgo: 1, hour: 11, minute: 20),
                  actions: [tool("open_url", #"{"url":"https://www.opentable.com/luigis"}"#), tool("click", #"{"x":600,"y":420}"#)],
                  failing: [1],
                  outcome: .failed("You’ve reached your usage limit for now. It resets at 4 PM."), reply: ""),
            entry("Make the text on my screen bigger", mode: "act", date: at(daysAgo: 3, hour: 9, minute: 41),
                  actions: [tool("press_key", #"{"keys":"cmd+="}"#), tool("press_key", #"{"keys":"cmd+=","repeat":2}"#)],
                  outcome: .stopped, reply: ""),
            entry("Find a banana bread recipe and open the best one", mode: "act", date: at(daysAgo: 12, hour: 18, minute: 2),
                  actions: [tool("open_app", #"{"name":"Safari"}"#), tool("type_text", #"{"text":"banana bread recipe","press_enter":true}"#),
                            tool("scroll", #"{"direction":"down"}"#), tool("click", #"{"x":300,"y":500}"#)],
                  outcome: .done,
                  reply: "I opened the top-rated recipe from King Arthur Baking. It takes about an hour and uses three ripe bananas."),
            entry("Which of these two leases has the lower total cost?", mode: "answer", date: at(daysAgo: 20, hour: 10, minute: 15),
                  model: "Opus 5.6", spoken: true, attached: AttachedKinds(files: 2), actions: [], outcome: .done,
                  reply: "The second lease costs less overall: $1,840 a month for 12 months comes to $22,080, against $23,400 for the first, once its $300 monthly parking fee is counted."),
            entry("Reply to Sam that I’ll be ten minutes late", mode: "act", date: at(daysAgo: 21, hour: 8, minute: 52), spoken: true,
                  additions: ["No, the other Sam", "And say sorry"],
                  actions: [tool("open_app", #"{"name":"Mail"}"#), tool("click", #"{"x":300,"y":200}"#),
                            tool("type_text", #"{"text":"Sorry, running ten minutes late. See you soon."}"#)],
                  outcome: .done, reply: "Sent to Sam Rivera: “Sorry, running ten minutes late. See you soon.”"),
        ]
    }
}
