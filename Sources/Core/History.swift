import Foundation

// The request history: what the user asked for, and what Wingsuit did about it.
// It is kept on the Mac only. It never holds the text Claude typed, nor any picture
// of the screen.

/// How a request ended.
enum RequestOutcome: Equatable {
    case done
    /// The user pressed Stop.
    case stopped
    /// It ended early for another reason, such as the Mac locking. The reason is in plain words.
    case didNotFinish(String)
    /// Claude Code or Claude reported a problem. The reason is in plain words.
    case failed(String)

    var title: String {
        switch self {
        case .done: return "Done"
        case .stopped: return "Stopped"
        case .didNotFinish: return "Didn’t finish"
        case .failed: return "Failed"
        }
    }

    /// Why it ended early, if it did for a reason the user was told.
    var reason: String? {
        switch self {
        case .done, .stopped: return nil
        case .didNotFinish(let reason), .failed(let reason): return reason.isEmpty ? nil : reason
        }
    }

    var isDone: Bool { self == .done }
}

extension RequestOutcome: Codable {
    private enum CodingKeys: String, CodingKey { case kind, reason }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        let reason = ((try? container.decodeIfPresent(String.self, forKey: .reason)) ?? nil) ?? ""
        switch kind {
        case "done": self = .done
        case "stopped": self = .stopped
        case "failed": self = .failed(reason)
        // Also whatever a later version may write: it did not simply finish.
        default: self = .didNotFinish(reason)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .done: try container.encode("done", forKey: .kind)
        case .stopped: try container.encode("stopped", forKey: .kind)
        case .didNotFinish(let reason):
            try container.encode("didNotFinish", forKey: .kind)
            try container.encode(reason, forKey: .reason)
        case .failed(let reason):
            try container.encode("failed", forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

/// One thing Wingsuit did during a request, in a line such as "Pressed ⌘T".
struct HistoryAction: Equatable {
    enum State: String {
        case done
        /// It was tried and did not work.
        case failed
        /// Stopped, not allowed, or cut short.
        case notDone
    }

    var text: String
    /// SF Symbol name.
    var symbol: String
    var state: State
}

extension HistoryAction: Codable {
    private enum CodingKeys: String, CodingKey { case text, symbol, state }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        symbol = ((try? container.decodeIfPresent(String.self, forKey: .symbol)) ?? nil) ?? "circle"
        let state = ((try? container.decodeIfPresent(String.self, forKey: .state)) ?? nil) ?? ""
        self.state = State(rawValue: state) ?? .done
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(state.rawValue, forKey: .state)
    }
}

/// A request the user made, and what came of it.
struct HistoryEntry: Equatable, Identifiable {
    var id: UUID
    /// When the request was made.
    var date: Date
    /// The request in the user's words, typed or spoken.
    var text: String
    /// What the user added to it while Claude was working on it, in order.
    var additions: [String]
    /// The mode it was made in, as `AssistMode.rawValue`. Kept as text, so a mode added later reads back.
    var mode: String
    /// The model's name, such as "Sonnet 5.5".
    var model: String
    var outcome: RequestOutcome
    /// Claude's last words for it, shortened if long.
    var reply: String
    var actions: [HistoryAction]
    /// Actions left out because there were too many to list.
    var moreActions: Int
    /// The user said it, rather than typed it.
    var spoken: Bool
    /// How many things were attached to it. What they were is never kept.
    var attachments: Int
    /// Where its words came from: the user, or Wingsuit for a button or for attachments sent alone.
    var origin: WordsOrigin
    /// What kinds of things were attached to it, and how many of each. Nil if not known, as for
    /// a request kept before the history said.
    var attached: AttachedKinds?
    /// Wingsuit did it itself, at once, without asking Claude: the reply is Wingsuit's own.
    var instant: Bool
    /// For a task the user taught Wingsuit: the saved request that came of it.
    var savedID: UUID?

    init(id: UUID = UUID(), date: Date, text: String, mode: String, model: String = "",
         outcome: RequestOutcome = .done, reply: String = "", actions: [HistoryAction] = [], moreActions: Int = 0,
         spoken: Bool = false, attachments: Int = 0, origin: WordsOrigin = .user, attached: AttachedKinds? = nil,
         additions: [String] = [], instant: Bool = false) {
        self.id = id
        self.date = date
        self.text = text
        self.additions = additions
        self.mode = mode
        self.model = model
        self.outcome = outcome
        self.reply = reply
        self.actions = actions
        self.moreActions = moreActions
        self.spoken = spoken
        self.attachments = attachments
        self.origin = origin
        self.attached = attached ?? (attachments > 0 ? nil : AttachedKinds())
        self.instant = instant
    }

    /// All of the request: its words, and what the user added while Claude was working on it, each on a line of its own.
    /// This is what is done again or saved, so that a correction made along the way counts from the start.
    var wholeText: String { ([text] + additions).joined(separator: "\n") }

    /// What "Do Again" comes to for it. `selectionShortcut`: the shortcut for selected text, if it is on.
    func redoPlan(selectionShortcut: String?) -> RedoPlan {
        RedoPlan.forRequest(text: wholeText, origin: origin, attached: attached, attachments: attachments,
                            selectionShortcut: selectionShortcut, savedID: savedID)
    }

    /// Whether it can go into the saved requests: only words that are the whole request.
    var canBeSaved: Bool { redoPlan(selectionShortcut: nil).canBeSaved }
}

extension HistoryEntry: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, date, text, additions, mode, model, outcome, reply, actions, moreActions, spoken, attachments, origin, attached, instant
        case savedID = "saved"
    }

