import Foundation

// Unit tests for the request history, saved requests and done notifications.
// Called from main.swift.

func runHistoryTests() {
    testHistoryWording()
    testHistoryDraft()
    testHistoryLog()
    testHistoryKeeping()
    testHistoryDays()
    testSavedRequests()
    testDoneNotices()
}

private func tool(_ name: String) -> String { ToolCatalog.qualifiedPrefix + name }

private func line(_ name: String, _ input: String) -> String? {
    HistoryWording.line(toolName: tool(name), input: json(input))?.text
}

private func entry(_ text: String, _ date: Date, id: UUID = UUID(), reply: String = "",
                   actions: [HistoryAction] = []) -> HistoryEntry {
    HistoryEntry(id: id, date: date, text: text, mode: "act", model: "Sonnet 5.5", reply: reply, actions: actions)
}

private func testHistoryWording() {
    section("History: what Wingsuit did, in a line each")
    expectEqual(line("click", #"{"x":1,"y":2}"#), "Clicked")
    expectEqual(line("click", #"{"x":1,"y":2,"clicks":2}"#), "Double-clicked")
    expectEqual(line("click", #"{"x":1,"y":2,"clicks":3}"#), "Triple-clicked")
    expectEqual(line("click", #"{"x":1,"y":2,"button":"right"}"#), "Right-clicked")
    expectEqual(line("click", #"{"x":1,"y":2,"modifiers":["cmd","shift"]}"#), "Shift-Command-clicked")
    expectEqual(line("click", #"{"x":1,"y":2,"modifiers":["alt"],"clicks":2}"#), "Option-double-clicked")
    expectEqual(line("drag", #"{"from_x":1,"from_y":2,"to_x":3,"to_y":4}"#), "Dragged")
    expectEqual(line("scroll", #"{"x":1,"y":2,"direction":"down"}"#), "Scrolled down")
    expectEqual(line("scroll", #"{"x":1,"y":2,"direction":"sideways"}"#), "Scrolled")
    expectEqual(line("press_key", #"{"keys":"cmd+t"}"#), "Pressed ⌘T")
    expectEqual(line("press_key", #"{"keys":"cmd+shift+z"}"#), "Pressed ⇧⌘Z")
    expectEqual(line("press_key", #"{"keys":"return"}"#), "Pressed Return", "a key on its own, by name")
    expectEqual(line("press_key", #"{"keys":"down","repeat":3}"#), "Pressed Down Arrow 3 times")
    expectEqual(line("press_key", #"{"keys":"a"}"#), "Pressed A")
    expectEqual(line("move_mouse", #"{"x":1,"y":2}"#), "Moved the pointer")
    expectEqual(line("open_app", #"{"name":"Safari"}"#), "Opened Safari")
    expectEqual(line("open_app", #"{}"#), "Opened an app")
    expectEqual(line("open_url", #"{"url":"https://www.google.com/search?q=my+private+question"}"#), "Opened www.google.com",
                "only the site, never what was searched for")
    expectEqual(line("open_url", #"{"url":"not an address"}"#), "Opened a web page")
    expectEqual(line("highlight", #"{"items":[{"x":1,"y":2,"label":"Apple menu"}]}"#), "Circled “Apple menu”")
    expectEqual(line("highlight", #"{"items":[{"x":1,"y":2,"label":"File"},{"x":3,"y":4,"label":"Save"}]}"#),
                "Circled “File” and 1 more")
    expectEqual(line("highlight", #"{"items":[{"x":1,"y":2}]}"#), "Showed you where to click")
    expectEqual(line("screenshot", #"{}"#), nil, "looking is not doing")
    expectEqual(line("wait", #"{"seconds":1}"#), nil)
    expectEqual(line("clear_highlights", #"{}"#), nil)
    expectEqual(line("request_approval", #"{"action":"Send it"}"#), nil, "questions get a line once answered")
    expectEqual(line("unknown_tool", #"{}"#), nil)
    expectEqual(HistoryWording.line(toolName: "click", input: json(#"{"x":1,"y":2}"#))?.text, "Clicked",
                "the short name works too")
    expectEqual(HistoryWording.line(toolName: tool("click"), input: json("{}"))?.symbol, "cursorarrow.click")

    // Typing: how much, never what.
    let typed = line("type_text", #"{"text":"my secret password 123"}"#)
    expectEqual(typed, "Typed text (22 characters)")
    expect(!(typed ?? "").contains("secret"), "the typed text itself is never in the line")
    expectEqual(line("type_text", #"{"text":"x","press_enter":true}"#), "Typed text (1 character) and pressed Return")
    expectEqual(line("type_text", "{\"text\":\"\\n\"}"), "Pressed Return")
    expectEqual(line("type_text", "{\"text\":\"\\n\\n\",\"press_enter\":true}"), "Pressed Return 3 times")
    expectEqual(HistoryWording.typingLine(characters: 0, lineBreaks: 0, pressesReturn: false), "Tried to type nothing",
                "nothing to type and nothing pressed: no Return was pressed")
    expectEqual(HistoryWording.typingLine(characters: 0, lineBreaks: 0, pressesReturn: true), "Pressed Return",
                "nothing to type, then Return")
    expectEqual(line("type_text", #"{"text":""}"#), "Tried to type nothing", "an empty text, which Wingsuit refuses")
    expectEqual(line("type_text", #"{}"#), "Tried to type nothing", "no text at all")
    expectEqual(line("type_text", #"{"text":"","press_enter":true}"#), "Pressed Return")
    expectEqual(HistoryWording.typingLine(characters: 1, lineBreaks: 1, pressesReturn: false), "Pressed Return")
    expectEqual(HistoryWording.typingLine(characters: 3, lineBreaks: 1, pressesReturn: false), "Typed text (3 characters)")

    section("History: shortening and names")
    expectEqual(HistoryWording.shortened("  short  ", limit: 10), "short")
    expectEqual(HistoryWording.shortened("one two three four five", limit: 12), "one two…", "cut at a word")
    expectEqual(HistoryWording.shortened("abcdefghijklmnop", limit: 5), "abcde…", "a word longer than the limit is cut")
    expectEqual(HistoryWording.modeTitle("act"), "Do it for me")
    expectEqual(HistoryWording.modeTitle("guide"), "Show me how")
    expectEqual(HistoryWording.modeTitle("answer"), "Just answer")
    expectEqual(HistoryWording.modeTitle("later"), "Later", "a mode added later still reads back")
    expectEqual(HistoryWording.modeSymbol("guide"), "scope")
    expectEqual(HistoryWording.modeSymbol("act"), "cursorarrow.click.2")
    expectEqual(RequestOutcome.done.title, "Done")
    expectEqual(RequestOutcome.stopped.title, "Stopped")
    expectEqual(RequestOutcome.didNotFinish("Stopped, because your Mac was locked.").title, "Didn’t finish")
    expectEqual(RequestOutcome.failed("Couldn't reach Claude.").title, "Failed")
    expectEqual(RequestOutcome.failed("Couldn't reach Claude.").reason, "Couldn't reach Claude.")
    expectEqual(RequestOutcome.didNotFinish("").reason, nil)
    expectEqual(RequestOutcome.stopped.reason, nil)
}

private func testHistoryDraft() {
    section("History: putting a request together as it happens")
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var draft = HistoryDraft(text: "Open Safari and search", mode: "act", date: start)
    draft.actionStarted(id: "t1", toolName: tool("screenshot"), input: json("{}"))
    draft.actionStarted(id: "t2", toolName: tool("open_app"), input: json(#"{"name":"Safari"}"#))
    draft.actionEnded(id: "t1", state: .done)
    draft.actionEnded(id: "t2", state: .done)
    draft.actionStarted(id: "t3", toolName: tool("type_text"), input: json(#"{"text":"banana bread","press_enter":true}"#))
    draft.actionEnded(id: "t3", state: .failed)
    draft.approvalAnswered(.allowed)
    draft.actionStarted(id: "t4", toolName: tool("click"), input: json(#"{"x":1,"y":2}"#))
    draft.approvalAnswered(.denied)
    draft.approvalAnswered(.noAnswer)
    let done = draft.finish(outcome: .done, reply: "  I opened Safari.  ", model: "Sonnet 5.5")
    expectEqual(done.actions.map(\.text), ["Opened Safari", "Typed text (12 characters) and pressed Return",
                                           "Asked for your OK, and you allowed it", "Clicked",
                                           "Asked for your OK, and you didn’t allow it", "Asked for your OK, with no answer"])
    expectEqual(done.actions.map(\.state), [.done, .failed, .done, .done, .notDone, .notDone],
                "an action that never reported back counts as done when the request was")
    expectEqual(done.reply, "I opened Safari.")
    expectEqual(done.model, "Sonnet 5.5")
    expectEqual(done.outcome, .done)
    expectEqual(done.date, start)
    expectEqual(done.text, "Open Safari and search")
    expectEqual(done.mode, "act")

    var stopped = HistoryDraft(text: "Tidy up", mode: "act", date: start)
    stopped.actionStarted(id: "a", toolName: tool("click"), input: json(#"{"x":1,"y":2}"#))
    stopped.actionEnded(id: "unknown", state: .failed)
    let ended = stopped.finish(outcome: .stopped, reply: "", model: "")
    expectEqual(ended.actions.map(\.state), [.notDone], "cut short by Stop: not done")
    expectEqual(ended.outcome, .stopped)
    expectEqual(ended.model, "", "no model known")

    // The next step in "Show me how" goes on the same entry.
    var next = HistoryDraft(continuing: done)
    next.actionStarted(id: "h1", toolName: tool("highlight"), input: json(#"{"items":[{"x":1,"y":2,"label":"Search"}]}"#))
    next.actionEnded(id: "h1", state: .done)
    let continued = next.finish(outcome: .done, reply: "", model: "")
    expectEqual(continued.id, done.id, "the same entry")
    expectEqual(continued.actions.count, done.actions.count + 1)
    expectEqual(continued.actions.last?.text, "Circled “Search”")
    expectEqual(continued.reply, "I opened Safari.", "a next step with nothing new to say keeps the last words")
    expectEqual(continued.model, "Sonnet 5.5")
    var again = HistoryDraft(continuing: continued)
    let failedStep = again.finish(outcome: .failed("Couldn't reach Claude."), reply: "Now click Search.", model: "Opus 5.5")
    expectEqual(failedStep.reply, "Now click Search.")
    expectEqual(failedStep.model, "Opus 5.5")
    expectEqual(failedStep.outcome, .failed("Couldn't reach Claude."))

    // Very long requests stay a reasonable size.
    var busy = HistoryDraft(text: "Lots", mode: "act", date: start)
    for index in 0..<(HistoryDraft.maximumActions + 25) {
        busy.actionStarted(id: "k\(index)", toolName: tool("press_key"), input: json(#"{"keys":"down"}"#))
        busy.actionEnded(id: "k\(index)", state: .done)
    }
    let long = busy.finish(outcome: .done, reply: String(repeating: "word ", count: 2000), model: "")
    expectEqual(long.actions.count, HistoryDraft.maximumActions)
    expectEqual(long.moreActions, 25, "the rest are counted")
    expect(long.reply.count <= HistoryDraft.maximumReply + 1 && long.reply.hasSuffix("…"), "a long reply is shortened: \(long.reply.count)")

    // The words that were typed are never kept anywhere in the entry.
    var secret = HistoryDraft(text: "Log me in", mode: "act", date: start)
    secret.actionStarted(id: "s", toolName: tool("type_text"), input: json(#"{"text":"hunter2-very-secret"}"#))
    secret.actionStarted(id: "q", toolName: tool("request_approval"), input: json(#"{"action":"Type “hunter2-very-secret”"}"#))
    secret.approvalAnswered(.allowed)
    let kept = HistoryLog(entries: [secret.finish(outcome: .done, reply: "Signed in.", model: "")])
    let written = String(decoding: kept.encoded(), as: UTF8.self)
    expect(!written.contains("hunter2"), "typed text never reaches the file: \(written)")
    expect(written.contains("Typed text (19 characters)"), "only how long it was")
}

private func testHistoryLog() {
    section("History: newest first, at most 300")
    let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var log = HistoryLog()
    let first = entry("first", base)
    log.record(first)
    log.record(entry("second", base.addingTimeInterval(60)))
    expectEqual(log.entries.map(\.text), ["second", "first"])
    var changed = first
    changed.reply = "changed"
    log.record(changed)
    expectEqual(log.entries.map(\.text), ["second", "first"], "recording a kept entry again changes it in place")
    expectEqual(log.entry(id: first.id)?.reply, "changed")
    expect(log.update(changed), "an entry that is kept can be changed")
    expect(!log.update(entry("gone", base)), "one that isn't can't")
    log.remove(id: first.id)
    expectEqual(log.entries.map(\.text), ["second"])
    log.removeAll()
    expect(log.entries.isEmpty)

    for index in 0..<(HistoryLog.limit + 5) {
        log.record(entry("request \(index)", base.addingTimeInterval(Double(index))))
    }
    expectEqual(log.entries.count, HistoryLog.limit, "never more than \(HistoryLog.limit)")
    expectEqual(log.entries.first?.text, "request \(HistoryLog.limit + 4)", "the newest is first")
    expectEqual(log.entries.last?.text, "request 5", "the oldest went")
    let crowded = HistoryLog(entries: (0..<400).map { entry("old \($0)", base) })
    expectEqual(crowded.entries.count, HistoryLog.limit, "too many from a file are cut back too")
    let twice = UUID()
    let doubled = HistoryLog(entries: [entry("a", base, id: twice), entry("b", base, id: twice)])
    expectEqual(doubled.entries.map(\.text), ["a"], "the same entry twice is kept once")

    section("History: finding requests")
    let found = [
        entry("Tidy my Downloads", base, reply: "I sorted 12 files."),
        entry("Résumé to PDF", base, actions: [HistoryAction(text: "Opened Pages", symbol: "macwindow", state: .done)]),
        entry("Find a recipe", base, reply: "Here is a banana bread recipe."),
    ]
    expectEqual(HistoryLog.matching("", in: found).count, 3, "nothing typed: all of them")
    expectEqual(HistoryLog.matching("  ", in: found).count, 3)
    expectEqual(HistoryLog.matching("downloads", in: found).map(\.text), ["Tidy my Downloads"], "any case")
    expectEqual(HistoryLog.matching("resume", in: found).map(\.text), ["Résumé to PDF"], "accents don't matter")
    expectEqual(HistoryLog.matching("pages", in: found).map(\.text), ["Résumé to PDF"], "what was done is searched")
    expectEqual(HistoryLog.matching("banana", in: found).map(\.text), ["Find a recipe"], "and the reply")
    expectEqual(HistoryLog.matching("tidy files", in: found).map(\.text), ["Tidy my Downloads"], "every word must be there")
    expectEqual(HistoryLog.matching("tidy banana", in: found).count, 0)

    section("History: which request is selected when the list changes")
    let older = entry("Older", base)
    let middle = entry("Tidy my Downloads", base.addingTimeInterval(60))
    let newest = entry("Newest", base.addingTimeInterval(120))
    let before = [newest, middle, older]
    let ended = entry("Just ended", base.addingTimeInterval(180))
    let endedTidy = entry("Tidy my Desktop", base.addingTimeInterval(180))
    func select(_ old: [HistoryEntry], _ new: [HistoryEntry], _ selected: HistoryEntry?, _ query: String = "") -> UUID? {
        HistoryLog.selection(after: old, new, selected: selected?.id, query: query)
    }
    expectEqual(select(before, [ended] + before, newest), ended.id, "on the newest request, a request that has just ended is shown")
    expectEqual(select(before, [ended] + before, nil), ended.id, "and with nothing selected")
    expectEqual(select(before, [ended] + before, middle), middle.id, "reading another request, the user stays there")
    expectEqual(select(before, [ended] + before, middle, "downloads"), middle.id,
                "a request the search hides doesn't take the selection away")
    expectEqual(select(before, [ended] + before, nil, "downloads"), middle.id, "nor with nothing selected")
    expectEqual(select(before, [endedTidy] + before, middle, "tidy"), endedTidy.id,
                "one the search shows is selected, if the user was on the newest one shown")
    expectEqual(select(before, [ended, endedTidy] + before, middle, "tidy"), endedTidy.id,
                "even when it isn't the newest of all")
    expectEqual(select([], [ended], nil), ended.id, "the first request ever")
    expectEqual(select(before, [newest, older], middle), older.id, "a deleted request makes way for the one below")
    expectEqual(select(before, [newest, middle], older), middle.id, "or, at the bottom, the one above")
    expectEqual(select(before, [], older), nil, "nothing left, nothing selected")
    expectEqual(select(before, before, middle), middle.id, "nothing changed")
    var updated = middle
    updated.reply = "Sorted 12 files."
    expectEqual(select(before, [newest, updated, older], middle), middle.id, "a request changed in place stays selected")
    expectEqual(select(before, before, middle, "nothing matches this"), nil, "nothing shown, nothing selected")

    section("History: copied as text")
    let copied = HistoryWording.summary(of: HistoryEntry(date: base, text: "Tidy my Downloads", mode: "act", model: "Sonnet 5.5",
                                                         outcome: .didNotFinish("Stopped, because your Mac was locked."),
                                                         reply: "I sorted some.",
                                                         actions: [HistoryAction(text: "Opened Finder", symbol: "macwindow", state: .done),
                                                                   HistoryAction(text: "Clicked", symbol: "x", state: .failed),
                                                                   HistoryAction(text: "Dragged", symbol: "x", state: .notDone)],
                                                         moreActions: 2),
                                            when: "Today at 3:42 PM")
    expectEqual(copied, """
        Tidy my Downloads

        Do it for me · Today at 3:42 PM · Sonnet 5.5 · Didn’t finish
        Stopped, because your Mac was locked.

        What Wingsuit did:
        • Opened Finder
        • Clicked (didn’t work)
        • Dragged (not done)
        • and 2 more

        Claude’s reply:
        I sorted some.
        """)
    expectEqual(HistoryWording.summary(of: HistoryEntry(date: base, text: "Hi", mode: "guide"), when: "Now"),
                "Hi\n\nShow me how · Now · Done", "nothing more than there is")
}

private func testHistoryKeeping() {
    section("History: kept in a file")
    let base = Date(timeIntervalSinceReferenceDate: 800_000_123.456)
    let original = HistoryLog(entries: [
        HistoryEntry(date: base, text: "Tidy my Downloads", mode: "act", model: "Sonnet 5.5", outcome: .done,
                     reply: "Done.", actions: [HistoryAction(text: "Opened Finder", symbol: "macwindow", state: .done)]),
        HistoryEntry(date: base.addingTimeInterval(-60), text: "How do I share?", mode: "guide", outcome: .stopped),
        HistoryEntry(date: base.addingTimeInterval(-120), text: "Lock", mode: "act",
                     outcome: .didNotFinish("Stopped, because your Mac was locked.")),
        HistoryEntry(date: base.addingTimeInterval(-180), text: "Fail", mode: "answer", outcome: .failed("Couldn't reach Claude."),
                     moreActions: 4),
    ])
    let reread = HistoryLog.decoded(from: original.encoded())
    expectEqual(reread, original, "everything reads back as it was, dates exactly")

    expect(HistoryLog.decoded(from: Data("not json at all".utf8)) == nil, "a damaged file is noticed")
    expect(HistoryLog.decoded(from: Data()) == nil, "so is an empty one")
    expect(HistoryLog.decoded(from: Data(#"{"entries": 5}"#.utf8)) == nil, "and one that holds something else")

    let date = 800_000_000.0
    let partly = """
    {"version": 1, "entries": [
      {"text": "kept", "date": \(date), "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "mode": "act",
       "outcome": {"kind": "teleported", "reason": "Something new"},
       "actions": [{"text": "Clicked", "state": "exploded"}, {"oops": 1}, {"text": "Typed text (3 characters)", "symbol": "keyboard", "state": "failed"}]},
      {"date": \(date)},
      "nonsense",
      {"text": "no date"},
      {"text": "bare", "date": \(date + 1), "id": "not a uuid", "future": true}
    ], "later": "ignored"}
    """
    let lenient = HistoryLog.decoded(from: Data(partly.utf8))
    expectEqual(lenient?.entries.map(\.text), ["kept", "bare"], "damaged requests are left out, the others kept")
    expectEqual(lenient?.entries.first?.outcome, .didNotFinish("Something new"), "an outcome from a later version did not simply finish")
    expectEqual(lenient?.entries.first?.actions.map(\.text), ["Clicked", "Typed text (3 characters)"])
    expectEqual(lenient?.entries.first?.actions.map(\.state), [.done, .failed])
    expectEqual(lenient?.entries.first?.actions.first?.symbol, "circle")
    expectEqual(lenient?.entries.last?.mode, "", "what is missing is left empty")
    expectEqual(lenient?.entries.last?.outcome, .done)
    expect(lenient?.entries.last?.id != nil)
}

private func testHistoryDays() {
    section("History: grouped by day")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
    let locale = Locale(identifier: "en_US")
    func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }
    let now = at(2026, 12, 21, 15, 30)    // a Monday
    let entries = [
        entry("this morning", at(2026, 12, 21, 9)),
        entry("just now", at(2026, 12, 21, 15, 20)),
        entry("last night", at(2026, 12, 20, 23, 59)),
        entry("thursday", at(2026, 12, 17, 12)),
        entry("a week ago", at(2026, 12, 14, 12)),
        entry("last year", at(2025, 7, 4, 12)),
        entry("just after midnight", at(2026, 12, 21, 0, 1)),
    ]
    let days = HistoryLog.days(entries, now: now, calendar: calendar, locale: locale)
    expectEqual(days.map(\.title), ["Today", "Yesterday", "Thursday", "Monday, December 14", "July 4, 2025"])
    expectEqual(days.first?.entries.map(\.text), ["just now", "this morning", "just after midnight"], "the latest first")
    expectEqual(days.dropFirst().first?.entries.map(\.text), ["last night"])
    expect(HistoryLog.days([], now: now, calendar: calendar, locale: locale).isEmpty)
    expectEqual(HistoryLog.dayTitle(at(2026, 12, 22, 9), now: now, calendar: calendar, locale: locale), "Tuesday, December 22",
                "a date ahead of the clock gets its date")
}

private func testSavedRequests() {
    section("Saved requests: adding")
    var list = SavedRequestList()
    let added = list.add(name: "", text: "  Tidy my Downloads  ", mode: "act")
    guard case .added(let tidy) = added else {
        expect(false, "a request can be saved: \(added)")
        return
    }
    expectEqual(tidy.name, "Tidy my Downloads", "with no name, it is named after its words")
    expectEqual(tidy.text, "Tidy my Downloads", "without the space around it")
    expectEqual(list.add(name: "Again", text: "tidy   MY downloads", mode: "act"), .alreadySaved(tidy),
                "the same words in the same mode are not saved twice")
    guard case .added(let guide) = list.add(name: "Show me", text: "Tidy my Downloads", mode: "guide") else {
        expect(false, "the same words in another mode are another request")
        return
    }
    expectEqual(list.add(name: "x", text: " \n ", mode: "act"), .empty, "no words, nothing to save")
    expectEqual(SavedRequest.defaultName(for: "Go through the photos in my Downloads folder and pick out the ones from the ski trip"),
                "Go through the photos in my Downloads folder and pick out…", "a long request gets its first words as a name")
    expectEqual(SavedRequest.defaultName(for: "Two\nlines"), "Two lines")
    expectEqual(SavedRequest.cleanName(String(repeating: "long ", count: 40), text: "t").count <= SavedRequest.longestName + 1, true)
    expectEqual(SavedRequest.cleanName("  ", text: "Open Mail"), "Open Mail")

    for index in list.items.count..<SavedRequestList.limit {
        _ = list.add(name: "", text: "Request \(index)", mode: "act")
    }
    expectEqual(list.items.count, SavedRequestList.limit)
    expect(list.isFull)
    expectEqual(list.add(name: "", text: "One too many", mode: "act"), .full, "at most \(SavedRequestList.limit)")
    expectEqual(list.add(name: "", text: "Tidy my Downloads", mode: "act"), .alreadySaved(tidy), "a saved one is found even when full")

    section("Saved requests: changing, moving, removing")
    expect(list.update(id: tidy.id, name: "Tidy", text: "Tidy my Downloads folder", mode: "guide"))
    expectEqual(list.item(id: tidy.id), SavedRequest(id: tidy.id, name: "Tidy", text: "Tidy my Downloads folder", mode: "guide"))
    expect(list.update(id: tidy.id, name: "", text: "Sort my Desktop", mode: "act"))
    expectEqual(list.item(id: tidy.id)?.name, "Sort my Desktop", "an emptied name is the words again")
    expect(!list.update(id: tidy.id, name: "Empty", text: "  ", mode: "act"), "the words can't be emptied")
    expect(!list.update(id: UUID(), name: "Gone", text: "x", mode: "act"), "a request that is gone can't be changed")

    expectEqual(list.items.first?.id, tidy.id)
    expect(!list.move(id: tidy.id, by: -1), "the first can't go up")
    expect(list.move(id: tidy.id, by: 1))
    expectEqual(list.items.map(\.id).prefix(2), [guide.id, tidy.id], "moved down one")
    expect(list.move(id: tidy.id, by: -1))
    expectEqual(list.items.first?.id, tidy.id, "and back up")
    let last = list.items[list.items.count - 1].id
    expect(!list.move(id: last, by: 1), "the last can't go down")
    expect(!list.move(id: UUID(), by: 1))
    list.remove(id: guide.id)
    expectEqual(list.items.count, SavedRequestList.limit - 1)
    expect(list.item(id: guide.id) == nil)
    expect(!list.isFull, "there is room again")

    section("Saved requests: kept")
    let reread = SavedRequestList.decoded(from: list.encoded())
    expectEqual(reread, list, "they read back as they were, in order")
    expectEqual(SavedRequestList.decoded(from: Data("garbage".utf8)).items, [], "a damaged list is an empty one")
    let messy = """
    [{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "  ", "text": "Open Mail", "mode": "act"},
     {"name": "no words", "text": "   "},
     {"name": "no text at all"},
     7,
     {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "same id", "text": "Other", "mode": "act"},
     {"text": "No id or mode"}]
    """
    let lenient = SavedRequestList.decoded(from: Data(messy.utf8))
    expectEqual(lenient.items.map(\.name), ["Open Mail", "No id or mode"], "damaged ones and a second copy are left out")
    expectEqual(lenient.items.last?.mode, "")
    let many = (0..<40).map { SavedRequest(name: "n\($0)", text: "t\($0)", mode: "act") }
    expectEqual(SavedRequestList.decoded(from: SavedRequestList(items: many).encoded()).items.count, SavedRequestList.limit)
}

private func testDoneNotices() {
    section("Done notifications: when")
    let reply = "I moved 12 files into folders."
    expect(DoneNotice.afterRequest(.done, reply: reply, request: "Tidy", chatIsSeen: true, isOn: true, doneSoundPlays: false) == nil,
           "none while the chat can be seen: it says it all")
    expect(DoneNotice.afterRequest(.done, reply: reply, request: "Tidy", chatIsSeen: false, isOn: false, doneSoundPlays: false) == nil,
           "none when switched off")
    expect(DoneNotice.forApproval(request: "Tidy", chatIsSeen: true, isOn: true, approvalSoundPlays: false) == nil)
    expect(DoneNotice.forApproval(request: "Tidy", chatIsSeen: false, isOn: false, approvalSoundPlays: false) == nil)

    section("Done notifications: what they say")
    expectEqual(DoneNotice.afterRequest(.done, reply: reply, request: "Tidy my Downloads", chatIsSeen: false, isOn: true, doneSoundPlays: false),
                DoneNotice(kind: .done, title: "Done", subtitle: "Tidy my Downloads", body: reply, playsSound: true))
    expectEqual(DoneNotice.afterRequest(.done, reply: reply, request: "Tidy", chatIsSeen: false, isOn: true, doneSoundPlays: true)?.playsSound,
                false, "silent when Wingsuit's own done sound plays")
    expectEqual(DoneNotice.afterRequest(.done, reply: "  ", request: "Tidy my Downloads", chatIsSeen: false, isOn: true, doneSoundPlays: false)?.body,
                "Claude finished “Tidy my Downloads”.", "with nothing said, it says what was finished")
    let long = String(repeating: "All done here. ", count: 40)
    let longBody = DoneNotice.afterRequest(.done, reply: long, request: "x", chatIsSeen: false, isOn: true, doneSoundPlays: false)?.body ?? ""
    expect(longBody.hasPrefix("All done here.") && longBody.count <= DoneNotice.longestBody + 1, "the start of a long reply: \(longBody.count)")
    let longRequest = String(repeating: "word ", count: 50)
    expect((DoneNotice.afterRequest(.done, reply: reply, request: longRequest, chatIsSeen: false, isOn: true,
                                    doneSoundPlays: false)?.subtitle.count ?? 0) <= DoneNotice.longestSubtitle + 1, "a long request is shortened")

    let asked = DoneNotice.afterRequest(.done, reply: "I found two files named report. Which one should I open?", request: "Open my report",
                                        chatIsSeen: false, isOn: true, doneSoundPlays: false)
    expectEqual(asked?.kind, .needsAnswer, "a reply that asks something waits for an answer")
    expectEqual(asked?.title, "Claude needs your answer")
    expectEqual(asked?.body, "I found two files named report. Which one should I open?", "a short reply is shown whole")
    let longQuestion = DoneNotice.afterRequest(.done, reply: long + "Should I also empty the Trash?", request: "x",
                                               chatIsSeen: false, isOn: true, doneSoundPlays: false)
    expectEqual(longQuestion?.body, "Should I also empty the Trash?", "after a long reply, the question itself")
    expectEqual(DoneNotice.afterRequest(.done, reply: "All set! Is there anything else you'd like me to do?", request: "x",
                                        chatIsSeen: false, isOn: true, doneSoundPlays: false)?.kind, .done,
                "“Anything else?” doesn't need an answer")

    section("Done notifications: a step to do in Show me how")
    let step = DoneNotice.afterRequest(.done, reply: "Click the Apple menu at the top left.", request: "Show me how to turn on Dark Mode",
                                       chatIsSeen: false, isOn: true, doneSoundPlays: false, showsStep: true)
    expectEqual(step, DoneNotice(kind: .step, title: "Your turn", subtitle: "Show me how to turn on Dark Mode",
                                 body: "Click the Apple menu at the top left.", playsSound: true),
                "a step to do isn't Done: it's the user's turn, with what to do")
    expectEqual(DoneNotice.afterRequest(.done, reply: "", request: "x", chatIsSeen: false, isOn: true, doneSoundPlays: true,
                                        showsStep: true)?.body, "Claude is showing you where on your screen.", "with nothing said")
    expectEqual(DoneNotice.afterRequest(.done, reply: "Click Appearance. Do you see it?", request: "x", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: true, showsStep: true)?.kind, .step, "the step comes before a question")
    expectEqual(DoneNotice.afterRequest(.done, reply: "Click it", request: "x", chatIsSeen: false, isOn: true, doneSoundPlays: true,
                                        showsStep: true)?.playsSound, false, "silent when the done sound plays")
    expect(DoneNotice.afterRequest(.done, reply: "Click it", request: "x", chatIsSeen: true, isOn: true, doneSoundPlays: false,
                                   showsStep: true) == nil, "none while the chat can be seen")
    expectEqual(DoneNotice.afterRequest(.failed("Couldn't reach Claude."), reply: "", request: "x", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: false, showsStep: true)?.kind, .didNotFinish, "a step that failed didn't finish")

    let stopped = DoneNotice.afterRequest(.stopped, reply: "", request: "Tidy my Downloads", chatIsSeen: false, isOn: true, doneSoundPlays: true)
    expectEqual(stopped, DoneNotice(kind: .stopped, title: "Stopped", subtitle: "Tidy my Downloads",
                                    body: "Claude stopped working on “Tidy my Downloads”.", playsSound: false),
                "stopped, quietly: the user did that")
    let locked = DoneNotice.afterRequest(.didNotFinish("Stopped, because your Mac was locked."), reply: "Working on it", request: "Tidy",
                                         chatIsSeen: false, isOn: true, doneSoundPlays: true)
    expectEqual(locked, DoneNotice(kind: .didNotFinish, title: "Didn’t finish", subtitle: "Tidy",
                                   body: "Stopped, because your Mac was locked.", playsSound: true), "with the reason")
    expectEqual(DoneNotice.afterRequest(.failed("Couldn't reach Claude."), reply: "", request: "Tidy", chatIsSeen: false, isOn: true,
                                        doneSoundPlays: false)?.body, "Couldn't reach Claude.")
    expectEqual(DoneNotice.afterRequest(.failed(""), reply: "", request: "", chatIsSeen: false, isOn: true, doneSoundPlays: false)?.body,
                "Claude couldn’t finish your request.")
    let approval = DoneNotice.forApproval(request: "Email Sam", chatIsSeen: false, isOn: true, approvalSoundPlays: true)
    expectEqual(approval?.kind, .needsAnswer)
    expectEqual(approval?.playsSound, false, "silent when the question's own sound plays")
    expectEqual(approval?.subtitle, "Email Sam")
    expect(approval?.body.contains("OK") == true)

    section("Done notifications: questions in a reply")
    expectEqual(DoneNotice.question(in: "Which one?"), "Which one?")
    expectEqual(DoneNotice.question(in: "Done. Want me to open it?\n"), "Want me to open it?")
    expectEqual(DoneNotice.question(in: "I see two.\nShould I use “Report final”?”)"), "Should I use “Report final”?”)")
    expectEqual(DoneNotice.question(in: "どちらにしますか？"), "どちらにしますか？")
    expectEqual(DoneNotice.question(in: "First line\nSecond line?"), "Second line?")
    expectEqual(DoneNotice.question(in: "Is it A? Or B?"), "Or B?")
    expectEqual(DoneNotice.question(in: "All done."), nil)
    expectEqual(DoneNotice.question(in: "Did that work? It should have."), nil, "only a reply that ends with a question")
    expectEqual(DoneNotice.question(in: ""), nil)
    expectEqual(DoneNotice.question(in: "?"), "?")
    expectEqual(DoneNotice.question(in: "Can I help with anything else?"), nil)
    expectEqual(DoneNotice.question(in: "Need any more help?"), nil)
}
