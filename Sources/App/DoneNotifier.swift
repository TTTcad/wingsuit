import AppKit
import UserNotifications

/// Whether Wingsuit may post notifications.
enum NotificationPermission: Equatable {
    /// Not known yet, or there is nothing to post them with (the self-test, snapshots).
    case unknown
    case notAsked
    case allowed
    case denied
    /// macOS couldn't ask the user: Wingsuit asked, and got an error back instead of an answer.
    case unavailable
}

/// A notification for a time to come.
struct TimedNotice {
    var notice: DoneNotice
    var id: String
    var date: Date
}

/// Where notifications go: the Mac's Notification Center in the app, a recorder in the self-test.
@MainActor
protocol NotificationPosting: AnyObject {
    func permission() async -> NotificationPermission
    /// Shows the Mac's question whether Wingsuit may post notifications, and returns the answer:
    /// allowed or denied; not asked if the user closed the question without answering; unavailable
    /// if macOS couldn't ask.
    func askPermission() async -> NotificationPermission
    func post(_ notice: DoneNotice, id: String)
    /// The same, as Wingsuit quits: it waits a moment, until macOS has the notification.
    func postBeforeQuitting(_ notice: DoneNotice, id: String)
    /// The same, for a time to come, when Wingsuit may be closed.
    func schedule(_ notices: [TimedNotice])
    /// Takes back a notification, such as a question that has been answered.
    func withdraw(id: String)
    /// Takes back every notification Wingsuit has posted, as when the history is cleared.
    func withdrawAll()
}

/// Wingsuit's sounds for a request: done, and Claude needs your OK. Never in the self-test.
enum AlertSound: String {
    case done = "Glass"
    case approval = "Tink"
    /// Something the user asked to be told about, when no notification can tell them.
    case waited = "Ping"

    /// How long the one for done can be heard clearly, in seconds: a microphone picks it up, too.
    static let doneLength = 0.7

    @MainActor
    static func play(_ sound: AlertSound) {
        guard !SafeMode.isOn else { return }
        NSSound(named: NSSound.Name(sound.rawValue))?.play()
    }
}

/// Whether the user can see the chat.
enum ChatVisibility: Equatable {
    case seen
    case closed
    /// Open, but covered, or on a screen that is off or locked.
    case unseen
}

/// Tells the user, with a Mac notification, that a request has ended or that Claude waits
/// for them, when they can't see the chat. Asks for permission the first time one is needed.
@MainActor
final class DoneNotifier: ObservableObject {
    static let key = "notifiesWhenDone"
    static let approvalID = "wingsuit-approval"
    /// The notification that says Wingsuit was updated.
    static let updatedID = "wingsuit-updated"
    /// How long the window server can take to tell whether a chat that was just brought back can be seen.
    static let secondsToSettle = 0.5

    /// "Notify me when Claude is done or needs me", in Settings. On at first.
    @Published private(set) var isOn: Bool
    @Published private(set) var permission: NotificationPermission = .unknown

    /// Nothing is posted without one. The app supplies the Mac's; the self-test a recorder.
    var poster: NotificationPosting? {
        didSet {
            asking = nil
            askFailed = false
            refreshPermission()
        }
    }
    /// Supplied by the app.
    var chatVisibility: () -> ChatVisibility = { .closed }
    /// A notification was clicked: which, by its id.
    var onClick: (_ id: String) -> Void = { _ in }

