import Combine
import Foundation

// The tabs of the Settings window, as the rest of the app uses them: the one on show, kept
// for next time, and opening Settings at the tab of a setting the user was pointed to.

/// The tab the Settings window shows. Whichever tab is on show is kept, so Settings opens
/// there next time, after a restart too.
@MainActor
final class SettingsTabSelection: ObservableObject {
    @Published private(set) var current: SettingsTab

    private let defaults: UserDefaults
    static let defaultsKey = "settingsTab"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        current = SettingsTab(saved: defaults.string(forKey: Self.defaultsKey))
    }

    func show(_ tab: SettingsTab) {
        guard tab != current else { return }
        current = tab
        defaults.set(tab.rawValue, forKey: Self.defaultsKey)
    }

    /// ⌃Tab: the next tab, going round. ⌃⇧Tab: the one before.
    func move(by steps: Int) {
        show(current.moved(by: steps))
    }
}

extension AppState {
    /// Opens Settings at a tab, for something that points to one of its settings, such as the
    /// line in the chat that says Claude saved something, or "Manage Saved Requests…".
    func openSettings(at tab: SettingsTab) {
        settingsTabs.show(tab)
        openSettings()
    }
}
