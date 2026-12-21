import SwiftUI

// Settings › Saved: the saved requests, to rename, change, reorder, delete and add
// (the section is in SettingsHistory.swift).

struct SavedSettingsTab: View {
    @ObservedObject var app: AppState

    var body: some View {
        Form {
            SavedRequestsSettingsSection(app: app, saved: app.savedRequests)
        }
    }
}
