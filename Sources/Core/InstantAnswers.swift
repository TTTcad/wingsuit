import Foundation

/// A question Wingsuit answers itself, from the Mac's own clock, battery and disk, or by working it out.
enum InstantQuestion: Equatable {
    /// The time here, or somewhere else.
    case time(InstantCity?)
    /// Today's date, or that of so many days from now.
    case date(daysFromNow: Int)
    /// Which day of the week a date is.
    case weekday(InstantDay)
    /// Which day it was the last time: “what day was Halloween”.
    case was(InstantDay)
    /// When a day comes: “when is Easter”.
    case when(InstantDay)
    /// How long until then; in hours, say, if they were asked for: “how many hours until Christmas”.
    case until(InstantMoment, in: InstantTimeUnit? = nil)
    case since(InstantDay)
    case battery
    /// Whether the Mac is plugged in.
    case charging
    case freeSpace
    case sum(InstantSum)
    /// Worked out already, as for “20 is what percent of 80”.
    case workedOut(String)
    case conversion(InstantConversion)
    case coin
    case dice(count: Int, sides: Int)
    /// A number picked between two.
    case number(Int, Int)
}

/// A day people name.
enum InstantDay: Equatable {
    /// Without a year, the next one.
    case date(month: Int, day: Int, year: Int?)
    case holiday(InstantHoliday)
    /// The next one: 1 is Sunday, as in `Calendar`.
    case weekday(Int)
    case tomorrow
    case weekend
    case endOfMonth, endOfYear
}

/// What one waits for: a day, or a time of day.
enum InstantMoment: Equatable {
    case day(InstantDay)
    /// From 0:00 to 23:59.
    case time(hour: Int, minute: Int)
    /// As a clock with twelve hours shows it, and nothing says which half of the day: whichever comes next.
    case clock(hour: Int, minute: Int)
}

/// What time was asked for in, besides days.
enum InstantTimeUnit: Equatable { case minutes, hours, weeks, months }

/// Days that go by a name.
enum InstantHoliday: String, Equatable, CaseIterable {
    case christmas, christmasEve, newYear, newYearsEve, boxingDay, halloween, valentines, stPatrick, easter, goodFriday, mothersDay, fathersDay
    case thanksgiving, blackFriday, canadaDay, independenceDay, bastilleDay, quebecDay, remembranceDay, laborDay, victoriaDay, memorialDay
    case groundhogDay, aprilFools, epiphany, spring, summer, fall, winter

    func name(_ language: InstantLanguage, region: String) -> String {
        let isFrench = language == .french
        switch self {
        case .christmas: return isFrench ? "Noël" : "Christmas"
        case .christmasEve: return isFrench ? "La veille de Noël" : "Christmas Eve"
        case .newYear: return isFrench ? "Le jour de l’An" : "New Year’s Day"
        case .newYearsEve: return isFrench ? "La veille du jour de l’An" : "New Year’s Eve"
        case .boxingDay: return isFrench ? "Le lendemain de Noël" : "Boxing Day"
        case .halloween: return isFrench ? "L’Halloween" : "Halloween"
        case .valentines: return isFrench ? "La Saint-Valentin" : "Valentine’s Day"
        case .stPatrick: return isFrench ? "La Saint-Patrick" : "St. Patrick’s Day"
        case .easter: return isFrench ? "Pâques" : "Easter"
        case .goodFriday: return isFrench ? "Le Vendredi saint" : "Good Friday"
        case .mothersDay: return isFrench ? "La fête des Mères" : "Mother’s Day"
        case .fathersDay: return isFrench ? "La fête des Pères" : "Father’s Day"
        case .thanksgiving: return isFrench ? "L’Action de grâce" : "Thanksgiving"
        case .blackFriday: return isFrench ? "Le Vendredi fou" : "Black Friday"
        case .canadaDay: return isFrench ? "La fête du Canada" : "Canada Day"
        case .independenceDay: return isFrench ? "Le 4 juillet" : "The Fourth of July"
        case .bastilleDay: return isFrench ? "Le 14 juillet" : "Bastille Day"
        case .quebecDay: return isFrench ? "La Saint-Jean" : "Saint-Jean-Baptiste Day"
        case .remembranceDay: return isFrench ? (region == "FR" ? "L’Armistice" : "Le jour du Souvenir") : (region == "US" ? "Veterans Day" : "Remembrance Day")
        case .laborDay: return isFrench ? "La fête du Travail" : (region == "US" ? "Labor Day" : "Labour Day")
        case .victoriaDay: return isFrench ? "La fête de la Reine" : "Victoria Day"
        case .memorialDay: return isFrench ? "Le Memorial Day" : "Memorial Day"
        case .groundhogDay: return isFrench ? "Le jour de la Marmotte" : "Groundhog Day"
        case .aprilFools: return isFrench ? "Le poisson d’avril" : "April Fools’ Day"
        case .epiphany: return isFrench ? "L’Épiphanie" : "Epiphany"
        case .spring: return isFrench ? "Le printemps" : "Spring"
        case .summer: return isFrench ? "L’été" : "Summer"
        case .fall: return isFrench ? "L’automne" : "Fall"
        case .winter: return isFrench ? "L’hiver" : "Winter"
        }
    }

