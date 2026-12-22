import AppKit

extension AppPaths {
    /// What Wingsuit waits for. The self-test keeps it in its own folder, like everything else.
    static var waitingFile: URL { supportDirectory.appendingPathComponent("waiting.json") }
}

/// Waits for what the user asked to be told about: timers, and things watched for on the screen. It goes on by
/// itself while Claude is done or works on something else, and across Wingsuit closing and opening.
///
/// Something watched for is pictured every few seconds and compared on the Mac (`WatchPace`). When there is a reason
/// to, a second Claude looks at a picture from when watching began and one from now, and says whether it has
/// happened. Once it says yes, it looks again a few seconds later, as screens flicker. Nothing is looked at while
/// the Mac is locked or asleep, and no picture is kept. What can't be seen for now is not given up: the user is told
/// (`WatchSight`), and watching goes on once it can.
@MainActor
final class WaitingCenter: ObservableObject {
    struct Timings {
        var pace = WatchPace.Timings()
        var sight = WatchSight.Timings()
        /// How long after a yes Claude looks again.
        var confirm = 3.0
        /// Once the user is back at the Mac, what ran out meanwhile is watched for this much longer: it may well have happened.
        var grace = 120.0
        /// A pause between two looks that takes this much longer than it should: the Mac was asleep.
        var asleep = 15.0
        /// When Claude can't be reached, it is asked again after these many seconds, one after the other.
        var retries = [15.0, 30, 60, 120, 300]
        /// The same when the user's plan is used up, or its sign-in isn't accepted.
        var usageRetry = 600.0
        /// While something is missing in the setup, how often is looked whether it is there by now.
        var setupRefresh = 60.0
        /// How long Claude can't be reached before the user is told.
        var untilUnreachable = 600.0
        /// How long Wingsuit's setup may lack something before the user is told: it isn't known at once as Wingsuit opens.
        var untilNotSetUp = 60.0
        /// Between telling the user that Claude goes on and it doing so: it is about to use their Mac.
        var notice = 2.0
        /// When it has been longer than this since they were told, they are told again before it does.
        var noticeLasts = 60.0
        /// Going on waits this long for the user's hands to rest (`Hands`). Then it is left to them.
        var patience = 60.0
        /// What comes next isn't started any more when it comes this much too late.
        var tooLate = 600.0
        /// A timer that rings this much too late says so.
        var late = 60.0
        /// How often is looked at whether what comes next can start.
        var poll = 0.4
    }

    /// What Wingsuit asks of the Mac while it waits.
    enum Awake: Equatable {
        case nothing
        /// Not to slow Wingsuit down as an app nobody uses, so it is on time.
        case wingsuit
        /// Not to go to sleep by itself either: a timer rings within the hour.
        case mac
    }

    /// Everything waited for, in the order it was set up.
    @Published private(set) var waits: [Wait] = []
    /// What keeps something from being watched for now, by its id.
    @Published private(set) var troubles: [String: WatchTrouble] = [:]
    /// What keeps Claude from looking at anything now.
    @Published private(set) var hold: WaitHold?
    /// The user was told something while the chat was closed, and hasn't opened it since. The menu bar icon says so.
    @Published var hasNews = false
    /// When the user was last told something that goes with the chat: it has a Do It Now button, or there was no notification.
    var lastNewsAt: Date?
    /// The chat is open. Otherwise nobody sees its chips, and their times needn't go on.
    @Published var chatIsOpen = false
    private(set) var awake = Awake.nothing
    /// When a notification last came with a sound, on the steady clock: several at once make one.
    var soundedAt = -Double.infinity

