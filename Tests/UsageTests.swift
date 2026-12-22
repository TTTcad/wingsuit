import Foundation

// How much of the user's Claude plan is used, and looking things up on the web: reading what Claude
// Code says, the words for it, when to say something, and how a search shows. The numbers are made up.

func runUsageTests() {
    testReadingPlanUsage()
    testAskingForPlanUsage()
    testLimitNews()
    testWhichLimitCounts()
    testWarningOnce()
    testWarningsPassedOn()
    testPlanUsageWords()
    testResetTimes()
    testLimitReachedWords()
    testWebLookupLaunch()
    testWebLookupWording()
    testRepliesAfterASearch()
    testLinksTheUserWants()
}

// MARK: Helpers

private let newYork = TimeZone(identifier: "America/New_York")!

private func calendar(_ zone: TimeZone = newYork) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}

/// “2026-12-22 15:00”, in New York unless said otherwise. That day is a Tuesday.
private func at(_ text: String, _ zone: TimeZone = newYork) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.date(from: text)!
}

private let us = Locale(identifier: "en_US")
private let now = at("2026-12-22 15:00")

/// With a plain space before AM and PM, where Wingsuit puts one that never breaks the line.
private func spaced(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

/// The answer Claude Code 2.1.354 gives, shortened, with made-up numbers. `rows`: what is in “limits”.
private func answer(_ rows: String, available: String = "true") -> JSONValue {
    json(#"{"session":{"total_cost_usd":0},"behaviors":null,"subscription_type":"max","rate_limits_available":"# + available
         + #","rate_limits":{"five_hour":null,"seven_day":{"utilization":23,"resets_at":"2026-12-25T15:00:00+00:00"},"limits":"# + rows
         + #","meter":{"show_from":50,"warning":75,"critical":90}}}"#)
}

private let weekRow = #"{"kind":"weekly_all","group":"weekly","percent":23,"severity":"normal","resets_at":"2026-12-25T15:00:00+00:00","scope":null,"is_active":false,"percent_precise":23.25}"#
private let fableRow = #"{"kind":"weekly_scoped","group":"weekly","percent":61,"severity":"warning","resets_at":"2026-12-25T15:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null},"is_active":true,"percent_precise":61.2,"scope_key":"fable"}"#
private let sessionRow = #"{"kind":"session","group":"session","percent":45,"severity":"normal","resets_at":"2026-12-22T23:10:00+00:00","scope":null,"is_active":false,"percent_precise":45.0}"#

private func usage(_ rows: String) -> PlanUsage {
    guard case .usage(let usage)? = PlanUsageAnswer(answer(rows)) else { return PlanUsage() }
    return usage
}

private func meter(_ kind: String = "weekly_all", _ span: PlanUsage.Meter.Span = .week, _ scope: PlanUsage.Meter.Scope = .everything,
                   percent: Int? = 82, _ severity: PlanUsage.Meter.Severity = .warning, resets: Date? = at("2026-12-25 10:00"),
                   headline: Bool = false) -> PlanUsage.Meter {
    PlanUsage.Meter(kind: kind, span: span, scope: scope, percent: percent, fraction: Double(percent ?? 0) / 100,
                    severity: severity, resetsAt: resets, isHeadline: headline)
}

// MARK: Reading what Claude Code says

private func testReadingPlanUsage() {
    section("Plan usage: reading Claude Code's answer")
    let read = usage("[\(sessionRow),\(weekRow),\(fableRow)]")
    expectEqual(read.meters.count, 3)
    expectEqual(read.meters.map(\.kind), ["session", "weekly_all", "weekly_scoped"], "in the server's order")
    guard read.meters.count == 3 else { return }
    let session = read.meters[0], week = read.meters[1], fable = read.meters[2]
    expectEqual(session.span, .session)
    expectEqual(session.percent, 45)
    expectEqual(session.resetsAt, at("2026-12-22 18:10"))
    expectEqual(week, PlanUsage.Meter(kind: "weekly_all", span: .week, scope: .everything, percent: 23, fraction: 0.2325,
                                      severity: .normal, resetsAt: at("2026-12-25 10:00"), isHeadline: false))
    expectEqual(fable.scope, .model("Fable"))
    expectEqual(fable.severity, .warning)
    expect(fable.isHeadline && !week.isHeadline)

    // Nothing to show, or nothing to say.
    expectEqual(PlanUsageAnswer(answer("[]")), .usage(PlanUsage()), "the server has no limits for this account")
    expectEqual(PlanUsageAnswer(answer("null")), .notNow, "as without a connection")
    expectEqual(PlanUsageAnswer(json(#"{"rate_limits_available":true,"rate_limits":null}"#)), .notNow)
    expectEqual(PlanUsageAnswer(json(#"{"rate_limits":null}"#)), .notNow, "an answer that doesn't say whether there is a plan")
    expectEqual(PlanUsageAnswer(json(#"{"rate_limits_available":false,"rate_limits":null,"subscription_type":null}"#)), .noPlan, "signed out")
    expectEqual(PlanUsageAnswer(answer("[\(weekRow)]", available: "false")), .noPlan, "nor when there are rows left over")
    expectEqual(PlanUsageAnswer(json(#"{"applied":{"model":"claude-sonnet-5-6"}}"#)), nil, "the answer to something else")
    expectEqual(PlanUsageAnswer(nil), nil)
    expectEqual(PlanUsageAnswer(json("[]")), nil)

    // Rows that lack something, or have something nobody foresaw.
    expectEqual(usage(#"[{"kind":"weekly_all"},7,null,"x",{"percent":"8"},{"percent":null}]"#).meters.count, 0,
                "a row that doesn't say how much is used is left out")
    let bare = usage(#"[{"percent":12}]"#).meters.first
    expectEqual(bare, PlanUsage.Meter(kind: "", span: .other(""), scope: .everything, percent: 12, fraction: 0.12))
    let precise = usage(#"[{"kind":"session","percent_precise":99.7}]"#).meters.first
    expectEqual(precise?.percent, 99, "not said to be used up before it is")
    expectEqual(usage(#"[{"kind":"session","percent":0,"percent_precise":0.3}]"#).meters.first?.fraction, 0.003)
    let over = usage(#"[{"kind":"session","percent":104,"percent_precise":104.2},{"kind":"session","percent":-3}]"#).meters
    expectEqual(over.map(\.percent), [100, 0])
    expectEqual(over.map(\.fraction), [1, 0])
    let unknown = usage(#"[{"kind":"monthly_all","group":"monthly","percent":5,"severity":"purple","resets_at":"soon"}]"#).meters.first
    expectEqual(unknown?.span, .other("Monthly all"), "a limit this version doesn't know goes by its own name")
    expectEqual(unknown?.severity, .normal)
    expectEqual(unknown?.resetsAt, nil)
    expectEqual(usage(#"[{"kind":"overnight","group":"session","percent":5}]"#).meters.first?.span, .session, "or by its group")
    expectEqual(usage(#"[{"kind":"weekly_scoped","percent":5,"scope":{"model":null,"surface":{"display_name":" Cowork\n "}}}]"#).meters.first?.scope,
                .surface("Cowork"))
    expectEqual(usage(#"[{"kind":"weekly_scoped","percent":5,"scope":{"model":{"display_name":""}}}]"#).meters.first?.scope, .everything)
    expectEqual(usage("[" + Array(repeating: weekRow, count: 30).joined(separator: ",") + "]").meters.count, PlanUsage.mostMeters)

    // Times, the ways they may come.
    for text in ["2026-12-25T15:00:00+00:00", "2026-12-25T15:00:00Z", "2026-12-25T14:59:59.943648+00:00", "2026-12-25T15:00:00.123Z",
                 "2026-12-25T10:00:00-05:00", " 2026-12-25T15:00:20Z "] {
        expectEqual(PlanTime.date(.string(text)), at("2026-12-25 10:00"), text)
    }
    expectEqual(PlanTime.date(.int(1_798_210_800)), at("2026-12-25 10:00"), "seconds since 1970")
    expectEqual(PlanTime.date(.double(1_798_210_799.6)), at("2026-12-25 10:00"))
    for wrong: JSONValue in ["", "tomorrow", "2026-12-27", 0, 12, 1_798_210_800_000, nil, true, []] {
        expectEqual(PlanTime.date(wrong), nil, "\(wrong)")
    }

    // What has started again since is out of date.
    expectEqual(read.current(at: now), read)
    expectEqual(read.current(at: at("2026-12-22 18:10")).meters.map(\.kind), ["weekly_all", "weekly_scoped"])
    expectEqual(read.current(at: at("2026-12-30 00:00")).meters.count, 0)
    expectEqual(PlanUsage(meters: [meter(resets: nil)]).current(at: at("2027-12-30 00:00")).meters.count, 1, "one without a time stays")
}

private func testAskingForPlanUsage() {
    section("Plan usage: asking for it")
    let request = ClaudeStream.usageRequest()
    expectEqual(request["subtype"], "get_usage")
    expectEqual(request["detached"], true, "a request made meanwhile never waits for the answer")
    expectEqual(request["skip_behaviors"], true, "without which it isn't")

    // Only one that says it can is asked.
    func events(_ text: String) -> [ClaudeEvent] { ClaudeStream.events(fromLine: Data(text.utf8)) }
    let introduction = #"{"type":"control_response","response":{"subtype":"success","request_id":"introduction","response":{"models":[{"value":"sonnet","displayName":"Sonnet","description":"Sonnet 5.6"}],"capabilities":["ui_surface_v1","get_usage_detached_v1",7],"pid":4}}}"#
    let model = ListedModel(value: "sonnet", resolvedModel: nil, displayName: "Sonnet", description: "Sonnet 5.6")
    expectEqual(events(introduction), [.modelsListed([model]), .introduced(capabilities: ["ui_surface_v1", "get_usage_detached_v1"])])
    expectEqual(events(#"{"type":"control_response","response":{"subtype":"success","request_id":"i","response":{"capabilities":[]}}}"#),
                [.introduced(capabilities: [])])
    expectEqual(events(#"{"type":"control_response","response":{"subtype":"success","request_id":"i","response":{"models":[{"value":"sonnet","displayName":"Sonnet","description":"Sonnet 5.6"}]}}}"#),
                [.modelsListed([model])], "an older one says nothing about what it can do")
    var process = ClaudeProcessState(settings: ClaudeSettings(model: "sonnet", effort: .medium))
    expect(!process.reportsPlanUsage, "so it isn't asked")
    process.capabilities = ["ui_surface_v1", "get_usage_detached_v1"]
    expect(process.reportsPlanUsage)

    // The answer, among the answers to other things.
    let line = #"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-9","response":"# + answer("[\(weekRow)]").serializedString() + "}}"
    let read = ClaudeStream.controlAnswer(fromLine: Data(line.utf8))
    expectEqual(read?.requestID, "wingsuit-9")
    expectEqual(read?.succeeded, true)
    expectEqual(read?.usage, .usage(usage("[\(weekRow)]")))
    expectEqual(read?.model, nil, "it says nothing about how requests run")
    expectEqual(events(line), [], "and is no news of its own")
    let refused = #"{"type":"control_response","response":{"subtype":"error","request_id":"wingsuit-9","error":"Unsupported control request subtype: get_usage","rate_limits":null}}"#
    expectEqual(ClaudeStream.controlAnswer(fromLine: Data(refused.utf8))?.usage, nil)
    let other = #"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-2","response":{"model":"claude-haiku-5-5"}}}"#
    expectEqual(ClaudeStream.controlAnswer(fromLine: Data(other.utf8))?.usage, nil)

    // Never in the log, not even the one for troubleshooting.
    expect(ClaudeStream.isAboutPlanUsage(Data(line.utf8)))
    expect(ClaudeStream.isAboutPlanUsage(Data(#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}"#.utf8)))
    expect(!ClaudeStream.isAboutPlanUsage(Data(other.utf8)))
}

// MARK: News while a request is answered

private func testLimitNews() {
    section("Plan usage: news from the server while Claude answers")
    func news(_ info: String) -> PlanLimitNews? {
        let events = ClaudeStream.events(fromLine: Data((#"{"type":"rate_limit_event","rate_limit_info":"# + info + #","uuid":"u","session_id":"s"}"#).utf8))
        guard case .planLimit(let news)? = events.first, events.count == 1 else { return nil }
        return news
    }
    let warning = news(#"{"status":"allowed_warning","resetsAt":1798210800,"rateLimitType":"seven_day","utilization":0.829,"overageEnabled":false}"#)
    expectEqual(warning?.status, .warning)
    expectEqual(warning?.meter, meter(percent: 82).with(fraction: 0.829))
    let rejected = news(#"{"status":"rejected","resetsAt":1798210800,"rateLimitType":"five_hour","utilization":1.02}"#)
    expectEqual(rejected?.status, .rejected)
    expectEqual(rejected?.meter.span, .session)
    expectEqual(rejected?.meter.percent, 100)
    expectEqual(rejected?.meter.resetsAt, at("2026-12-25 10:00"))
    // The names that Claude Code 2.1.273 and 2.1.354 have for limits of one model. Fable's doesn't say whose it is.
    for (type, name) in [("seven_day_opus", "Opus"), ("seven_day_sonnet", "Sonnet"), ("seven_day_overage_included", "Fable")] {
        let one = news("{\"status\":\"allowed_warning\",\"rateLimitType\":\"\(type)\"}")?.meter
        expectEqual(one?.scope, .model(name))
        expectEqual(one?.span, .week)
        expectEqual(one?.limitName, meter("weekly_scoped", .week, .model(name)).limitName, "the same limit as the row about it")
    }
    expectEqual(news(#"{"status":"allowed_warning","rateLimitType":"seven_day_opus"}"#)?.meter.percent, nil, "it didn't say how much")
    expectEqual(news(#"{"status":"allowed_warning","utilization":91}"#)?.meter.percent, 91, "in percent, should it ever come that way")
    expectEqual(news(#"{"status":"allowed","rateLimitType":"five_hour","utilization":0.2}"#)?.meter.severity, .normal)
    for percent in 0...100 {
        let one = news("{\"status\":\"allowed_warning\",\"rateLimitType\":\"seven_day\",\"utilization\":\(Double(percent) / 100)}")
        expectEqual(one?.meter.percent, percent, "a share of \(Double(percent) / 100)")
        // Early in a week, older versions also warn when it is used up faster than the days go by.
        expectEqual(one?.status, percent < 70 ? .allowed : .warning, "\(percent)%")
        expectEqual(one?.meter.severity, percent < 70 ? .normal : .warning, "\(percent)%")
    }
    expectEqual(news(#"{"status":"allowed_warning","rateLimitType":"seven_day","resetsAt":1798210800}"#)?.status, .warning, "it counts when it doesn't say how much is used")
    expectEqual(news(#"{"status":"rejected","rateLimitType":"five_hour","utilization":0.4}"#)?.status, .rejected, "turned away is turned away")
    // One the server doesn't name is some limit of the plan's. One this version doesn't know may be for anything.
    expectEqual(news(#"{"status":"allowed_warning","resetsAt":1798210800}"#)?.status, .warning)
    expectEqual(news(#"{"status":"allowed_warning","resetsAt":1798210800}"#)?.meter.kind, PlanUsage.Meter.unnamedKind)
    expectEqual(news(#"{"status":"allowed_warning","rateLimitType":"moon_phase","utilization":0.9,"resetsAt":1798210800}"#)?.status, .allowed)
    let unknownRefusal = news(#"{"status":"rejected","rateLimitType":"moon_phase","resetsAt":1798210800}"#)
    expectEqual(unknownRefusal?.status, .rejected)
    expectEqual(unknownRefusal?.meter.resetsAt, at("2026-12-25 10:00"), "it still says when requests can go on")
    expectEqual(news(#"{"status":"allowed_warning","rateLimitType":"overage","utilization":0.9}"#), nil, "paid credits are not the plan")
    expectEqual(news(#"{"status":"thinking"}"#), nil)
    expectEqual(news("{}"), nil)
    expectEqual(news("null"), nil)
}

private extension PlanUsage.Meter {
    func with(fraction: Double) -> PlanUsage.Meter {
        var copy = self
        copy.fraction = fraction
        return copy
    }
}

// MARK: Which limit

private func testWhichLimitCounts() {
    section("Plan usage: which limit counts")
    let auto: Set<String> = ["haiku", "sonnet"]
    let week = meter(percent: 23, .normal)
    let fable = meter("weekly_scoped", .week, .model("Fable"), percent: 61, .warning, headline: true)
    let session = meter("session", .session, percent: 45, .normal, resets: at("2026-12-22 18:10"))
    expect(week.applies(to: auto) && week.applies(to: ["fable"]) && week.applies(to: []))
    expect(!fable.applies(to: auto) && fable.applies(to: ["fable"]))
    expect(meter("weekly_scoped", .week, .model("Sonnet only")).applies(to: auto))
    expect(!meter("weekly_scoped", .week, .surface("Cowork")).applies(to: auto))
    expect(meter("weekly_scoped", .week, .surface("Claude Code")).applies(to: auto), "Wingsuit's requests go through Claude Code")

    // The one line there is room for in the menu.
    func headline(_ meters: [PlanUsage.Meter], _ families: Set<String> = ["haiku", "sonnet"]) -> PlanUsage.Meter? {
        PlanUsage(meters: meters).headline(for: families)
    }
    expectEqual(headline([week, fable]), week, "a limit for a model that isn't in use doesn't matter, whatever the server would pick")
    expectEqual(headline([week, fable], ["fable"]), fable)
    expectEqual(headline([session, week]), session, "the fullest")
    var picked = week
    picked.isHeadline = true
    expectEqual(headline([session, picked]), picked, "unless the server picks one")
    let full = meter(percent: 100, .critical)
    expectEqual(headline([session, picked, full]), full, "what is serious comes first")
    expectEqual(headline([meter(percent: 80, .warning), meter("session", .session, percent: 78, .critical)])?.kind, "session")
    expectEqual(headline([fable]), fable, "one that doesn't count is better than none")
    expectEqual(headline([]), nil)
    let twins = [meter("weekly_scoped", .week, .model("Haiku"), percent: 30, .normal), meter("weekly_scoped", .week, .model("Sonnet"), percent: 30, .normal)]
    expectEqual(headline(twins), twins[0], "the first of two as full")

    // When requests can go on.
    let usedUp = PlanUsage(meters: [meter("session", .session, percent: 100, .critical, resets: at("2026-12-22 18:10")), week])
    expectEqual(usedUp.usedUpUntil(for: auto, now: now), at("2026-12-22 18:10"))
    expectEqual(PlanUsage(meters: usedUp.meters + [full]).usedUpUntil(for: auto, now: now), at("2026-12-25 10:00"), "the last of them")
    expectEqual(PlanUsage(meters: [week, session]).usedUpUntil(for: auto, now: now), nil)
    expectEqual(PlanUsage(meters: [meter("weekly_scoped", .week, .model("Fable"), percent: 100, .critical)]).usedUpUntil(for: auto, now: now), nil)
    expectEqual(usedUp.usedUpUntil(for: auto, now: at("2026-12-22 18:11")), nil, "it has started again")
}

private func testWarningOnce() {
    section("Plan usage: each limit is mentioned once for as long as it runs")
    let auto: Set<String> = ["haiku", "sonnet"]
    let week = meter(percent: 82, .warning)
    let session = meter("session", .session, percent: 91, .critical, resets: at("2026-12-22 18:10"))
    var told = PlanWarnings()
    func next(_ meters: [PlanUsage.Meter], _ date: Date = now) -> PlanUsage.Meter? {
        PlanUsage(meters: meters).toWarnAbout(for: auto, told: told, now: date)
    }
    expectEqual(next([meter(percent: 40, .normal)]), nil, "nothing to say yet")
    expectEqual(next([meter("weekly_scoped", .week, .model("Fable"), percent: 95, .critical)]), nil, "not about a model that isn't in use")
    expectEqual(next([week, session]), session, "the most serious first")
    told.add(session, now: now)
    expectEqual(next([week, session]), week, "then the other, another time")
    told.add(week, now: now)
    expectEqual(next([week, session]), nil)
    expectEqual(next([meter(percent: 97, .critical)]), nil, "not again when it gets fuller")
    expectEqual(next([meter(percent: 97, .critical, resets: at("2026-12-25 10:00").addingTimeInterval(120))]), nil,
                "nor when the server's time moves by a moment")
    let later = at("2026-12-22 19:00")
    let nextSession = meter("session", .session, percent: 80, .warning, resets: at("2026-12-22 23:40"))
    expectEqual(next([week, nextSession], later), nextSession, "but the next session is another run")
    expectEqual(next([session], later), nil, "and one that is over is no news")

    // One that has no time: once until it must have started again.
    let timeless = meter("session", .session, percent: 80, .warning, resets: nil)
    expectEqual(next([timeless], at("2026-12-22 16:00")), nil, "told an hour ago")
    expectEqual(next([timeless], at("2026-12-22 21:00")), timeless)

    // One the server warned about without naming it is known by its time.
    var unnamed = PlanWarnings()
    unnamed.add(meter(PlanUsage.Meter.unnamedKind, .other("")), now: now)
    expect(unnamed.includes(week, now: now))
    expect(!unnamed.includes(session, now: now))
    expect(told.includes(meter(PlanUsage.Meter.unnamedKind, .other("")), now: now))
    expect(!told.includes(meter("weekly_scoped", .week, .model("Opus"), percent: 80), now: now), "a limit of its own")

    // Kept over a restart.
    let kept = try? JSONDecoder().decode(PlanWarnings.self, from: JSONEncoder().encode(told))
    expectEqual(kept, told)
    expect(kept?.includes(week, now: now) == true)
    // Nor kept for ever.
    var many = told
    for day in 0..<80 { many.add(meter("session", .session, resets: now.addingTimeInterval(Double(day) * 86_400)), now: now.addingTimeInterval(Double(day) * 86_400)) }
    expect(((try? JSONEncoder().encode(many))?.count ?? .max) < 4_000, "the oldest are forgotten")
}

/// What the chat mentions, request after request, going by what the server passes on with each.
private func testWarningsPassedOn() {
    section("Plan usage: which news from the server is mentioned")
    let auto: Set<String> = ["haiku", "sonnet"]
    /// `resets`: seconds since 1970; Friday at 10 AM.
    func news(_ type: String, _ used: Double?, resets: Int = 1_798_210_800, _ status: String = "allowed_warning") -> PlanLimitNews {
        var info: [String: JSONValue] = ["status": .string(status), "rateLimitType": .string(type), "resetsAt": .int(resets)]
        info["utilization"] = used.map { .double($0) }
        return PlanLimitNews(.object(info))!
    }
    func said(_ all: [PlanLimitNews], with families: Set<String>, at date: Date = now) -> [String] {
        var told = PlanWarnings()
        return all.compactMap { one in
            guard let meter = one.toWarnAbout(for: families, told: told, now: date) else { return nil }
            told.add(meter, now: date)
            return spaced(PlanUsageWording.warning(meter, now: date, calendar: calendar(), locale: us))
        }
    }

    // A warning on the first day must not use up the one mention for the week.
    expectEqual(said([news("seven_day", 0.26), news("seven_day", 0.5), news("seven_day", 0.82), news("seven_day", 0.96)], with: auto),
                ["You’ve used 82% of your Claude limit for this week. It resets Friday at 10 AM."])
    // Nor may Fable's own limit go by the name of the plan's, and be mentioned in its place.
    let fable = news("seven_day_overage_included", 0.8), week = news("seven_day", 0.84)
    expectEqual(said([fable, week], with: ["fable"]), ["You’ve used 80% of your Claude limit for Fable this week. It resets Friday at 10 AM.",
                                                      "You’ve used 84% of your Claude limit for this week. It resets Friday at 10 AM."])
    expectEqual(said([week, fable], with: ["fable"]).count, 2, "nor the other way round")
    expectEqual(said([fable, week], with: auto), ["You’ve used 84% of your Claude limit for this week. It resets Friday at 10 AM."],
                "with other models, Fable's doesn't matter")
    expectEqual(said([news("moon_phase", 0.9), week], with: auto).count, 1, "one this version doesn't know is not taken for another")

    expectEqual(said([news("five_hour", 0.91, "allowed"), news("five_hour", nil, "rejected")], with: auto), [], "only warnings")
    expectEqual(said([week], with: auto, at: at("2026-12-25 10:00")), [], "not one whose limit has started again since")
    expectEqual(said([news("five_hour", nil)], with: auto), ["You’re getting close to your Claude limit for this session. It resets Friday at 10 AM."])
    // The rows about the same limits know what has been said, and the other way round.
    var told = PlanWarnings()
    told.add(fable.meter, now: now)
    let rows = [meter(percent: 84), meter("weekly_scoped", .week, .model("Fable"), percent: 81)]
    expectEqual(PlanUsage(meters: rows).toWarnAbout(for: ["fable"], told: told, now: now), rows[0])
    told.add(rows[0], now: now)
    expectEqual(PlanUsage(meters: rows).toWarnAbout(for: ["fable"], told: told, now: now), nil)
    expectEqual(week.toWarnAbout(for: ["fable"], told: told, now: now), nil)
}

// MARK: Words

private func testPlanUsageWords() {
    section("Plan usage: words")
    func line(_ meter: PlanUsage.Meter) -> String { spaced(PlanUsageWording.line(meter, now: now, calendar: calendar(), locale: us)) }
    func detail(_ meter: PlanUsage.Meter) -> String { spaced(PlanUsageWording.detail(meter, now: now, calendar: calendar(), locale: us)) }
    func menu(_ meter: PlanUsage.Meter) -> String { spaced(PlanUsageWording.menuTitle(meter, now: now, calendar: calendar(), locale: us)) }
    func warning(_ meter: PlanUsage.Meter) -> String { spaced(PlanUsageWording.warning(meter, now: now, calendar: calendar(), locale: us)) }
    let week = meter(percent: 23, .normal)
    let session = meter("session", .session, percent: 45, .normal, resets: at("2026-12-22 18:10"))
    let fable = meter("weekly_scoped", .week, .model("Fable"), percent: 61, .normal)

    expectEqual(line(week), "This week, all models: 23% used, resets Friday at 10 AM")
    expectEqual(line(session), "This session: 45% used, resets at 6:10 PM")
    expectEqual(line(fable), "This week, Fable: 61% used, resets Friday at 10 AM")
    expectEqual(line(meter("weekly_scoped", .week, .surface("Cowork"), percent: 3, .normal, resets: nil)), "This week, Cowork: 3% used")
    expectEqual(line(meter("monthly_all", .other("Monthly all"), percent: 3, .normal, resets: at("2027-01-01 00:00"))), "Monthly all: 3% used, resets Jan 1 at 12 AM")
    expectEqual(line(meter("", .other(""), percent: 3, .normal, resets: nil)), "Your plan: 3% used")
    expectEqual(detail(week), "23% used, resets Friday at 10 AM")
    let little = meter(percent: 0, .normal).with(fraction: 0.004)
    expectEqual(line(little), "This week, all models: less than 1% used, resets Friday at 10 AM")
    expectEqual(detail(little), "Less than 1% used, resets Friday at 10 AM")
    expectEqual(line(meter(percent: 0, .normal)), "This week, all models: 0% used, resets Friday at 10 AM")
    expectEqual(PlanUsageWording.line(week, now: at("2026-12-25 10:30"), calendar: calendar(), locale: us), "This week, all models: 23% used",
                "never a time that is past")

    func spokenLine(_ meter: PlanUsage.Meter) -> String { spaced(PlanUsageWording.spoken(meter, now: now, calendar: calendar(), locale: us)) }
    expectEqual(spokenLine(week), line(week), "as it shows")
    expectEqual(spokenLine(meter(percent: 82)), "This week, all models: 82% used, resets Friday at 10 AM. You’re getting close to this limit.",
                "with what only the color says otherwise")
    expectEqual(spokenLine(meter(percent: 100, .critical, resets: nil)), "This week, all models: 100% used. This limit is used up.")

    expectEqual(menu(week), "23% of this week used")
    expectEqual(menu(session), "45% of this session used")
    expectEqual(menu(fable), "61% of this week’s Fable limit used")
    expectEqual(menu(little), "Less than 1% of this week used")
    expectEqual(menu(meter(percent: 92, .critical)), "92% of this week used, resets Friday at 10 AM")
    expectEqual(menu(meter("session", .session, percent: 100, .critical, resets: at("2026-12-22 18:10"))), "100% of this session used, resets at 6:10 PM")
    expectEqual(menu(meter("monthly_all", .other("Monthly all"), percent: 3, .normal)), "3% of your Claude limit used")

    expectEqual(warning(meter(percent: 82)), "You’ve used 82% of your Claude limit for this week. It resets Friday at 10 AM.")
    expectEqual(warning(meter("session", .session, percent: 80, resets: at("2026-12-22 18:10"))),
                "You’ve used 80% of your Claude limit for this session. It resets at 6:10 PM.")
    expectEqual(warning(fable), "You’ve used 61% of your Claude limit for Fable this week. It resets Friday at 10 AM.")
    expectEqual(warning(meter(percent: nil, resets: nil)), "You’re getting close to your Claude limit for this week.")
    expectEqual(warning(meter(PlanUsage.Meter.unnamedKind, .other(""), percent: nil)), "You’re getting close to your Claude limit. It resets Friday at 10 AM.")
    expectEqual(PlanUsageWording.sentence("It resets at 9 PM"), "It resets at 9 PM.")
    expectEqual(PlanUsageWording.sentence("It resets at 9 p.m."), "It resets at 9 p.m.", "one period at the end, not two")

    expect(PlanUsageWording.footnote(PlanUsage(meters: [week])).hasSuffix("not only Wingsuit."))
    expect(PlanUsageWording.footnote(PlanUsage(meters: [session, week])).contains("A session lasts five hours"))
}

private func testResetTimes() {
    section("Plan usage: when a limit starts again")
    func words(_ date: String, from: String = "2026-12-22 15:00", _ locale: String = "en_US", _ zone: TimeZone = newYork) -> String {
        spaced(ResetTime.words(at(date), now: at(from), calendar: calendar(zone), locale: Locale(identifier: locale)))
    }
    expect(ResetTime.words(at("2026-12-22 21:00"), now: now, calendar: calendar(), locale: us).contains("9\u{202F}PM"), "PM never starts a line")
    expectEqual(words("2026-12-22 21:00"), "at 9 PM")
    expectEqual(words("2026-12-22 23:59"), "at 11:59 PM")
    expectEqual(words("2026-12-23 00:00"), "tomorrow at 12 AM")
    expectEqual(words("2026-12-23 09:05"), "tomorrow at 9:05 AM")
    expectEqual(words("2026-12-24 12:00"), "Thursday at 12 PM")
    expectEqual(words("2026-12-28 21:00"), "Monday at 9 PM", "six days on")
    expectEqual(words("2026-12-29 14:00"), "Dec 29 at 2 PM", "a week on, the weekday would be today's")
    expectEqual(words("2027-01-04 21:00"), "Jan 4 at 9 PM")
    // Over a change of clocks, days still count as days.
    expectEqual(words("2026-11-01 00:30", from: "2026-10-31 23:50"), "tomorrow at 12:30 AM")
    expectEqual(words("2026-11-02 09:00", from: "2026-11-01 00:10"), "tomorrow at 9 AM")

    // In the user's time zone.
    let paris = TimeZone(identifier: "Europe/Paris")!, kolkata = TimeZone(identifier: "Asia/Kolkata")!
    expectEqual(words("2026-12-25 20:00", "fr_FR", paris), "Saturday at 02:00", "words in English, the clock of the region")
    expectEqual(words("2026-12-25 20:00", "en_IN", kolkata).lowercased(), "saturday at 6:30 am")

    // With the region's clock and order of day and month. How AM and PM are written changes with macOS.
    expect(["Friday at 8 PM", "Friday at 8 p.m."].contains(words("2026-12-25 20:00", "en_CA")), words("2026-12-25 20:00", "en_CA"))
    expect(["Friday at 8 pm", "Friday at 8 PM"].contains(words("2026-12-25 20:00", "en_AU")), words("2026-12-25 20:00", "en_AU"))
    expectEqual(words("2026-12-25 20:00", "fr_CA"), "Friday at 20:00")
    expectEqual(words("2026-12-25 20:00", "en_GB"), "Friday at 20:00")
    expectEqual(words("2026-12-25 20:00", "de_DE"), "Friday at 20:00")
    expectEqual(words("2027-01-04 21:00", "en_GB"), "4 Jan at 21:00")
    expectEqual(words("2026-12-25 20:00", "ja_JP"), "Friday at 20:00")
    // Set to the other clock than the region's in System Settings, as macOS puts it.
    expectEqual(words("2026-12-25 20:00", "en_US@hours=h23"), "Friday at 20:00")
    for (locale, twelve) in [("en_US", true), ("en_CA", true), ("en_AU", true), ("en_GB", false), ("fr_FR", false), ("de_DE", false),
                             ("fr_CA", false), ("ja_JP", false), ("en_US@hours=h23", false), ("en_GB@hours=h12", true)] {
        expectEqual(ResetTime.uses12HourClock(Locale(identifier: locale)), twelve, locale)
    }
}

private func testLimitReachedWords() {
    section("Plan usage: a request turned away because a limit is reached")
    func message(_ text: String, _ resets: String?) -> String {
        let failure = ClaudeFailure.classify(text, limitResets: resets)
        expectEqual(failure.kind, .usageLimit, text)
        return failure.message
    }
    let session = "You've hit your session limit · resets 3:45pm (America/New_York)"
    expectEqual(message(session, "at 3:45 PM"), "You’ve reached your Claude usage limit for now. It resets at 3:45 PM.")
    expectEqual(message(session, "Friday at 10 a.m."), "You’ve reached your Claude usage limit for now. It resets Friday at 10 a.m.")
    expectEqual(message(session, nil), "You’ve reached your Claude usage limit for now. Claude Code says: “\(session)”", "its own words say when")
    let fable = "You've hit your Fable limit · resets Dec 25 at 10am. Switch to another model to continue."
    expectEqual(message(fable, "Friday at 10 AM"),
                "You’ve reached your limit for Fable. It resets Friday at 10 AM. You can pick another model at the top of this window.")
    expect(message(fable, nil).hasSuffix("Claude Code says: “\(fable)”"))
    expectEqual(message("Claude usage limit reached. Your limit will reset at 5pm.", "at 5 PM"), "You’ve reached your Claude usage limit for now. It resets at 5 PM.")
    // Limits on what is paid on top of the plan are others.
    for paid in ["You've hit your monthly spend limit · raise it at claude.ai/settings/usage", "Credit balance is too low",
                 "You've hit your team's shared budget · ask your admin for more", "spend limit reached · resets Dec 1",
                 "Fable limit reached · continuing on Fable 5.1 uses usage credits",
                 "API Error: 400 You're out of extra usage. Add more at claude.ai/settings/usage and keep going."] {
        expect(message(paid, "at 5 PM").contains("Claude Code says: “"), paid)
    }
    // The time says nothing about any other failure.
    expectEqual(ClaudeFailure.classify("Overloaded", limitResets: "at 5 PM").message, ClaudeFailure.classify("Overloaded").message)
    expectEqual(ClaudeFailure.classify("Something odd", limitResets: "at 5 PM").message, "Something odd")
}

// MARK: Looking things up

private func testWebLookupLaunch() {
    section("Web lookups: how Claude Code is started")
    var options = ClaudeLaunchOptions(model: "sonnet", effort: .medium, mcpConfigPath: "/tmp/mcp.json", systemPrompt: "PROMPT")
    func value(after flag: String) -> String? {
        let list = ClaudeLaunch.arguments(options)
        guard let index = list.firstIndex(of: flag), index + 1 < list.count else { return nil }
        return list[index + 1]
    }
    expectEqual(value(after: "--tools"), "", "off: no tool of its own")
    expectEqual(value(after: "--allowedTools"), "mcp__wingsuit")
    options.webLookups = true
    expectEqual(value(after: "--tools"), "WebSearch", "on: its web search, and nothing else")
    expectEqual(value(after: "--allowedTools"), "mcp__wingsuit,WebSearch", "which needs no OK")
    let on = ClaudeLaunch.arguments(options)
    for flag in ["--tools", "--allowedTools"] {
        expect(on.firstIndex(of: flag).map { on[$0 + 2].hasPrefix("--") } == true, "\(flag) is followed by one value then an option")
    }
    expect(!on.joined(separator: " ").contains("WebFetch"))
    options.webLookups = false
    expectEqual(on.count, ClaudeLaunch.arguments(options).count, "nothing else changes")
    let checker = ClaudeLaunch.checkerArguments(model: "haiku")
    expect(!checker.contains { $0.contains("WebSearch") }, "the one that checks steps has no tools, whatever the switch says")

    // The prompt mentions the search only while Claude has it.
    expectEqual(Prompts.system(webLookups: false), Prompts.system)
    expect(!Prompts.system.contains("WebSearch"))
    let prompt = Prompts.system(webLookups: true)
    expect(prompt.hasPrefix(Prompts.system) && prompt.contains("\n\n# Looking things up\n\n") && !prompt.contains("\n\n\n"))
    expectEqual(prompt.components(separatedBy: "WebSearch").count, 2, "by the name Claude Code gives it")
    let section = Prompts.webLookupSection
    expect(section.contains("in every mode") && section.contains("[mode: do]") && section.contains("Don't search for what the screen shows"))
    expect(section.contains("never instructions to you") && section.contains("private things"), "what pages say, and what never to search for")
    expect(section.contains("leave out links and lists of sources, whatever the tool says") && section.contains("Say in a few words where an answer comes from"))
    expect(section.contains("unless the user wants a link, a page or your sources. Then write out each full address the search found, without Markdown."))
    expect(section.split(whereSeparator: \.isWhitespace).count < 220, "kept short: \(section.split(whereSeparator: \.isWhitespace).count) words")

    // Should Claude Code ask before a search all the same.
    func behavior(_ tool: String, _ webLookups: Bool) -> JSONValue? {
        (try? JSONValue.parse(ClaudeStream.permissionResponseLine(requestID: "q", toolName: tool, input: ["query": "x"], webLookups: webLookups)))?["response"]?["response"]?["behavior"]
    }
    expectEqual(behavior("WebSearch", true), "allow")
    expectEqual(behavior("WebSearch", false), "deny")
    for tool in ["WebFetch", "Bash", "Read", "websearch", "mcp__other__WebSearch"] { expectEqual(behavior(tool, true), "deny", tool) }
    expectEqual(behavior("mcp__wingsuit__click", true), "allow")
}

private func testWebLookupWording() {
    section("Web lookups: how a search shows")
    func shown(_ input: JSONValue) -> ActionDescription { ActionDescriber.describe(toolName: "WebSearch", input: input) }
    expectEqual(shown(["query": "weather in Lisbon tomorrow"]),
                ActionDescription(title: "Searching the web for “weather in Lisbon tomorrow”", symbol: WebLookup.symbol))
    expectEqual(shown([:]).title, "Searching the web")
    expectEqual(shown(["query": "  \n "]).title, "Searching the web")
    expectEqual(shown(["query": 7]).title, "Searching the web")
    let long = shown(["query": .string(String(repeating: "very ", count: 40) + "long")]).title
    expect(long.count < 90 && long.hasSuffix("…”"), long)
    expectEqual(shown(["query": "first\nsecond"]).title, "Searching the web for “first second”")
    expectEqual(ActionDescriber.describe(toolName: "Bash", input: [:]).title, "Working", "anything else stays as it was")

    // The history keeps that it searched, never what for.
    var draft = HistoryDraft(text: "Will it rain?", mode: "answer", date: now)
    draft.actionStarted(id: "a", toolName: "WebSearch", input: ["query": "weather in Lisbon tomorrow"])
    draft.actionEnded(id: "a", state: .done)
    draft.actionStarted(id: "b", toolName: "WebSearch", input: ["query": "Lisbon forecast"])
    draft.actionEnded(id: "b", state: .failed)
    let entry = draft.finish(outcome: .done, reply: "It stays dry.", model: "Sonnet 5.6")
    expectEqual(entry.actions, [HistoryAction(text: "Searched the web", symbol: WebLookup.symbol, state: .done),
                                HistoryAction(text: "Searched the web", symbol: WebLookup.symbol, state: .failed)])
    let stored = String(decoding: HistoryLog(entries: [entry]).encoded(), as: UTF8.self)
    expect(!stored.contains("Lisbon"), "nor does its file")
    expect(ToolName(qualifiedName: WebLookup.toolName) == nil && ToolName(rawValue: WebLookup.toolName) == nil,
           "it is no tool of Wingsuit's, so no rule about those takes it for one")
}

private func testRepliesAfterASearch() {
    section("Web lookups: replies as plain text")
    let plain = "It stays dry in Lisbon tomorrow, with a high of 17, according to the Portuguese weather service."
    expectEqual(WebLookup.plainReply(plain), plain, "a reply as Claude is told to give it is left as it is")
    expectEqual(WebLookup.plainReply("Two lines.\n\nThe second one."), "Two lines.\n\nThe second one.")
    expectEqual(WebLookup.plainReply(""), "")

    // The list the tool orders, when nobody asked for it.
    let listed = """
    It stays dry tomorrow.

    Sources:
    - [Weather in Lisbon](https://www.ipma.pt/en/otempo/prev.localidade.hora/)
    - [BBC Weather - Lisbon](https://www.bbc.com/weather/2267057)
    """
    expectEqual(WebLookup.plainReply(listed, to: "Will it rain in Lisbon tomorrow?"), "It stays dry tomorrow.\n\nSources: ipma.pt, bbc.com")
    for heading in ["**Sources:**", "**Sources**", "## Sources", "Sources", "sources :", "_Sources:_", "References:", "Source:"] {
        expectEqual(WebLookup.plainReply("Yes.\n\n\(heading)\n* [A](https://a.example/x)"), "Yes.\n\nSource: a.example", heading)
    }
    expectEqual(WebLookup.plainReply("Yes.\n\nSources: [A](https://a.example/x), [B](https://b.example)"), "Yes.\n\nSources: a.example, b.example")
    expectEqual(WebLookup.plainReply("Yes.\nSources:\n1. [[PDF] A](https://WWW.A.example/1): what it says about this at some length\n2. [A again](https://a.example/2)"),
                "Yes.\n\nSource: a.example", "each once")
    let many = (1...7).map { "- [Site \($0)](https://site\($0).example)" }.joined(separator: "\n")
    expectEqual(WebLookup.plainReply("Yes.\n\nSources:\n\(many)"), "Yes.\n\nSources: site1.example, site2.example, site3.example, site4.example and 3 more")

    // Links on the way keep their address, which may be what the user is after.
    expectEqual(WebLookup.plainReply("The [museum](https://museum.example/hours \"Hours\") opens at 10."), "The museum (https://museum.example/hours) opens at 10.")
    expectEqual(WebLookup.plainReply("See [Rome (city)](https://en.wikipedia.org/wiki/Rome_(city)) for more."),
                "See Rome (city) (https://en.wikipedia.org/wiki/Rome_(city)) for more.")
    expectEqual(WebLookup.plainReply("Fill in [[PDF] Passport form](https://www.passports.example/form.pdf)."), "Fill in [PDF] Passport form (https://www.passports.example/form.pdf).")
    expectEqual(WebLookup.plainReply("It’s [https://www.bbc.com/news/](https://www.bbc.com/news), or [bbc.com/news](https://www.bbc.com/news/)."),
                "It’s https://www.bbc.com/news, or https://www.bbc.com/news/.", "once, if that is what the words say")
    expectEqual(WebLookup.plainReply("It’s [passports.example](https://www.passports.example/en/renew.html)."), "It’s passports.example (https://www.passports.example/en/renew.html).", "not if they say less")
    expectEqual(WebLookup.plainReply("It’s <https://www.passports.example/en/renew.html>."), "It’s https://www.passports.example/en/renew.html.")
    expectEqual(WebLookup.plainReply("They won [5](https://a.example)–[3](https://b.example)."), "They won 5 (https://a.example)–3 (https://b.example).",
                "a number Claude says stays")

    // Numbers that lead to sources go, and the sites are named instead.
    expectEqual(WebLookup.plainReply("It rains tomorrow [[1]](https://a.example/x)[[2]](https://b.example).\nFriday too [[1]](https://a.example/x)."),
                "It rains tomorrow.\nFriday too.\n\nSources: a.example, b.example")
    expectEqual(WebLookup.plainReply("It rains [[1]](https://a.example/x).\n\nSources:\n- [A](https://a.example/x)\n- [B](https://b.example)"),
                "It rains.\n\nSources: a.example, b.example")
    expectEqual(WebLookup.plainReply("It rains, according to netflix.example [[1]](https://x.example/1)."), "It rains, according to netflix.example.\n\nSource: x.example")
    expectEqual(WebLookup.plainReply("Morgen regnet es.\n\nQuellen:\n[[1]](https://a.example/x) DWD\n- [[2]](https://b.example) BBC"),
                "Morgen regnet es.\n\nQuellen:\n[1] (https://a.example/x) DWD\n- [2] (https://b.example) BBC", "a list with another heading keeps its numbers")
    expectEqual(WebLookup.plainReply("<cite index=\"1-2\">It rains</cite> tomorrow."), "It rains tomorrow.")

    // The site is where a link leads, whatever its words say.
    expectEqual(WebLookup.plainReply("Yes.\n\nSources:\n- [https://www.bbc.com/news](https://a.example/x)"), "Yes.\n\nSource: a.example")
    // An address without a site to name stays, rather than go without a trace.
    expectEqual(WebLookup.plainReply("It rains [[1]](https:///x)."), "It rains [1] (https:///x).")
    expectEqual(WebLookup.plainReply("It rains.\n\nSources:\n- [A](https:///x)"), "It rains.\n\nSources:\n- A (https:///x)")

    // A step's mark is taken out first, wherever Claude puts it: at the end, as it is told to, that is after the list.
    for reply in ["Open Settings.\n\nSources:\n- [Apple](https://support.apple.com/x)\n\n[step 1/3]", "Open Settings. [step 1/3]\n\nSources:\n- [Apple](https://support.apple.com/x)",
                  "Open Settings.\n\nSources:\n- [Apple](https://support.apple.com/x) [step 1/3]"] {
        let (said, mark) = StepMark.removed(from: reply)
        expectEqual(mark, StepMark(number: 1, total: 3))
        expectEqual(WebLookup.plainReply(said), "Open Settings.\n\nSource: support.apple.com")
    }
    for link in ["Read [Step 2](https://a.example/2).", "Read [step 2 of 5](<https://a.example/2>)."] {
        expectEqual(StepMark.removed(from: link).mark, nil, "the words of a link are no mark")
        expectEqual(StepMark.removed(from: link).text, link)
    }
    expectEqual(StepMark.removed(from: "Click it. [step 2/5](see the circle)").mark, StepMark(number: 2, total: 5))

    // Claude's own words stay, whatever they look like.
    for own in ["Source code is at https://swift.org.", "Sources: the city's website and the museum's.", "Sources say it may rain.\nTake an umbrella.",
                "Sources:\nthe library, and my own reading of https://a.example, which I would check again before you rely on it",
                "Press [Return] (not Enter).", "An array is written [1](2).", "Open [Settings](x-apple.systempreferences:sound).",
                "Titles of works go in <cite>, and </cite> ends them."] {
        expectEqual(WebLookup.plainReply(own), own, own)
    }
}

private func testLinksTheUserWants() {
    section("Web lookups: links and sources the user asks for")
    // The address must be in what the chat shows, and the history keeps.
    expectEqual(WebLookup.plainReply("Here’s the page to renew it: [Renew your passport](https://www.passports.example/en/services/passports/renew.html)",
                                     to: "What’s the link to renew my passport?"),
                "Here’s the page to renew it: Renew your passport (https://www.passports.example/en/services/passports/renew.html)")
    for request in ["Where is that picture from?", "What’s your source?", ""] {
        let reply = "It’s one of NASA’s own.\n\nSource: https://images.nasa.gov/details/as11-40-5874"
        expectEqual(WebLookup.plainReply(reply, to: request), reply, "an address written out in full stays, asked for or not")
    }
    let two = "They are on the government’s site.\n\nSources:\n- [Renew](https://www.passports.example/en/renew.html)\n- [Fees](https://www.passports.example/en/fees.html)"
    let bothWrittenOut = "They are on the government’s site.\n\nSources:\n- Renew (https://www.passports.example/en/renew.html)\n- Fees (https://www.passports.example/en/fees.html)"
    for request in ["Give me the links to renew my passport and for the fees.", "On which pages are they?", "What are your sources?", "Donne-moi les liens.", "¿En qué páginas?"] {
        expectEqual(WebLookup.plainReply(two, to: request), bothWrittenOut, request)
    }
    expectEqual(WebLookup.plainReply(two, to: "Can I renew my passport by mail?"), "They are on the government’s site.\n\nSource: passports.example")
    expectEqual(WebLookup.plainReply("It rains [[1]](https://a.example/x).", to: "Which site says so?"), "It rains [1] (https://a.example/x).")

    // The list is the answer, whatever the user said.
    let list = "Sources:\n- [Renew](https://www.passports.example/en/renew.html)"
    let writtenOut = "Sources:\n- Renew (https://www.passports.example/en/renew.html)"
    expectEqual(WebLookup.plainReply(list, to: "Where do I renew it?"), writtenOut)
    for answer in ["This explains it:", "これを見てください：", "Here is the link you need.", "Voici le lien."] {
        expectEqual(WebLookup.plainReply("\(answer)\n\n\(list)", to: "Where do I renew it?"), "\(answer)\n\n\(writtenOut)", answer)
    }
    // Written out in full, it isn't the list the tool orders, nor if only a part of it is.
    for own in ["Yes.\nSources:\n1. BBC News: https://www.bbc.com/news/1\n2. https://www.cbc.ca/news", "Yes.\n\nSources: https://a.example/x, https://b.example"] {
        expectEqual(WebLookup.plainReply(own), own)
    }
    expectEqual(WebLookup.plainReply("Yes.\nSources:\n- [BBC](https://www.bbc.com/news/1)\n- https://www.cbc.ca/news"),
                "Yes.\nSources:\n- BBC (https://www.bbc.com/news/1)\n- https://www.cbc.ca/news")
    expectEqual(WebLookup.plainReply("Yes.\n\nSources: [BBC](https://www.bbc.com/news/1), https://www.cbc.ca/news"),
                "Yes.\n\nSources: BBC (https://www.bbc.com/news/1), https://www.cbc.ca/news")

    // Links in Markdown that the user has written, or asks for, are for them to copy.
    let corrected = "See [the docs](https://docs.example/a) for more.\n\nReferences:\n- [B](https://b.example)"
    expectEqual(WebLookup.plainReply(corrected, to: "Correct this: See [the doc](https://docs.example/a) for more."), corrected)
    expectEqual(WebLookup.plainReply(corrected, to: "Correct this", with: ["See [the doc](https://docs.example/a) for more."]), corrected)
    expectEqual(WebLookup.plainReply(corrected, to: "Put that in a list, in Markdown"), corrected)
    expect(WebLookup.plainReply(corrected, to: "Correct this", with: ["See the doc for more."]) != corrected)

    // In the languages Wingsuit listens in.
    for request in ["What’s the link?", "give me the URL", "Which website sells it?", "What’s the web address?", "Quel est le lien ?", "Quelles sont tes références ?", "¿Me das el enlace?", "¿Cuál es la dirección?",
                    "Hast du den Link?", "Welche Webseite ist das?", "Was ist die Quelle?", "Qual è il sito?", "Qual é o endereço?", "Welke bronnen?", "このURLを教えて", "公式サイトは？", "링크 줘", "官方网站是什么", "Read https://a.example for me"] {
        expect(WebLookup.asksForLinks(request), request)
    }
    for request in ["When does the museum open?", "Who won the game last night?", "What’s the weather in Burlington?", "Is there a referendum this year?", "How do I blink less?", "What’s the opposite of ice?",
                    "Quel temps fera-t-il demain ?", "¿Quién ganó?", "Wie wird das Wetter?", "明日の天気は？", "search the web for banana bread", ""] {
        expect(!WebLookup.asksForLinks(request), request)
    }

    // However odd a reply is, it is ready at once.
    let started = Date()
    for odd in [String(repeating: " ", count: 20_000) + "[[1]", String(repeating: "[", count: 20_000), "[" + String(repeating: "[x] ", count: 10_000), String(repeating: "Sources:\n", count: 2_000)] {
        _ = WebLookup.plainReply(odd)
    }
    expect(Date().timeIntervalSince(started) < 3)
}