    private let defaults: UserDefaults
    /// Goes up with every request that ends, so a late check can tell it is out of date.
    private var serial = 0
    private var approvalSerial = 0
    /// Wingsuit has asked macOS on its own this time, for a notification it needed.
    private var hasAsked = false
    /// The question macOS is showing the user, while it is on screen: every notification waits for the same answer.
    private var asking: Task<NotificationPermission, Never>?
    /// The last time Wingsuit asked, macOS couldn't ask the user.
    private var askFailed = false
    /// The notification about the request that ended last, while it waits to know which sound goes with it: see
    /// `requestEnded(…holdsBack:)`. Takes whether the done sound plays, and whether it is to be quiet.
    private var heldBack: ((_ doneSoundPlays: Bool, _ quiet: Bool) -> Void)?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    /// The notification about a request, by the id of its entry in the history: deleting the
    /// entry takes it back too. A request that isn't kept gets one of its own.
    static func requestID(for entryID: UUID?) -> String {
        "wingsuit-request-\((entryID ?? UUID()).uuidString)"
    }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.key)
        Log.write("Notifications when done switched \(on ? "on" : "off")")
        if on {
            askPermissionIfNeeded()
        } else {
            serial += 1
            approvalSerial += 1
        }
    }

    /// Asks macOS again, as it may have been changed in System Settings.
    func refreshPermission() {
        guard let poster else { return }
        Task {
            let found = await poster.permission()
            if self.poster === poster, self.asking == nil { self.permission = self.settled(found) }
        }
    }

    /// The user switched notifications on: the Mac's question comes now, rather than when one is
    /// first needed. Also if it was asked before and left unanswered, or couldn't be asked.
    private func askPermissionIfNeeded() {
        guard let poster else { return }
        Task {
            var found = await poster.permission()
            if found == .notAsked, self.poster === poster { found = await self.ask(poster) }
            if self.poster === poster { self.permission = self.settled(found) }
        }
    }

    /// What Settings should say: macOS reports that it hasn't asked yet also when it couldn't.
    private func settled(_ found: NotificationPermission) -> NotificationPermission {
        found == .notAsked && askFailed ? .unavailable : found
    }

    /// Shows the Mac's question, or waits for the answer to the one that is showing.
    private func ask(_ poster: NotificationPosting) async -> NotificationPermission {
        if let asking { return await asking.value }
        hasAsked = true
        let question = Task { await poster.askPermission() }
        asking = question
        let answer = await question.value
        if asking == question {
            asking = nil
            askFailed = answer == .unavailable
        }
        return answer
    }

    /// Whether a notification may be posted now. The first time one is needed, macOS asks the user.
    private func permissionToPost(_ poster: NotificationPosting) async -> NotificationPermission {
        if let asking { return await asking.value }
        let found = await poster.permission()
        if let asking { return await asking.value }    // asked meanwhile, for another notification
        guard found == .notAsked, !hasAsked else { return found }
        return await ask(poster)
    }

    /// Whether a notification can tell the user of something they ask to be told about later, such as a timer. If macOS
    /// has never asked them, it does now; their answer is not waited for.
    func canTellLater() async -> WaitPrompts.Notifying {
        guard let poster else { return .off }
        if asking != nil { return .asking }
        let found = await poster.permission()
        guard self.poster === poster else { return .off }
        permission = settled(found)
        guard found == .notAsked else { return found == .allowed ? .allowed : .off }
        // Asked already, and macOS couldn't put the question.
        guard !askFailed else { return .off }
        Task {
            let answer = await self.ask(poster)
            if self.poster === poster { self.permission = self.settled(answer) }
        }
        return .asking
    }

    // MARK: When to post

    /// A request ended. `doneSoundPlays`: Wingsuit's own done sound is playing. `showsStep`: in
    /// "Show me how", a step is on the screen for the user to do. `entryID`: its entry in the history.
    /// `quiet`: another of Wingsuit's sounds plays, such as the one for listening on: no sound at all.
    /// `holdsBack`: which sound goes with it is not known yet, as listening on after the reply is only starting;
    /// the notification waits for `postHeldBack`.
    func requestEnded(_ outcome: RequestOutcome, reply: String, request: String, doneSoundPlays: Bool,
                      showsStep: Bool = false, entryID: UUID? = nil, quiet: Bool = false, holdsBack: Bool = false) {
        serial += 1
        let serial = self.serial
        // As for one on its way, a notification held back for an earlier request is out of date now.
        heldBack = nil
        let post = { [weak self] (doneSoundPlays: Bool, quiet: Bool) in
            guard let self, self.serial == serial else { return }
            self.notify(id: Self.requestID(for: entryID), isCurrent: { [weak self] in self?.serial == serial }) { [weak self] seen in
                DoneNotice.afterRequest(outcome, reply: reply, request: request, chatIsSeen: seen,
                                        isOn: self?.isOn ?? false, doneSoundPlays: doneSoundPlays, showsStep: showsStep, quiet: quiet)
            }
        }
        if holdsBack { heldBack = post } else { post(doneSoundPlays, quiet) }
    }

    /// Which sound goes with the notification held back is known: it goes now, if it still may. `doneSoundPlays`
    /// and `quiet` as for `requestEnded`.
    func postHeldBack(doneSoundPlays: Bool, quiet: Bool) {
        guard let post = heldBack else { return }
        heldBack = nil
        post(doneSoundPlays, quiet)
    }

    /// Wingsuit quits in the middle of a request. Nothing waits for macOS now: the notification goes
    /// at once if it may, quietly, as quitting was the user's doing, or the Mac's. A chat that is open
    /// but can't be seen, such as on a locked screen, counts as unseen: there is no time to look again.
    func requestEndedAtQuit(_ outcome: RequestOutcome, reply: String, request: String, entryID: UUID?) {
        serial += 1
        approvalSerial += 1
        guard let poster, permission == .allowed, chatVisibility() != .seen,
              var notice = DoneNotice.afterRequest(outcome, reply: reply, request: request, chatIsSeen: false,
                                                   isOn: isOn, doneSoundPlays: false) else { return }
        notice.playsSound = false
        poster.postBeforeQuitting(notice, id: Self.requestID(for: entryID))
        Log.write("Posted a notification (\(notice.kind.rawValue)) as Wingsuit quit")
    }

    /// Claude asks for the user's OK. The chat normally comes up for that; this is for when it can't be seen.
    func approvalWaiting(request: String, approvalSoundPlays: Bool, stillWaiting: @escaping () -> Bool) {
        approvalSerial += 1
        let serial = approvalSerial
        notify(id: Self.approvalID, isCurrent: { [weak self] in self?.approvalSerial == serial && stillWaiting() }) { [weak self] seen in
            DoneNotice.forApproval(request: request, chatIsSeen: seen, isOn: self?.isOn ?? false,
                                   approvalSoundPlays: approvalSoundPlays)
        }
    }

    /// The question was answered, or the request ended: its notification would only mislead.
    func approvalEnded() {
        approvalSerial += 1
        poster?.withdraw(id: Self.approvalID)
    }

    /// A request was deleted from the history: its notification goes too, as it holds the request's words.
    func withdrawRequest(entryID: UUID) {
        poster?.withdraw(id: Self.requestID(for: entryID))
    }

    /// The history was cleared: every notification goes, along with those still on their way.
    func withdrawAll() {
        serial += 1
        approvalSerial += 1
        poster?.withdrawAll()
    }

    func clicked(_ id: String) {
        onClick(id)
    }

    private func notify(id: String, isCurrent: @escaping () -> Bool, notice: @escaping (_ chatIsSeen: Bool) -> DoneNotice?) {
        guard isOn, poster != nil else { return }
        switch chatVisibility() {
        case .seen:
            return
        case .closed:
            if let made = notice(false) { deliver(made, id: id, isCurrent: isCurrent) }
        case .unseen:
            // Just brought back, or covered. Whether it can be seen is known a moment later.
            Task {
                await snooze(Self.secondsToSettle)
                guard isCurrent() else { return }
                if let made = notice(self.chatVisibility() == .seen) { self.deliver(made, id: id, isCurrent: isCurrent) }
            }
        }
    }

    private func deliver(_ notice: DoneNotice, id: String, isCurrent: @escaping () -> Bool) {
        guard let poster else { return }
        Task {
            let found = await self.permissionToPost(poster)
            guard self.poster === poster else { return }
            self.permission = self.settled(found)
            // A refusal is respected quietly: Settings says how to change it. And while macOS asked,
            // things may have moved on: the question answered, a newer request ended, the chat opened.
            guard found == .allowed, self.isOn, isCurrent(), self.chatVisibility() != .seen else { return }
            poster.post(notice, id: id)
            Log.write("Posted a notification (\(notice.kind.rawValue))")
        }
    }

    // MARK: For snapshots

    func setPermissionForPreview(_ permission: NotificationPermission) {
        self.permission = permission
    }
}