    /// Forgiving: only the words and the date must be there. Anything else that is
    /// missing or makes no sense is left empty.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        date = try container.decode(Date.self, forKey: .date)
        id = ((try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID()
        additions = (((try? container.decodeIfPresent([Lenient<String>].self, forKey: .additions)) ?? nil) ?? []).compactMap(\.value)
        mode = ((try? container.decodeIfPresent(String.self, forKey: .mode)) ?? nil) ?? ""
        model = ((try? container.decodeIfPresent(String.self, forKey: .model)) ?? nil) ?? ""
        outcome = ((try? container.decodeIfPresent(RequestOutcome.self, forKey: .outcome)) ?? nil) ?? .done
        reply = ((try? container.decodeIfPresent(String.self, forKey: .reply)) ?? nil) ?? ""
        let listed = ((try? container.decodeIfPresent([Lenient<HistoryAction>].self, forKey: .actions)) ?? nil) ?? []
        actions = listed.compactMap(\.value)
        moreActions = max(0, ((try? container.decodeIfPresent(Int.self, forKey: .moreActions)) ?? nil) ?? 0)
        spoken = ((try? container.decodeIfPresent(Bool.self, forKey: .spoken)) ?? nil) ?? false
        let attached = (try? container.decodeIfPresent(AttachedKinds.self, forKey: .attached)) ?? nil
        attachments = max(0, ((try? container.decodeIfPresent(Int.self, forKey: .attachments)) ?? nil) ?? 0, attached?.total ?? 0)
        self.attached = attached ?? (attachments > 0 ? nil : AttachedKinds())
        // Kept before the history said where the words came from: Wingsuit's own are known by their wording.
        let origin = (try? container.decodeIfPresent(String.self, forKey: .origin)) ?? nil
        self.origin = origin.map(WordsOrigin.init(stored:)) ?? WordsOrigin.inferred(text: text, attachments: attachments)
        instant = ((try? container.decodeIfPresent(Bool.self, forKey: .instant)) ?? nil) ?? false
        savedID = (try? container.decodeIfPresent(UUID.self, forKey: .savedID)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(text, forKey: .text)
        if !additions.isEmpty { try container.encode(additions, forKey: .additions) }
        try container.encode(mode, forKey: .mode)
        try container.encode(model, forKey: .model)
        try container.encode(outcome, forKey: .outcome)
        try container.encode(reply, forKey: .reply)
        try container.encode(actions, forKey: .actions)
        if moreActions > 0 { try container.encode(moreActions, forKey: .moreActions) }
        if spoken { try container.encode(spoken, forKey: .spoken) }
        if attachments > 0 { try container.encode(attachments, forKey: .attachments) }
        try container.encode(origin.storedValue, forKey: .origin)
        if let attached, !attached.isEmpty { try container.encode(attached, forKey: .attached) }
        if instant { try container.encode(instant, forKey: .instant) }
        try container.encodeIfPresent(savedID, forKey: .savedID)
    }
}

/// Decodes a value, or nothing if it is damaged, so one bad item does not cost the others.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// The requests kept, newest first: at most `limit` that went to Claude, and at most `instantLimit` that were done instantly.
/// Those are made many times a day, and never push out the others.
struct HistoryLog: Equatable {
    static let limit = 300
    static let instantLimit = 100

    private(set) var entries: [HistoryEntry] = []

    init(entries: [HistoryEntry] = []) {
        var seen = Set<UUID>()
        self.entries = Self.withinLimits(entries.filter { seen.insert($0.id).inserted })
    }

    /// `entries` without the oldest ones there is no room for.
    private static func withinLimits(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        guard entries.count > instantLimit else { return entries }
        var room = limit, instantRoom = instantLimit
        return entries.filter { entry in
            if entry.instant { instantRoom -= 1 } else { room -= 1 }
            return entry.instant ? instantRoom >= 0 : room >= 0
        }
    }

    /// Adds a request at the top, or puts it in place of the one with the same id.
    /// The oldest of its kind goes once there are too many.
    mutating func record(_ entry: HistoryEntry) {
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
            return
        }
        entries = Self.withinLimits([entry] + entries)
    }

    /// Changes a request that is still kept. Returns false if it is not.
    @discardableResult
    mutating func update(_ entry: HistoryEntry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        entries[index] = entry
        return true
    }

    mutating func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    mutating func removeAll() {
        entries.removeAll()
    }

    func entry(id: UUID) -> HistoryEntry? {
        entries.first { $0.id == id }
    }

    // MARK: Finding

    /// The requests whose words, reply or actions contain every word of `query`,
    /// ignoring case and accents. All of them for an empty query.
    static func matching(_ query: String, in entries: [HistoryEntry]) -> [HistoryEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = ([entry.wholeText, entry.reply] + entry.actions.map(\.text)).joined(separator: "\n")
            return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    // MARK: Which one is selected

    /// The request to select in the History window once the list has changed from `old` to `new`,
    /// with `query` in the search field. A request that has just ended is selected if the user
    /// was on the newest request shown, or on none, and the search lets it through: someone
    /// reading another request stays there. A selected request that has gone, or is no longer
    /// shown, makes way for the one below it, or else the one above.
    static func selection(after old: [HistoryEntry], _ new: [HistoryEntry], selected: UUID?, query: String) -> UUID? {
        let shownBefore = matching(query, in: old)
        let shown = matching(query, in: new)
        if let newest = shown.first, !old.contains(where: { $0.id == newest.id }),
           selected == nil || selected == shownBefore.first?.id {
            return newest.id
        }
        guard let selected else { return shown.first?.id }
        if shown.contains(where: { $0.id == selected }) { return selected }
        let survivors = Set(shown.map(\.id))
        guard let index = old.firstIndex(where: { $0.id == selected }) else { return shown.first?.id }
        if let below = old[(index + 1)...].first(where: { survivors.contains($0.id) }) { return below.id }
        return old[..<index].last(where: { survivors.contains($0.id) })?.id ?? shown.first?.id
    }

    // MARK: Grouping by day

    /// The requests of one day, for a heading such as "Today".
    struct Day: Equatable, Identifiable {
        /// The start of the day.
        var id: Date
        var title: String
        var entries: [HistoryEntry]
    }

    /// `entries` by day, the latest day first and the latest request first within each.
    static func days(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current,
                     locale: Locale = .current) -> [Day] {
        var byDay: [Date: [HistoryEntry]] = [:]
        for entry in entries {
            byDay[calendar.startOfDay(for: entry.date), default: []].append(entry)
        }
        return byDay.keys.sorted(by: >).map { start in
            Day(id: start, title: dayTitle(start, now: now, calendar: calendar, locale: locale),
                entries: (byDay[start] ?? []).sorted { $0.date > $1.date })
        }
    }

    /// "Today", "Yesterday", a weekday within the last week, or the date.
    static func dayTitle(_ day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let start = calendar.startOfDay(for: day)
        let daysAgo = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        if daysAgo == 0 { return "Today" }
        if daysAgo == 1 { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        if daysAgo > 1, daysAgo < 7 {
            formatter.setLocalizedDateFormatFromTemplate("EEEE")
        } else if calendar.component(.year, from: start) == calendar.component(.year, from: today) {
            formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("yMMMMd")
        }
        return formatter.string(from: start)
    }

    // MARK: Keeping

    /// The format this version writes. A file that says it is in a later one may hold more than
    /// this version knows: a copy of it is kept before it is written over.
    static let writtenVersion = 1

    private struct File: Codable {
        var version: Int
        var entries: [HistoryEntry]
    }

    private struct LenientFile: Decodable {
        var entries: [Lenient<HistoryEntry>]
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(File(version: Self.writtenVersion, entries: entries))) ?? Data()
    }

    /// Reads what `encoded` wrote. Damaged requests are left out; nil if the data can't be read at all.
    static func decoded(from data: Data) -> HistoryLog? {
        decodedReporting(from: data)?.log
    }

    /// Like `decoded`, and how many of the requests in it were left out: damaged ones, the same one
    /// twice, or more than are kept. Such a file is worth keeping a copy of before it is written over.
    static func decodedReporting(from data: Data) -> (log: HistoryLog, leftOut: Int)? {
        guard let file = try? JSONDecoder().decode(LenientFile.self, from: data) else { return nil }
        let log = HistoryLog(entries: file.entries.compactMap(\.value))
        return (log, file.entries.count - log.entries.count)
    }
}

/// How Claude was answered when it asked for the user's OK.
enum HistoryApproval: Equatable {
    case allowed, denied, noAnswer
}

/// A request being made, put together for the history as it goes.
struct HistoryDraft: Equatable {
    static let maximumActions = 200
    static let maximumReply = 2000

    private(set) var entry: HistoryEntry
    /// Actions that have started and not yet ended, by tool use id: where their lines are.
    /// A list of actions (do_actions) has a line for each action in it but waits, which also
    /// says which action of the list it is.
    private var running: [String: [RunningLine]] = [:]
    /// What each line is about, by its place, and what Claude has typed so far. Neither is kept: they only see to it
    /// that no line gives away what was typed, whichever comes first.
    private var about: [Int: Said] = [:]
    private var typed: [String] = []

    private struct Said: Equatable {
        var toolName: String
        var input: JSONValue
    }
    /// Once it is finished: where the lines are of actions that never reported back, by tool use id. Lists aside. And of those that
    /// weren't done as far as is known: after Stop, a change to files isn't waited for, and may be made all the same.
    private(set) var unreported: [String: Int] = [:]
    private var notDone: [String: Int] = [:]
    /// Of these, it is known what was really done.
    private var reworded: Set<String> = []

    private struct RunningLine: Equatable {
        var index: Int
        var step: Int?
    }

    init(text: String, mode: String, date: Date, spoken: Bool = false, attachments: Int = 0,
         origin: WordsOrigin = .user, attached: AttachedKinds? = nil) {
        entry = HistoryEntry(date: date, text: text, mode: mode, spoken: spoken,
                             attachments: max(attachments, attached?.total ?? 0, 0), origin: origin, attached: attached)
    }

    /// The next step of a task asked for in "Show me how": it goes on the same entry.
    init(continuing entry: HistoryEntry) {
        self.entry = entry
    }

    /// The user added something while Claude was working on it. `attached`: what went with it.
    mutating func added(_ text: String, attached: AttachedKinds = AttachedKinds()) {
        entry.additions.append(text)
        guard !attached.isEmpty else { return }
        // Kept with how many of what kind the request had, unless that is not known.
        entry.attached = entry.attached.map { $0.adding(attached) }
        entry.attachments += attached.total
    }

    mutating func actionStarted(id: String, toolName: String, input: JSONValue) {
        if ToolName(rawValue: ActionDescriber.shortName(toolName)) == .doActions {
            // One line for each action of the list, as if each had been done by itself.
            guard let steps = try? ActionBatch.steps(from: input) else { return }
            for (number, step) in steps.enumerated() {
                addLine(toolName: step.tool.rawValue, input: step.arguments, id: id, step: number)
            }
            return
        }
        addLine(toolName: toolName, input: input, id: id)
    }

    /// One action's line.
    private mutating func addLine(toolName: String, input: JSONValue, id: String, step: Int? = nil) {
        if let text = HistoryWording.typedText(toolName: toolName, input: input) { claudeTyped(text) }
        guard let line = HistoryWording.wholeLine(toolName: toolName, input: input, typed: typed) else { return }
        let index = entry.actions.count
        add(HistoryAction(text: line.text, symbol: line.symbol, state: .done), id: id, step: step)
        // Not once there are too many to be listed.
        if entry.actions.count > index { about[index] = Said(toolName: toolName, input: input) }
    }

    /// Claude has typed something in this request. Its own words for an action could say what that was, in the same
    /// words or in others: from now on none are kept, and the lines so far are worded without them.
    private mutating func claudeTyped(_ text: String) {
        typed.append(text)
        for (index, said) in about {
            guard let line = HistoryWording.wholeLine(toolName: said.toolName, input: said.input, typed: typed) else { continue }
            entry.actions[index].text = line.text
        }
    }

    /// `progress`: for a list of actions, how far it got. Without it, each of its actions
    /// ended as the list did.
    mutating func actionEnded(id: String, state: HistoryAction.State, progress: ActionBatch.Progress? = nil) {
        guard let lines = running.removeValue(forKey: id) else { return }
        if state != .done, lines.count == 1, lines[0].step == nil, !reworded.contains(id) { notDone[id] = lines[0].index }
        for line in lines where entry.actions.indices.contains(line.index) {
            guard let step = line.step, let progress else {
                entry.actions[line.index].state = state
                continue
            }
            entry.actions[line.index].state = step < progress.done ? .done : step == progress.failedAt ? .failed : .notDone
        }
    }

    /// Puts what was really done in place of what Claude set out to do, for an action that has started and not yet ended, or whose end
    /// wasn't waited for.
    mutating func actionReworded(id: String, text: String) {
        if let index = notDone.removeValue(forKey: id) { running[id] = [RunningLine(index: index)] }
        reworded.insert(id)
        for line in running[id] ?? [] where entry.actions.indices.contains(line.index) {
            entry.actions[line.index].text = text
            about[line.index] = nil    // or it would be worded as before once Claude types
        }
    }

    /// Never with the question's words: Wingsuit's own questions quote the text to be typed.
    mutating func approvalAnswered(_ answer: HistoryApproval) {
        let line: HistoryAction
        switch answer {
        case .allowed: line = HistoryAction(text: "Asked for your OK, and you allowed it", symbol: "checkmark.circle", state: .done)
        case .denied: line = HistoryAction(text: "Asked for your OK, and you didn’t allow it", symbol: "hand.raised", state: .notDone)
        case .noAnswer: line = HistoryAction(text: "Asked for your OK, with no answer", symbol: "hand.raised", state: .notDone)
        }
        add(line, id: nil)
    }

    private mutating func add(_ action: HistoryAction, id: String?, step: Int? = nil) {
        guard entry.actions.count < Self.maximumActions else {
            entry.moreActions += 1
            return
        }
        var action = action
        if let id {
            action.state = .notDone    // until it is known to be done
            running[id, default: []].append(RunningLine(index: entry.actions.count, step: step))
        }
        entry.actions.append(action)
    }

    /// The finished entry. Actions that never reported back count as done only if the request was.
    mutating func finish(outcome: RequestOutcome, reply: String, model: String) -> HistoryEntry {
        for line in running.values.joined() where entry.actions.indices.contains(line.index) {
            entry.actions[line.index].state = outcome.isDone ? .done : .notDone
        }
        unreported = running.compactMapValues { $0.count == 1 && $0[0].step == nil ? $0[0].index : nil }.merging(notDone) { index, _ in index }
        running = [:]
        entry.outcome = outcome
        let reply = HistoryWording.shortened(reply, limit: Self.maximumReply)
        // A next step that said nothing new leaves the last words as they were.
        if !reply.isEmpty { entry.reply = reply }
        if !model.isEmpty { entry.model = model }
        return entry
    }
}

/// The words used for the history.
enum HistoryWording {
    /// A line for what a tool did, in the past tense, such as "Opened Safari" or "Pressed ⌘T".
    /// Nil for tools that are not worth a line: looking at the screen, waiting, clearing circles,
    /// what Claude remembers or forgets, waiting for helpers; and for a list of actions, whose actions have a line
    /// each (see `HistoryDraft.actionStarted`). Typed text is never part of it, only how long it was.
    /// `typed`: what Claude has typed in the same request. No words of its own are in the line then, nor a menu item
    /// whose title has a word of it.
    static func line(toolName: String, input: JSONValue, typed: [String] = []) -> (text: String, symbol: String)? {
        let arguments = ToolArguments(input)
        // Claude Code's own search. What it searched for is never kept.
        if toolName == WebLookup.toolName { return (WebLookup.historyLine, WebLookup.symbol) }
        guard let tool = ToolName(rawValue: ActionDescriber.shortName(toolName)) else { return nil }
        let symbol = ActionDescriber.describe(toolName: toolName, input: input).symbol

        switch tool {
        case .screenshot, .wait, .clearHighlights, .requestApproval, .doActions, .remember, .forget, .waitForHelpers:
            return nil

        case .click:
            let how = ClickHow(arguments)
            let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased() ?? "left"
            let clicks = min(max(((try? arguments.optionalInt("clicks")) ?? nil) ?? 1, 1), 3)
            let names = ((try? arguments.optionalArray("modifiers")) ?? nil) ?? []
            let held = Set(names.compactMap { $0.stringValue.flatMap { KeyModifier.aliases[$0.lowercased()] } })
            var verb = ["clicked", "double-clicked", "triple-clicked"][clicks - 1]
            if button == "right" { verb = "right-" + verb }
            if button == "middle" { verb = "middle-" + verb }
            let words = KeyModifier.displayOrder.filter(held.contains).map(\.spokenName) + [verb]
            let line = words.joined(separator: "-")
            return (line.prefix(1).uppercased() + line.dropFirst()
                    + (how.seconds.map { " and held for \(HandTiming.words($0))" } ?? ""), symbol)

        case .drag:
            let button = ((try? arguments.optionalString("button")) ?? nil)?.lowercased() ?? "left"
            return (["right", "middle"].contains(button) ? "Dragged with the \(button) button" : "Dragged", symbol)

        case .scroll:
            let direction = ((try? arguments.optionalString("direction")) ?? nil)?.lowercased() ?? ""
            return (ToolCatalog.scrollDirections.contains(direction) ? "Scrolled \(direction)" : "Scrolled", symbol)

        case .typeText:
            let text = ((try? arguments.optionalString("text")) ?? nil) ?? ""
            let pressesReturn = ((try? arguments.optionalBool("press_enter")) ?? nil) ?? false
            return (typingLine(characters: text.count, lineBreaks: text.filter(\.isNewline).count,
                               pressesReturn: pressesReturn), symbol)

        case .pressKey:
            // A key on its own reads better by name: "Pressed Return" rather than "Pressed ↩".
            if let presses = try? KeyPresses(arguments) { return (presses.done, symbol) }
            let keys = ((try? arguments.optionalString("keys")) ?? nil) ?? ""
            return ("Pressed \(keys.isEmpty ? "a key" : ActionDescriber.preview(keys, limit: 30))", symbol)

        case .chooseMenu:
            let app = ActionDescriber.preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            let path = (try? MenuPath(arguments)).flatMap { path in
                path.titles.contains { ActionLabel.sharesWords($0, with: typed) } ? nil : path.shown
            }
            return ("Chose \(path ?? "something from a menu")" + (app.isEmpty ? "" : " in \(app)"), symbol)

        case .moveMouse:
            return (MouseMove.isByAmount(arguments) ? "Moved the mouse" : "Moved the pointer", symbol)

        case .openApp:
            let name = ActionDescriber.preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 40)
            return ("Opened \(name.isEmpty ? "an app" : name)", symbol)

        case .openURL:
            // The site only: the rest of an address can hold what was searched for.
            let address = ((try? arguments.optionalString("url")) ?? nil) ?? ""
            let host = URLComponents(string: address)?.host ?? ""
            return ("Opened \(host.isEmpty ? "a web page" : ActionDescriber.preview(host, limit: 50))", symbol)

        case .useApp:
            // Going back to the whole screen does nothing by itself.
            let name = ActionDescriber.preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return name.isEmpty ? nil : ("Worked in \(name) in the background", symbol)    // or in front after all: `workedInFront`

        case .bringToFront:
            let name = ActionDescriber.preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return ("Brought \(name.isEmpty ? "the app" : name) to the front", symbol)

        case .highlight:
            let items = ((try? arguments.optionalArray("items")) ?? nil) ?? []
            let first = items.first.flatMap { (try? ToolArguments($0).optionalString("label")) ?? nil }
            let label = typed.isEmpty ? ActionDescriber.preview(first ?? "", limit: 40) : ""
            var line = label.isEmpty ? "Showed you where to click" : "Circled “\(label)”"
            if !label.isEmpty, items.count > 1 { line += " and \(items.count - 1) more" }
            return (line, symbol)

        case .watchFor:
            let name = typed.isEmpty ? ActionDescriber.preview(((try? arguments.optionalString("name")) ?? nil) ?? "", limit: 40) : ""
            return (name.isEmpty ? "Began to watch the screen" : "Began to watch for “\(name)”", symbol)

        case .setTimer:
            if let seconds = (try? arguments.optionalDouble("seconds")) ?? nil { return ("Set a timer for \(WaitClock.length(seconds))", symbol) }
            let time = WaitWording.reminderTime(((try? arguments.optionalString("at")) ?? nil) ?? "")
            return (time.isEmpty ? "Set a timer" : "Set a reminder for \(time)", symbol)

        case .stopWaiting:
            return ("Stopped waiting", symbol)

        // Files by how many there are, never by name.
        case .listFiles: return ("Looked through a folder", symbol)
        case .readFile: return ("Read a file", symbol)
        case .changeFiles: return ((try? FileChangeInput(input)).map { FileWording.historyLine(FileCounts($0)) } ?? "Changed files", symbol)
        case .newFile: return ("Made a text file", symbol)
        case .undoFiles: return ("Undid the last change to files", symbol)

        case .learnTask:
            return ("Got ready to watch you do a task", symbol)

        case .startHelper:
            let name = ActionDescriber.preview(((try? arguments.optionalString("app")) ?? nil) ?? "", limit: 40)
            return (HelperWording.historyLine(app: name.isEmpty ? "an app" : name), symbol)
        }
    }

    /// The line with Claude's own words for the action, such as "Clicked: Opening Settings", as long as it has typed
    /// nothing in the request.
    static func wholeLine(toolName: String, input: JSONValue, typed: [String]) -> (text: String, symbol: String)? {
        guard let line = line(toolName: toolName, input: input, typed: typed) else { return nil }
        guard typed.isEmpty, let label = label(toolName: toolName, input: input) else { return line }
        return ("\(line.text): \(label)", line.symbol)
    }

    /// For use_app, when the user was in that app themselves, and Claude went on right there.
    static func workedInFront(_ app: String) -> String { "Worked in \(ActionDescriber.preview(app, limit: 40))" }

    /// Claude's own words for an action whose line says little by itself, such as "Opening Settings" for
    /// a click. None for typing: they could say what was typed.
    static func label(toolName: String, input: JSONValue) -> String? {
        switch ToolName(rawValue: ActionDescriber.shortName(toolName)) {
        case .click, .drag, .scroll, .pressKey, .moveMouse: return ActionLabel.given(in: ToolArguments(input))
        default: return nil
        }
    }

    /// What an action types, only to keep it out of the lines. A helper's task can hold what that is to type.
    static func typedText(toolName: String, input: JSONValue) -> String? {
        let argument: String
        switch ToolName(rawValue: ActionDescriber.shortName(toolName)) {
        case .typeText: argument = "text"
        case .startHelper: argument = "task"
        default: return nil
        }
        return ((try? ToolArguments(input).optionalString(argument)) ?? nil).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "Typed text (12 characters)", never the text itself.
    static func typingLine(characters: Int, lineBreaks: Int, pressesReturn: Bool) -> String {
        // Nothing to type at all: Return, if that was asked for, and otherwise nothing was pressed.
        guard characters > 0 else { return pressesReturn ? "Pressed Return" : "Tried to type nothing" }
        // Nothing but line breaks: only Return was pressed.
        if lineBreaks >= characters {
            let returns = lineBreaks + (pressesReturn ? 1 : 0)
            return returns <= 1 ? "Pressed Return" : "Pressed Return \(returns) times"
        }
        let line = "Typed text (\(characters) character\(characters == 1 ? "" : "s"))"
        return pressesReturn ? line + " and pressed Return" : line
    }

    /// `text` without the space around it, cut at a word near `limit` characters.
    static func shortened(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let cut = trimmed.prefix(limit)
        let atWord = cut.lastIndex(where: \.isWhitespace).map { cut[..<$0] } ?? cut
        let kept = atWord.count > limit / 2 ? atWord : cut
        return kept.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// The mode's name, from what `HistoryEntry.mode` holds.
    static func modeTitle(_ mode: String) -> String {
        switch mode {
        case "act": return "Do it for me"
        case "guide": return "Show me how"
        case "answer": return "Just answer"
        case "": return "Do it for me"
        default: return mode.prefix(1).uppercased() + mode.dropFirst()
        }
    }

    static func modeSymbol(_ mode: String) -> String {
        switch mode {
        case "guide": return "scope"
        case "answer": return "text.bubble"
        default: return "cursorarrow.click.2"
        }
    }

    /// Said rather than typed, as the History window and a copied request say.
    static let spokenFact = "Spoken"
    /// Shown to Wingsuit once, rather than asked for.
    static let taughtFact = "Taught"

    /// "With 2 attachments", or nil without any. What they were is never kept.
    static func attachmentsFact(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "With 1 attachment" : "With \(count) attachments"
    }

    /// What the user added while Claude was working on it, as the detail and a copied request say it.
    static let additionsTitle = "Added while Claude worked"
    static func additionLine(_ text: String) -> String { "\(additionsTitle): \(text)" }

    /// The whole entry as plain text, for the clipboard. `when` is its date, written out.
    static func summary(of entry: HistoryEntry, when: String) -> String {
        var lines = [entry.text] + entry.additions.map(additionLine) + [""]
        let facts = [modeTitle(entry.mode), when, entry.spoken ? spokenFact : "", entry.origin == .taught ? taughtFact : "",
                     attachmentsFact(entry.attachments) ?? "",
                     entry.model, entry.instant && entry.outcome.isDone ? InstantWording.doneInstantly : entry.outcome.title].filter { !$0.isEmpty }
        lines.append(facts.joined(separator: " · "))
        if let reason = entry.outcome.reason { lines.append(reason) }
        if !entry.actions.isEmpty {
            lines += ["", "What Wingsuit did:"]
            lines += entry.actions.map { action -> String in
                switch action.state {
                case .done: return "• \(action.text)"
                case .failed: return "• \(action.text) (didn’t work)"
                case .notDone: return "• \(action.text) (not done)"
                }
            }
            if entry.moreActions > 0 { lines.append("• and \(entry.moreActions) more") }
        }
        if !entry.reply.isEmpty {
            lines += ["", entry.instant ? "Answer:" : "Claude’s reply:", entry.reply]
        }
        return lines.joined(separator: "\n")
    }
}
