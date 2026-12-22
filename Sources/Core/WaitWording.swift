import Foundation

/// What is in the way of watching something for now. Once it is gone, watching goes on.
enum WatchTrouble: Equatable {
    case minimized
    case appHidden
    case displayGone
    /// macOS gives no picture of it.
    case noPicture
    /// Its window went off the screen while the user stayed where they were: it is closed, though its app keeps it, or a
    /// tab behind another one.
    case notShowing
    /// Its window shows another tab, page or conversation than the one this is about, as Claude has seen.
    case showsSomethingElse
}

/// Why something is no longer watched for, although it hasn't happened.
enum WatchEnd: Equatable {
    case timeUp
    case tooManyChecks
    case windowClosed
    case appQuit
    /// The user has put the app off limits meanwhile.
    case offLimits
    /// Its time ran out while it couldn't be looked at, such as with its window minimized, or Claude out of reach.
    case outOfSight
    /// The same, with Wingsuit closed.
    case wingsuitClosed
}

/// Why Claude can't be asked about anything for now. All that is watched for waits, and goes on afterwards.
enum WaitHold: Equatable {
    /// Signed out of Claude, or with an account that may not use it.
    case signedOut
    case usageLimit
    /// No connection, or Claude is overloaded, or something else that passes.
    case unreachable
    /// Screen Recording was turned off for Wingsuit, or another part of the setup is missing.
    case notSetUp
}

/// What the user is told about something waited for.
enum WaitNews: Equatable {
    /// It has happened, or its time has come. `late`: Wingsuit wasn't there for that moment, as the Mac was asleep or
    /// Wingsuit closed. `goesOn`: Claude goes on with what comes next; not when that is long overdue.
    case happened(Wait, late: WaitLateness?, goesOn: Bool)
    /// It can't happen without the user, by the look of it: an error, a question.
    case needsUser(Wait)
    case cannotSee(Wait, WatchTrouble)
    case ended(Wait, WatchEnd)
    /// `names`: everything that waits because of it.
    case onHold(WaitHold, names: [String])
    /// What comes next starts in a moment. Said when it has been a while since the user heard that it would.
    case goesOnNow(Wait)
    /// What was to come next is left to the user.
    case didNotGoOn(Wait, NotGoneOn)
}

/// Why Claude didn't go on with what was to come next.
enum NotGoneOn: Equatable {
    /// It couldn't start for a while, as with the Mac locked or a step on the screen.
    case tooLate
    /// The user's hands never rested long enough for Claude to take the Mac over.
    case handsBusy
    /// It was turned away as it was to start, such as with something missing in the setup.
    case turnedAway
    /// The user said “never mind”.
    case calledOff
}

enum WaitLateness: Equatable {
    case macAsleep
    case wingsuitClosed
}

/// How the user is told: a line in the chat with a smaller one under it, and a notification.
struct WaitTelling: Equatable {
    var line: String
    var detail: String
    /// SF Symbol name.
    var symbol: String
    var title: String
    var body: String
    /// What Claude didn't go on with by itself. The line in the chat has a button that starts it.
    var offer: String?
    /// False for what the chat shows by itself in a moment: then there is only the notification.
    var isInChat = true
}

/// Times and lengths of time, in words for the user.
struct WaitClock {
    var calendar = Calendar.current
    var locale = Locale.current

    /// “4:52 PM”, or “16:52”, as the user's Mac writes it.
    func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// The same, with the day in front unless it is today: “tomorrow at 9:00 AM”, “Thursday at 9:00 AM”.
    func dayAndTime(_ date: Date, now: Date) -> String {
        guard let day = day(date, now: now) else { return time(date) }
        return "\(day) at \(time(date))"
    }

    /// When something happens, or happened: “at 4:52 PM”, “tomorrow at 9:00 AM”.
    func moment(_ date: Date, now: Date) -> String {
        [day(date, now: now), "at \(time(date))"].compactMap { $0 }.joined(separator: " ")
    }

