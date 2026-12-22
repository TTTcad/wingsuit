import Foundation

// “Tell me when the download finishes”, “remind me in 20 minutes”: what Wingsuit waits for by itself, once
// the request that set it up is over. Claude sets one up with a tool (watch_for, set_timer) and is done.
// Here is what is waited for, what Claude may ask for, and how it is kept. WatchPace.swift decides when
// Claude is asked to look, WindowChoice.swift which window is watched and where it has gone, and WatchSight.swift
// when the user is told that it can't be seen. Hands.swift tells whether Claude may go on with something by
// itself, and WaitWording.swift has the words.

/// One thing Wingsuit waits for.
struct Wait: Equatable, Identifiable, Codable {
    enum Kind: Equatable, Codable {
        /// Until something has happened on the screen.
        case watch(Watch)
        /// Until a time comes.
        case timer(Countdown)
    }

    /// How Claude names it, such as “w3”.
    let id: String
    /// What it is, in a few words, as the user sees it meanwhile: “Download in Safari”.
    var name: String
    /// What the user is told once it happens.
    var say: String
    /// What Claude goes on with then, if anything: a request of its own, in the user's words.
    var then: String?
    /// When it was set up.
    var since: Date
    var kind: Kind
    /// It has happened, and `then` waits for its turn, such as until Claude is done with something else.
    var happenedAt: Date?
    /// Wingsuit has quit, and macOS tells the user meanwhile, should the time of a timer come.
    var handedOver = false

    var watch: Watch? {
        get { if case .watch(let watch) = kind { return watch } else { return nil } }
        set { if let newValue { kind = .watch(newValue) } }
    }

    var countdown: Countdown? {
        get { if case .timer(let countdown) = kind { return countdown } else { return nil } }
        set { if let newValue { kind = .timer(newValue) } }
    }

    /// Something that Claude couldn't have wait, in words for Claude.
    struct Problem: Error, Equatable, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}

/// Something watched for on the screen.
struct Watch: Equatable, Codable {
    /// A statement that will be true on the screen once it has happened.
    var condition: String
    var place: WatchedPlace
    /// It is watched until then at most.
    var until: Date
    /// How long that was to be, in minutes.
    var minutes: Int
    /// How often Claude has been asked about it.
    var checks = 0
    /// The user has been told that something is in its way. They hear of that once.
    var saidItNeedsUser = false
}

/// Where something is watched for.
enum WatchedPlace: Equatable, Codable {
    /// A window of another app, also while others cover it.
    case window(WatchedWindow)
    /// Everything on a display.
    case screen(UInt32)
}

/// A window that is watched, as far as finding it again goes. Never in the log.
struct WatchedWindow: Equatable, Codable {
    var windowID: UInt32
    var processID: Int32
    var bundleID: String
    var appName: String
    /// Its title when watching began.
    var title: String
}

/// A timer, or a reminder at a time of day.
struct Countdown: Equatable, Codable {
    var due: Date
    /// How long it was set for, in seconds. Nil for one at a time of day: that goes by the Mac's clock,
    /// while one of 20 minutes takes 20 minutes, whatever happens to the clock.
    var seconds: Double?
}

/// Everything waited for, in the order it was set up.
struct WaitList: Equatable {
    /// At most this many things are watched for at once: each is pictured every few seconds.
    static let mostWatches = 5
    static let mostTimers = 5

    private(set) var waits: [Wait] = []
    /// The number in the next id. It only goes up while Wingsuit runs, so an id Claude knows from earlier
    /// in a conversation never stands for something else.
    private var nextNumber = 1

    init(waits: [Wait] = []) {
        var seen = Set<String>()
        self.waits = waits.filter { seen.insert($0.id).inserted }
        nextNumber = (self.waits.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
    }

    var isEmpty: Bool { waits.isEmpty }

    subscript(id: String) -> Wait? {
        waits.first { $0.id == id }
    }

    /// What to tell Claude if there is no room for one more thing to watch for. What has already happened, and
    /// only waits for its turn to go on, takes none.
    var noRoomToWatch: Wait.Problem? {
        guard waits.filter({ $0.watch != nil && $0.happenedAt == nil }).count >= Self.mostWatches else { return nil }
        return Wait.Problem("Wingsuit already watches for \(Self.mostWatches) things, the most it does at once. Tell the user, and ask which one to give up: stop_waiting ends one.")
    }

    /// The same for one more timer.
    var noRoomForTimer: Wait.Problem? {
        guard waits.filter({ $0.countdown != nil && $0.happenedAt == nil }).count >= Self.mostTimers else { return nil }
        return Wait.Problem("\(Self.mostTimers) timers are set already, the most Wingsuit keeps at once. Tell the user, and ask which one to give up: stop_waiting ends one.")
    }

    @discardableResult
    mutating func add(name: String, say: String, then: String?, kind: Wait.Kind, at now: Date) throws -> Wait {
        let problem: Wait.Problem?
        switch kind {
        case .watch: problem = noRoomToWatch
        case .timer: problem = noRoomForTimer
        }
        if let problem { throw problem }
        let wait = Wait(id: "w\(nextNumber)", name: name, say: say, then: then, since: now, kind: kind)
        nextNumber += 1
        waits.append(wait)
        return wait
    }

    /// Changes one that is still there. Returns false if it is not.
    @discardableResult
    mutating func update(_ wait: Wait) -> Bool {
        guard let index = waits.firstIndex(where: { $0.id == wait.id }) else { return false }
        waits[index] = wait
        return true
    }

    @discardableResult
    mutating func remove(_ id: String) -> Wait? {
        guard let index = waits.firstIndex(where: { $0.id == id }) else { return nil }
        return waits.remove(at: index)
    }

    // MARK: Keeping

    /// The format this version writes.
    static let writtenVersion = 1

    private struct File: Encodable {
        var version: Int
        var waits: [Wait]
    }

    private struct LenientFile: Decodable {
        var waits: [Lenient<Wait>]
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(File(version: Self.writtenVersion, waits: waits))) ?? Data()
    }

