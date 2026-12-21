import SwiftUI

// Settings › Privacy: the apps Wingsuit never looks at or touches, and the history of requests
// (their sections are in MemoryViews.swift and SettingsHistory.swift).

struct PrivacySettingsTab: View {
    @ObservedObject var app: AppState

    var body: some View {
        Form {
            OffLimitsSettingsSection(offLimits: app.offLimits)
            HistorySettingsSection(app: app, history: app.history)
        }
    }
}
