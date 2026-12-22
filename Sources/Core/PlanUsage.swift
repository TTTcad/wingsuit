import Foundation

// How much of the user's Claude plan is used. Claude Code knows, and says so when it is asked
// (`ClaudeStream.usageRequest()`), without asking Claude anything: a row for each limit of the plan,
// as Anthropic's server describes it. Which limits there are, their order and how serious each one
// is are the server's to say, and may change from one version to the next, so the rows are read
// with care and shown as they come. The numbers stay in memory: they are never logged, and go nowhere.

/// The limits of the user's plan, in the server's order.
struct PlanUsage: Equatable {
    /// One limit: how much of it is used, and when it starts again.
    struct Meter: Equatable {
        /// How long it runs before it starts again.
        enum Span: Equatable {
            /// The five hours that begin with the first message.
            case session
            case week
            /// Another one, by the server's name for it. Empty: it has none.
            case other(String)
        }

        /// What counts toward it.
        enum Scope: Equatable {
            case everything
            /// One family of models, such as "Fable".
            case model(String)
            /// One way of using Claude, such as "Cowork".
            case surface(String)
        }

        /// How serious the server says it is.
        enum Severity: Int, Equatable {
            case normal, warning, critical
        }

        /// The server's own name for the limit, such as "session", "weekly_all" or "weekly_scoped".
        var kind: String
        /// The `kind` of a limit the server warned about without saying which one it is.
        static let unnamedKind = "limit"
        var span: Span
        var scope: Scope = .everything
        /// From 0 to 100, as the server rounds it. Nil when it warned without saying how much is used.
        var percent: Int?
        /// The same more exactly, from 0 to 1, for a bar.
        var fraction: Double = 0
        var severity: Severity = .normal
        /// When it starts again. Nil if the server gave no time.
        var resetsAt: Date?
        /// The one the server would show if there were room for only one.
        var isHeadline = false

        /// Whether it counts for requests answered by models of these families, such as "haiku" and
        /// "sonnet". A limit for another model, or for another way of using Claude, doesn't matter here.
        func applies(to families: Set<String>) -> Bool {
            switch scope {
            case .everything:
                return true
            case .model(let name):
                return !families.isDisjoint(with: Self.words(name))
            case .surface(let name):
                // Wingsuit's requests go through Claude Code.
                return Self.words(name).contains("code")
            }
        }

        private static func words(_ name: String) -> Set<String> {
            Set(name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        }

        /// Whether it still stands at `now`: what is known of one that has started again since is out of date.
        func isCurrent(at now: Date) -> Bool {
            resetsAt.map { $0 > now } ?? true
        }

        /// What tells one limit from another, for `PlanWarnings`.
        var limitName: String {
            switch scope {
            case .everything: return kind
            case .model(let name), .surface(let name): return "\(kind) \(name.lowercased())"
            }
        }
    }

    var meters: [Meter] = []

    /// More rows than this are left out.
    static let mostMeters = 8

    /// The limits as they stand at `now`, without those that have started again since.
    func current(at now: Date) -> PlanUsage {
        PlanUsage(meters: meters.filter { $0.isCurrent(at: now) })
    }

    /// The limit to show where there is room for one: the most serious of those that count for requests
    /// answered by models of these families, or the one the server would pick, or else the fullest.
    func headline(for families: Set<String>) -> Meter? {
        let counting = meters.filter { $0.applies(to: families) }
        guard !counting.isEmpty else { return meters.first(where: \.isHeadline) ?? meters.first }
        let worst = counting.map(\.severity.rawValue).max() ?? 0
        let candidates = counting.filter { $0.severity.rawValue == worst }
        if worst == Meter.Severity.normal.rawValue, let picked = candidates.first(where: \.isHeadline) { return picked }
        return Self.fullest(candidates)
    }

    /// The first of the fullest ones.
    private static func fullest(_ meters: [Meter]) -> Meter? {
        meters.enumerated().max { ($0.element.fraction, -$0.offset) < ($1.element.fraction, -$1.offset) }?.element
    }

    /// The most serious limit the server warns about, of those that count for these models, that the
    /// user hasn't been told about.
    func toWarnAbout(for families: Set<String>, told: PlanWarnings, now: Date) -> Meter? {
        let warned = current(at: now).meters.filter {
            $0.severity != .normal && $0.applies(to: families) && !told.includes($0, now: now)
        }
        let worst = warned.map(\.severity.rawValue).max()
        return Self.fullest(warned.filter { $0.severity.rawValue == worst })
    }

    /// When requests answered by these models can go on, if a limit that counts for them is used up: once
    /// the last of those has started again. Nil if none is, or if the server gave no time for it.
    func usedUpUntil(for families: Set<String>, now: Date) -> Date? {
        current(at: now).meters.filter { ($0.percent ?? 0) >= 100 && $0.applies(to: families) }.compactMap(\.resetsAt).max()
    }
}

// MARK: - Reading what Claude Code says

/// Claude Code's answer to `ClaudeStream.usageRequest()`.
enum PlanUsageAnswer: Equatable {
    /// The plan's limits. No rows: the server has none for this account.
    case usage(PlanUsage)
    /// It couldn't find out just now, such as without a connection.
    case notNow
    /// The account has no plan with limits, or nobody is signed in.
    case noPlan

