import AppKit
import SwiftUI

// Saved requests and the history in the menu bar menu and the chat.

extension MenuController {
    /// "Saved Requests ▸", with one click to run each, and "History…".
    static func addHistoryItems(to menu: NSMenu, app: AppState, openSettings: @escaping () -> Void) {
        let saved = NSMenuItem(title: "Saved Requests", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        fillSavedRequestsMenu(submenu, app: app, openSettings: openSettings)
        saved.submenu = submenu
        menu.addItem(saved)
        menu.addItem(ActionMenuItem(TeachWording.title, enabled: !app.isBusy && !app.teaching.isInUse) { [app] in app.startTeaching() })
        menu.addItem(ActionMenuItem("History…") { [app] in app.historyUI.openHistory() })
        menu.addItem(.separator())
    }

    static func fillSavedRequestsMenu(_ menu: NSMenu, app: AppState, openSettings: @escaping () -> Void) {
        menu.removeAllItems()
        let items = app.savedRequests.items
        if items.isEmpty {
            let none = NSMenuItem(title: "No Saved Requests", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            let how = NSMenuItem(title: "Right-click a request in the chat to save it.", action: nil, keyEquivalent: "")
            how.isEnabled = false
            menu.addItem(how)
        } else {
            // Each runs as if spoken with the chat closed. If Claude is busy, the chat says so.
            for saved in items {
                let item = ActionMenuItem(ActionDescriber.preview(saved.name, limit: 60)) { [app] in
                    app.runSavedRequest(saved)
                }
                item.image = NSImage(systemSymbolName: HistoryWording.modeSymbol(saved.mode),
                                     accessibilityDescription: HistoryWording.modeTitle(saved.mode))
                item.toolTip = saved.name == saved.text ? HistoryWording.modeTitle(saved.mode)
                    : "\(HistoryWording.modeTitle(saved.mode)): \(ActionDescriber.preview(saved.text, limit: 200))"
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Manage Saved Requests…") { [app] in
            app.settingsTabs.show(.saved)
            openSettings()
        })
    }
}

// MARK: - The chat

private struct UserMessageActionsKey: EnvironmentKey {
    static let defaultValue: UserMessageActions? = nil
}

/// What the menu on one of the user's own messages in the chat does.
struct UserMessageActions {
    /// "Save Request…" asks in a dialog, which waits until Claude is done.
    var canSave = true
    /// Whether a message can be saved at all: not one that had attachments or selected text.
    var isSavable: (_ rowID: UUID) -> Bool = { _ in true }
    /// "Save Request…": keeps it as a saved request.
    let save: (_ rowID: UUID, _ text: String) -> Void
    /// "Copy": the whole message.
    let copy: (_ text: String) -> Void
}

extension EnvironmentValues {
    /// The menu on the user's messages; none in pictures of the chat.
    var userMessageActions: UserMessageActions? {
        get { self[UserMessageActionsKey.self] }
        set { self[UserMessageActionsKey.self] = newValue }
    }
}

/// The saved requests, as chips in the empty chat, to run with a click. Without any, `examples`.
struct SavedRequestChips<Examples: View>: View {
    @ObservedObject var app: AppState
    @ObservedObject var saved: SavedRequestStore
    @ViewBuilder var examples: () -> Examples
    /// The chat size: the chips are spaced as the examples they stand in for.
    @Environment(\.chatScale) private var scale
    /// As many as fit the empty chat cleanly; the rest are in the menu bar menu.
    static var shown: Int { 6 }

    var body: some View {
        if saved.items.isEmpty {
            examples()
        } else {
            chips
        }
    }

    private var chips: some View {
        FlowLayout(spacing: 7 * scale) {
            ForEach(saved.items.prefix(Self.shown)) { request in
                SuggestionChip(suggestion: Suggestion(text: ActionDescriber.preview(request.name, limit: 40),
                                                      symbol: HistoryWording.modeSymbol(request.mode),
                                                      mode: AssistMode(rawValue: request.mode))) {
                    // In the chat, in front of the user: as if typed there, in its own mode for it alone.
                    app.runSavedRequest(request, fromChat: true)
                }
                .help(request.name == request.text ? HistoryWording.modeTitle(request.mode)
                      : "\(HistoryWording.modeTitle(request.mode)): \(ActionDescriber.preview(request.text, limit: 200))")
            }
            TeachChip { app.startTeaching() }
        }
    }
}
