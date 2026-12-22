import AppKit
import SwiftUI

// The parts of the Settings window for done notifications, saved requests and the history.

/// "Notify me when Claude is done or needs me", and a note when macOS doesn't allow it.
struct NotificationSettingsRows: View {
    @ObservedObject var app: AppState
    @ObservedObject var notifier: DoneNotifier

    var body: some View {
        Toggle(DoneNotice.settingTitle, isOn: Binding(get: { notifier.isOn }, set: { app.setNotifiesWhenDone($0) }))
            .help(DoneNotice.settingHelp)
            .onAppear { notifier.refreshPermission() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                // It may have been changed in System Settings meanwhile.
                notifier.refreshPermission()
            }
        if notifier.isOn, let problem {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(problem)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(Wording.openSystemSettings) { app.historyUI.openNotificationSettings() }
                    .controlSize(.small)
            }
        }
    }

    /// Why no notifications come, when macOS doesn't let them.
    private var problem: String? {
        switch notifier.permission {
        case .denied: return "Notifications are turned off for Wingsuit in System Settings."
        case .unavailable: return "macOS couldn’t turn on notifications for Wingsuit. You can allow them in System Settings."
        case .unknown, .notAsked, .allowed: return nil
        }
    }
}

/// The saved requests: rename, change, reorder, delete, add.
struct SavedRequestsSettingsSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var saved: SavedRequestStore

    var body: some View {
        Section {
            if saved.items.isEmpty {
                Text("No saved requests yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(saved.items.enumerated()), id: \.element.id) { index, item in
                SavedRequestRow(item: item, isFirst: index == 0, isLast: index == saved.items.count - 1, canEdit: !app.isBusy,
                                edit: { later { app.editSavedRequest(item.id) } },
                                move: { saved.move(id: item.id, by: $0) },
                                delete: { saved.remove(id: item.id) })
            }
            HStack {
                Spacer()
                Button(TeachWording.title) { later { app.startTeaching() } }
                    .disabled(saved.isFull || app.isBusy)
                    .help(TeachWording.help)
                Button("Add Saved Request…") { later { app.addSavedRequest() } }
                    .disabled(saved.isFull || app.isBusy)
            }
        } header: {
            Text("Saved requests")
        } footer: {
            Text(footer)
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: String {
        // Adding and editing ask in a dialog, which waits until Claude is done.
        if app.isBusy { return "You can add or edit saved requests once Claude is done." }
        return saved.isFull
            ? "That’s the most Wingsuit keeps: \(SavedRequestList.limit). Delete one to make room for another."
            : "Run them with one click from Wingsuit in the menu bar, or from the empty chat. To save one you’ve asked for, right-click it in the chat or in History. Or teach Wingsuit: do a task once while it watches, and Claude writes the request."
    }

    /// Dialogs wait until the click that opens them has been handled.
    private func later(_ body: @escaping () -> Void) {
        DispatchQueue.main.async(execute: body)
    }
}

/// One saved request in Settings.
struct SavedRequestRow: View {
    let item: SavedRequest
    let isFirst: Bool
    let isLast: Bool
    /// Editing asks in a dialog, which waits until Claude is done.
    var canEdit = true
    let edit: () -> Void
    let move: (Int) -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: HistoryWording.modeSymbol(item.mode))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .help(HistoryWording.modeTitle(item.mode))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Menu {
                Button("Edit…", action: edit)
                    .disabled(!canEdit)
                Button("Move Up") { move(-1) }
                    .disabled(isFirst)
                Button("Move Down") { move(1) }
                    .disabled(isLast)
                Divider()
                Button("Delete", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Edit, move or delete")
            .accessibilityLabel("Actions for \(item.name)")
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if canEdit { edit() } }
    }

    /// The mode, and the words when the name doesn't say them.
    private var detail: String {
        let mode = HistoryWording.modeTitle(item.mode)
        return item.name == item.text ? mode : "\(mode) · \(ActionDescriber.preview(item.text, limit: 90))"
    }
}

/// "Keep a history of my requests", and the way to the History window.
struct HistorySettingsSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var history: RequestHistory

    var body: some View {
        Section {
            Toggle("Keep a history of my requests", isOn: Binding(get: { history.isOn }, set: { on in
                // Turning it off can show a dialog, so it waits until the switch has finished moving.
                DispatchQueue.main.async { app.setKeepsHistory(on) }
            }))
            // Turning it off asks in a dialog, which waits until Claude is done.
            .disabled(history.isOn && app.isBusy)
            LabeledContent("Past requests") {
                Button("Open History…") { app.historyUI.openHistory() }
            }
        } header: {
            Text("History")
        } footer: {
            Text(footer)
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // Copies may have been made or deleted since.
        .onAppear { history.refreshKeptCopies() }
    }

    private var footer: String {
        // A copy of an earlier history file, which Wingsuit couldn't read in full or a later version wrote.
        let copy = history.hasKeptCopies ? " Wingsuit also kept a copy of an earlier history file, which clearing your history deletes too." : ""
        guard history.isOn else { return "Wingsuit doesn’t keep your requests. What it kept before stays until you clear it in History." + copy }
        let kept = "Wingsuit keeps your last \(HistoryLog.limit) requests to Claude on this Mac, and the last \(HistoryLog.instantLimit) things it did instantly, "
            + "with what it did for each. It never keeps what Claude typed for you, nor pictures of your screen."
        return (app.isBusy ? kept + " You can turn this off once Claude is done." : kept) + copy
    }
}