    /// Nil if the answer is about something else. `said`: what came with the answer.
    init?(_ said: JSONValue?) {
        guard let members = said?.objectValue, members["rate_limits"] != nil || members["rate_limits_available"] != nil else { return nil }
        if members["rate_limits_available"]?.boolValue == false {
            self = .noPlan
        } else if let rows = members["rate_limits"]?["limits"]?.arrayValue {
            self = .usage(PlanUsage(meters: Array(rows.compactMap(PlanUsage.Meter.init(row:)).prefix(PlanUsage.mostMeters))))
        } else {
            self = .notNow
        }
    }
}

extension PlanUsage.Meter {
    /// One row of the answer. Nil if it doesn't say how much is used: there is nothing to show then.
    init?(row: JSONValue) {
        let precise = row["percent_precise"]?.doubleValue.flatMap { $0.isFinite ? $0 : nil }
        let rounded = row["percent"]?.doubleValue.flatMap { $0.isFinite ? $0 : nil }
        guard let used = rounded ?? precise else { return nil }
        let kind = Self.name(row["kind"]) ?? Self.name(row["group"]) ?? ""
        self.init(kind: kind, span: Self.span(kind: kind, group: Self.name(row["group"]) ?? ""),
                  // Whole numbers come rounded by the server. Anything else is never said to be more than it is.
                  percent: Self.wholePercent(used),
                  fraction: min(max(precise ?? used, 0), 100) / 100,
                  severity: Self.severity(row["severity"]?.stringValue),
                  resetsAt: PlanTime.date(row["resets_at"]),
                  isHeadline: row["is_active"]?.boolValue ?? false)
        if let name = Self.name(row["scope"]?["model"]?["display_name"]) {
            scope = .model(name)
        } else if let name = Self.name(row["scope"]?["surface"]?["display_name"]) {
            scope = .surface(name)
        }
    }

    /// From 0 to 100, rounded down. What is added makes up for how computers count: 0.29 times 100 comes out just under 29.
    static func wholePercent(_ used: Double) -> Int {
        Int((min(max(used, 0), 100) + 0.000_001).rounded(.down))
    }

    /// One short line, or nil if there is nothing in it.
    private static func name(_ value: JSONValue?) -> String? {
        let line = (value?.stringValue ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(40))
    }

    private static func span(kind: String, group: String) -> Span {
        for name in [kind, group].map({ $0.lowercased() }) {
            if name.hasPrefix("session") { return .session }
            if name.hasPrefix("week") { return .week }
        }
        // A limit this version doesn't know, such as "monthly_all": by its own name, “Monthly all”.
        let words = (kind.isEmpty ? group : kind).replacingOccurrences(of: "_", with: " ")
        return .other(words.prefix(1).uppercased() + words.dropFirst())
    }

    private static func severity(_ word: String?) -> Severity {
        switch word?.lowercased() {
        case "warning": return .warning
        case "critical": return .critical
        default: return .normal    // also a word a later version may bring: the server grades the rows, not Wingsuit
        }
    }
}

/// What Claude Code passes on from the server while it answers a request (`rate_limit_event`): whether the
/// limit that counts for it still allows requests, is close to being used up, or has turned this one away.
struct PlanLimitNews: Equatable {
    enum Status: Equatable { case allowed, warning, rejected }

    var status: Status
    var meter: PlanUsage.Meter

    /// Less used than this, in percent, a limit isn't close to being used up. Early in a week, older versions of Claude
    /// Code pass on a warning from 25% on, when it is used up faster than the days go by. They say nothing about it
    /// themselves before 70% either.
    static let leastToWarnAbout = 70

    /// Nil if it says nothing about a limit of the plan: usage credits have limits of their own.
    init?(_ info: JSONValue?) {
        guard let info, let word = info["status"]?.stringValue else { return nil }
        let said: Status
        switch word {
        case "allowed": said = .allowed
        case "allowed_warning": said = .warning
        case "rejected": said = .rejected
        default: return nil
        }
        // Named as the rows of `PlanUsageAnswer` are, so the same limit is known to be the same.
        let kind: String, span: PlanUsage.Meter.Span, scope: PlanUsage.Meter.Scope
        let type = info["rateLimitType"]?.stringValue ?? ""
        var isKnown = true
        if type == "overage" {
            return nil
        } else if type == "five_hour" {
            (kind, span, scope) = ("session", .session, .everything)
        } else if type == "seven_day" {
            (kind, span, scope) = ("weekly_all", .week, .everything)
        } else if type == "seven_day_overage_included" {
            // Fable's own, which Claude Code calls “Fable limit” in what it says itself.
            (kind, span, scope) = ("weekly_scoped", .week, .model("Fable"))
        } else if let family = ModelCatalog.families.first(where: { type == "seven_day_\($0.id)" }) {
            (kind, span, scope) = ("weekly_scoped", .week, .model(family.title))
        } else {
            // It doesn't say which, or it is one this version doesn't know.
            (kind, span, scope) = (PlanUsage.Meter.unnamedKind, .other(""), .everything)
            isKnown = type.isEmpty
        }
        // A share of the limit, usually from 0 to 1, and a little more when it has been passed.
        let used = info["utilization"]?.doubleValue.flatMap { $0.isFinite && $0 >= 0 ? ($0 <= 2 ? $0 * 100 : $0) : nil }
        let percent = used.map(PlanUsage.Meter.wholePercent)
        // What a limit that this version doesn't know is for, only the rows of `PlanUsageAnswer` say. Mentioned as if it
        // were the plan's own, it would have the wrong name, and the plan's own wouldn't be mentioned any more.
        let isWorthWarning = isKnown && (percent ?? 100) >= Self.leastToWarnAbout
        status = said == .warning && !isWorthWarning ? .allowed : said
        meter = PlanUsage.Meter(kind: kind, span: span, scope: scope, percent: percent,
                                fraction: min(used ?? 0, 100) / 100,
                                severity: status == .allowed ? .normal : status == .warning ? .warning : .critical,
                                resetsAt: PlanTime.date(info["resetsAt"]))
    }