    /// It starts then, give or take a day, rather than being a day itself.
    var isSeason: Bool { [.spring, .summer, .fall, .winter].contains(self) }

    /// Its month and day in a year. Some are on another day from one country to the next.
    func date(in year: Int, region: String, calendar: Calendar) -> (month: Int, day: Int)? {
        /// The `count`th such weekday of a month; the last one for -1.
        func nth(_ count: Int, _ weekday: Int, of month: Int) -> (Int, Int)? {
            guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
            let offset = (weekday - calendar.component(.weekday, from: first) + 7) % 7
            if count > 0 { return (month, 1 + offset + (count - 1) * 7) }
            let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
            var day = 1 + offset
            while day + 7 <= days { day += 7 }
            return (month, day)
        }
        func easter(_ days: Int) -> (Int, Int)? {
            let (month, day) = Self.easterSunday(year)
            guard let sunday = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  let date = calendar.date(byAdding: .day, value: days, to: sunday) else { return nil }
            return (calendar.component(.month, from: date), calendar.component(.day, from: date))
        }
        switch self {
        case .christmas: return (12, 25)
        case .christmasEve: return (12, 24)
        case .newYear: return (1, 1)
        case .newYearsEve: return (12, 31)
        case .boxingDay: return (12, 26)
        case .halloween: return (10, 31)
        case .valentines: return (2, 14)
        case .stPatrick: return (3, 17)
        case .easter: return easter(0)
        case .goodFriday: return easter(-2)
        // The second Sunday of May; in France the last one, or the first of June when that is Pentecost.
        case .mothersDay:
            if region == "GB" || region == "IE" { return easter(-21) }
            guard region == "FR" else { return nth(2, 1, of: 5) }
            guard let last = nth(-1, 1, of: 5), let pentecost = easter(49) else { return nil }
            return last == pentecost ? nth(1, 1, of: 6) : last
        case .fathersDay: return nth(3, 1, of: 6)
        case .thanksgiving: return region == "CA" ? nth(2, 2, of: 10) : nth(4, 5, of: 11)
        case .blackFriday: return nth(4, 5, of: 11).map { ($0.0, $0.1 + 1) }
        case .canadaDay: return (7, 1)
        case .independenceDay: return (7, 4)
        case .bastilleDay: return (7, 14)
        case .quebecDay: return (6, 24)
        case .remembranceDay: return (11, 11)
        case .laborDay: return ["US", "CA"].contains(region) ? nth(1, 2, of: 9) : (5, 1)
        // The last Monday before May 25.
        case .victoriaDay:
            guard let date = calendar.date(from: DateComponents(year: year, month: 5, day: 24)) else { return nil }
            return (5, 24 - (calendar.component(.weekday, from: date) + 5) % 7)
        case .memorialDay: return nth(-1, 2, of: 5)
        case .groundhogDay: return (2, 2)
        case .aprilFools: return (4, 1)
        case .epiphany: return (1, 6)
        // As calendars print them, give or take a day.
        case .spring: return (3, 20)
        case .summer: return (6, 21)
        case .fall: return (9, 22)
        case .winter: return (12, 21)
        }
    }

    /// The month and day of Easter, by the anonymous Gregorian computus.
    static func easterSunday(_ year: Int) -> (month: Int, day: Int) {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let sum = h + l - 7 * m + 114
        return (sum / 31, sum % 31 + 1)
    }

    /// What people call them, compared as app names are.
    static func named(_ name: String) -> InstantHoliday? { byName[name] }