    // Supplied by the app. The self-test supplies stand-ins.
    var looker: PlaceLooker?
    /// Asks the second Claude about the pictures.
    var ask: (_ question: String, _ jpegImages: [Data]) async -> WatchVerdict = { _, _ in .failed(.other) }
    /// Another question comes in a moment, or doesn't after all.
    var getReadyToAsk: (Bool) -> Void = { _ in }
    /// Wingsuit is about to quit: whatever is being asked ends at once.
    var stopAsking: () -> Void = {}
    /// Nobody can see the screen: the Mac is locked, asleep or in someone else's hands.
    var isAway: () -> Bool = { false }
    /// The Mac is asleep, also while macOS has it up for some seconds in the dark, for its own upkeep: nobody would hear a timer.
    var isAsleep: () -> Bool = { false }
    /// What Wingsuit lacks to watch anything, as far as it knows without asking Claude.
    var lacks: () -> WaitHold? = { nil }
    /// Has another look at the setup: the user may have put it right without Wingsuit hearing of it, as in Terminal.
    var refreshSetup: () -> Void = {}
    /// Claude has turned the sign-in away, more than once. `lacksPlan`: the account may not use it.
    var signInRejected: (_ lacksPlan: Bool) -> Void = { _ in }
    /// Claude has answered, so the sign-in is fine.
    var signInWorks: () -> Void = {}
    /// Claude works on a request of the user's: looks come less often meanwhile.
    var isBusy: () -> Bool = { false }
    /// Whether what comes next can start now.
    var mayGoOn: () -> Bool = { false }
    /// Starts what comes next.
    var goOn: (Wait) -> Void = { _ in }
    /// Tells the user. `quietly`: only in the chat.
    var tell: (_ news: WaitNews, _ quietly: Bool) -> Void = { _, _ in }
    /// Keeps the Mac, or only Wingsuit, awake. Never in the self-test's safe mode.
    var stayAwake: (Awake) -> Void = { _ in }
    /// What the user's hands are doing.
    var hands: () -> Hands = { .away }
    /// Whether what comes next may need the user's mouse, keyboard or screen, so that it waits for their hands to rest. Not if
    /// Claude does it in the background: then they can go on with what they are doing.
    var takesHands: (Wait) -> Bool = { _ in true }
    /// Whether the user has the keyboard in one of Wingsuit's own windows, which any request takes it from. The self-test says so itself.
    var keyboardIsOurs: () -> Bool = { !SafeMode.isOn && (NSApp.keyWindow != nil || NSApp.isActive) }
    var now: () -> Date = { Date() }
    var steady: () -> Double = WaitingCenter.steadyNow
    var timings = Timings()

    /// A clock that only goes forward, whatever happens to the Mac's own, and goes on while the Mac sleeps.
    nonisolated static func steadyNow() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    private var list = WaitList() {
        didSet {
            guard list != oldValue else { return }
            if waits != list.waits { waits = list.waits }
            save()
            updateAwake()
        }
    }
    private let file: () -> URL?
    private var hasStarted = false
    private var hasShutDown = false
    /// The loop of each thing watched for, by its id.
    private var watching: [String: Task<Void, Never>] = [:]
    private var timers: Task<Void, Never>?
    private var goingOn: Task<Void, Never>?
    /// When the user last heard that Claude goes on with something, by its id, on the steady clock.
    private var toldAt: [String: Double] = [:]
    /// When Claude was last seen at work on something else that the user had asked for.
    private var busyAt = Date.distantPast
    /// When each timer that takes so many seconds is due, on the steady clock.
    private var steadyDue: [String: Double] = [:]
    /// The question last put to Claude, for the next one to wait for: one is asked at a time.
    private var lastQuestion: Task<Void, Never>?
    private var questionsWaiting = 0

    // While Claude can't be asked.
    /// `lacks` said that something was missing.
    private var lackedSomething = false
    private var retryAt: Double?
    private var holdSince: Double?
    private var saidHold = false
    private var failuresInARow = 0
    /// How often in a row Claude has turned the sign-in away. Once may be by chance, as while Claude Code renews it.
    private var signInFailures = 0
    /// When the setup is looked at again, and when Claude is asked although the sign-in doesn't seem to work.
    private var refreshAt = 0.0
    private var tryAt = 0.0
    /// The one thing about which it is asked then.
    private var trying: String?

    /// `file`: where what is waited for is kept, asked only when it is needed.
    init(file: @escaping () -> URL?) {
        self.file = file
    }

    // MARK: Setting up and giving up

    /// What to tell Claude if there is no room for one more thing to watch for.
    var noRoomToWatch: Wait.Problem? { list.noRoomToWatch }

    /// `first`: how it looks now, closely.
    @discardableResult
    func watch(_ order: WatchOrder, at place: WatchedPlace, first: PlacePicture?) throws -> Wait {
        let now = now()
        let watch = Watch(condition: order.condition, place: place, until: now.addingTimeInterval(Double(order.minutes) * 60), minutes: order.minutes)
        let wait = try list.add(name: order.name, say: order.say, then: order.then, kind: .watch(watch), at: now)
        Log.write("Waiting: \(wait.id) watches \(Self.kind(of: place)) for \(order.minutes) min\(wait.then == nil ? "" : ", and goes on then"); \(list.waits.count) in all")
        startWatching(wait.id, first: first)
        return wait
    }

