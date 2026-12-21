import Foundation

/// The tabs of the Settings window, in the order the tab bar shows them.
enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    /// The look, sounds, notifications and opening at login.
    case general
    /// The shortcuts, the voice language and listening.
    case voice
    /// How Claude asks and helps, the model and thinking.
    case claude
    /// What Claude remembers.
    case memory
    /// Off-limits apps and the history.
    case privacy
    /// The saved requests.
    case saved

    var id: String { rawValue }

    /// Where Settings opens the very first time.
    static let first = SettingsTab.general

    /// The tab chosen last, as the defaults keep it. Anything else, such as a tab a later
    /// version had, is the first one.
    init(saved: String?) {
        self = saved.flatMap(SettingsTab.init(rawValue:)) ?? .first
    }

    var title: String {
        switch self {
        case .general: return "General"
        case .voice: return "Voice"
        case .claude: return "Claude"
        case .memory: return "Memory"
        case .privacy: return "Privacy"
        case .saved: return "Saved"
        }
    }

    /// The SF Symbol over its title in the tab bar.
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .voice: return "mic"
        case .claude: return "sparkles"
        case .memory: return "brain"
        case .privacy: return "hand.raised"
        case .saved: return "bookmark"
        }
    }

    /// The tab `steps` along from this one, going round at either end: ⌃Tab is 1, ⌃⇧Tab is -1.
    func moved(by steps: Int) -> SettingsTab {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return self }
        let count = all.count
        return all[((index + steps) % count + count) % count]
    }
}