    private static let byName: [String: InstantHoliday] = {
        let names: [(InstantHoliday, String)] = [
            (.christmas, "christmas|christmas day|xmas|x mas|noel|jour de noel"),
            (.christmasEve, "christmas eve|veille de noel|reveillon de noel"),
            (.newYear, "new year|new years|new year s|new years day|new year s day|the new year|nouvel an|jour de l an|nouvelle annee"),
            (.newYearsEve, "new years eve|new year s eve|saint sylvestre|reveillon du jour de l an|veille du jour de l an"),
            (.boxingDay, "boxing day|lendemain de noel"),
            (.halloween, "halloween"), (.valentines, "valentines|valentines day|valentine s day|valentine day|saint valentin|st valentin"),
            (.stPatrick, "st patricks day|st patrick s day|saint patricks day|saint patrick s day|st paddys day|saint patrick|st patrick"),
            (.easter, "easter|easter sunday|paques|dimanche de paques"), (.goodFriday, "good friday|vendredi saint"),
            (.mothersDay, "mothers day|mother s day|fete des meres"), (.fathersDay, "fathers day|father s day|fete des peres"),
            (.thanksgiving, "thanksgiving|thanksgiving day|action de grace|action de graces"), (.blackFriday, "black friday|vendredi fou"),
            (.canadaDay, "canada day|fete du canada"), (.independenceDay, "independence day|fourth of july|4th of july"),
            (.bastilleDay, "bastille day|fete nationale francaise"),
            (.quebecDay, "saint jean|st jean|saint jean baptiste|st jean baptiste|fete nationale du quebec"),
            (.remembranceDay, "remembrance day|veterans day|veteran s day|jour du souvenir|armistice"),
            (.laborDay, "labor day|labour day|fete du travail"),
            (.victoriaDay, "victoria day|fete de la reine|fete des patriotes|journee nationale des patriotes"),
            (.memorialDay, "memorial day"),
            (.groundhogDay, "groundhog day|jour de la marmotte"),
            (.aprilFools, "april fools|april fools day|april fool s day|poisson d avril|premier avril"),
            (.epiphany, "epiphany|epiphanie|fete des rois|rois"), (.spring, "spring|printemps|first day of spring"),
            (.summer, "summer|ete|first day of summer"),
            (.fall, "fall|autumn|automne|first day of fall"), (.winter, "winter|hiver|first day of winter"),
        ]
        var table: [String: InstantHoliday] = [:]
        for (holiday, all) in names { for name in all.split(separator: "|") { table[InstantNames.squashed(String(name))] = holiday } }
        return table
    }()
}

/// How the Mac's battery stands.
struct InstantBattery: Equatable {
    var percent: Int
    var isCharging: Bool
    var isPluggedIn: Bool
    /// Until it is empty, or full while it charges; nil while macOS is still working that out.
    var minutesLeft: Int?
}

/// What answers are worked out from.
struct InstantFacts {
    var now = Date()
    var timeZone = TimeZone.current
    /// How the Mac writes dates and numbers in the language of the answer.
    var locale = Locale.current
    var region = "US"
    var language = InstantLanguage.english
    /// Nil on a Mac without one.
    var battery: InstantBattery?
    /// Bytes free, and in all.
    var space: (free: Int64, total: Int64)?
    /// A number from the first to the second.
    var random: (Int, Int) -> Int = { Int.random(in: $0...$1) }

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }

    var numbers: InstantNumberFormat { InstantNumberFormat(locale: locale, language: language) }
}

enum InstantAnswers {
    /// The answer, in a sentence; nil when there is none, as for February 30.
    static func text(for question: InstantQuestion, _ facts: InstantFacts) -> String? {
        let isFrench = facts.language == .french
        switch question {
        case .time(let city): return time(in: city, facts)
        case .date(let days):
            guard let date = facts.calendar.date(byAdding: .day, value: days, to: facts.now) else { return nil }
            let written = fullDate(date, facts)
            switch (days, isFrench) {
            case (0, false): return "It’s \(written)."
            case (0, true): return "On est le \(written)."
            case (1, false): return "Tomorrow is \(written)."
            case (1, true): return "Demain, on sera le \(written)."
            case (-1, false): return "Yesterday was \(written)."
            case (-1, true): return "Hier, on était le \(written)."
            default: return isFrench ? "Ce sera le \(written)." : "That’s \(written)."
            }
        case .weekday(let day): return weekday(of: day, facts)
        case .was(let day): return was(day, facts)
        case .when(let day): return when(day, facts)
        case .until(let moment, let unit): return until(moment, in: unit, facts)
        case .since(let day): return since(day, facts)
        case .battery: return battery(facts)
        case .charging: return charging(facts)
        case .freeSpace: return freeSpace(facts)
        case .sum(let sum): return capitalized(sum.text(facts.numbers)) + "."
        case .workedOut(let text): return text
        case .conversion(let conversion): return conversion.text(facts.numbers)
        case .coin:
            let isHeads = facts.random(0, 1) == 0
            return isFrench ? (isHeads ? "Pile." : "Face.") : (isHeads ? "Heads." : "Tails.")
        case .dice(let count, let sides):
            let rolls = (0..<min(max(count, 1), 10)).map { _ in facts.random(1, max(sides, 2)) }
            guard rolls.count > 1 else {
                let roll = rolls[0]
                if isFrench { return "Le dé donne \(roll)." }
                return "You rolled \([8, 11, 18].contains(roll) || (80...89).contains(roll) ? "an" : "a") \(roll)."
            }
            let listed = list(rolls.map(String.init), isFrench: isFrench), sum = rolls.reduce(0, +)
            return isFrench ? "Les dés donnent \(listed), soit \(sum) en tout." : "You rolled \(listed): \(sum) in all."
        case .number(let low, let high):
            let picked = facts.numbers.string(Decimal(facts.random(low, high)))
            return isFrench ? "Je choisis \(picked)." : "I pick \(picked)."
        }
    }