    /// Reads what `encoded` wrote. What is damaged is left out; nil if none of it can be read.
    static func decoded(from data: Data) -> WaitList? {
        guard let file = try? JSONDecoder().decode(LenientFile.self, from: data) else { return nil }
        return WaitList(waits: file.waits.compactMap(\.value))
    }
}

// MARK: - What Claude asks for

/// What Claude asked for with one of the tools for waiting.
enum WaitOrder: Equatable {
    case watch(WatchOrder)
    case timer(TimerOrder)
    /// The ids to give up; all of them for nil.
    case stop([String]?)

    /// How long the parts of an order may be, in characters. Longer ones are cut, not refused.
    static let longestName = 40
    static let longestSay = 300
    static let longestThen = 1000
    static let longestCondition = 500

    /// Reads the arguments of one of the tools for waiting. Throws a `Wait.Problem`, or an
    /// `ArgumentError`, with what to tell Claude.
    static func read(_ tool: ToolName, _ arguments: ToolArguments, now: Date, calendar: Calendar = .current) throws -> WaitOrder {
        switch tool {
        case .watchFor: return .watch(try WatchOrder(arguments))
        case .setTimer: return .timer(try TimerOrder(arguments, now: now, calendar: calendar))
        case .stopWaiting: return .stop(try idsToStop(arguments))
        default: throw Wait.Problem("\(tool.rawValue) doesn't wait for anything.")
        }
    }

    private static func idsToStop(_ arguments: ToolArguments) throws -> [String]? {
        let given = try arguments.string("id").lowercased()
        let ids = given.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        guard !ids.isEmpty else { throw Wait.Problem("Give the id of what to stop waiting for, such as w2, or \"all\".") }
        if ids.contains("all") { return nil }
        // “2” is “w2”.
        return ids.map { $0.allSatisfy(\.isNumber) ? "w\($0)" : $0 }
    }

    /// Text on one line, without the space around it, cut at a word if it is longer than `limit`. Nil if there is none.
    static func line(_ text: String?, limit: Int) -> String? {
        let words = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : HistoryWording.shortened(words, limit: limit)
    }
}

/// watch_for: something to watch for on the screen.
struct WatchOrder: Equatable {
    static let standardMinutes = 60
    /// Twelve hours.
    static let mostMinutes = 720

    var condition: String
    /// The app whose window to watch. Nil: everything on the display.
    var app: String?
    /// Part of the title of the window, if the app has several.
    var window: String?
    var name: String
    var say: String
    var then: String?
    var minutes: Int

    init(_ arguments: ToolArguments) throws {
        guard let condition = WaitOrder.line(try arguments.string("condition"), limit: WaitOrder.longestCondition) else {
            throw Wait.Problem("Say in condition what will be true on the screen once it has happened.")
        }
        self.condition = condition
        app = WaitOrder.line(try arguments.optionalString("app"), limit: 100)
        window = WaitOrder.line(try arguments.optionalString("window"), limit: 200)
        // Neither is worth refusing it for: what is to happen says enough.
        let given = WaitOrder.line(try arguments.optionalString("say"), limit: WaitOrder.longestSay)
        name = WaitOrder.line(try arguments.optionalString("name"), limit: WaitOrder.longestName)
            ?? WaitOrder.line(given ?? condition, limit: WaitOrder.longestName) ?? condition
        say = given ?? condition
        then = WaitOrder.line(try arguments.optionalString("then"), limit: WaitOrder.longestThen)
        let minutes = try arguments.optionalDouble("minutes") ?? Double(Self.standardMinutes)
        self.minutes = Int(min(max(minutes.rounded(), 1), Double(Self.mostMinutes)))
    }
}

/// set_timer: a timer, or a reminder at a time of day.
struct TimerOrder: Equatable {
    var due: Date
    var seconds: Double?
    /// Nil if Claude gave none.
    var name: String?
    var say: String?
    var then: String?

