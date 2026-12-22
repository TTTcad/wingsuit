import SwiftUI

// Settings › Privacy: the apps Wingsuit never looks at or touches, the folders Claude can work in, and the
// history of requests (their sections are in MemoryViews.swift, FolderViews.swift and SettingsHistory.swift).

struct PrivacySettingsTab: View {
    @ObservedObject var app: AppState

    var body: some View {
        Form {
            OffLimitsSettingsSection(offLimits: app.offLimits)
            FolderSettingsSection(folders: app.files.folders)
            HistorySettingsSection(app: app, history: app.history)
        }
    }
}
