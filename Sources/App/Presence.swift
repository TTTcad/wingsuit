import AppKit
import IOKit.pwr_mgt

/// Why nobody can see what Claude is doing any more.
enum Absence: Equatable {
    case locked
    case screenOff
    case asleep
    case switchedUser

    /// What the conversation says when Claude was stopped because of it.
    var note: String {
        switch self {
        case .locked: return "Stopped, because your Mac was locked."
        case .screenOff: return "Stopped, because your screen turned off."
        case .asleep: return "Stopped, because your Mac went to sleep."
        case .switchedUser: return "Stopped, because another user logged in."
        }
    }
}

/// Notices when the user can no longer see the screen.
///
/// Claude must not carry on then. Keys meant for an app would land in the
/// password field of the lock screen, and work interrupted by closing the lid
/// would go on hours later, when the Mac wakes up.
@MainActor
final class PresenceWatcher {
    var onAway: (Absence) -> Void = { _ in }
    /// Something that took the user away has ended: they may be back.
    var onBack: () -> Void = {}

    /// Where the news comes from. The self-test's safe mode has a private
    /// centre, so the real screen turning off does not disturb a test.
    let center: NotificationCenter
    private let lockCenter: NotificationCenter
    private var tokens: [NSObjectProtocol] = []
    /// What took the user away, as the news said, until the news that it has ended.
    private var reported: Set<Absence> = []

    static let lockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let unlockedNotification = Notification.Name("com.apple.screenIsUnlocked")

    init() {
        if SafeMode.isOn {
            center = NotificationCenter()
            lockCenter = center
        } else {
            center = NSWorkspace.shared.notificationCenter
            lockCenter = DistributedNotificationCenter.default()
        }
    }

    func start() {
        guard tokens.isEmpty else { return }
        watch(center, NSWorkspace.willSleepNotification, .asleep)
        watch(center, NSWorkspace.screensDidSleepNotification, .screenOff)
        watch(center, NSWorkspace.sessionDidResignActiveNotification, .switchedUser)
        watch(lockCenter, Self.lockedNotification, .locked)
        watchEnd(center, NSWorkspace.didWakeNotification, of: [.asleep])
        // Screens that are on again mean a Mac that is awake.
        watchEnd(center, NSWorkspace.screensDidWakeNotification, of: [.screenOff, .asleep])
        watchEnd(center, NSWorkspace.sessionDidBecomeActiveNotification, of: [.switchedUser])
        watchEnd(lockCenter, Self.unlockedNotification, of: [.locked])
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ absence: Absence) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reported.insert(absence)
                self?.onAway(absence)
            }
        })
    }

    private func watchEnd(_ center: NotificationCenter, _ name: Notification.Name, of absences: Set<Absence>) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.reported.isDisjoint(with: absences) else { return }
                self.reported.subtract(absences)
                self.onBack()
            }
        })
    }

    /// Why the user is away now, if they are: as the news said, until the news that it has ended,
    /// or as macOS says right now.
    var absenceNow: Absence? {
        let now = Self.current()
        if !SafeMode.isOn {
            // Should the news that one of these ended go missing, macOS itself says so.
            if now != .locked { reported.remove(.locked) }
            if now != .switchedUser { reported.remove(.switchedUser) }
        }
        return [Absence.switchedUser, .locked, .asleep, .screenOff].first(where: reported.contains) ?? now
    }

    /// The Mac is asleep. macOS has it up now and then all the same, for seconds and in the dark, for its own upkeep: apps
    /// run then, but nobody sees or hears anything of them.
    var isAsleep: Bool {
        guard !SafeMode.isOn else { return reported.contains(.asleep) }
        if Self.isUpInTheDark() { return true }
        // Should the news that it woke up go missing, a display that is on says so.
        return reported.contains(.asleep) && CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// Whether macOS has the Mac up without graphics and sound, as it says itself. False if it doesn't say.
    private static func isUpInTheDark() -> Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != 0 else { return false }
        defer { IOObjectRelease(power) }
        let value = IORegistryEntryCreateCFProperty(power, "System Capabilities" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let capabilities = (value as? NSNumber)?.intValue, capabilities & Int(kIOPMSystemCapabilityCPU) != 0 else { return false }
        return capabilities & Int(kIOPMSystemCapabilityGraphics) == 0
    }

    /// Asks macOS directly whether the lock screen or another user has the
    /// screen right now, in case the news is late. Takes a tenth of a millisecond.
    static func current() -> Absence? {
        guard !SafeMode.isOn, let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return nil }
        return absence(in: session)
    }

    static func absence(in session: [String: Any]) -> Absence? {
        func flag(_ name: String) -> Bool? { (session[name] as? NSNumber)?.boolValue }
        if flag("CGSSessionScreenIsLocked") == true { return .locked }
        if flag("kCGSSessionOnConsoleKey") == false { return .switchedUser }
        return nil
    }
}