    @discardableResult
    func setTimer(_ order: TimerOrder) throws -> Wait {
        let now = now()
        let countdown = Countdown(due: order.due, seconds: order.seconds)
        let wait = try list.add(name: order.name ?? WaitWording.timerName(order.seconds), say: order.say ?? WaitWording.timerSay, then: order.then,
                                kind: .timer(countdown), at: now)
        if order.seconds != nil { steadyDue[wait.id] = steady() + order.due.timeIntervalSince(now) }
        Log.write("Waiting: \(wait.id) is a timer due in \(Int(order.due.timeIntervalSince(now))) s\(wait.then == nil ? "" : ", and goes on then"); \(list.waits.count) in all")
        startTimers()
        return wait
    }

    private static func kind(of place: WatchedPlace) -> String {
        if case .window = place { return "a window" }
        return "a display"
    }

    /// Gives up what is waited for: the user clicked its ×, or Claude was asked to. Returns it, if it was still there.
    @discardableResult
    func stop(_ id: String) -> Wait? {
        guard let wait = drop(id) else { return nil }
        Log.write("Waiting: \(id) was given up; \(list.waits.count) left")
        return wait
    }

    func stopAll() -> [Wait] {
        list.waits.compactMap { stop($0.id) }
    }

    /// Takes something off the list, and ends whatever goes on for it.
    @discardableResult
    private func drop(_ id: String) -> Wait? {
        watching[id]?.cancel()
        watching[id] = nil
        if troubles[id] != nil { troubles[id] = nil }
        steadyDue[id] = nil
        toldAt[id] = nil
        if trying == id { trying = nil }
        guard let wait = list.remove(id) else { return nil }
        forgetWindow(of: wait)
        if watching.isEmpty { release() }
        return wait
    }

    /// What was known of its window is of no use any more, unless something else is watched for there.
    private func forgetWindow(of wait: Wait) {
        guard case .window(let window)? = wait.watch?.place else { return }
        let isWatchedStill = list.waits.contains { other in
            guard other.id != wait.id, other.happenedAt == nil, case .window(let place)? = other.watch?.place else { return false }
            return place.windowID == window.windowID
        }
        if !isWatchedStill { looker?.forget(window) }
    }

    // MARK: Opening and closing

    /// Goes on with what was waited for when Wingsuit closed. Returns the timers macOS was to ring meanwhile, and
    /// that aren't due yet: Wingsuit rings them itself now.
    func resume() -> [Wait] {
        guard !hasStarted else { return [] }
        if let url = file(), let data = try? Data(contentsOf: url) {
            if let read = WaitList.decoded(from: data) {
                list = read
            } else {
                Log.write("Waiting: the file could not be read; nothing is waited for")
                try? FileManager.default.removeItem(at: url)
            }
        }
        hasStarted = true
        guard !list.isEmpty else { return [] }
        Log.write("Waiting: \(list.waits.count) from before Wingsuit was opened")
        let now = now()
        var stillToRing: [Wait] = []
        for var wait in list.waits where wait.happenedAt == nil {
            let wasHandedOver = wait.handedOver
            wait.handedOver = false
            if let countdown = wait.countdown {
                if countdown.due <= now {
                    list.update(wait)
                    // macOS told the user at the time, if it could: then only the chat says so.
                    rang(wait, late: now.timeIntervalSince(countdown.due), wingsuitWasClosed: true, quietly: wasHandedOver)
                    continue
                }
                if countdown.seconds != nil { steadyDue[wait.id] = steady() + countdown.due.timeIntervalSince(now) }
                if wasHandedOver { stillToRing.append(wait) }
                list.update(wait)
            } else if let watch = wait.watch {
                if watch.until <= now {
                    finish(wait.id, .wingsuitClosed)
                } else {
                    startWatching(wait.id, first: nil)
                }
            }
        }
        startTimers()
        startGoingOn()
        return stillToRing
    }

    /// Wingsuit is about to quit. What is waited for goes on once it is opened again. Returns the timers, for macOS to
    /// ring meanwhile if `handsOver`.
    func shutDown(handsOver: Bool) -> [Wait] {
        guard !hasShutDown else { return [] }
        hasShutDown = true
        for loop in watching.values { loop.cancel() }
        watching = [:]
        timers?.cancel()
        goingOn?.cancel()
        stopAsking()
        let running = list.waits.filter { $0.countdown != nil && $0.happenedAt == nil }
        if handsOver {
            var changed = list
            for var wait in running {
                wait.handedOver = true
                changed.update(wait)
            }
            list = changed
        }
        awake = .nothing
        stayAwake(.nothing)
        return handsOver ? running : []
    }