    /// The limit, if it is one to mention: the server warns about it, it counts for requests answered by these models, and
    /// the user hasn't been told. With an answer from one model can come a warning about a limit that only another has.
    func toWarnAbout(for families: Set<String>, told: PlanWarnings, now: Date) -> PlanUsage.Meter? {
        guard status == .warning, meter.isCurrent(at: now), meter.applies(to: families), !told.includes(meter, now: now) else { return nil }
        return meter
    }
}

/// The times the server gives.
enum PlanTime {
    /// “2026-12-25T15:00:00+00:00”, with or without fractions of a second, or seconds since 1970. To the
    /// nearest minute: the server's times can be off by a moment, and 8:59 PM is meant to be 9 PM.
    static func date(_ value: JSONValue?) -> Date? {
        let seconds: Double
        if let number = value?.doubleValue {
            seconds = number
        } else if let text = value?.stringValue, let date = parse(text) {
            seconds = date.timeIntervalSince1970
        } else {
            return nil
        }
        // From 2001 to 2286: anything else is not a time, or in other units.
        guard seconds > 1_000_000_000, seconds < 10_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: (seconds / 60).rounded() * 60)
    }

    private static func parse(_ text: String) -> Date? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if let dot = text.firstIndex(of: "."),
           let end = text[text.index(after: dot)...].firstIndex(where: { !$0.isNumber }) {
            text.removeSubrange(dot..<end)
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

extension ClaudeStream {
    /// Asks how much of the user's plan is used. Claude Code 2.1.354 answers without asking Claude: from what
    /// it found out in the last minute, or after a short look at Anthropic's server. `detached`: what is sent
    /// after this, such as a request, doesn't wait for that answer. `skip_behaviors` leaves out advice on how
    /// the user works, which nobody asked for.
    static func usageRequest() -> JSONValue {
        ["subtype": "get_usage", "skip_behaviors": true, "detached": true]
    }

    /// What a Claude Code that can answer it that way lists among its capabilities. Another one is not asked:
    /// it may not know the question, or keep a request waiting until it has the answer.
    static let usageCapability = "get_usage_detached_v1"

    /// Whether a line from Claude Code is about how much of the plan is used. Not even the debug log holds those.
    static func isAboutPlanUsage(_ line: Data) -> Bool {
        line.range(of: Data("\"rate_limit".utf8)) != nil
    }
}

// MARK: - Telling the user

/// The limits the user has been told about, so that each is mentioned once for as long as it runs.
struct PlanWarnings: Equatable, Codable {
    private struct Told: Equatable, Codable {
        var limit: String
        /// When the limit was to start again.
        var resets: Date?
        /// When the user was told.
        var at: Date
    }

    private var told: [Told] = []

    /// One that was to start again at about this time is the same run of the limit.
    private static let sameRun: TimeInterval = 60 * 60
    /// Kept no longer than this.
    private static let lifetime: TimeInterval = 35 * 24 * 60 * 60

    func includes(_ meter: PlanUsage.Meter, now: Date) -> Bool {
        told.contains { told in
            let isSameLimit = told.limit == meter.limitName
            if let resets = told.resets, let next = meter.resetsAt {
                // A limit the server didn't name is known by when it starts again.
                let isUnnamed = told.limit == PlanUsage.Meter.unnamedKind || meter.limitName == PlanUsage.Meter.unnamedKind
                return (isSameLimit || isUnnamed) && abs(next.timeIntervalSince(resets)) < Self.sameRun
            }
            // Without a time, it is mentioned again once it must have started again.
            return isSameLimit && abs(now.timeIntervalSince(told.at)) < (meter.span == .session ? 5 * 60 * 60 : 7 * 24 * 60 * 60)
        }
    }

    mutating func add(_ meter: PlanUsage.Meter, now: Date) {
        told.removeAll { abs(now.timeIntervalSince($0.at)) >= Self.lifetime }
        told.append(Told(limit: meter.limitName, resets: meter.resetsAt, at: now))
        if told.count > 30 { told.removeFirst(told.count - 30) }
    }
}
