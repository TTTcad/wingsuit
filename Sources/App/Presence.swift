import AppKit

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

    /// Where the news comes from. The self-test's safe mode has a private
    /// centre, so the real screen turning off does not disturb a test.
    let center: NotificationCenter
    private let lockCenter: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    static let lockedNotification = Notification.Name("com.apple.screenIsLocked")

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
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ absence: Absence) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onAway(absence) }
        })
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