    /// Whether Wingsuit can close for a moment, to install an update: everything else is carried over.
    var canCloseForAMoment: Bool {
        guard questionsWaiting == 0 else { return false }
        return !list.waits.contains { wait in
            wait.happenedAt != nil || (wait.countdown.map { $0.due.timeIntervalSince(now()) < 180 } ?? false)
        }
    }

    private func save() {
        // Not in a snapshot, which never starts it.
        guard hasStarted, let url = file() else { return }
        do {
            guard !list.isEmpty else {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                return
            }
            try list.encoded().write(to: url, options: .atomic)
            // What the user waits for is for their eyes only.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.write("Waiting: could not be saved (error \((error as NSError).code))")
        }
    }

    private func updateAwake() {
        guard !hasShutDown else { return }
        // One that has rung no longer counts: what comes next can wait for the user for days. Nor does one that is due, and
        // rings once the Mac is awake.
        let soon = list.waits.contains { wait in
            wait.happenedAt == nil && wait.countdown.map { (0..<3600).contains($0.due.timeIntervalSince(now())) } ?? false
        }
        let wanted: Awake = list.isEmpty ? .nothing : soon ? .mac : .wingsuit
        guard wanted != awake else { return }
        awake = wanted
        stayAwake(wanted)
    }

    // MARK: Timers

