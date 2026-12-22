import Foundation

/// How much of the user's Claude plan is used, as Claude Code last said, for Settings, the menu bar menu and
/// the chat. It is kept in memory only; which limits the user has been told about is kept over a restart, so
/// that opening Wingsuit again doesn't repeat it. AppState+Usage.swift asks, and says things in the chat.
@MainActor
final class PlanUsageStore: ObservableObject {
    /// Nil until Claude Code has said, and for an account without a plan.
    @Published private(set) var usage: PlanUsage?
    /// Opened from the menu: Settings › Claude scrolls to it.
    @Published var wantsToBeShown = false

    /// What the server passed on while Claude answered the request in progress: the last about each limit that is close to
    /// being used up, or has turned the request away.
    private(set) var news: [PlanLimitNews] = []
    /// The last request was answered. Only then does the chat mention a limit: after one that was stopped or
    /// went wrong, there is something else to read.
    private(set) var lastRequestWentWell = false
    /// How many requests have ended, so that a look planned for after one can tell that another has ended since.
    private(set) var requestsEnded = 0

    /// Claude Code keeps what it finds out for a minute. Asked again before that, it would only say the same.
    var secondsBetweenAnswers = 65.0
    /// After it couldn't find out, such as without a connection.
    var secondsBeforeTryingAgain = 10.0
    /// The longest wait for its answer, which can take a while on a slow connection. Nothing else waits for it.
    var longestWait = 30.0

    /// Goes up when what is known no longer counts, such as after signing in with another account, so that an
    /// answer still on its way doesn't bring it back.
    private var serial = 0
    /// The one Claude Code was last asked at.
    private var serialAsked = 0
    private var isAsking = false
    /// When it last answered, and whether it could find out. Nil: not yet, or what it said no longer counts.
    private var answeredAt: Date?
    private var couldNotFindOut = false
    private var warnings: PlanWarnings
    private let defaults: UserDefaults
    static let warningsKey = "planLimitsMentioned"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        warnings = defaults.data(forKey: Self.warningsKey).flatMap { try? JSONDecoder().decode(PlanWarnings.self, from: $0) } ?? PlanWarnings()
    }

    /// The limits as they stand now, or nil if there is nothing to show.
    func shown(at now: Date) -> PlanUsage? {
        guard let current = usage?.current(at: now), !current.meters.isEmpty else { return nil }
        return current
    }

    // MARK: Asking

    /// How long until Claude Code may be asked again: 0 if it may be now. While it is being asked, as long as after an answer.
    func secondsUntilDue(at now: Date) -> TimeInterval {
        if isAsking { return secondsBetweenAnswers }
        // Before the last answer, by a clock that has been set back since: better once too often.
        guard let answeredAt, now >= answeredAt else { return 0 }
        return max(0, (couldNotFindOut ? secondsBeforeTryingAgain : secondsBetweenAnswers) - now.timeIntervalSince(answeredAt))
    }

    /// Claude Code is being asked, until `stopAsking`.
    func startAsking() {
        isAsking = true
        serialAsked = serial
    }

    /// It has answered, or the wait for its answer is over.
    func stopAsking() {
        isAsking = false
    }

    /// What it answered to the last question.
    func take(_ answer: PlanUsageAnswer, now: Date) {
        guard serialAsked == serial else { return }
        answeredAt = now
        couldNotFindOut = answer == .notNow
        switch answer {
        case .usage(let new): if new != usage { usage = new }
        case .noPlan: if usage != nil { usage = nil }
        // What was known stays: each limit goes once its time is up.
        case .notNow: break
        }
    }

    /// Another account, or none: nothing known so far is about it.
    func forget() {
        serial += 1
        answeredAt = nil
        news = []
        lastRequestWentWell = false
        if usage != nil { usage = nil }
    }

    // MARK: While Claude answers

    /// Whether it is to be mentioned is decided once the request has ended. A limit that allows requests never is.
    func heard(_ latest: PlanLimitNews) {
        guard latest.status != .allowed else { return }
        news.removeAll { $0.meter.limitName == latest.meter.limitName }
        news.append(latest)
    }

    func requestEnded(wentWell: Bool) {
        lastRequestWentWell = wentWell
        requestsEnded += 1
    }

    /// The request is over, and what was to be said about it has been.
    func forgetNews() {
        news = []
    }

    /// When a request that was turned away can be made again, if that is known.
    func usedUpUntil(for families: Set<String>, now: Date) -> Date? {
        let refusal = news.last { $0.status == .rejected && $0.meter.isCurrent(at: now) }
        return refusal?.meter.resetsAt ?? usage?.usedUpUntil(for: families, now: now)
    }

    // MARK: Telling the user

    /// The limit to mention in the chat, if the server warns about one it hasn't been mentioned for yet.
    func toWarnAbout(for families: Set<String>, now: Date) -> PlanUsage.Meter? {
        let passedOn = news.compactMap { $0.toWarnAbout(for: families, told: warnings, now: now) }.first
        return passedOn ?? usage?.toWarnAbout(for: families, told: warnings, now: now)
    }

    func mentioned(_ meter: PlanUsage.Meter, now: Date) {
        warnings.add(meter, now: now)
        if let data = try? JSONEncoder().encode(warnings) { defaults.set(data, forKey: Self.warningsKey) }
    }

    // MARK: For snapshots

    func setForPreview(_ usage: PlanUsage?) {
        self.usage = usage
    }
}