    /// “tomorrow”, “yesterday” or the weekday; nil for today.
    private func day(_ date: Date, now: Date) -> String? {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return nil
        case 1: return "tomorrow"
        case -1: return "yesterday"
        default: return weekday(date, "EEEE")
        }
    }

    /// The same, as short as a chip needs it: “Thu 9:00 AM”.
    func shortDayAndTime(_ date: Date, now: Date) -> String {
        calendar.isDate(date, inSameDayAs: now) ? time(date) : "\(weekday(date, "EEE")) \(time(date))"
    }

    private func weekday(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        // The app speaks English, whatever the Mac's own language.
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = template
        return formatter.string(from: date)
    }

    /// “45 seconds”, “20 minutes”, “1 hour 30 minutes”, “2 days”.
    static func length(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0).rounded())
        func count(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
        if total < 60 { return count(total, "second") }
        let parts = [(total / 86_400, "day"), (total % 86_400 / 3600, "hour"), (total % 3600 / 60, "minute"), (total % 60, "second")]
            .filter { $0.0 > 0 }
        // Two units say enough: “1 hour 30 minutes”.
        return parts.prefix(2).map { count($0.0, $0.1) }.joined(separator: " ")
    }

    /// What is left of a timer: “4:32”, or “1 h 5 min” from an hour on.
    static func left(_ seconds: Double) -> String {
        // Rounded up, so it shows 0:00 only once it is over.
        let total = Int(max(seconds, 0).rounded(.up))
        if total < 3600 { return String(format: "%d:%02d", total / 60, total % 60) }
        return hoursAndMinutes(total)
    }

    /// How long something has been watched for: “12 min”.
    static func watched(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return total < 60 ? "<1 min" : total < 3600 ? "\(total / 60) min" : hoursAndMinutes(total)
    }

    private static func hoursAndMinutes(_ total: Int) -> String {
        let minutes = total % 3600 / 60
        return minutes == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(minutes) min"
    }
}

/// The words for what is waited for, as the user sees and hears them.
enum WaitWording {
    static let eye = "eye.fill"
    static let timer = "timer"
    static let bell = "bell.fill"

    static func symbol(_ wait: Wait) -> String {
        wait.watch == nil ? timer : eye
    }

    /// The name of a timer that Claude gave none.
    static func timerName(_ seconds: Double?) -> String {
        guard let seconds else { return "Reminder" }
        // “20-minute timer”, but “Timer” for one of an hour and a half.
        let words = WaitClock.length(seconds).split(separator: " ")
        guard words.count == 2 else { return "Timer" }
        return "\(words[0])-\(words[1].hasSuffix("s") ? words[1].dropLast() : words[1]) timer"
    }

    static let timerSay = "Time’s up."

    /// The time Claude gave for a reminder, the way the user's Mac writes times; as it is if it can't be read.
    static func reminderTime(_ at: String, now: Date = Date(), clock: WaitClock = WaitClock()) -> String {
        guard let due = try? WaitTime.date(at, now: now, calendar: clock.calendar) else { return ActionDescriber.preview(at, limit: 30) }
        return clock.dayAndTime(due, now: now)
    }

    /// A sentence: with a capital, and something at its end.
    static func sentence(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = text.last else { return text }
        let start = text.prefix(1).uppercased() + text.dropFirst()
        return ".!?…。！？”»)".contains(last) || !(last.isLetter || last.isNumber || last == "%") ? start : start + "."
    }

    // MARK: While it waits

    /// Beside the name, in the chat and the menu: how long is left, how long it has been watched for, or what is up.
    static func status(_ wait: Wait, trouble: WatchTrouble? = nil, hold: WaitHold? = nil, now: Date, clock: WaitClock = WaitClock()) -> String {
        if wait.happenedAt != nil { return "up next" }
        if let countdown = wait.countdown {
            let left = countdown.due.timeIntervalSince(now)
            // Further away than today, or than a few hours, the time itself says more.
            return left > 6 * 3600 ? clock.shortDayAndTime(countdown.due, now: now) : WaitClock.left(left)
        }
        if trouble != nil || hold != nil { return "paused" }
        return WaitClock.watched(now.timeIntervalSince(wait.since))
    }