    private func startTimers() {
        timers?.cancel()
        timers = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = self?.lookAtTimers() else { return }
                await snooze(pause)
            }
        }
    }

    /// Rings the timers that are due. Returns how long until the next look, a second at most, as the Mac may
    /// sleep and its clock be changed; nil if no timer runs any more.
    private func lookAtTimers() -> Double? {
        var pause = 1.0
        var isAnyLeft = false
        for var wait in list.waits where wait.happenedAt == nil {
            guard var countdown = wait.countdown else { continue }
            let left = steadyDue[wait.id].map { $0 - steady() } ?? countdown.due.timeIntervalSince(now())
            if left <= 0 {
                // Nobody would see or hear it. It rings once the Mac is awake.
                if isAsleep() {
                    isAnyLeft = true
                } else {
                    rang(wait, late: -left, wingsuitWasClosed: false, quietly: false)
                }
                continue
            }
            // The Mac's clock was changed: 20 minutes are still 20 minutes, and due at another time.
            if abs(now().addingTimeInterval(left).timeIntervalSince(countdown.due)) > 2 {
                countdown.due = now().addingTimeInterval(left)
                wait.countdown = countdown
                list.update(wait)
                Log.write("Waiting: \(wait.id) is due at another time, as the Mac's clock was changed")
            }
            isAnyLeft = true
            pause = min(pause, left)
        }
        updateAwake()
        return isAnyLeft ? max(pause, 0.02) : nil
    }

    private func rang(_ wait: Wait, late: Double, wingsuitWasClosed: Bool, quietly: Bool) {
        Log.write("Waiting: \(wait.id) rang\(late > timings.late ? ", \(Int(late)) s late" : "")")
        let lateness: WaitLateness? = late <= timings.late ? nil : wingsuitWasClosed ? .wingsuitClosed : .macAsleep
        happened(wait, late: lateness, overdue: late, quietly: quietly)
    }

    // MARK: It has happened

    /// `overdue`: how long ago, in seconds, as far as is known.
    private func happened(_ wait: Wait, late: WaitLateness?, overdue: Double, quietly: Bool = false) {
        let goesOn = wait.then != nil && overdue <= timings.tooLate
        if goesOn {
            // It stays on the list until what comes next has started, also should Wingsuit close before that.
            watching[wait.id]?.cancel()
            watching[wait.id] = nil
            if troubles[wait.id] != nil { troubles[wait.id] = nil }
            var changed = list[wait.id] ?? wait
            changed.happenedAt = now().addingTimeInterval(-overdue)
            list.update(changed)
            forgetWindow(of: changed)
            if watching.isEmpty { release() }
            // Only noted in the chat, it may well go unseen.
            if !quietly { toldAt[wait.id] = steady() }
        } else {
            drop(wait.id)
        }
        tell(.happened(wait, late: late, goesOn: goesOn), quietly)
        if goesOn { startGoingOn() }
    }

    private func startGoingOn() {
        guard goingOn == nil, list.waits.contains(where: { $0.happenedAt != nil }) else { return }
        goingOn = Task { [weak self] in
            var turn: Turn?
            while !Task.isCancelled {
                guard let self, self.goOnIfPossible(&turn) else { break }
                await snooze(self.timings.poll)
            }
            if !Task.isCancelled { self?.goingOn = nil }
        }
    }

    /// What has happened, and Claude is yet to go on from, in turn.
    private var toGoOnWith: [Wait] {
        list.waits.filter { $0.happenedAt != nil }.sorted { ($0.happenedAt ?? .distantPast) < ($1.happenedAt ?? .distantPast) }
    }

    /// The user doesn't want Claude to go on with what is next in turn. Returns it, if there was something.
    func callOffNext() -> Wait? {
        guard let wait = toGoOnWith.first else { return nil }
        leave(wait, .calledOff, quietly: true)
        return wait
    }

    /// What goes on next, and since when only the user is in its way, on the steady clock.
    private struct Turn {
        var id: String
        var since: Double
    }

    /// Starts what comes next, one after the other, once Claude is free, the user knows, and their hands rest: Claude is
    /// about to use the Mac. What couldn't start for a while is left to them. False once there is nothing left.
    private func goOnIfPossible(_ turn: inout Turn?) -> Bool {
        let next = toGoOnWith
        guard !next.isEmpty else { return false }
        // What the user asks for themselves comes first, however long it takes: that makes nothing late.
        if isBusy() { busyAt = now() }
        // Not while the Mac is locked: keys would end up in the password field.
        guard !isAway() else {
            turn = nil
            return true
        }
        for wait in next where now().timeIntervalSince(max(busyAt, wait.happenedAt ?? .distantPast)) > timings.tooLate {
            leave(wait, .tooLate)
        }
        guard mayGoOn(), let wait = next.first(where: { list[$0.id] != nil }) else {
            turn = nil
            return true
        }
        let time = steady()
        if turn?.id != wait.id {
            // Its turn has come. What the user heard a while ago, they may not think of any more.
            turn = Turn(id: wait.id, since: time)
            if time - (toldAt[wait.id] ?? -.infinity) > timings.noticeLasts {
                toldAt[wait.id] = time
                tell(.goesOnNow(wait), false)
            }
        }
        guard time - (toldAt[wait.id] ?? time) >= timings.notice else { return true }
        guard hands().rest || !(takesHands(wait) || keyboardIsOurs()) else {
            if time - (turn?.since ?? time) >= timings.patience {
                turn = nil
                leave(wait, .handsBusy)
            }
            return true
        }
        turn = nil
        drop(wait.id)
        Log.write("Waiting: \(wait.id) goes on with what comes next")
        goOn(wait)
        return true
    }

    /// Claude doesn't go on with what was to come next. The user can have it do so.
    private func leave(_ wait: Wait, _ why: NotGoneOn, quietly: Bool = false) {
        guard drop(wait.id) != nil else { return }
        Log.write("Waiting: \(wait.id) doesn't go on (\(why))")
        tell(.didNotGoOn(wait, why), quietly)
    }

    // MARK: Watching

    private func startWatching(_ id: String, first: PlacePicture?) {
        watching[id] = Task { [weak self] in await self?.watch(id, first: first) }
    }

    /// Whether something is still watched for. Ids are never used again, so a late answer can tell by its own.
    private func isWatching(_ id: String) -> Bool {
        !Task.isCancelled && isStillWatched(id)
    }

    private func isStillWatched(_ id: String) -> Bool {
        watching[id] != nil && list[id].map { $0.happenedAt == nil } ?? false
    }

    /// What a check with Claude came to, once a second look has said the same.
    private enum Finding {
        case yes
        case problem
        case no
        /// The window shows something else than what it is about.
        case elsewhere
        /// Claude couldn't be asked, or something came in between. It is asked again soon.
        case nothing
    }

    /// Looks at one thing until it has happened, or its time is over.
    private func watch(_ id: String, first: PlacePicture?) async {
        guard let start = list[id]?.watch else { return }
        let seconds = max(start.until.timeIntervalSince(now()), 1)
        var end = steady() + seconds
        var pace = WatchPace(seconds: seconds, checksMade: start.checks, startingAt: steady(), with: first?.glimpse, timings: timings.pace)
        var sight = WatchSight(timings: timings.sight)
        /// How it looked when watching began, or began again. Only ever in memory.
        var before = await first?.encoded()
        /// How it looked last: all there is to go by once its window has gone.
        var last = first
        /// How it looked when Claude last saw something else there.
        var elsewhereAs: Glimpse?
        var wasAway = false
        var failures = 0

        while true {
            let pause = pace.pause(at: steady()) * (isBusy() ? 2 : 1)
            let pausedAt = steady()
            await snooze(pause)
            guard isWatching(id), let looker else { return }
            // Nothing is looked at while nobody can see the screen.
            if isAway() {
                wasAway = true
                continue
            }
            // Asleep: the pause took far longer than it should. Or the time to watch has been over for long, as when the Mac fell
            // asleep in the middle of a look, or while Claude was asked.
            if steady() - pausedAt > pause + timings.asleep || steady() - end > pause + timings.asleep { wasAway = true }
            if wasAway {
                wasAway = false
                pace.missedSomething()
                end = max(end, steady() + timings.grace)
            }
            let isLast = steady() >= end
            if isHeldUp(for: id) {
                if isLast { return finish(id, .outOfSight) }
                pace.missedSomething()
                continue
            }
            pace.checksMade = list[id]?.watch?.checks ?? 0

            let look = await looker.look(at: start.place, closely: false)
            guard isWatching(id) else { return }
            switch look {
            case .seen(let picture):
                last = picture
                failures = 0
                // Wingsuit may see the screen again.
                if hold == .notSetUp { release() }
                if sight.sees() { pace.missedSomething() }
            case .cannotSee(let why):
                // It went while the user was there. What is waited for may be the very reason, or have happened just before.
                if why == .notShowing, sight.trouble == nil, let last, pace.isWorthAsking(last.glimpse, at: steady()),
                   await hadHappened(id, last: last, before: before, gone: .notShowing) {
                    if let wait = list[id], isStillWatched(id) { happenedOnScreen(wait) }
                    return
                }
                guard isWatching(id) else { return }
                sight.cannotSee(why, at: steady())
            case .unsure:
                continue
            case .failed:
                failures += 1
                if failures >= 3 { sight.cannotSee(.noPicture, at: steady()) }
            case .notAllowed:
                holdUp(.notSetUp)
                retryAt = steady() + timings.retries[0]
            case .gone(let why):
                // The same, for good: an installer that is done closes its window.
                let gone: WindowGone? = why == .windowClosed ? .closed : why == .appQuit ? .appQuit : nil
                if let gone, sight.trouble == nil, let last, await hadHappened(id, last: last, before: before, gone: gone) {
                    if let wait = list[id], isStillWatched(id) { happenedOnScreen(wait) }
                } else if isWatching(id) {
                    finish(id, why)
                }
                return
            }
            show(sight.trouble, for: id)
            guard case .seen(let picture) = look else {
                tellOfTrouble(&sight, of: id)
                if isLast { return finish(id, .outOfSight) }
                continue
            }

            let glimpse = picture.glimpse
            // Once it looks otherwise than that, the user may be back: what Claude says next tells.
            if let elsewhereAs, glimpse.change(since: elsewhereAs) != .news { tellOfTrouble(&sight, of: id) }
            guard pace.saw(glimpse, at: steady()) || isLast else { continue }
            // Everything on the display, from before the user put an app off limits, may show that app.
            if let picture = before, !looker.maySend(start.place, takenWithout: picture.offLimits) { before = nil }
            let finding = await check(id, before: before, wasElsewhere: sight.trouble == .showsSomethingElse)
            if trying == id { trying = nil }
            if finding == .yes {
                if let wait = list[id], isStillWatched(id) { happenedOnScreen(wait) }
                return
            }
            guard isWatching(id) else { return }
            if finding != .nothing {
                sight.shows(somethingElse: finding == .elsewhere, at: steady())
                elsewhereAs = finding == .elsewhere ? glimpse : nil
                show(sight.trouble, for: id)
                tellOfTrouble(&sight, of: id)
            }
            // At the end, unless the user has just left: then it is looked at once more when they are back.
            if isLast, !isAway() { return finish(id, finding == .no || finding == .problem ? .timeUp : .outOfSight) }
            if (list[id]?.watch?.checks ?? 0) >= WatchPace.mostChecks { return finish(id, .tooManyChecks) }
            if finding == .nothing {
                pace.missedSomething()
                continue
            }
            pace.checked(glimpse, at: steady())
            // Opened again, Wingsuit had no picture from before: from now on, it is this one.
            if before == nil, finding != .elsewhere { before = await picture.encoded() }
        }
    }

    /// What the chat and the menu show of it.
    private func show(_ trouble: WatchTrouble?, for id: String) {
        if troubles[id] != trouble { troubles[id] = trouble }
    }

    private func tellOfTrouble(_ sight: inout WatchSight, of id: String) {
        guard let trouble = sight.hasToSay(at: steady()), let wait = list[id] else { return }
        Log.write("Waiting: \(id) can't be seen for now")
        tell(.cannotSee(wait, trouble), false)
    }

    private func happenedOnScreen(_ wait: Wait) {
        Log.write("Waiting: \(wait.id) has happened, after \(wait.watch?.checks ?? 0) checks")
        happened(wait, late: nil, overdue: 0)
    }

    private func finish(_ id: String, _ end: WatchEnd) {
        guard let wait = drop(id) else { return }
        Log.write("Waiting: \(id) is over (\(end)), after \(wait.watch?.checks ?? 0) checks")
        tell(.ended(wait, end), false)
    }

    /// Has Claude look, and look again if it has happened, something is in its way, or the window shows something else.
    /// `wasElsewhere`: it did already when Claude last looked, so once is enough to know that it still does.
    private func check(_ id: String, before: PlacePicture.Encoded?, wasElsewhere: Bool) async -> Finding {
        guard let looker, let place = list[id]?.watch?.place, case .seen(let picture) = await looker.look(at: place, closely: true),
              isWatching(id), let first = await answer(about: id, picture, before: before) else { return .nothing }
        switch first {
        case .yes: break
        case .problem where list[id]?.watch?.saidItNeedsUser == false: break
        case .elsewhere:
            if wasElsewhere { return .elsewhere }
        default: return .no
        }

        // Screens flicker, and a picture can be misread: it counts once a second look says the same.
        getReadyToAsk(true)
        await snooze(timings.confirm)
        guard isWatching(id), !isAway() else {
            getReadyToAsk(false)
            return .nothing
        }
        switch await looker.look(at: place, closely: true) {
        case .seen(let again):
            guard isWatching(id), let second = await answer(about: id, again, before: before) else {
                getReadyToAsk(false)
                return .nothing
            }
            // It has happened, or the picture is of something else that looks like it: it can't be both.
            if [first, second] == [.yes, .elsewhere] || [first, second] == [.elsewhere, .yes] { return .nothing }
            guard second == first else { return .no }
        case .gone where first == .yes:
            // It had just happened, and its window has closed since, as that of an installer does.
            getReadyToAsk(false)
        default:
            getReadyToAsk(false)
            return .nothing
        }
        guard first == .problem else { return first == .yes ? .yes : .elsewhere }
        // The user hears of that once; it is still watched for, as they may put it right.
        guard isWatching(id), var wait = list[id], var watch = wait.watch else { return .nothing }
        watch.saidItNeedsUser = true
        wait.watch = watch
        list.update(wait)
        Log.write("Waiting: \(id) may need the user")
        tell(.needsUser(wait), false)
        return .problem
    }

    /// Its window isn't there any more. Whether that is because it had happened, by the last picture of it.
    private func hadHappened(_ id: String, last: PlacePicture, before: PlacePicture.Encoded?, gone: WindowGone) async -> Bool {
        guard !isHeldUp(for: id) else { return false }
        return await answer(about: id, last, before: before, gone: gone) == .yes
    }

    /// Claude's answer about a picture; nil if there is none.
    private func answer(about id: String, _ picture: PlacePicture, before: PlacePicture.Encoded?, gone: WindowGone? = nil) async -> WatchVerdict? {
        guard let now = await picture.encoded(), isWatching(id) else { return nil }
        // One question at a time: they are asked in turn.
        let earlier = lastQuestion
        questionsWaiting += 1
        let question = Task { () -> WatchVerdict? in
            await earlier?.value
            guard self.isStillWatched(id), !self.isHeldUp(for: id), let looker = self.looker, var wait = self.list[id], var watch = wait.watch,
                  // Its turn may come a while after the picture was taken, and the user may have put an app off limits since.
                  looker.maySend(watch.place, takenWithout: now.offLimits) else { return nil }
            let before = before.flatMap { looker.maySend(watch.place, takenWithout: $0.offLimits) ? $0 : nil }
            watch.checks += 1
            wait.watch = watch
            self.list.update(wait)
            let words = WaitPrompts.question(watch, since: wait.since, now: self.now(), title: picture.title, hasBefore: before != nil, gone: gone)
            // Taken in before the next one in turn is asked: with the plan used up, say, that one has to wait.
            return self.takeIn(await self.ask(words, [before, now].compactMap { $0?.jpeg }), about: id)
        }
        lastQuestion = Task { _ = await question.value }
        // Given up meanwhile, it needs no answer any more.
        let verdict = await withTaskCancellationHandler { await question.value } onCancel: { question.cancel() }
        questionsWaiting -= 1
        return isWatching(id) ? verdict : nil
    }

    /// What Claude's answer says about the thing watched for, if anything, and whether Claude can be asked at all.
    private func takeIn(_ verdict: WatchVerdict, about id: String) -> WatchVerdict? {
        guard isWatching(id) else { return nil }
        if case .failed(let kind) = verdict {
            // Without an answer it took nothing of the user's plan, so it doesn't count. A picture turned away does.
            if kind != .refused, kind != .conversationTooLong, var wait = list[id], var watch = wait.watch {
                watch.checks = max(watch.checks - 1, 0)
                wait.watch = watch
                list.update(wait)
            }
            return checkFailed(kind)
        }
        Log.write("Waiting: \(id) was checked: \(verdict)")
        claudeAnswered()
        // Of the whole screen, everything may be about it.
        if verdict == .elsewhere, case .screen? = list[id]?.watch?.place { return .no }
        return verdict
    }

    // MARK: When Claude can't be asked

    /// Claude answers. Unless something else is missing, which the user knows, everything goes on.
    private func claudeAnswered() {
        signInFailures = 0
        signInWorks()
        guard lacks() == nil else { return }
        lackedSomething = false
        release()
    }

    /// A check failed. Returns what that says about the thing watched for, if anything.
    private func checkFailed(_ kind: ClaudeFailureKind) -> WatchVerdict? {
        Log.write("Waiting: a check failed (\(kind))")
        switch kind {
        case .refused, .conversationTooLong:
            // About this picture, not about Claude: the next one may do.
            claudeAnswered()
            return .no
        case .signedOut, .noAccess:
            signInFailures += 1
            guard signInFailures >= 2 else {
                retryAt = steady() + timings.retries[0]
                return nil
            }
            signInRejected(kind == .noAccess)
            holdUp(.signedOut)
            retryAt = steady() + timings.usageRetry
        case .usageLimit:
            // The sign-in is fine, then.
            signInFailures = 0
            signInWorks()
            holdUp(.usageLimit)
            retryAt = steady() + timings.usageRetry
        case .model where failuresInARow == 0:
            // The model the user chose takes the place of the quick one from now on.
            failuresInARow += 1
        case .model, .busy, .offline, .other:
            failuresInARow += 1
            retryAt = steady() + (timings.retries[min(failuresInARow, timings.retries.count) - 1])
            // Once is nothing to speak of. Nor is it with something missing anyway, which the user knows.
            if failuresInARow >= 2, !lackedSomething { holdUp(.unreachable) }
        }
        return nil
    }

    /// Whether Claude can't be asked about something now.
    private func isHeldUp(for id: String) -> Bool {
        if let why = lacks() {
            lackedSomething = true
            holdUp(why)
            let time = steady()
            if time >= refreshAt {
                refreshAt = time + timings.setupRefresh
                refreshSetup()
            }
            // Nothing else may tell that Claude takes the sign-in again: now and then, one question goes all the same.
            if trying == id { return false }
            guard why == .signedOut, time >= tryAt else { return true }
            tryAt = time + timings.usageRetry
            trying = id
            return false
        }
        // It is there again, such as once the user has signed in: no need to wait any longer.
        if lackedSomething {
            lackedSomething = false
            release()
        }
        if let retryAt, steady() < retryAt {
            if let hold { holdUp(hold) }
            return true
        }
        return false
    }

    /// Everything watched for waits. The user is told once, unless it passes soon.
    private func holdUp(_ why: WaitHold) {
        let time = steady()
        if hold != why {
            hold = why
            holdSince = time
            saidHold = false
            refreshAt = time + timings.setupRefresh
            tryAt = time + timings.usageRetry
            Log.write("Waiting: on hold (\(why))")
        }
        let patience: Double
        switch why {
        case .signedOut, .usageLimit: patience = 0
        case .unreachable: patience = timings.untilUnreachable
        case .notSetUp: patience = timings.untilNotSetUp
        }
        guard !saidHold, time - (holdSince ?? time) >= patience else { return }
        saidHold = true
        tell(.onHold(why, names: list.waits.filter { $0.watch != nil && $0.happenedAt == nil }.map(\.name)), false)
    }

    /// Claude can be asked again, or there is nothing left to ask about.
    private func release() {
        if hold != nil {
            hold = nil
            Log.write("Waiting: no longer on hold")
        }
        retryAt = nil
        holdSince = nil
        saidHold = false
        failuresInARow = 0
        signInFailures = 0
        trying = nil
    }

    // MARK: For snapshots

    /// As if these were waited for. Nothing is watched, and nothing kept.
    func setForPreview(_ waits: [Wait], troubles: [String: WatchTrouble] = [:], hold: WaitHold? = nil) {
        self.waits = waits
        self.troubles = troubles
        self.hold = hold
    }
}
