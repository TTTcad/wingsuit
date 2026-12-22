import SwiftUI

// Settings › General › Updates: updating Wingsuit by itself, how that's going, Check Now and Install Now,
// and where new Claude models come from.

struct UpdatesSettingsSection: View {
    @ObservedObject var app: AppState
    @ObservedObject var updater: Updater
    @ObservedObject var setup: SetupChecker

    static let footnoteWhenOn = "Wingsuit looks for a new version on GitHub every few hours, and installs it when you’re not using Wingsuit. It only installs versions signed with your own “\(UpdateRules.signingIdentity)” identity."
    static let footnoteWhenOff = "Wingsuit looks for a new version only when you click Check Now. It only installs versions signed with your own “\(UpdateRules.signingIdentity)” identity."

    var body: some View {
        Section("Updates") {
            Toggle(isOn: Binding(get: { updater.isAutomatic }, set: { updater.setAutomatic($0) })) {
                Text("Update Wingsuit automatically")
                Text(updater.isAutomatic ? Self.footnoteWhenOn : Self.footnoteWhenOff)
            }
            // In one row, as Check Now is for both.
            VStack(alignment: .leading, spacing: 8) {
                UpdateStatusLine(status: updater.status, running: updater.runningText, automatic: updater.isAutomatic,
                                 accent: app.accent, offersInstallNow: updater.canInstallNow,
                                 checksClaudeCode: setup.cliUpdatesItself,
                                 installNow: { updater.installNow() }, checkNow: { app.checkForUpdates() },
                                 whatsNew: updater.whatsNewPage == nil ? nil : { updater.showWhatsNew() })
                if setup.hasCLI {
                    ClaudeCodeUpdateLine(version: setup.cliVersion, install: setup.cliInstall, isLooking: setup.isUpdatingCLI)
                }
            }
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
    /// Check Now has Claude Code look for a newer version of itself too.
    var checksClaudeCode = false
    let installNow: () -> Void
    let checkNow: () -> Void
    /// Shows what is new in the version running, where there is a page for that.
    var whatsNew: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            UpdateLine(text: status.text(running: running, automatic: automatic)) { symbol }
            if offersInstallNow {
                // After a problem with the update, the same button tries it again.
                Button(status.isProblem ? "Try Again" : "Install Now", action: installNow)
                    .controlSize(.small)
                    .disabled(status.isWorking)
                    .help(status.isProblem
                          ? "Download and check the new version again, and install it if it’s all right. Wingsuit quits and opens again by itself."
                          : "Install the new version now. Wingsuit quits and opens again by itself.")
            }
            if let whatsNew, status.isAboutThisVersion {
                Button(Wording.whatsNew, action: whatsNew)
                    .controlSize(.small)
                    .help("See what’s new in Wingsuit \(running), on the web.")
            }
            Button("Check Now", action: checkNow)
                .controlSize(.small)
                .disabled(status.isWorking)
                .help(checksClaudeCode ? "Look for a new version of Wingsuit, and of Claude Code." : "Look for a new version of Wingsuit.")
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .checking, .downloading, .installing:
            UpdateSpinner()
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

/// Claude Code, which new Claude models come with: its version, and how it is updated.
struct ClaudeCodeUpdateLine: View {
    let version: String?
    let install: ClaudeCodeInstall
    let isLooking: Bool

    var body: some View {
        UpdateLine(text: ClaudeCodeUpdates.settingsLine(version: version, install: install, isLooking: isLooking)) {
            if isLooking {
                UpdateSpinner()
            } else {
                Image(systemName: SettingsTab.claude.symbol).foregroundStyle(.secondary)
            }
        }
    }
}

/// How something is going, in small print, with a symbol before it.
private struct UpdateLine<Symbol: View>: View {
    let text: String
    @ViewBuilder let symbol: Symbol

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 22)
            // Laid over that room, it adds nothing to the height: some symbols are taller than others, and
            // the window would move a little each time one makes way for the spinner.
            .overlay(alignment: .leadingFirstTextBaseline) {
                symbol
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Turns while something is under way, in the place of a symbol.
private struct UpdateSpinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.mini)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }
}