    private static func list(_ parts: [String], isFrench: Bool) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + (isFrench ? " et " : " and ") + last
    }

    /// Some languages end the time with a period of its own: “4:32 p.m.”
    private static func ended(_ sentence: String) -> String { sentence.hasSuffix(".") ? sentence : sentence + "." }

    private static func formatter(_ facts: InstantFacts) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = facts.locale
        formatter.timeZone = facts.timeZone
        return formatter
    }

    static func shortTime(_ date: Date, _ facts: InstantFacts, timeZone: TimeZone? = nil) -> String {
        let formatter = formatter(facts)
        if let timeZone { formatter.timeZone = timeZone }
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func fullDate(_ date: Date, _ facts: InstantFacts) -> String {
        let formatter = formatter(facts)
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return tidied(formatter.string(from: date), facts)
    }

    /// In French, the first of a month is “1er janvier”, where macOS writes “1 janvier”.
    private static func tidied(_ date: String, _ facts: InstantFacts) -> String {
        guard facts.language == .french else { return date }
        return date.replacingOccurrences(of: "(?<![0-9])1 (?=\\p{L})", with: "1er ", options: .regularExpression)
    }

    private static func written(_ date: Date, _ template: String, _ facts: InstantFacts) -> String {
        let formatter = formatter(facts)
        formatter.setLocalizedDateFormatFromTemplate(template)
        return tidied(formatter.string(from: date), facts)
    }

    // MARK: Time

    private static func time(in city: InstantCity?, _ facts: InstantFacts) -> String? {
        let isFrench = facts.language == .french
        guard let city else {
            let time = shortTime(facts.now, facts)
            return ended(isFrench ? "Il est \(time)" : "It’s \(time)")
        }
        guard let zone = TimeZone(identifier: city.timeZone) else { return nil }
        let time = shortTime(facts.now, facts, timeZone: zone)
        var there = facts.calendar
        there.timeZone = zone
        var day = ""
        // On the other side of the world it may be tomorrow already.
        let here = facts.calendar.dateComponents([.year, .month, .day], from: facts.now)
        if here != there.dateComponents([.year, .month, .day], from: facts.now) {
            let formatter = formatter(facts)
            formatter.timeZone = zone
            formatter.setLocalizedDateFormatFromTemplate("EEEE")
            day = isFrench ? " \(formatter.string(from: facts.now))" : " on \(formatter.string(from: facts.now))"
        }
        if isFrench {
            if city.inFrench.hasPrefix("heure") { return ended("Il est \(time)\(day), \(city.inFrench)") }
            if city.inFrench.hasPrefix("temps") { return ended("Il est \(time)\(day) en temps universel") }
            return ended("Il est \(time)\(day) \(city.inFrench)")
        }
        let isZone = city.name.hasSuffix(" time") || city.name == "UTC"
        return ended(isZone ? "It’s \(time)\(day), \(city.name)" : "It’s \(time)\(day) in \(city.name)")
    }

    // MARK: Days

    /// The day meant, at its start: the next one, today included.
    static func date(of day: InstantDay, _ facts: InstantFacts) -> Date? {
        let calendar = facts.calendar, today = calendar.startOfDay(for: facts.now)
        let year = calendar.component(.year, from: today)
        func exactly(_ month: Int, _ day: Int, _ year: Int) -> Date? {
            let parts = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: parts), calendar.component(.month, from: date) == month,
                  calendar.component(.day, from: date) == day else { return nil }    // not a day there is, such as February 30
            return calendar.startOfDay(for: date)
        }
        switch day {
        case .date(let month, let day, let wanted):
            if let wanted { return exactly(month, day, wanted) }
            // February 29 may be years away.
            for ahead in 0...8 { if let date = exactly(month, day, year + ahead), date >= today { return date } }
            return nil
        case .holiday(let holiday):
            for ahead in 0...1 {
                if let (month, day) = holiday.date(in: year + ahead, region: facts.region, calendar: calendar),
                   let date = exactly(month, day, year + ahead), date >= today { return date }
            }
            return nil
        case .weekday(let weekday):
            // “Until Friday”, said on a Friday, is the next one.
            var ahead = (weekday - calendar.component(.weekday, from: today) + 7) % 7
            if ahead == 0 { ahead = 7 }
            return calendar.date(byAdding: .day, value: ahead, to: today)
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: today)
        case .weekend:
            let ahead = (7 - calendar.component(.weekday, from: today) + 7) % 7
            return calendar.date(byAdding: .day, value: ahead, to: today)
        case .endOfMonth:
            guard let days = calendar.range(of: .day, in: .month, for: today)?.count else { return nil }
            return exactly(calendar.component(.month, from: today), days, year)
        case .endOfYear: return exactly(12, 31, year)
        }
    }

    /// The last such day, at its start: today, or before. Nil for one that is only ever ahead, such as tomorrow.
    static func lastDate(of day: InstantDay, _ facts: InstantFacts) -> Date? {
        let calendar = facts.calendar, today = calendar.startOfDay(for: facts.now), year = calendar.component(.year, from: today)
        /// The latest of a day that comes once a year. February 29 may be years back.
        func latest(_ parts: (Int) -> (month: Int, day: Int)?) -> Date? {
            for back in 0...8 {
                guard let (month, day) = parts(year - back) else { continue }
                if let date = date(of: .date(month: month, day: day, year: year - back), facts), date <= today { return date }
            }
            return nil
        }
        switch day {
        case .date(_, _, _?): return date(of: day, facts).flatMap { $0 <= today ? $0 : nil }
        case .date(let month, let day, nil): return latest { _ in (month, day) }
        case .holiday(let holiday): return latest { holiday.date(in: $0, region: facts.region, calendar: calendar) }
        case .weekday(let weekday):
            // “Since Friday”, said on a Friday, is the one before.
            let back = (calendar.component(.weekday, from: today) - weekday + 7) % 7
            return calendar.date(byAdding: .day, value: back == 0 ? -7 : -back, to: today)
        // Its last day, as it is over then.
        case .weekend: return calendar.date(byAdding: .day, value: 1 - calendar.component(.weekday, from: today), to: today)
        case .endOfMonth: return calendar.date(byAdding: .day, value: -calendar.component(.day, from: today), to: today)
        case .endOfYear: return latest { _ in (12, 31) }
        case .tomorrow: return nil
        }
    }

    /// What a day is called at the start of a sentence: “Christmas”, “December 25”, “Friday”. `isPast`: the last one is meant.
    private static func name(of day: InstantDay, on date: Date, isPast: Bool = false, _ facts: InstantFacts) -> String {
        let isFrench = facts.language == .french
        let isThisYear = facts.calendar.component(.year, from: date) == facts.calendar.component(.year, from: facts.now)
        switch day {
        case .date:
            let written = written(date, isThisYear ? "MMMMd" : "yMMMMd", facts)
            return isFrench ? "Le \(written)" : written
        case .holiday(let holiday): return holiday.name(facts.language, region: facts.region)
        case .weekday: return isFrench ? capitalized(written(date, "EEEE", facts)) : written(date, "EEEE", facts)
        case .tomorrow: return isFrench ? "Demain" : "Tomorrow"
        case .weekend: return isFrench ? (facts.region == "CA" ? "La fin de semaine" : "Le week-end") : "The weekend"
        case .endOfMonth:
            return isPast ? (isFrench ? "La fin du mois dernier" : "The end of last month") : isFrench ? "La fin du mois" : "The end of the month"
        case .endOfYear:
            return isPast ? (isFrench ? "La fin de l’année dernière" : "The end of last year") : isFrench ? "La fin de l’année" : "The end of the year"
        }
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static func weekday(of day: InstantDay, _ facts: InstantFacts) -> String? {
        guard let date = date(of: day, facts) else { return nil }
        let calendar = facts.calendar, isFrench = facts.language == .french
        let weekday = written(date, "EEEE", facts), today = calendar.startOfDay(for: facts.now)
        if case .holiday = day { return when(day, facts) }
        let written = written(date, "yMMMMd", facts)
        if isFrench { return "Le \(written) \(date < today ? "était" : "est") un \(weekday)." }
        return "\(written) \(date < today ? "was" : date == today ? "is today," : "is") a \(weekday)."
    }

    /// “Halloween was on Saturday, October 31, 2026, 51 days ago.”
    private static func was(_ day: InstantDay, _ facts: InstantFacts) -> String? {
        // With its year, it may as well be ahead.
        if case .date(_, _, _?) = day { return weekday(of: day, facts) }
        guard let date = lastDate(of: day, facts), let count = days(until: date, facts) else { return nil }
        if count == 0 { return weekday(of: day, facts) }
        let isFrench = facts.language == .french, weekday = written(date, "EEEE", facts), written = written(date, "yMMMMd", facts)
        let ago = (isFrench ? "il y a " : "") + days(-count, facts) + (isFrench ? "" : " ago")
        switch day {
        case .date: return isFrench ? "Le \(written) était un \(weekday)." : "\(written) was a \(weekday)."
        case .holiday(let holiday) where !holiday.isSeason:
            let name = holiday.name(facts.language, region: facts.region)
            return isFrench ? "\(name) tombait le \(weekday) \(written), \(ago)." : "\(name) was on \(weekday), \(written), \(ago)."
        case .weekday: return isFrench ? "\(capitalized(weekday)), c’était le \(written), \(ago)." : "\(weekday) was \(written), \(ago)."
        default: return nil
        }
    }

    /// “Easter is on Sunday, March 28, 2027, in 97 days.”
    private static func when(_ day: InstantDay, _ facts: InstantFacts) -> String? {
        guard let date = date(of: day, facts), let count = days(until: date, facts) else { return nil }
        let isFrench = facts.language == .french, name = name(of: day, on: date, facts)
        let weekday = written(date, "EEEE", facts), written = written(date, "yMMMMd", facts)
        let far = count == 0 ? (isFrench ? "aujourd’hui" : "today") : count == 1 ? (isFrench ? "demain" : "tomorrow")
            : (isFrench ? "dans " : "in ") + days(count, facts)
        switch day {
        case .date: return isFrench ? "\(name) tombe un \(weekday), \(far)." : "\(name) is a \(weekday), \(far)."
        case .holiday(let holiday) where holiday.isSeason:
            return isFrench ? "\(name) commence vers le \(written), \(far)." : "\(name) starts around \(written), \(far)."
        case .holiday: return isFrench ? "\(name) tombe le \(weekday) \(written), \(far)." : "\(name) is on \(weekday), \(written), \(far)."
        case .weekday: return isFrench ? "\(name), c’est le \(written), \(far)." : "\(name) is \(written), \(far)."
        case .tomorrow: return text(for: .date(daysFromNow: 1), facts)
        case .weekend: return isFrench ? "\(name) commence le \(weekday) \(written), \(far)." : "\(name) starts on \(weekday), \(written), \(far)."
        case .endOfMonth, .endOfYear:
            return isFrench ? "\(name), c’est le \(weekday) \(written), \(far)." : "\(name) is \(weekday), \(written), \(far)."
        }
    }

    // MARK: How long

    private static func days(until date: Date, _ facts: InstantFacts) -> Int? {
        facts.calendar.dateComponents([.day], from: facts.calendar.startOfDay(for: facts.now), to: date).day
    }

    /// “4 days”, “1 week and 3 days” and the like, for a number of days.
    private static func days(_ count: Int, _ facts: InstantFacts) -> String {
        let isFrench = facts.language == .french, number = facts.numbers.string(Decimal(count))
        return isFrench ? "\(number) \(count < 2 ? "jour" : "jours")" : "\(number) \(count == 1 ? "day" : "days")"
    }

    private static func weeks(_ count: Int, _ facts: InstantFacts) -> String {
        let isFrench = facts.language == .french, whole = count / 7, rest = count % 7
        let weeks = isFrench ? "\(whole) \(whole < 2 ? "semaine" : "semaines")" : "\(whole) \(whole == 1 ? "week" : "weeks")"
        return rest == 0 ? weeks : weeks + (isFrench ? " et " : " and ") + days(rest, facts)
    }

    static func length(minutes: Int, _ facts: InstantFacts) -> String {
        let isFrench = facts.language == .french, hours = minutes / 60, rest = minutes % 60
        let hoursText = isFrench ? "\(hours) \(hours < 2 ? "heure" : "heures")" : "\(hours) \(hours == 1 ? "hour" : "hours")"
        let minutesText = isFrench ? "\(rest) \(rest < 2 ? "minute" : "minutes")" : "\(rest) \(rest == 1 ? "minute" : "minutes")"
        if hours == 0 { return minutesText }
        return rest == 0 ? hoursText : hoursText + (isFrench ? " et " : " and ") + minutesText
    }

    private static func until(_ moment: InstantMoment, in unit: InstantTimeUnit?, _ facts: InstantFacts) -> String? {
        let calendar = facts.calendar, isFrench = facts.language == .french
        /// The next time a clock shows this, from 0:00 to 23:59.
        func next(_ hour: Int, _ minute: Int) -> Date? {
            guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
            return calendar.nextDate(after: facts.now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
        }
        switch moment {
        case .clock(let hour, let minute):
            guard (1...12).contains(hour) else { return nil }
            let morning = hour % 12, evening = morning + 12
            guard let one = next(morning, minute), let other = next(evening, minute) else { return nil }
            return until(.time(hour: one < other ? morning : evening, minute: minute), in: unit, facts)
        case .time(let hour, let minute):
            guard let date = next(hour, minute) else { return nil }
            let minutes = Int((date.timeIntervalSince(facts.now) / 60).rounded(.up))
            var time = shortTime(date, facts)
            var isTomorrow = !calendar.isDate(date, inSameDayAs: facts.now)
            if (hour, minute) == (12, 0) { time = isFrench ? "midi" : "Noon" }
            if (hour, minute) == (0, 0) { (time, isTomorrow) = (isFrench ? "minuit" : "Midnight", false) }
            var left = length(minutes: minutes, facts)
            if unit == .minutes, minutes >= 60 { left = "\(amount(minutes, .minutes, facts)) (\(left))" }
            if isFrench { return "Il reste \(left) avant \(time)\(isTomorrow ? " demain" : "")." }
            return "\(time)\(isTomorrow ? " tomorrow" : "") is in \(left)."
        case .day(let day):
            guard let date = date(of: day, facts), let count = days(until: date, facts) else { return nil }
            let name = name(of: day, on: date, facts)
            if count < 0 { return since(day, facts) }
            if count == 0, day == .weekend { return isFrench ? "\(name), c’est déjà commencé !" : "It’s the weekend already!" }
            if count == 0 { return isFrench ? "\(name), c’est aujourd’hui !" : "\(name) is today!" }
            var isSeason = false
            if case .holiday(let holiday) = day { isSeason = holiday.isSeason }
            // The day begins at midnight.
            if unit == .hours || unit == .minutes, day != .tomorrow {
                let seconds = date.timeIntervalSince(facts.now)
                let left = unit == .hours ? amount(Int((seconds / 3600).rounded()), .hours, facts) : amount(Int((seconds / 60).rounded()), .minutes, facts)
                if isFrench { return isSeason ? "\(name) commence dans environ \(left)." : "\(name), c’est dans environ \(left)." }
                return "\(name) \(isSeason ? "starts" : "is") in about \(left)."
            }
            if day == .tomorrow || count == 1 {
                let hours = Int((date.timeIntervalSince(facts.now) / 3600).rounded())
                if day == .tomorrow {
                    let hours = max(hours, 1)
                    return isFrench ? "Demain commence dans environ \(hours) h." : "Tomorrow starts in about \(length(minutes: hours * 60, facts))."
                }
                return isFrench ? "\(name), c’est demain." : "\(name) is tomorrow."
            }
            let weekday = written(date, "EEEE", facts)
            var left = days(count, facts)
            // Weeks say more than 192 days.
            if count >= 21 || (unit == .weeks && count >= 7) { left += " (\(weeks(count, facts)))" }
            if unit == .months, let months = months(until: date, facts) { left = "\(months) (\(days(count, facts)))" }
            if isSeason { return isFrench ? "\(name) commence dans \(left)." : "\(name) starts in \(left)." }
            // The day of the week is no news then.
            switch day {
            case .weekday, .weekend: return isFrench ? "\(name), c’est dans \(left)." : "\(name) is in \(left)."
            default: break
            }
            return isFrench ? "\(name), c’est dans \(left), un \(weekday)." : "\(name) is in \(left), on a \(weekday)."
        }
    }

    /// “79 hours”, “4,768 minutes”.
    private static func amount(_ count: Int, _ unit: InstantTimeUnit, _ facts: InstantFacts) -> String {
        let isFrench = facts.language == .french, isOne = isFrench ? count < 2 : count == 1
        let name = unit == .hours ? (isFrench ? "heure" : "hour") : "minute"
        return "\(facts.numbers.string(Decimal(count))) \(name)\(isOne ? "" : "s")"
    }

    /// “10 months and 3 days”; nil for less than a month.
    private static func months(until date: Date, _ facts: InstantFacts) -> String? {
        let calendar = facts.calendar, isFrench = facts.language == .french
        let parts = calendar.dateComponents([.month, .day], from: calendar.startOfDay(for: facts.now), to: date)
        guard let months = parts.month, let rest = parts.day, months > 0 else { return nil }
        let written = isFrench ? "\(months) mois" : "\(months) \(months == 1 ? "month" : "months")"
        return rest == 0 ? written : written + (isFrench ? " et " : " and ") + days(rest, facts)
    }

    private static func since(_ day: InstantDay, _ facts: InstantFacts) -> String? {
        let isFrench = facts.language == .french
        // On a Saturday or a Sunday, it isn't over.
        if day == .weekend, [1, 7].contains(facts.calendar.component(.weekday, from: facts.now)) {
            return isFrench ? "\(name(of: day, on: facts.now, facts)), c’est maintenant !" : "It’s the weekend now!"
        }
        guard let date = lastDate(of: day, facts), let left = days(until: date, facts), left <= 0 else { return nil }
        let name = name(of: day, on: date, isPast: true, facts), count = -left
        if count == 0 { return isFrench ? "\(name), c’est aujourd’hui !" : "\(name) is today!" }
        let ago = days(count, facts) + (count >= 21 ? " (\(weeks(count, facts)))" : "")
        // It is over since its last day, rather than since a day of its own.
        if day == .weekend { return isFrench ? "\(name) s’est \(facts.region == "CA" ? "terminée" : "terminé") il y a \(ago)." : "\(name) ended \(ago) ago." }
        return isFrench ? "\(name), c’était il y a \(ago)." : "\(name) was \(ago) ago."
    }

    // MARK: The Mac

    private static func battery(_ facts: InstantFacts) -> String? {
        let isFrench = facts.language == .french
        guard let battery = facts.battery else {
            return isFrench ? "Ce Mac n’a pas de batterie." : "This Mac has no battery."
        }
        let percent = facts.numbers.percent(Decimal(battery.percent))
        let time = battery.minutesLeft.map { length(minutes: $0, facts) }
        if battery.isCharging {
            let full = time.map { isFrench ? ", pleine dans environ \($0)" : ", full in about \($0)" } ?? ""
            return isFrench ? "La batterie est à \(percent) et se recharge\(full)." : "Your battery is at \(percent) and charging\(full)."
        }
        if battery.isPluggedIn {
            return isFrench ? "La batterie est à \(percent), et le Mac est branché." : "Your battery is at \(percent), and your Mac is plugged in."
        }
        let left = time.map { isFrench ? ", soit environ \($0)" : ", with about \($0) left" } ?? ""
        return isFrench ? "La batterie est à \(percent)\(left)." : "Your battery is at \(percent)\(left)."
    }

    private static func charging(_ facts: InstantFacts) -> String? {
        let isFrench = facts.language == .french
        guard let battery = facts.battery else { return self.battery(facts) }
        let percent = facts.numbers.percent(Decimal(battery.percent))
        if battery.isCharging {
            let start = isFrench ? ", pleine dans environ " : ", full in about "
            let full = battery.minutesLeft.map { start + length(minutes: $0, facts) } ?? ""
            return isFrench ? "Oui, la batterie se recharge\u{00A0}: \(percent)\(full)." : "Yes, it’s charging: \(percent)\(full)."
        }
        if battery.isPluggedIn {
            return isFrench ? "Le Mac est branché, mais la batterie ne se recharge pas en ce moment (\(percent))."
                : "It’s plugged in, but not charging right now (\(percent))."
        }
        return isFrench ? "Non, le Mac est sur batterie (\(percent))." : "No, it’s running on its battery (\(percent))."
    }

    private static func freeSpace(_ facts: InstantFacts) -> String? {
        guard let (free, total) = facts.space, total > 0 else { return nil }
        /// As macOS counts: a gigabyte is a billion bytes.
        func size(_ bytes: Int64) -> String {
            let isFrench = facts.language == .french
            let units = isFrench ? ["Mo", "Go", "To"] : ["MB", "GB", "TB"]
            var value = Double(bytes) / 1e6, unit = 0
            while value >= 1000, unit < 2 { (value, unit) = (value / 1000, unit + 1) }
            let digits = value >= 100 ? 0 : value >= 10 ? 1 : 2
            let number = facts.numbers.string(Decimal(string: String(format: "%.\(digits)f", value), locale: Locale(identifier: "en_US_POSIX")) ?? 0)
            return "\(number)\u{00A0}\(units[unit])"
        }
        return facts.language == .french ? "Il reste \(size(free)) libres sur \(size(total))." : "You have \(size(free)) free of \(size(total))."
    }
}