/// Notifications in the Mac's Notification Center. Only the app itself uses this:
/// never the self-test, nor snapshots.
@MainActor
final class SystemNotifications: NSObject, NotificationPosting, UNUserNotificationCenterDelegate {
    /// A notification was clicked: which, by its id.
    var onClick: (_ id: String) -> Void = { _ in }

    /// Becomes the one told about clicks. Called once, as the app starts.
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func permission() async -> NotificationPermission {
        switch await Self.authorizationStatus() {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        @unknown default: return .denied
        }
    }

    func askPermission() async -> NotificationPermission {
        let (allowed, errorCode) = await Self.requestAuthorization()
        if allowed {
            Log.write("Notifications are allowed")
            return .allowed
        }
        if let errorCode {
            Log.write("macOS could not ask whether Wingsuit may post notifications (error \(errorCode))")
            return .unavailable
        }
        let found = await permission()
        Log.write(found == .denied ? "Notifications are not allowed" : "The question about notifications went unanswered")
        return found
    }

    func post(_ notice: DoneNotice, id: String) {
        UNUserNotificationCenter.current().add(Self.request(notice, id: id)) { error in
            if let error { Log.write("A notification could not be posted (error \((error as NSError).code))") }
        }
    }

    func postBeforeQuitting(_ notice: DoneNotice, id: String) {
        Self.addAndWait([Self.request(notice, id: id)])
    }

    func schedule(_ notices: [TimedNotice]) {
        Self.addAndWait(notices.map { timed in
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(timed.date.timeIntervalSinceNow, 1), repeats: false)
            return Self.request(timed.notice, id: timed.id, trigger: trigger)
        })
    }

    /// Hands macOS notifications as Wingsuit quits: waits, a second at most, until it has them all.
    private static func addAndWait(_ requests: [UNNotificationRequest]) {
        let handedOver = DispatchGroup()
        for request in requests {
            handedOver.enter()
            UNUserNotificationCenter.current().add(request) { _ in handedOver.leave() }
        }
        _ = handedOver.wait(timeout: .now() + 1)
    }

    private static func request(_ notice: DoneNotice, id: String, trigger: UNNotificationTrigger? = nil) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.sound = notice.playsSound ? .default : nil
        content.threadIdentifier = "wingsuit"
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    func withdraw(id: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.removePendingNotificationRequests(withIdentifiers: [id])
    }

    func withdrawAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    nonisolated private static func authorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// Whether it is allowed, and the error's code if macOS couldn't ask.
    nonisolated private static func requestAuthorization() async -> (Bool, Int?) {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, error in
                continuation.resume(returning: (allowed, error.map { ($0 as NSError).code }))
            }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Shown also while Wingsuit is the active app: they are only posted when the chat can't be seen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let id = response.notification.request.identifier
            Task { @MainActor in self.onClick(id) }
        }
        completionHandler()
    }
}
