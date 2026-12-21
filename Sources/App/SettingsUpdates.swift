import SwiftUI

// Settings › General › Updates: updating Wingsuit by itself, how that's going, Check Now and Install Now.

struct UpdatesSettingsSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var updater: Updater

    static let footnoteWhenOn = "Wingsuit looks for a new version on GitHub every few hours, and installs it when you’re not using Wingsuit. It only installs versions signed with your own “\(UpdateRules.signingIdentity)” identity."
    static let footnoteWhenOff = "Wingsuit looks for a new version only when you click Check Now. It only installs versions signed with your own “\(UpdateRules.signingIdentity)” identity."

    var body: some View {
        Section("Updates") {
            Toggle(isOn: Binding(get: { updater.isAutomatic }, set: { updater.setAutomatic($0) })) {
                Text("Update Wingsuit automatically")
                Text(updater.isAutomatic ? Self.footnoteWhenOn : Self.footnoteWhenOff)
            }
            UpdateStatusLine(status: updater.status, running: updater.runningText, automatic: updater.isAutomatic,
                             accent: app.accent, offersInstallNow: updater.canInstallNow,
                             installNow: { updater.installNow() }, checkNow: { updater.checkNow() })
        }
    }
}

/// How updating is going, with Install Now when there is an update to install, and Check Now.
struct UpdateStatusLine: View {
    let status: UpdateStatus
    let running: String
    let automatic: Bool
    let accent: AccentColor
    let offersInstallNow: Bool
    let installNow: () -> Void
    let checkNow: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            symbol
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(status.text(running: running, automatic: automatic))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if offersInstallNow {
                // After a problem with the update, the same button tries it again.
                Button(status.isProblem ? "Try Again" : "Install Now", action: installNow)
                    .controlSize(.small)
                    .disabled(status.isWorking)
                    .help(status.isProblem
                          ? "Download and check the new version again, and install it if it’s all right. Wingsuit quits and opens again by itself."
                          : "Install the new version now. Wingsuit quits and opens again by itself.")
            }
            Button("Check Now", action: checkNow)
                .controlSize(.small)
                .disabled(status.isWorking)
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .checking, .downloading, .installing:
            ProgressView()
                .controlSize(.mini)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        case .upToDate, .updated:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .available, .waitingToInstall, .readyToInstall:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(accent.gradient)
        case .problem(let problem) where problem.isWorrying:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .notChecked, .problem:
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
    }
}