    /// When `status` says something else next, for any of these: with every second while a timer is in its last hour,
    /// otherwise with the minute. Nil if it never does.
    static func nextChange(of waits: [Wait], after now: Date, calendar: Calendar = .current) -> Date? {
        let next = waits.compactMap { wait -> Date? in
            guard wait.happenedAt == nil else { return nil }
            guard let countdown = wait.countdown else {
                let minutes = (max(now.timeIntervalSince(wait.since), 0) / 60).rounded(.down)
                return wait.since.addingTimeInterval((minutes + 1) * 60)
            }
            let left = countdown.due.timeIntervalSince(now)
            // Nothing is left to change, but for the moment until it rings.
            if left <= 0 { return nil }
            // As the clock's seconds go by: several timers then change together.
            if left <= 3600 { return Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down) + 1) }
            if left <= 6 * 3600 { return countdown.due.addingTimeInterval(1 - (left.rounded(.up) / 60).rounded(.down) * 60) }
            // Then it says the time, with the day until that day has come.
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? .distantFuture
            return min(countdown.due.addingTimeInterval(-6 * 3600), tomorrow)
        }.min()
        // Just after, so that what it says then is surely the new thing.
        return next.map { max($0, now).addingTimeInterval(0.01) }
    }

    /// All there is to say about it, for its help tag and for VoiceOver.
    static func details(_ wait: Wait, trouble: WatchTrouble? = nil, hold: WaitHold? = nil, now: Date, clock: WaitClock = WaitClock()) -> String {
        var lines: [String] = []
        if let countdown = wait.countdown {
            lines.append(wait.happenedAt != nil ? "Its time has come" : "Rings \(clock.moment(countdown.due, now: now))")
        } else if let watch = wait.watch {
            if wait.happenedAt != nil {
                lines.append("It has happened")
            } else if let hold {
                lines.append("Paused: " + reason(hold))
            } else if let trouble {
                lines.append("Paused: " + reason(trouble, watch.place))
            } else {
                lines.append("Watching \(place(watch.place)) until \(clock.dayAndTime(watch.until, now: now))")
            }
        }
        lines.append("Then Wingsuit tells you: “\(wait.say)”")
        if let then = wait.then { lines.append("And Claude goes on with: “\(ActionDescriber.preview(then, limit: 160))”") }
        return lines.joined(separator: "\n")
    }

    /// “the Safari window”, “your screen”.
    static func place(_ place: WatchedPlace) -> String {
        switch place {
        case .window(let window): return "the \(window.appName) window"
        case .screen: return "your screen"
        }
    }

    private static func reason(_ trouble: WatchTrouble, _ place: WatchedPlace) -> String {
        switch trouble {
        case .minimized: return "\(self.place(place)) is minimized"
        case .appHidden:
            if case .window(let window) = place { return "\(window.appName) is hidden" }
            return "it is hidden"
        case .displayGone: return "the display it’s on isn’t connected"
        case .noPicture: return "macOS gives no picture of \(self.place(place))"
        case .notShowing: return "\(self.place(place)) isn’t showing. It may be closed, or a tab behind another one"
        case .showsSomethingElse: return "\(self.place(place)) shows something else, such as another tab or conversation"
        }
    }

    private static func reason(_ hold: WaitHold) -> String {
        switch hold {
        case .signedOut: return "you’re signed out of Claude"
        case .usageLimit: return "you’ve reached your Claude usage limit"
        case .unreachable: return "Wingsuit can’t reach Claude"
        case .notSetUp: return "something Wingsuit needs is missing"
        }
    }

    // MARK: Telling the user

    static func telling(_ news: WaitNews, now: Date, clock: WaitClock = WaitClock()) -> WaitTelling {
        switch news {
        case .happened(let wait, let late, let goesOn):
            return happened(wait, late: late, goesOn: goesOn, now: now, clock: clock)

        case .needsUser(let wait):
            let line = "“\(wait.name)” may need you: something looks to be in its way, such as an error or a question."
            return WaitTelling(line: line, detail: "Seen at \(clock.time(now)). Wingsuit is still watching.", symbol: "exclamationmark.bubble.fill",
                               title: "It may need you", body: "\(line) Wingsuit is still watching.")

        case .cannotSee(let wait, let trouble):
            let place = wait.watch?.place ?? .screen(0)
            let line = "Wingsuit can’t watch for “\(wait.name)” right now: \(reason(trouble, place))."
            let next: String
            switch trouble {
            case .minimized: next = "It goes on once the window is open again."
            case .appHidden: next = "It goes on once the app shows again."
            case .displayGone: next = "It goes on once the display is back."
            case .noPicture: next = "It keeps trying."
            case .notShowing: next = "It goes on once the window shows again."
            case .showsSomethingElse: next = "It goes on once you go back. To do other things meanwhile, use another window."
            }
            return WaitTelling(line: line, detail: next, symbol: "eye.slash.fill", title: "Watching is paused", body: "\(line) \(next)")

        case .ended(let wait, let end):
            let (line, next) = ended(wait, end)
            return WaitTelling(line: line, detail: next ?? "At \(clock.time(now))", symbol: "eye.slash.fill", title: "Stopped watching",
                               body: [line, next].compactMap { $0 }.joined(separator: " "))

        case .onHold(let hold, let names):
            let what = listed(names)
            let line = "Wingsuit can’t check on \(what) for now: \(reason(hold))."
            let next: String
            switch hold {
            case .signedOut: next = "Sign in again, and it goes on by itself."
            case .usageLimit, .unreachable: next = "It goes on by itself once it can."
            case .notSetUp: next = "The setup checklist says what is missing."
            }
            return WaitTelling(line: line, detail: next, symbol: "pause.circle.fill", title: "Watching is paused", body: "\(line) \(next)")

        case .goesOnNow(let wait):
            let next = "Claude goes on with “\(ActionDescriber.preview(wait.then ?? "", limit: 160))” now."
            return WaitTelling(line: next, detail: clock.time(now), symbol: symbol(wait), title: wait.name, body: "\(sentence(wait.say)) \(next)", isInChat: false)

        case .didNotGoOn(let wait, let why):
            let what = "with “\(ActionDescriber.preview(wait.then ?? "", limit: 160))”"
            switch why {
            case .tooLate: return notDone(wait, "Claude didn’t go on \(what), as it has been a while.")
            case .handsBusy: return notDone(wait, "Claude didn’t go on \(what), as you were using your Mac.")
            case .turnedAway: return notDone(wait, "Claude couldn’t go on \(what).")
            case .calledOff: return notDone(wait, "Claude won’t go on \(what).")
            }
        }
    }

    /// What was to come next is left to the user, with a button in the chat.
    private static func notDone(_ wait: Wait, _ line: String) -> WaitTelling {
        WaitTelling(line: line, detail: stillWanted, symbol: symbol(wait), title: wait.name, body: "\(line) \(stillWanted)", offer: wait.then)
    }

    private static let stillWanted = "If you still want it, Claude can do it now."
    /// The button that does it.
    static let doItNow = "Do It Now"

    private static func happened(_ wait: Wait, late: WaitLateness?, goesOn: Bool, now: Date, clock: WaitClock) -> WaitTelling {
        let line = sentence(wait.say)
        let detail: String
        let title: String
        if let countdown = wait.countdown {
            if let late {
                detail = "Due \(clock.moment(countdown.due, now: now)), while \(late == .macAsleep ? "your Mac was asleep" : "Wingsuit was closed")"
            } else if let seconds = countdown.seconds {
                detail = "\(clock.time(now)), after \(WaitClock.length(seconds))"
            } else {
                detail = clock.time(now)
            }
            title = countdown.seconds == nil && late == nil ? "It’s \(clock.time(countdown.due))" : "Time’s up"
        } else {
            detail = "Seen at \(clock.time(now)), after \(WaitClock.length(watchedFor(wait, now: now)))"
            title = "What you were waiting for"
        }
        var body = line
        // The line in the chat has this in a row of its own.
        if late != nil { body += " \(sentence(detail))" }
        guard let then = wait.then.map({ ActionDescriber.preview($0, limit: 160) }) else {
            return WaitTelling(line: line, detail: detail, symbol: happenedSymbol(wait), title: title, body: body)
        }
        if goesOn {
            // In the chat, the request itself follows.
            return WaitTelling(line: line, detail: detail, symbol: happenedSymbol(wait), title: title, body: "\(body) Claude goes on with “\(then)”.")
        }
        let next = "Claude didn’t go on with “\(then)”, as it’s overdue. \(stillWanted)"
        return WaitTelling(line: line, detail: "\(sentence(detail)) \(next)", symbol: happenedSymbol(wait), title: title, body: "\(body) \(next)",
                           offer: wait.then)
    }

    /// Whole minutes, once it has been a few: nobody needs “12 minutes 7 seconds”.
    private static func watchedFor(_ wait: Wait, now: Date) -> Double {
        let seconds = max(now.timeIntervalSince(wait.since), 0)
        return seconds < 60 ? max(seconds, 1) : (seconds / 60).rounded(.down) * 60
    }

    private static func happenedSymbol(_ wait: Wait) -> String {
        wait.watch == nil ? bell : eye
    }

    private static func ended(_ wait: Wait, _ end: WatchEnd) -> (line: String, next: String?) {
        let app: String
        let place: String
        if case .window(let window)? = wait.watch?.place {
            (app, place) = (window.appName, "The \(window.appName) window")
        } else {
            (app, place) = ("The app", "The window")
        }
        switch end {
        case .timeUp:
            let length = WaitClock.length(Double(wait.watch?.minutes ?? WatchOrder.standardMinutes) * 60)
            return ("Still nothing on “\(wait.name)” after \(length), so Wingsuit stopped watching.", "Ask again to keep watching.")
        case .tooManyChecks:
            return ("Claude has looked at “\(wait.name)” \(WatchPace.mostChecks) times, the most it does for one thing, so Wingsuit stopped watching.",
                    "Ask again to keep watching.")
        case .windowClosed:
            return ("\(place) was closed, so Wingsuit can’t watch for “\(wait.name)” any more.", nil)
        case .appQuit:
            return ("\(app) has quit, so Wingsuit can’t watch for “\(wait.name)” any more.", nil)
        case .offLimits:
            return ("\(app) is off limits now, so Wingsuit doesn’t watch for “\(wait.name)” any more.", nil)
        case .outOfSight:
            return ("The time to watch for “\(wait.name)” is over, and Wingsuit couldn’t see at the end whether it has happened.", "Ask again to keep watching.")
        case .wingsuitClosed:
            return ("The time to watch for “\(wait.name)” ran out while Wingsuit was closed.", "Ask again to keep watching.")
        }
    }

    /// What macOS says at the time of a timer, should Wingsuit be closed by then: only an open Wingsuit can go on.
    static func whileClosed(_ wait: Wait, clock: WaitClock = WaitClock()) -> (title: String, body: String) {
        let title = wait.countdown.flatMap { $0.seconds == nil ? "It’s \(clock.time($0.due))" : nil } ?? "Time’s up"
        let next = wait.then.map { " Open Wingsuit to go on with “\(ActionDescriber.preview($0, limit: 160))”." } ?? ""
        return (title, sentence(wait.say) + next)
    }

    /// “A”, “A” and “B”, “A”, “B” and “C”.
    static func listed(_ names: [String]) -> String {
        OffLimits.listed(names.map { "“\($0)”" })
    }

    // MARK: The menu

    static let menuTitle = "Waiting For"
    static let stopTitle = "Stop Waiting"
    static let stopAllTitle = "Stop Waiting for Everything"
}
