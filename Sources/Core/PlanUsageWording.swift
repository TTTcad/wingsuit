import Foundation

/// What Wingsuit says about how much of the user's plan is used: in Settings, in the menu bar menu and in the chat.
enum PlanUsageWording {
    static let sectionTitle = "Plan usage"

    /// “This week, all models”, “This week, Fable” or “This session”.
    static func title(_ meter: PlanUsage.Meter) -> String {
        let span: String
        switch meter.span {
        case .session: span = "This session"
        case .week: span = meter.scope == .everything ? "This week, all models" : "This week"
        case .other(let name): span = name.isEmpty ? "Your plan" : name
        }
        return name(meter.scope).map { "\(span), \($0)" } ?? span
    }

    /// “23% used, resets Friday at 10 AM”.
    static func detail(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let used = lowercasedFirst(share(meter)) + " used"
        guard let resets = resets(meter, now: now, calendar: calendar, locale: locale) else { return capitalizedFirst(used) }
        return capitalizedFirst("\(used), resets \(resets)")
    }

    /// The row as VoiceOver reads it: also what the color of its bar says.
    static func spoken(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let line = line(meter, now: now, calendar: calendar, locale: locale)
        guard meter.severity != .normal else { return line }
        return sentence(line) + ((meter.percent ?? 0) >= 100 ? " This limit is used up." : " You’re getting close to this limit.")
    }

    /// The whole row in a line: “This week, all models: 23% used, resets Friday at 10 AM”.
    static func line(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        "\(title(meter)): \(lowercasedFirst(detail(meter, now: now, calendar: calendar, locale: locale)))"
    }

    /// The line in the menu bar menu: “23% of this week used”. Once the server warns about it, also when it starts again.
    static func menuTitle(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let whole: String
        switch (meter.span, name(meter.scope)) {
        case (.session, nil): whole = "this session"
        case (.week, nil): whole = "this week"
        case (.other, nil): whole = "your Claude limit"
        case (.session, let name?): whole = "this session’s \(name) limit"
        case (.week, let name?): whole = "this week’s \(name) limit"
        case (.other, let name?): whole = "your \(name) limit"
        }
        let used = "\(share(meter)) of \(whole) used"
        guard meter.severity != .normal, let resets = resets(meter, now: now, calendar: calendar, locale: locale) else { return used }
        return "\(used), resets \(resets)"
    }

    /// Said in the chat, once for as long as the limit runs, when the server starts to warn about it:
    /// “You’ve used 82% of your Claude limit for this week. It resets Friday at 10 AM.”
    static func warning(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let limit: String
        switch (meter.span, name(meter.scope)) {
        case (.session, nil): limit = "your Claude limit for this session"
        case (.week, nil): limit = "your Claude limit for this week"
        case (.other, nil): limit = "your Claude limit"
        case (.session, let name?): limit = "your Claude limit for \(name) in this session"
        case (.week, let name?): limit = "your Claude limit for \(name) this week"
        case (.other, let name?): limit = "your Claude limit for \(name)"
        }
        let said = meter.percent == nil ? "You’re getting close to \(limit)." : "You’ve used \(lowercasedFirst(share(meter))) of \(limit)."
        guard let resets = resets(meter, now: now, calendar: calendar, locale: locale) else { return said }
        return "\(said) \(sentence("It resets \(resets)"))"
    }

    /// Under the rows: what counts, as it may be more than the user did in Wingsuit.
    static func footnote(_ usage: PlanUsage) -> String {
        let everything = "Everything you do with Claude on this plan counts, not only Wingsuit."
        guard usage.meters.contains(where: { $0.span == .session }) else { return everything }
        return everything + " A session lasts five hours from its first message."
    }

    /// With the period at its end that a sentence needs, but for “9 p.m.”, which has one.
    static func sentence(_ words: String) -> String {
        words.hasSuffix(".") ? words : words + "."
    }

    // MARK: Parts

    /// “23%”, or “Less than 1%” when something has been used, but not enough for the server to round it to 1.
    private static func share(_ meter: PlanUsage.Meter) -> String {
        let percent = meter.percent ?? Int(meter.fraction * 100)
        return percent == 0 && meter.fraction > 0 ? "Less than 1%" : "\(percent)%"
    }

    private static func name(_ scope: PlanUsage.Meter.Scope) -> String? {
        switch scope {
        case .everything: return nil
        case .model(let name), .surface(let name): return name
        }
    }

    private static func resets(_ meter: PlanUsage.Meter, now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard let date = meter.resetsAt, date > now else { return nil }
        return ResetTime.words(date, now: now, calendar: calendar, locale: locale)
    }

    private static func capitalizedFirst(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
    private static func lowercasedFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
}

/// When a limit starts again, in words that go on from “It resets …”.
enum ResetTime {
    /// “at 9 PM” today, “tomorrow at 9 AM”, “Friday at 9:30 AM” within the week, and “Dec 29 at 9 AM” after that.
    /// In the user's time zone, with the clock (12 or 24 hours) and the order of day and month of their region.
    /// The words are English, as everything Wingsuit says is.
    static func words(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let english = Locale(identifier: "en_\(locale.region?.identifier ?? "US")")
        func text(_ format: (DateFormatter) -> Void) -> String {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = calendar.timeZone
            formatter.locale = english
            format(formatter)
            return formatter.string(from: date)
        }

        let isOnTheHour = calendar.component(.minute, from: date) == 0
        // A space that never breaks the line, as macOS puts before AM and PM itself.
        let time = text { $0.dateFormat = uses12HourClock(locale) ? (isOnTheHour ? "h a" : "h:mm a") : "HH:mm" }
            .replacingOccurrences(of: " ", with: "\u{202F}")
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: return "at \(time)"
        case 1: return "tomorrow at \(time)"
        // The same weekday a week from now would be taken for today.
        case 2...6: return text { $0.dateFormat = "EEEE" } + " at \(time)"
        default: return text { $0.setLocalizedDateFormatFromTemplate("MMMd") } + " at \(time)"
        }
    }

    /// Whether the user's clock goes to 12 and says AM or PM: by their region, or as they set it in System Settings.
    static func uses12HourClock(_ locale: Locale) -> Bool {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "h a"
        // Without the words quoted in it, such as “HH 'Uhr'”.
        let symbols = pattern.split(separator: "'", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined()
        return symbols.contains("h") || symbols.contains("K")
    }
}