    init(_ arguments: ToolArguments, now: Date, calendar: Calendar) throws {
        name = WaitOrder.line(try arguments.optionalString("name"), limit: WaitOrder.longestName)
        say = WaitOrder.line(try arguments.optionalString("say"), limit: WaitOrder.longestSay)
        then = WaitOrder.line(try arguments.optionalString("then"), limit: WaitOrder.longestThen)
        let at = WaitOrder.line(try arguments.optionalString("at"), limit: 60)
        if let seconds = try arguments.optionalDouble("seconds") {
            guard at == nil else { throw Wait.Problem("Give either seconds or at, not both.") }
            (due, self.seconds) = (try Self.due(in: seconds, from: now), seconds)
        } else if let at {
            (due, seconds) = (try WaitTime.date(at, now: now, calendar: calendar), nil)
        } else {
            throw Wait.Problem("Give seconds for how long from now, or at for the time.")
        }
    }

    /// A timer of so many seconds, for an instant command.
    init(seconds: Double, name: String?, now: Date) throws {
        due = try Self.due(in: seconds, from: now)
        self.seconds = seconds
        self.name = WaitOrder.line(name, limit: WaitOrder.longestName)
    }

    private static func due(in seconds: Double, from now: Date) throws -> Date {
        guard seconds >= 1 else { throw Wait.Problem("A timer takes at least 1 second.") }
        guard seconds <= WaitTime.longest else { throw Wait.Problem(WaitTime.tooFar) }
        return now.addingTimeInterval(seconds)
    }
}

/// Reads the time of day Claude gives for a timer.
enum WaitTime {
    /// A timer is at most this far ahead: a week.
    static let longest: TimeInterval = 7 * 24 * 60 * 60
    static let tooFar = "Wingsuit's timers go up to 7 days ahead. For something later, offer to put it in the Reminders app instead."
    private static let format = "Give at as the local time, as HH:MM in 24 hours, such as 16:30, or with a date, as YYYY-MM-DD HH:MM."
    /// A time that was this long ago at most, in seconds, has just passed. It doesn't stand for tomorrow.
    static let justPassed: TimeInterval = 120

    private static let day = try? NSRegularExpression(pattern: #"^(\d{4})-(\d{1,2})-(\d{1,2})(?:[t ,]+(.*))?$"#)
    private static let time = try? NSRegularExpression(pattern: #"^(\d{1,2})(?:[:h.](\d{2}))?(?::(\d{2})(?:\.\d+)?)?\s*(am|pm|h)?$"#)

    /// The next time it is `text`, such as “16:30”, “4:30 pm” or “18h30”, or that time on the day it names,
    /// such as “2026-12-22 09:00”. Throws a `Wait.Problem` for anything else, and for a time that is over or too far away.
    static func date(_ text: String, now: Date, calendar: Calendar = .current) throws -> Date {
        var text = text.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "a.m", with: "am").replacingOccurrences(of: "p.m", with: "pm")
        var parts = DateComponents()
        if let found = groups(day, in: text) {
            guard let year = found[0].flatMap(Int.init), let month = found[1].flatMap(Int.init), let date = found[2].flatMap(Int.init),
                  let rest = found[3], !rest.isEmpty else { throw Wait.Problem(format) }
            (parts.year, parts.month, parts.day) = (year, month, date)
            text = rest
        }
        guard let found = groups(time, in: text), let given = found[0].flatMap(Int.init) else { throw Wait.Problem(format) }
        var hour = given
        // A number by itself could be anything.
        guard found[1] != nil || found[3] != nil else { throw Wait.Problem(format) }
        if let half = found[3], half != "h" {
            guard (1...12).contains(hour) else { throw Wait.Problem(format) }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        let minute = found[1].flatMap(Int.init) ?? 0
        let second = found[2].flatMap(Int.init) ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { throw Wait.Problem(format) }
        (parts.hour, parts.minute, parts.second) = (hour, minute, second)

        let due: Date
        if parts.year != nil {
            guard let date = calendar.date(from: parts),
                  // No such day, such as February 30.
                  calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: parts.year, month: parts.month, day: parts.day)
            else { throw Wait.Problem(format) }
            due = date
        } else {
            if let today = calendar.date(bySettingHour: hour, minute: minute, second: second, of: now),
               today <= now, now.timeIntervalSince(today) < justPassed {
                throw Wait.Problem("It is already \(clock(now, calendar: calendar)). Tell the user now, or give a time that is still to come.")
            }
            guard let next = calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) else { throw Wait.Problem(format) }
            due = next
        }
        guard due > now else { throw Wait.Problem("That time is over: it is \(Prompts.timeStamp(now, timeZone: calendar.timeZone)) now.") }
        guard due.timeIntervalSince(now) <= longest else { throw Wait.Problem(tooFar) }
        return due
    }

    /// A time for Claude, such as “16:30”.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The parts of `text` that the pattern takes apart, or nil if it isn't of that form.
    private static func groups(_ pattern: NSRegularExpression?, in text: String) -> [String?]? {
        guard let match = pattern?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}
