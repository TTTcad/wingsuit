import CoreGraphics
import Foundation

// Unit tests for the waiting lane: “tell me when…” and timers. What Claude may ask for, the times it gives, how
// what is waited for is kept, when Claude is asked to look, which window is watched, and all the words.
// Called from main.swift.

func runWaitingTests() {
    testTimesOfDay()
    testWaitOrders()
    testWaitList()
    testWatchPace()
    testLongWatches()
    testWindowChoice()
    testWhatIsOverAWindow()
    testWindowTrail()
    testOutOfSight()
    testHands()
    testWaitClock()
    testWaitTelling()
    testWaitStatus()
    testWaitPrompts()
    testWatchQuestion()
    testWaitingToolsEverywhere()
}

// MARK: - Helpers

/// Monday, December 21, 2026, 16:30:20 in Toronto.
private let now = Date(timeIntervalSince1970: 1_797_888_620)

private let toronto: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Toronto")!
    return calendar
}()

private let clock = WaitClock(calendar: toronto, locale: Locale(identifier: "en_US"))

/// The user's Mac puts a narrow space before AM and PM; the tests write a plain one.
private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
}

private func stamp(_ date: Date?) -> String {
    date.map { Prompts.timeStamp($0, timeZone: toronto.timeZone) } ?? "none"
}

private func due(_ text: String, now: Date = now) -> String {
    do {
        return stamp(try WaitTime.date(text, now: now, calendar: toronto))
    } catch {
        return "refused"
    }
}

private func problem(_ body: () throws -> Void) -> String {
    do {
        try body()
        return "no problem"
    } catch let error as CustomStringConvertible {
        return error.description
    } catch {
        return "\(error)"
    }
}

private func order(_ tool: ToolName, _ arguments: String) throws -> WaitOrder {
    try WaitOrder.read(tool, ToolArguments(json(arguments)), now: now, calendar: toronto)
}

private let safari = WatchedWindow(windowID: 71, processID: 400, bundleID: "com.apple.Safari", appName: "Safari", title: "Downloads")

private func watchWait(_ id: String = "w1", name: String = "Download in Safari", say: String = "your download has finished",
                       then: String? = nil, place: WatchedPlace = .window(safari), since: Date = now, minutes: Int = 60) -> Wait {
    Wait(id: id, name: name, say: say, then: then, since: since,
         kind: .watch(Watch(condition: "The download has finished", place: place, until: since.addingTimeInterval(Double(minutes) * 60), minutes: minutes)))
}

private func timerWait(_ id: String = "w2", name: String = "Oven", say: String = "Check the oven.", then: String? = nil,
                       seconds: Double? = 1200, due: Date? = nil, since: Date = now) -> Wait {
    Wait(id: id, name: name, say: say, then: then, since: since,
         kind: .timer(Countdown(due: due ?? since.addingTimeInterval(seconds ?? 0), seconds: seconds)))
}

/// A grey picture, changed from a plain one: so many pixels of it, from a place on, darker than before. It has only
/// a few of the pixels a real one has, as hours of looks are gone through here; how many must change stays the same.
private func glimpse(_ changes: [(at: Int, count: Int, shade: UInt8)] = [], title: String = "Downloads",
                     size: CGSize = CGSize(width: 960, height: 600)) -> Glimpse {
    var pixels = [UInt8](repeating: 220, count: 400)
    for change in changes {
        for index in 0..<change.count { pixels[(change.at + index) % pixels.count] = change.shade }
    }
    return Glimpse(signature: ScreenSignature(pixels: pixels), title: title, size: size)
}

/// Looks at `scene` for `seconds`, the way the app does, and says when Claude was asked. `questions`: how many each check takes.
private func checks(for seconds: Double, first: Glimpse?, scene: (Double) -> Glimpse, answerTakes: Double = 3, questions: Int = 1) -> [Double] {
    var time = 0.0
    var pace = WatchPace(seconds: seconds, startingAt: time, with: first)
    var asked: [Double] = []
    while time < seconds {
        time += pace.pause(at: time)
        let seen = scene(time)
        if pace.saw(seen, at: time) {
            asked.append(time)
            time += answerTakes
            pace.checksMade += questions
            pace.checked(seen, at: time)
        }
    }
    return asked
}

// MARK: - Times

private func testTimesOfDay() {
    section("Waiting: the time Claude gives for a reminder")
    expectEqual(stamp(now), "Monday 2026-12-21 16:30", "the tests' own clock")
    expectEqual(due("18:05"), "Monday 2026-12-21 18:05")
    expectEqual(due("9:15"), "Tuesday 2026-12-22 09:15", "a time that is over today is the one tomorrow")
    expectEqual(due("16:20"), "Tuesday 2026-12-22 16:20", "ten minutes ago too")
    expectEqual(due("16:31"), "Monday 2026-12-21 16:31")
    expectEqual(due("16:30"), "refused", "but one that has only just passed is not meant for tomorrow")
    expect(problem { _ = try WaitTime.date("16:30", now: now, calendar: toronto) }.contains("already 16:30"), "and Claude hears why")
    expectEqual(due("4:45 PM"), "Monday 2026-12-21 16:45", "a clock with AM and PM is understood")
    expectEqual(due("5pm"), "Monday 2026-12-21 17:00")
    expectEqual(due("12:10 a.m."), "Tuesday 2026-12-22 00:10")
    expectEqual(due("12 pm"), "Tuesday 2026-12-22 12:00")
    expectEqual(due("18h30"), "Monday 2026-12-21 18:30", "and the French way")
    expectEqual(due("18h"), "Monday 2026-12-21 18:00")
    expectEqual(due(" 18:05:30 "), "Monday 2026-12-21 18:05")
    expectEqual(due("2026-12-22 09:00"), "Tuesday 2026-12-22 09:00")
    expectEqual(due("2026-12-22T09:00"), "Tuesday 2026-12-22 09:00", "with a T between them")
    expectEqual(due("2026-12-22 at 9:00"), "refused")
    expectEqual(due("2026-12-28 16:30"), "Monday 2026-12-28 16:30", "a week ahead")
    expectEqual(due("2026-12-29 16:31"), "refused", "and no further")
    expect(problem { _ = try WaitTime.date("2027-01-15 09:00", now: now, calendar: toronto) }.contains("Reminders app"),
           "for later, Claude is told what to offer instead")
    expectEqual(due("2026-12-20 09:00"), "refused", "over")
    expect(problem { _ = try WaitTime.date("2026-12-20 09:00", now: now, calendar: toronto) }.contains("That time is over"))
    for text in ["", "soon", "9", "25:00", "12:60", "13 pm", "0 am", "2026-02-30 09:00", "2026-12-22", "16:30Z", "tomorrow 9:00", "16:3"] {
        expectEqual(due(text), "refused", "not a time: “\(text)”")
    }

    // The clocks go forward in the night of March 14, 2027: 9:00 is 9:00 all the same.
    let before = toronto.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 22))!
    let morning = try? WaitTime.date("09:00", now: before, calendar: toronto)
    expectEqual(stamp(morning), "Sunday 2027-03-14 09:00")
    expectEqual(morning?.timeIntervalSince(before), 10 * 3600, "an hour sooner than on other nights")
    // 2:30 doesn't exist that night: the next moment there is.
    expectEqual(due("02:30", now: before), "Sunday 2027-03-14 03:00", "a time the clocks skip")
}

// MARK: - What Claude asks for

private func testWaitOrders() {
    section("Waiting: what Claude asks for")
    do {
        let full = #"{"condition":" The download\n has finished ","app":"Safari","window":"Downloads","name":"Download in Safari","say":"It has finished.","then":"Open report.pdf","minutes":"30"}"#
        guard case .watch(let watch) = try order(.watchFor, full) else { return expect(false, "watch_for is an order to watch") }
        expectEqual(watch.condition, "The download has finished", "on one line")
        expectEqual([watch.app, watch.window, watch.name, watch.say, watch.then], ["Safari", "Downloads", "Download in Safari", "It has finished.", "Open report.pdf"])
        expectEqual(watch.minutes, 30, "a number sent as text is understood")

        guard case .watch(let bare) = try order(.watchFor, #"{"condition":"The render is done","app":" ","then":""}"#) else { return expect(false) }
        expectEqual([bare.app, bare.window, bare.then], [nil, nil, nil], "nothing but space is nothing")
        expectEqual(bare.name, "The render is done", "without a name, what is to happen names it")
        expectEqual(bare.say, "The render is done")
        expectEqual(bare.minutes, 60, "an hour, unless Claude says otherwise")

        guard case .watch(let long) = try order(.watchFor, #"{"condition":"x","name":"\#(String(repeating: "very ", count: 30))long","say":"y","minutes":5000}"#),
              case .watch(let short) = try order(.watchFor, #"{"condition":"x","name":"n","say":"y","minutes":0}"#) else { return expect(false) }
        expectEqual(long.minutes, 720, "twelve hours at most")
        expect(long.name.count <= WaitOrder.longestName + 1 && long.name.hasSuffix("…"), "a long name is cut: \(long.name)")
        expectEqual(short.minutes, 1)
    } catch {
        expect(false, "\(error)")
    }
    expect(problem { _ = try order(.watchFor, #"{"name":"n","say":"s"}"#) }.contains("condition"), "without a condition there is nothing to watch for")
    expect(problem { _ = try order(.watchFor, #"{"condition":"  ","name":"n","say":"s"}"#) }.contains("condition"))

    do {
        guard case .timer(let timer) = try order(.setTimer, #"{"seconds":1200,"name":"Oven","say":"Check the oven."}"#) else { return expect(false) }
        expectEqual(timer.due, now.addingTimeInterval(1200))
        expectEqual(timer.seconds, 1200)
        expectEqual([timer.name, timer.say, timer.then], ["Oven", "Check the oven.", nil])
        guard case .timer(let at) = try order(.setTimer, #"{"at":"18:00","then":"Open Mail"}"#) else { return expect(false) }
        expectEqual(stamp(at.due), "Monday 2026-12-21 18:00")
        expectEqual(at.seconds, nil, "at a time of day, it goes by the clock")
        expectEqual([at.name, at.say, at.then], [nil, nil, "Open Mail"])
        let instant = try TimerOrder(seconds: 300, name: "  tea ", now: now)
        expectEqual([instant.name, instant.say], ["tea", nil], "an instant command gives only a length and a name")
        expectEqual(instant.due, now.addingTimeInterval(300))
    } catch {
        expect(false, "\(error)")
    }
    expect(problem { _ = try order(.setTimer, #"{"name":"n","say":"s"}"#) }.contains("Give seconds"), "one of the two")
    expect(problem { _ = try order(.setTimer, #"{"seconds":60,"at":"18:00"}"#) }.contains("not both"), "but not both")
    expect(problem { _ = try order(.setTimer, #"{"seconds":0.2}"#) }.contains("at least 1 second"))
    expect(problem { _ = try order(.setTimer, #"{"seconds":-5}"#) }.contains("at least 1 second"))
    expect(problem { _ = try order(.setTimer, #"{"seconds":700000}"#) }.contains("7 days"))
    expect(problem { _ = try order(.setTimer, #"{"seconds":"soon"}"#) }.contains("must be a number"))

    func stopped(_ id: String) -> [String]? {
        guard let order = try? order(.stopWaiting, #"{"id":"\#(id)"}"#), case .stop(let ids) = order else { return ["refused"] }
        return ids
    }
    expectEqual(stopped("w2"), ["w2"])
    expectEqual(stopped(" W2 "), ["w2"])
    expectEqual(stopped("2"), ["w2"], "a number by itself is understood")
    expectEqual(stopped("w1, w3"), ["w1", "w3"])
    expectEqual(stopped("all"), nil)
    expectEqual(stopped("All of them"), nil)
    expectEqual(stopped(" - "), ["refused"])
    expect(problem { _ = try order(.stopWaiting, "{}") }.contains("id"))
    expect(problem { _ = try order(.click, "{}") }.contains("click"), "other tools don't wait for anything")
}

private func testWaitList() {
    section("Waiting: what is waited for")
    var list = WaitList()
    let watch = Wait.Kind.watch(Watch(condition: "x", place: .screen(1), until: now, minutes: 60))
    let timer = Wait.Kind.timer(Countdown(due: now, seconds: 5))
    expect(list.isEmpty)
    do {
        expectEqual(try list.add(name: "a", say: "A", then: nil, kind: watch, at: now).id, "w1")
        expectEqual(try list.add(name: "b", say: "B", then: "go", kind: timer, at: now).id, "w2")
        expectEqual(list.remove("w2")?.name, "b")
        expectEqual(try list.add(name: "c", say: "C", then: nil, kind: timer, at: now).id, "w3", "an id is never used for something else")
        expectEqual(list.remove("w2"), nil)
        expectEqual(list["w3"]?.name, "c")
        expectEqual(list["w9"], nil)
        for number in 0..<4 { try list.add(name: "\(number)", say: "", then: nil, kind: watch, at: now) }
    } catch {
        expect(false, "\(error)")
    }
    expect(problem { try list.add(name: "one more", say: "", then: nil, kind: watch, at: now) }.contains("already watches for 5 things"),
           "five things are watched for at once, at most")
    expect(list.noRoomToWatch != nil && list.noRoomForTimer == nil, "timers have room of their own")
    if var done = list["w1"] {
        done.happenedAt = now
        expect(list.update(done))
    }
    expect(list.noRoomToWatch == nil, "what has happened and waits for its turn takes no room")
    for _ in 0..<4 { _ = try? list.add(name: "t", say: "", then: nil, kind: timer, at: now) }
    expect(problem { try list.add(name: "one more", say: "", then: nil, kind: timer, at: now) }.contains("5 timers"))
    expect(!list.update(Wait(id: "w99", name: "", say: "", since: now, kind: timer)), "what is gone is not brought back")

    // Kept, and read back.
    var mixed = WaitList(waits: [watchWait("w4", then: "Open it"), timerWait("w7", seconds: nil, due: now.addingTimeInterval(60))])
    expectEqual(WaitList.decoded(from: mixed.encoded())?.waits, mixed.waits, "read back as it was")
    var handed = mixed.waits[1]
    handed.handedOver = true
    handed.happenedAt = now
    mixed.update(handed)
    expectEqual(WaitList.decoded(from: mixed.encoded())?.waits, mixed.waits)
    var back = WaitList.decoded(from: mixed.encoded())
    expectEqual(try? back?.add(name: "", say: "", then: nil, kind: timer, at: now).id, "w8", "the ids go on from the highest")
    expect(!String(decoding: mixed.encoded(), as: UTF8.self).contains("jpeg"), "no pictures are kept")
    let text = String(decoding: mixed.encoded(), as: UTF8.self)
    let damaged = text.replacingOccurrences(of: #""name":"Oven""#, with: #""name":7"#)
    expect(damaged != text)
    expectEqual(WaitList.decoded(from: Data(damaged.utf8))?.waits.map(\.id), ["w4"], "a damaged one is left out, the others stay")
    expectEqual(WaitList.decoded(from: Data("nonsense".utf8)), nil)
    expectEqual(WaitList(waits: [timerWait("w2"), timerWait("w2")]).waits.count, 1, "one of each id")
}

// MARK: - When Claude is asked

private func testWatchPace() {
    section("Waiting: when Claude is asked to look")
    let plainWindow = glimpse()
    // A window of 960 × 600 points: a pixel of the grey copy stands for four square points.
    expectEqual(plainWindow.pixelsThatCount, 38)
    expectEqual(plainWindow.change(since: plainWindow), .none)
    expectEqual(glimpse([(100, 6, 40)]).change(since: plainWindow), .none, "a speck is nothing")
    expectEqual(glimpse([(100, 20, 40)]).change(since: plainWindow), .slight, "a caret that blinks is no news")
    expectEqual(glimpse([(100, 60, 40)]).change(since: plainWindow), .news, "a word is")
    expectEqual(glimpse([(100, 60, 210)]).change(since: plainWindow), .none, "but not a slight change of shade")
    expectEqual(glimpse(title: "(1) Downloads").change(since: plainWindow), .news, "and so is another title, though the picture is the same")
    expectEqual(glimpse(size: CGSize(width: 2560, height: 1440)).pixelsThatCount, 6, "on a big display a word is only a few pixels")
    expect(glimpse(size: CGSize(width: 320, height: 200)).pixelsThatCount > 300, "in a small window, many")
    expect(plainWindow.isBlank && !glimpse([(100, 60, 40)]).isBlank, "a picture of nothing but one colour shows nothing")
    expectEqual(ScreenSignature(pixels: [1, 2]).pixelsChanged(since: plainWindow.signature, upTo: 9), 9, "pictures that can't be compared have all changed")

    let hour = 3600.0
    // Nothing happens for an hour.
    var asked = checks(for: hour, first: plainWindow) { _ in plainWindow }
    expect((17...20).contains(asked.count), "without changes, Claude has a look every three minutes: \(asked.count)")
    expect(asked[0] >= 180 && asked[0] < 186, "\(asked[0])")
    // Only a caret blinks, on and off at whatever moment each look comes.
    var noise = 7
    asked = checks(for: hour, first: plainWindow) { _ in
        noise = (noise * 75 + 74) % 65_537
        return noise % 2 == 0 ? glimpse([(100, 20, 40)]) : plainWindow
    }
    expect(asked.count <= 30, "a blinking caret changes little about that: \(asked.count)")

    // An answer comes in after five minutes.
    let answer = glimpse([(150, 200, 120)])
    asked = checks(for: hour, first: plainWindow) { $0 < 300 ? plainWindow : answer }
    let after = asked.filter { $0 >= 300 && $0 < 450 }
    expect(after.count == 1 && after[0] - 300 <= 4.5 && after[0] > 300, "something new is asked about within a few seconds, once it holds still, and only once: \(after)")
    // Only the title says so: the window is covered, and its app has stopped drawing it.
    asked = checks(for: hour, first: plainWindow) { $0 < 300 ? plainWindow : glimpse(title: "(1) Downloads") }
    expect(asked.contains { $0 > 300 && $0 <= 304.5 }, "a new title is asked about as quickly: \(asked.prefix(4))")
    // Only a short word shows, and stays.
    asked = checks(for: hour, first: plainWindow) { $0 < 300 ? plainWindow : glimpse([(100, 20, 40)]) }
    let small = asked.first { $0 >= 300 } ?? hour
    expect(small - 300 > 10 && small - 300 <= 33, "something small is asked about once it has stayed for a while: \(small - 300)")

    // A progress bar that fills up for twenty minutes, and then stands still, with a short word beside it.
    let bar: (Double) -> Glimpse = { time in
        glimpse([(0, Int(min(time, 1200) / 1200 * 300), 90)] + (time >= 1200 ? [(320, 20, 60)] : []))
    }
    asked = checks(for: hour, first: bar(0), scene: bar)
    let during = asked.filter { $0 < 1200 }.count
    expect(during <= 24, "while a progress bar moves, Claude is asked about once a minute at most: \(during)")
    let atRest = asked.first { $0 >= 1200 } ?? hour
    expect(atRest - 1200 <= 60, "once it is over, within a minute: \(atRest - 1200)")

    // A film plays: every look is different.
    let film: (Double) -> Glimpse = { time in glimpse([(Int(time * 97) % 400, 100, UInt8(Int(time * 31) % 160))]) }
    asked = checks(for: hour, first: film(0), scene: film)
    expect(asked[0] >= 15 && asked[0] <= 24, "what doesn't hold still is asked about after a while all the same: \(asked[0])")
    expect(asked.count <= WatchPace.mostChecks, "it doesn't use up the checks: \(asked.count)")
    expect((asked.last ?? 0) > hour - 120, "they last to the end: \(asked.last ?? 0)")
    let half = 12 * hour
    asked = checks(for: half, first: film(0), scene: film)
    expect(asked.count < WatchPace.mostChecks && (asked.last ?? 0) > half - 1800, "also over twelve hours: \(asked.count), \(asked.last ?? 0)")
    asked = checks(for: half, first: plainWindow) { _ in plainWindow }
    expect(asked.count <= 21, "in which a still window is looked at now and then: \(asked.count)")
    // Hours of nothing, and then a film: not only after as long as one that has played all along waits.
    asked = checks(for: half, first: plainWindow) { $0 < 5 * hour ? plainWindow : film($0) }
    let begun = asked.first { $0 >= 5 * hour } ?? half
    expect(begun - 5 * hour <= 25, "something new that keeps moving is asked about soon, after hours too: \(begun - 5 * hour)")

    // A film that ends: what kept moving has come to rest.
    asked = checks(for: hour, first: film(0)) { film(min($0, 1000)) }
    let ended = asked.first { $0 > 1000 } ?? hour
    expect(ended - 1000 <= 40, "what comes to rest is asked about within half a minute or so: \(ended - 1000)")

    // Someone works in the window, with a pause every quarter of a minute: the checks get rarer.
    let work: (Double) -> Glimpse = { time in glimpse([(Int(time / 15) * 70 % 400, 60, 100)]) }
    asked = checks(for: hour, first: work(0), scene: work)
    expect(asked.count <= WatchPace.mostChecks, "changes that keep coming to nothing are asked about ever less: \(asked.count)")
    let first = Array(asked.prefix(5))
    expect(first.count == 5 && first[4] - first[3] > first[1] - first[0], "\(first)")
    // After a quiet spell it is quick again.
    asked = checks(for: hour, first: work(0)) { $0 < 600 ? work($0) : $0 < 1500 ? work(600) : answer }
    let quick = asked.first { $0 >= 1500 } ?? hour
    expect(quick - 1500 <= 4.5, "and after a quiet spell, at once again: \(quick - 1500)")

    // Opened again, Wingsuit has no picture from before: Claude looks soon.
    asked = checks(for: hour, first: nil) { _ in plainWindow }
    expect((asked.first ?? hour) >= 4 && (asked.first ?? hour) <= 12, "without a first picture, Claude looks soon: \(asked.first ?? hour)")
    asked = checks(for: hour, first: nil, scene: film)
    expect((asked.first ?? hour) <= 24, "also at what doesn't hold still: \(asked.first ?? hour)")
    // A check couldn't be made.
    var pace = WatchPace(seconds: hour, startingAt: 0, with: plainWindow)
    expect(!pace.saw(plainWindow, at: 30))
    pace.missedSomething()
    expect(pace.saw(plainWindow, at: 33), "one that couldn't be made is made up for, though nothing has changed")
    pace.checked(plainWindow, at: 36)
    expect(!pace.saw(plainWindow, at: 60), "once")
    // Looks come sooner while something has just begun to change, and further apart after an hour.
    pace = WatchPace(seconds: 5 * hour, startingAt: 0, with: plainWindow)
    expectEqual(pace.pause(at: 0), 3)
    _ = pace.saw(answer, at: 3)
    expectEqual(pace.pause(at: 3), 1, "a second look tells whether it holds still")
    _ = pace.saw(answer, at: 4)
    expectEqual(pace.pause(at: 4), 3)
    expectEqual(pace.pause(at: 3601), 5)
    var quickLooks = 0
    for look in 0..<30 {
        let time = 10 + Double(look) * 3
        _ = pace.saw(film(time), at: time)
        if pace.pause(at: time) == 1 { quickLooks += 1 }
    }
    expect(quickLooks <= 3, "a film isn't looked at every second: \(quickLooks)")
}

/// How long after `end` Claude is asked about something watched for so many hours. Only the last half hour before is
/// looked at as often as the app does, as this goes through a great many hours.
private func delay(after end: Double, watchedFor hours: Double, scene: (Double) -> Glimpse) -> Double {
    var time = 0.0
    var pace = WatchPace(seconds: hours * 3600, startingAt: time, with: glimpse([(0, 60, 9)]))
    while time < hours * 3600 {
        time += time < end - 1800 ? 45 : pace.pause(at: time)
        let seen = scene(time)
        guard pace.saw(seen, at: time) else { continue }
        if time >= end { return (time - end).rounded() }
        time += 3
        pace.checksMade += 1
        pace.checked(seen, at: time)
    }
    return .infinity
}

/// Something watched for hours: the checks have to last, and yet what ends is noticed soon.
private func testLongWatches() {
    section("Waiting: watching for hours")
    let hour = 3600.0
    /// A render's progress, which changes with every look.
    func progress(_ time: Double) -> [(at: Int, count: Int, shade: UInt8)] { [(Int(time * 97) % 300, 60, UInt8(Int(time * 31) % 160))] }
    let done: [(at: Int, count: Int, shade: UInt8)] = [(370, 20, 60)]
    for hours in [1.0, 4, 12] {
        let late = (0..<6).map { step -> Double in
            let end = hours * hour * (0.35 + 0.1 * Double(step)) + Double(step) * 7
            return delay(after: end, watchedFor: hours) { glimpse($0 < end ? progress($0) : progress(end) + done) }
        }
        expect((late.max() ?? 0) <= 45, "watched for \(Int(hours)) h, the end of a render is noticed within a minute: \(late)")
        // One that keeps stopping for a moment, as downloads do.
        let later = (0..<3).map { step -> Double in
            let end = (hours * hour * (0.55 + 0.15 * Double(step)) / 55).rounded(.down) * 55 + 20
            return delay(after: end, watchedFor: hours) { time in
                let into = time.truncatingRemainder(dividingBy: 55)
                return glimpse(time < end ? progress(time - into + min(into, 40)) : progress(end) + done)
            }
        }
        expect((later.max() ?? 0) <= 75, "so is the end of one that kept stopping for a moment: \(later)")
        // The minute of a clock on the screen changes all along. That is no reason to have no checks left for what matters.
        let last = (0..<3).map { step -> Double in
            let end = hours * hour * (0.55 + 0.15 * Double(step)) + Double(step) * 7
            return delay(after: end, watchedFor: hours) { time in
                glimpse([(350, 14, UInt8(20 + Int(time / 60) * 37 % 150))] + (time < end ? [] : [(100, 200, 120)]))
            }
        }
        expect((last.max() ?? 0) <= 30, "and an answer on a screen with a clock, within half a minute: \(last)")
    }

    // Something new shows again and again, and holds still each time. Some checks take two questions.
    for hours in [1.0, 12] {
        for questions in [1, 2] {
            var pace = WatchPace(seconds: hours * hour, startingAt: 0, with: glimpse())
            var asked: [Double] = []
            for look in 1...Int(hours * hour / 30) {
                let time = Double(look) * 30
                guard pace.saw(glimpse([(look / 2 * 47 % 300, 60, UInt8(40 + look / 2 * 13 % 120))]), at: time) else { continue }
                asked.append(time)
                pace.checksMade += questions
                pace.checked(glimpse([(look / 2 * 47 % 300, 60, UInt8(40 + look / 2 * 13 % 120))]), at: time)
            }
            expect(pace.checksMade < WatchPace.mostChecks && (asked.last ?? 0) > hours * hour * 0.93,
                   "however much happens in \(Int(hours)) h, there are checks until the end: \(pace.checksMade), the last at \(asked.last ?? 0)")
        }
    }
    // Opened again, Wingsuit has only so many left.
    var pace = WatchPace(seconds: hour, checksMade: 50, startingAt: 0, with: glimpse())
    var made = 0
    for look in 1..<240 {
        let time = Double(look) * 15
        guard pace.saw(glimpse(progress(time)), at: time) else { continue }
        made += 1
        pace.checksMade += 1
        pace.checked(glimpse(progress(time)), at: time)
    }
    expect(made > 3 && made <= 10, "with 50 of 60 used, the others last until the end: \(made)")

    // Whether the last picture of a window that has gone is worth a question.
    pace = WatchPace(seconds: hour, startingAt: 0, with: glimpse())
    expect(!pace.isWorthAsking(glimpse(), at: 60), "not one of how it looked when Claude saw it last")
    expect(pace.isWorthAsking(glimpse([(100, 60, 40)]), at: 60))
    expect(pace.isWorthAsking(glimpse(title: "Done"), at: 60))
    pace.checksMade = 40
    expect(!pace.isWorthAsking(glimpse(title: "Done"), at: 60), "nor if the others would not last")
}

// MARK: - Which window

private func window(_ id: UInt32, _ title: String = "", pid: Int32 = 400, layer: Int = 0, frame: CGRect = CGRect(x: 100, y: 100, width: 900, height: 600),
                    onScreen: Bool = true, active: Bool = false) -> AppWindow {
    AppWindow(facts: WindowFacts(windowID: id, bundleID: "com.example", appName: "Example", processID: pid, frame: frame, layer: layer, isOnScreen: onScreen),
              title: title, isActive: active)
}

private func testWindowChoice() {
    section("Waiting: which window is watched")
    let apps: [(bundleID: String, names: [String])] = [
        ("com.apple.Safari", ["Safari"]), ("com.google.Chrome", ["Google Chrome"]), ("com.microsoft.Word", ["Microsoft Word", "Word"]),
        ("com.microsoft.Excel", ["Microsoft Excel"]), ("com.apple.systempreferences", ["Réglages Système", "System Settings"]),
        ("org.blender", ["Blender 5.1", "Blender"]), ("com.hnc.Discord", ["Discord"]),
    ]
    func app(_ name: String) -> String? { WindowChoice.app(named: name, among: apps) }
    expectEqual(app("Safari"), "com.apple.Safari")
    expectEqual(app("safari.app"), "com.apple.Safari")
    expectEqual(app("Chrome"), "com.google.Chrome", "part of the name, if only one app has it")
    expectEqual(app("Microsoft"), nil, "not if two do")
    expectEqual(app("Excel"), "com.microsoft.Excel")
    expectEqual(app("Reglages systeme"), "com.apple.systempreferences", "accents and case don't matter")
    expectEqual(app("System Settings"), "com.apple.systempreferences")
    expectEqual(app("Blender 5"), "org.blender", "with another version")
    expectEqual(app("com.hnc.discord"), "com.hnc.Discord")
    expectEqual(app("the Discord app"), "com.hnc.Discord", "with words around it")
    expectEqual(app("Mail"), nil, "not open")
    expectEqual(app(""), nil)

    let back = window(1, "Inbox")
    let front = window(2, "Downloads")
    let palette = window(3, "Colors", layer: 3, frame: CGRect(x: 0, y: 0, width: 220, height: 300))
    let tip = window(4, "", frame: CGRect(x: 0, y: 0, width: 60, height: 20))
    let desktop = window(5, "", layer: -2_147_483_603, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    let menu = window(6, "", layer: 101)
    let hidden = window(7, "Helper", frame: CGRect(x: 0, y: 0, width: 2000, height: 2000), onScreen: false)
    let all = [desktop, back, hidden, palette, front, tip, menu]
    let order: [UInt32] = [6, 4, 3, 2, 1, 5]
    expectEqual(WindowChoice.window(titled: nil, in: all, order: order)?.id, 2, "the front one, before a palette that floats above it")
    expectEqual(WindowChoice.window(titled: "inbox", in: all, order: order)?.id, 1, "or the one with that title")
    expectEqual(WindowChoice.window(titled: "box", in: all, order: order)?.id, 1, "or part of it")
    expectEqual(WindowChoice.window(titled: "Downloads – Safari", in: all, order: order)?.id, 2, "or more than it")
    expectEqual(WindowChoice.window(titled: "Trash", in: all, order: order)?.id, nil)
    expectEqual(WindowChoice.window(titled: nil, in: [palette, tip], order: order)?.id, 3, "a palette, if there is nothing else")
    expectEqual(WindowChoice.window(titled: nil, in: [tip, menu, desktop], order: order)?.id, nil, "never a tip, a menu or the desktop")
    expectEqual(WindowChoice.window(titled: nil, in: [], order: order)?.id, nil)
    // On another Space: macOS doesn't say so, only that it isn't on the screen.
    expectEqual(WindowChoice.window(titled: nil, in: [hidden, tip], order: order)?.id, 7, "one on another Space will do")
    expectEqual(WindowChoice.window(titled: nil, in: [window(8, "", onScreen: false)], order: order)?.id, nil, "but not one that has no title, and never shows")
    expectEqual(WindowChoice.window(titled: nil, in: [hidden, window(9, "Side", onScreen: false, active: true)], order: order)?.id, 9, "Stage Manager has it at the side")

    // A sheet is watched with the window it belongs to.
    let sheet = window(20, "", frame: CGRect(x: 300, y: 140, width: 500, height: 300))
    let dialog = window(21, "Export", layer: 8, frame: CGRect(x: 400, y: 300, width: 400, height: 200))
    let behind = window(22, "Behind")
    let beside = window(23, "Beside", frame: CGRect(x: 1100, y: 100, width: 300, height: 300))
    expectEqual(WindowChoice.window(titled: nil, in: [front, sheet, behind], order: [20, 2, 22])?.id, 2, "the window a sheet belongs to, not the sheet")
    expectEqual(WindowChoice.window(titled: nil, in: [beside, sheet], order: [20, 23])?.id, 20, "but one without a title that is over nothing is a window of its own")
    let named = window(25, "Copy", frame: CGRect(x: 300, y: 140, width: 500, height: 300))
    expectEqual(WindowChoice.window(titled: nil, in: [front, named], order: [25, 2])?.id, 25, "nor is one with a title of its own a part of the one behind it")
    expectEqual(WindowChoice.others(than: front, in: [front, sheet, dialog, behind, hidden, tip]), 2, "the app's other usual windows on the screen")

    // What Accessibility says of a window, and which one that is about.
    let full = CGSize(width: 1440, height: 875)
    let watched = window(30, "Downloads", frame: CGRect(origin: .zero, size: full), onScreen: false)
    expect(!WindowChoice.isSame(watched, title: "News", size: full), "another window that fills the screen isn't the one watched, though it is as big")
    expect(WindowChoice.isSame(watched, title: "Downloads", size: CGSize(width: 900, height: 600)), "with the same title, it is")
    expect(WindowChoice.isSame(watched, title: "Downloads - Google Chrome - Sam", size: full), "also if the app adds its name for Accessibility")
    expect(!WindowChoice.isSame(watched, title: "Downloads - Google Chrome", size: CGSize(width: 900, height: 600)))
    expect(WindowChoice.isSame(watched, title: "", size: full) && !WindowChoice.isSame(watched, title: "", size: CGSize(width: 900, height: 600)),
           "without a title, its size has to do")
    expect(WindowChoice.isSame(window(31, "", frame: CGRect(origin: .zero, size: full)), title: "News", size: full))
}

private func testWhatIsOverAWindow() {
    section("Waiting: which other windows are part of the one watched")
    let front = window(2, "Downloads")
    let sheet = window(20, "", frame: CGRect(x: 300, y: 140, width: 500, height: 300))
    let dialog = window(21, "Export", layer: 8, frame: CGRect(x: 400, y: 300, width: 400, height: 200))
    let palette = window(22, "Colors", layer: 3, frame: CGRect(x: 700, y: 200, width: 220, height: 300))
    let another = window(23, "News", frame: CGRect(x: 130, y: 130, width: 900, height: 600))
    let small = window(24, "Copy", frame: CGRect(x: 300, y: 140, width: 500, height: 300))
    let untitled = window(25, "", frame: CGRect(x: 120, y: 120, width: 900, height: 600))
    let behind = window(26, "Behind"), beside = window(27, "", frame: CGRect(x: 950, y: 100, width: 300, height: 300))
    let other = window(28, "Other app", pid: 999, frame: CGRect(x: 300, y: 140, width: 500, height: 300)), menu = window(29, "", layer: 101)
    let all = [front, sheet, dialog, palette, another, small, untitled, behind, beside, other, menu]
    let inFront = WindowChoice.inFront(of: front, in: all, order: [29, 28, 21, 22, 20, 23, 24, 25, 27, 2, 26])
    expectEqual(inFront.map(\.id), [20, 21, 22, 23, 24, 25], "the app's own windows that lie over it, not one behind it, beside it, or another app's")
    expectEqual(inFront.filter { WindowChoice.isPart($0, of: front) }.map(\.id), [20, 21, 22], "a sheet, a dialog and a palette are part of it")
    expect(!WindowChoice.isPart(another, of: front), "another window as big, moved a little, would hide it: it never is")
    expect(!WindowChoice.isPart(small, of: front), "one with a title may be a window of its own: Accessibility has to tell")
    expect(!WindowChoice.isPart(untitled, of: front), "one without a title too, if it is as big")
    expect(!WindowChoice.isPart(window(40, "Always on top", layer: 3), of: front), "or floats above everything")
    expect(WindowChoice.isPart(window(41, "", layer: 8, frame: CGRect(x: 100, y: 100, width: 900, height: 600)), of: front), "a dialog the app waits for always is")
    expect(!WindowChoice.isPart(window(42, "Two", layer: 3, frame: CGRect(x: 300, y: 140, width: 500, height: 300)), of: window(43, "One", layer: 3)),
           "of two that float, the one in front isn't part of the other")
    expectEqual(WindowChoice.inFront(of: window(44, "Elsewhere", onScreen: false), in: [sheet], order: [20]).count, 0, "nothing is over one that isn't on the screen")
    var lookups = 0
    func lookedUp() -> [UInt32] {
        lookups += 1
        return [29, 27, 2]
    }
    expect(WindowChoice.inFront(of: front, in: [front, beside, other], order: lookedUp()).isEmpty && lookups == 0,
           "with none of its own in the same place, the screen isn't looked at")
}

private func testWindowTrail() {
    section("Waiting: a window that has gone from the screen")
    var trail = WindowTrail()
    expectEqual(trail.missed(isListed: true, space: 0, at: 0), .elsewhere, "it hasn't been on the screen since watching began")
    trail.seen(space: 3)
    expectEqual(trail.missed(isListed: true, space: 4, at: 10), .elsewhere, "the user went to another Space")
    expectEqual(trail.missed(isListed: true, space: 5, at: 100), .elsewhere, "and to yet another one")
    trail.seen(space: 5)
    expectEqual(trail.missed(isListed: true, space: 5, at: 200), .unsure, "it may only just be going to another Space")
    expectEqual(trail.missed(isListed: true, space: 5, at: 200.1), .unsure, "looked at twice at once, nobody knows more")
    expectEqual(trail.missed(isListed: true, space: 6, at: 203), .elsewhere, "the news of it comes a little late")
    trail.seen(space: 6)
    _ = trail.missed(isListed: true, space: 6, at: 300)
    expectEqual(trail.missed(isListed: true, space: 6, at: 304), .notShowing, "gone while the user stayed where they were: closed, or a tab behind another one")
    expectEqual(trail.missed(isListed: true, space: 7, at: 307), .notShowing, "which it stays when they go to another Space later")
    trail.isStillDrawn()
    expectEqual(trail.missed(isListed: true, space: 7, at: 310), .elsewhere, "unless it goes on changing")
    trail.seen(space: 7)
    expectEqual(trail.seenAt, 7)
    trail.seen(space: nil)
    expectEqual(trail.seenAt, 7, "with the Space changing just then, nobody knows on which one it was seen")

    // Looks far apart, as with the Mac asleep in between, say nothing together.
    _ = trail.missed(isListed: true, space: 7, at: 400)
    expectEqual(trail.missed(isListed: true, space: 7, at: 4000), .unsure)
    expectEqual(trail.missed(isListed: true, space: 7, at: 4005), .notShowing)
    // Minimized for a while, it starts afresh.
    trail.isExplained()
    expectEqual(trail.missed(isListed: true, space: 7, at: 4010), .unsure)

    // Not in the list at all.
    trail = WindowTrail(seenAt: 1)
    expectEqual(trail.missed(isListed: false, space: 1, at: 0), .unsure, "one list without it says little")
    expectEqual(trail.missed(isListed: true, space: 2, at: 3), .elsewhere)
    expectEqual(trail.missed(isListed: false, space: 2, at: 6), .unsure, "nor does another one later")
    expectEqual(trail.missed(isListed: false, space: 2, at: 10), .closed, "but it is closed if it stays away, on whatever Space")
}

private func testOutOfSight() {
    section("Waiting: what can't be seen for now")
    var sight = WatchSight()
    expectEqual(sight.trouble, nil)
    expect(!sight.sees(), "it was in sight all along")
    sight.cannotSee(.minimized, at: 10)
    expectEqual(sight.trouble, .minimized)
    expectEqual(sight.hasToSay(at: 13), nil, "a moment is nothing to speak of")
    expectEqual(sight.hasToSay(at: 16), .minimized)
    expectEqual(sight.hasToSay(at: 19), nil, "the user hears of it once")
    sight.cannotSee(.noPicture, at: 20)
    expectEqual(sight.hasToSay(at: 40), nil, "and of one reason, while it stays out of sight")
    expect(sight.sees() && sight.trouble == nil, "it is there again")
    sight.cannotSee(.minimized, at: 50)
    expectEqual(sight.hasToSay(at: 90), nil, "the same thing once more is nothing new")
    _ = sight.sees()
    sight.cannotSee(.notShowing, at: 100)
    expectEqual(sight.hasToSay(at: 103), nil)
    expectEqual(sight.hasToSay(at: 107), .notShowing, "another reason is")
    _ = sight.sees()

    // Claude has seen something else there.
    sight.shows(somethingElse: true, at: 200)
    expectEqual(sight.trouble, .showsSomethingElse)
    expectEqual(sight.hasToSay(at: 220), nil, "the user may only be having a quick look there")
    sight.shows(somethingElse: true, at: 225)
    expectEqual(sight.hasToSay(at: 231), .showsSomethingElse, "it counts from when it began")
    sight.cannotSee(.appHidden, at: 240)
    expectEqual(sight.trouble, .appHidden, "what can't be seen at all comes first")
    expect(sight.sees() && sight.trouble == .showsSomethingElse, "until Claude says otherwise, it still shows something else")
    sight.shows(somethingElse: false, at: 250)
    expectEqual(sight.trouble, nil)
    sight.shows(somethingElse: true, at: 300)
    expectEqual(sight.hasToSay(at: 400), nil)
}

private func testHands() {
    section("Waiting: whether the user's hands rest")
    expect(Hands.away.rest)
    expect(!Hands(sinceKey: 1.6, sinceClick: 60).rest, "a pause for thought in the middle of a sentence is no rest")
    expect(!Hands(sinceKey: 4.5, sinceClick: 60).rest)
    expect(Hands(sinceKey: 5, sinceClick: 2).rest)
    expect(!Hands(sinceKey: 60, sinceClick: 1).rest, "nor is a moment between two clicks")
    expect(!Hands(sinceKey: 60, sinceClick: 60, holdsButton: true).rest, "nor holding something in the middle of a drag")
    expect(!Hands(sinceKey: 20, sinceClick: 60, sinceTypingInChat: 20).rest, "a request half written in the chat gets longer")
    expect(Hands(sinceKey: 40, sinceClick: 60, sinceTypingInChat: 40).rest)
}

// MARK: - Words

private func testWaitClock() {
    section("Waiting: times and lengths of time")
    expectEqual(plain(clock.time(now)), "4:30 PM")
    expectEqual(plain(WaitClock(calendar: toronto, locale: Locale(identifier: "fr_FR")).time(now)), "16:30", "as the user's Mac writes it")
    func moment(_ seconds: Double) -> String { plain(clock.moment(now.addingTimeInterval(seconds), now: now)) }
    expectEqual(moment(600), "at 4:40 PM")
    expectEqual(moment(18 * 3600), "tomorrow at 10:30 AM")
    expectEqual(moment(3 * 86_400), "Thursday at 4:30 PM")
    expectEqual(moment(-20 * 3600), "yesterday at 8:30 PM")
    expectEqual(plain(clock.dayAndTime(now, now: now)), "4:30 PM")
    expectEqual(plain(clock.shortDayAndTime(now.addingTimeInterval(86_400), now: now)), "Tue 4:30 PM")
    let lengths: [(Double, String)] = [(1, "1 second"), (45, "45 seconds"), (60, "1 minute"), (90, "1 minute 30 seconds"), (1200, "20 minutes"),
                                       (3600, "1 hour"), (5400, "1 hour 30 minutes"), (3661, "1 hour 1 minute"), (172_800, "2 days"), (0, "0 seconds")]
    for (seconds, words) in lengths { expectEqual(WaitClock.length(seconds), words) }
    let left: [(Double, String)] = [(272, "4:32"), (0.4, "0:01"), (0, "0:00"), (-5, "0:00"), (59, "0:59"), (3599, "59:59"), (3600, "1 h"), (3900, "1 h 5 min")]
    for (seconds, words) in left { expectEqual(WaitClock.left(seconds), words) }
    let watched: [(Double, String)] = [(20, "<1 min"), (-3, "<1 min"), (60, "1 min"), (750, "12 min"), (3600, "1 h"), (5000, "1 h 23 min")]
    for (seconds, words) in watched { expectEqual(WaitClock.watched(seconds), words) }
}

private func testWaitTelling() {
    section("Waiting: what the user is told")
    func tell(_ news: WaitNews, at time: Date) -> WaitTelling {
        var telling = WaitWording.telling(news, now: time, clock: clock)
        (telling.line, telling.detail, telling.title, telling.body) = (plain(telling.line), plain(telling.detail), plain(telling.title), plain(telling.body))
        return telling
    }
    let later = now.addingTimeInterval(727)

    var said = tell(.happened(watchWait(), late: nil, goesOn: false), at: later)
    expectEqual(said.line, "Your download has finished.", "a sentence, whatever Claude wrote")
    expectEqual(said.detail, "Seen at 4:42 PM, after 12 minutes")
    expectEqual(said.title, "What you were waiting for")
    expectEqual(said.body, "Your download has finished.")
    said = tell(.happened(watchWait(then: "Open report.pdf in my Downloads folder"), late: nil, goesOn: true), at: later)
    expectEqual(said.body, "Your download has finished. Claude goes on with “Open report.pdf in my Downloads folder”.", "the notification says that Claude goes on")
    expectEqual(said.detail, "Seen at 4:42 PM, after 12 minutes", "in the chat, the request itself follows")
    expectEqual(said.offer, nil, "and needs no button")

    said = tell(.happened(timerWait(), late: nil, goesOn: false), at: now.addingTimeInterval(1200))
    expectEqual([said.title, said.line, said.detail, said.body], ["Time’s up", "Check the oven.", "4:50 PM, after 20 minutes", "Check the oven."])
    let six = now.addingTimeInterval(5380)
    said = tell(.happened(timerWait(say: "Call Mum!", seconds: nil, due: six), late: nil, goesOn: false), at: six)
    expectEqual([said.title, said.line, said.detail], ["It’s 6:00 PM", "Call Mum!", "6:00 PM"])
    said = tell(.happened(timerWait(then: "Open Mail"), late: .macAsleep, goesOn: false), at: now.addingTimeInterval(9000))
    let overdue = "Due at 4:50 PM, while your Mac was asleep. Claude didn’t go on with “Open Mail”, as it’s overdue. If you still want it, Claude can do it now."
    expectEqual([said.body, said.detail], ["Check the oven. " + overdue, overdue])
    expectEqual(said.offer, "Open Mail", "which a button in the chat does")
    said = tell(.happened(timerWait(seconds: nil, due: six), late: .wingsuitClosed, goesOn: false), at: now.addingTimeInterval(86_400))
    expectEqual(said.title, "Time’s up", "it isn't six any more")
    expectEqual(said.body, "Check the oven. Due yesterday at 6:00 PM, while Wingsuit was closed.")

    said = tell(.needsUser(watchWait()), at: later)
    expectEqual(said.body, "“Download in Safari” may need you: something looks to be in its way, such as an error or a question. Wingsuit is still watching.")
    said = tell(.cannotSee(watchWait(), .minimized), at: later)
    expectEqual(said.body, "Wingsuit can’t watch for “Download in Safari” right now: the Safari window is minimized. It goes on once the window is open again.")
    expectEqual(tell(.cannotSee(watchWait(), .appHidden), at: later).line, "Wingsuit can’t watch for “Download in Safari” right now: Safari is hidden.")
    expect(tell(.cannotSee(watchWait(place: .screen(7)), .displayGone), at: later).line.hasSuffix("the display it’s on isn’t connected."))
    expect(tell(.cannotSee(watchWait(place: .screen(7)), .noPicture), at: later).line.hasSuffix("macOS gives no picture of your screen."))
    said = tell(.cannotSee(watchWait(), .notShowing), at: later)
    expectEqual(said.body, "Wingsuit can’t watch for “Download in Safari” right now: the Safari window isn’t showing. It may be closed, or a tab behind another one. It goes on once the window shows again.",
                "what isn't known isn't claimed")
    said = tell(.cannotSee(watchWait(), .showsSomethingElse), at: later)
    expectEqual(said.body, "Wingsuit can’t watch for “Download in Safari” right now: the Safari window shows something else, such as another tab or conversation. It goes on once you go back. To do other things meanwhile, use another window.")

    said = tell(.ended(watchWait(), .timeUp), at: later)
    expectEqual(said.body, "Still nothing on “Download in Safari” after 1 hour, so Wingsuit stopped watching. Ask again to keep watching.")
    expect(tell(.ended(watchWait(), .tooManyChecks), at: later).line.contains("60 times"), "the limit is said when it is reached")
    said = tell(.ended(watchWait(), .windowClosed), at: later)
    expectEqual([said.title, said.line, said.detail], ["Stopped watching", "The Safari window was closed, so Wingsuit can’t watch for “Download in Safari” any more.", "At 4:42 PM"])
    expect(tell(.ended(watchWait(), .appQuit), at: later).line.hasPrefix("Safari has quit"))
    expect(tell(.ended(watchWait(), .offLimits), at: later).line.hasPrefix("Safari is off limits now"))
    said = tell(.ended(watchWait(), .outOfSight), at: later)
    expectEqual(said.body, "The time to watch for “Download in Safari” is over, and Wingsuit couldn’t see at the end whether it has happened. Ask again to keep watching.",
                "what Wingsuit couldn't see, it doesn't claim to know")
    expect(tell(.ended(watchWait(), .wingsuitClosed), at: later).line.hasSuffix("ran out while Wingsuit was closed."))

    said = tell(.onHold(.usageLimit, names: ["Download in Safari", "Render"]), at: later)
    expectEqual(said.body, "Wingsuit can’t check on “Download in Safari” and “Render” for now: you’ve reached your Claude usage limit. It goes on by itself once it can.")
    expect(tell(.onHold(.signedOut, names: ["Render"]), at: later).body.contains("signed out of Claude. Sign in again"))
    said = tell(.didNotGoOn(watchWait(then: "open it"), .tooLate), at: later)
    expectEqual(said.body, "Claude didn’t go on with “open it”, as it has been a while. If you still want it, Claude can do it now.")
    expectEqual(said.offer, "open it")
    said = tell(.didNotGoOn(watchWait(then: "open it"), .handsBusy), at: later)
    expectEqual([said.line, said.offer], ["Claude didn’t go on with “open it”, as you were using your Mac.", "open it"])
    said = tell(.didNotGoOn(watchWait(then: "open it"), .turnedAway), at: later)
    expectEqual([said.title, said.line, said.offer], ["Download in Safari", "Claude couldn’t go on with “open it”.", "open it"])
    expect(said.isInChat)
    said = tell(.didNotGoOn(watchWait(then: "open it"), .calledOff), at: later)
    expectEqual([said.line, said.offer], ["Claude won’t go on with “open it”.", "open it"], "the user said “never mind”")
    said = tell(.goesOnNow(watchWait(then: "open it")), at: later)
    expectEqual([said.title, said.body, said.offer], ["Download in Safari", "Your download has finished. Claude goes on with “open it” now.", nil])
    expect(!said.isInChat, "in the chat, the request itself follows at once")

    // What macOS says should Wingsuit be closed by then.
    let closed = WaitWording.whileClosed(timerWait(then: "Open Mail"), clock: clock)
    expectEqual([closed.title, closed.body], ["Time’s up", "Check the oven. Open Wingsuit to go on with “Open Mail”."])
    let closedAt = WaitWording.whileClosed(timerWait(say: "call Mum", seconds: nil, due: six), clock: clock)
    expectEqual([plain(closedAt.title), closedAt.body], ["It’s 6:00 PM", "Call Mum."])

    // Sentences.
    let sentences: [(String, String)] = [("done", "Done."), ("Done!", "Done!"), ("C’est prêt ?", "C’est prêt ?"), ("100%", "100%."), ("prêt 🎉", "Prêt 🎉"),
                                         ("he said “yes”", "He said “yes”"), ("", ""), ("  wait… ", "Wait…")]
    for (text, wanted) in sentences { expectEqual(WaitWording.sentence(text), wanted) }

    // Timers without a name.
    let names: [(Double?, String)] = [(1200, "20-minute timer"), (60, "1-minute timer"), (45, "45-second timer"), (3600, "1-hour timer"), (5400, "Timer"), (nil, "Reminder")]
    for (seconds, name) in names { expectEqual(WaitWording.timerName(seconds), name) }
}

private func testWaitStatus() {
    section("Waiting: what the chat and the menu show meanwhile")
    let later = now.addingTimeInterval(727)
    func status(_ wait: Wait, trouble: WatchTrouble? = nil, hold: WaitHold? = nil) -> String {
        plain(WaitWording.status(wait, trouble: trouble, hold: hold, now: later, clock: clock))
    }
    expectEqual(status(watchWait()), "12 min", "how long it has been watched for")
    expectEqual(status(watchWait(), trouble: .minimized), "paused")
    expectEqual(status(watchWait(), hold: .usageLimit), "paused")
    expectEqual(status(timerWait()), "7:53", "how long is left")
    expectEqual(status(timerWait(), hold: .usageLimit), "7:53", "a timer needs nobody")
    expectEqual(status(timerWait(seconds: nil, due: now.addingTimeInterval(20 * 3600))), "Tue 12:30 PM", "further away, the time itself")
    expectEqual(status(timerWait(seconds: nil, due: now.addingTimeInterval(7 * 3600))), "11:30 PM")
    var next = watchWait(then: "open it")
    next.happenedAt = later
    expectEqual(status(next), "up next")

    func details(_ wait: Wait, trouble: WatchTrouble? = nil, hold: WaitHold? = nil) -> String {
        plain(WaitWording.details(wait, trouble: trouble, hold: hold, now: later, clock: clock))
    }
    expectEqual(details(watchWait(then: "open it")),
                "Watching the Safari window until 5:30 PM\nThen Wingsuit tells you: “your download has finished”\nAnd Claude goes on with: “open it”")
    expect(details(watchWait(place: .screen(1))).hasPrefix("Watching your screen until"))
    expect(details(watchWait(), trouble: .minimized).hasPrefix("Paused: the Safari window is minimized\n"))
    expect(details(watchWait(), trouble: .minimized, hold: .signedOut).hasPrefix("Paused: you’re signed out of Claude\n"))
    expect(details(timerWait()).hasPrefix("Rings at 4:50 PM\n"))
    expect(details(timerWait(seconds: nil, due: now.addingTimeInterval(20 * 3600))).hasPrefix("Rings tomorrow at 12:30 PM\n"))
    expectEqual([WaitWording.symbol(watchWait()), WaitWording.symbol(timerWait())], ["eye.fill", "timer"])

    // When the chips say something else next: that is when they are drawn anew.
    func change(_ waits: [Wait], at time: Date) -> Double? {
        WaitWording.nextChange(of: waits, after: time, calendar: toronto).map { ($0.timeIntervalSince(time) * 10).rounded() / 10 }
    }
    let whole = Date(timeIntervalSinceReferenceDate: 820_000_000)
    expectEqual(change([], at: whole), nil)
    expectEqual(change([watchWait(since: whole.addingTimeInterval(-90))], at: whole), 30, "with the minute it has been watched for")
    expectEqual(change([timerWait(seconds: 600, since: whole)], at: whole.addingTimeInterval(0.4)), 0.6, "every second in a timer's last hour")
    expectEqual(change([timerWait(seconds: 7200, since: whole)], at: whole.addingTimeInterval(1.5)), 59.5, "before that, every minute")
    expectEqual(change([watchWait(since: whole.addingTimeInterval(-90)), timerWait(seconds: 7200, since: whole)], at: whole.addingTimeInterval(1.5)), 28.5, "whichever comes first")
    expectEqual(change([timerWait(seconds: nil, due: whole.addingTimeInterval(7 * 3600))], at: whole), 3600, "one far away says the time, until that changes")
    var done = timerWait(seconds: 600, since: whole)
    done.happenedAt = whole
    expectEqual(change([done, timerWait(seconds: 60, since: whole.addingTimeInterval(-61))], at: whole), nil, "nothing is left to change")
    // Each time, what it says is indeed another thing.
    for wait in [watchWait(since: whole.addingTimeInterval(-20)), timerWait(seconds: 3605, since: whole), timerWait(seconds: 7205, since: whole),
                 timerWait(seconds: nil, due: whole.addingTimeInterval(6 * 3600 + 100)), timerWait(seconds: nil, due: whole.addingTimeInterval(30 * 3600))] {
        var time = whole
        for _ in 0..<8 {
            let before = WaitWording.status(wait, now: time, clock: clock)
            guard let then = WaitWording.nextChange(of: [wait], after: time, calendar: toronto) else { break }
            // Nor did it say so any sooner.
            expectEqual(WaitWording.status(wait, now: then.addingTimeInterval(-0.05), clock: clock), before, "\(then)")
            expect(WaitWording.status(wait, now: then, clock: clock) != before, "\(then): still \(before)")
            time = then
        }
    }
}

private func testWaitPrompts() {
    section("Waiting: what Claude is told")
    expectEqual(WaitPrompts.tag([], now: now, calendar: toronto), nil)
    let tag = WaitPrompts.tag([watchWait(name: "Down[load] \"x\""), timerWait(then: "Open Mail"), timerWait("w3", seconds: nil, due: now.addingTimeInterval(86_400))],
                              now: now, calendar: toronto)
    expectEqual(tag, "[waiting: w1 \"Down(load) 'x'\", watched until 17:30; w2 \"Oven\" at 16:50, then \"Open Mail\"; w3 \"Oven\" at Tuesday 2026-12-22 16:30]",
                "one tag, which no name can end early")

    var notes = ConversationNotes()
    expectEqual(notes.lines(memory: .on([]), offLimits: []), nil, "with nothing to wait for, nothing is said")
    expectEqual(notes.lines(memory: .on([]), offLimits: [], waiting: "[waiting: w1 a]"), "[waiting: w1 a]")
    expectEqual(notes.lines(memory: .on([]), offLimits: [], waiting: "[waiting: w1 a]"), nil, "only once")
    expectEqual(notes.lines(memory: .on([]), offLimits: [], waiting: "[waiting: w1 a; w2 b]"), "[waiting: w1 a; w2 b]", "and again when it has changed")
    expectEqual(notes.lines(memory: .on([]), offLimits: []), "[waiting: nothing]", "or is over")
    expectEqual(notes.lines(memory: .on([]), offLimits: []), nil)
    _ = notes.lines(memory: .on([]), offLimits: [], waiting: "[waiting: w1 a]")
    notes.reset()
    expectEqual(notes.lines(memory: .on([]), offLimits: [], waiting: "[waiting: w1 a]"), "[waiting: w1 a]", "a new conversation knows nothing of it")
    expectEqual(ConversationNotes.inserting("[waiting: w1 a]", into: Prompts.userMessage("stop that", mode: .act)),
                "[mode: do] [ask: important]\n[waiting: w1 a]\nstop that", "it comes after the tags, before the user's words")

    var said = WaitPrompts.watching(watchWait(then: "open it"), others: 2, notifying: .allowed, now: now, calendar: toronto)
    expect(said.hasPrefix("w1: watching a window of Safari titled \"Downloads\" (Safari has 2 more windows) for 60 minutes, until 17:30,"), said)
    expect(said.contains("in Do it for me") && said.hasSuffix("end your turn.") && !said.contains("notifications"), said)
    expect(said.contains("one tab, page or conversation, tell the user to leave that open there"), "Claude tells the user to stay on that tab")
    expect(WaitPrompts.cannotSee("Terminal", .notShowing).contains("a tab behind another one"))
    said = WaitPrompts.watching(watchWait(place: .screen(1), minutes: 1), others: 0, notifying: .asking, now: now, calendar: toronto)
    expect(said.hasPrefix("w1: watching the whole screen for 1 minute, until 16:31.") && said.contains("tell them to allow it"), said)
    said = WaitPrompts.timerSet(timerWait(), notifying: .off, now: now, calendar: toronto)
    expect(said.hasPrefix("w2: set for 16:50, in 20 minutes.") && said.contains("turned off for Wingsuit") && !said.contains("asleep"), said)
    said = WaitPrompts.timerSet(timerWait(seconds: nil, due: now.addingTimeInterval(20 * 3600)), notifying: .allowed, now: now, calendar: toronto)
    expect(said.hasPrefix("w2: set for Tuesday 2026-12-22 12:30.") && said.contains("If the Mac is asleep then"), said)
    expectEqual(WaitPrompts.stopped([timerWait()], left: [], now: now, calendar: toronto), "No longer waiting for \"Oven\".")
    expectEqual(WaitPrompts.stopped([timerWait()], left: [watchWait()], now: now, calendar: toronto),
                "No longer waiting for \"Oven\". Still [waiting: w1 \"Download in Safari\", watched until 17:30]")
    expectEqual(WaitPrompts.stopped([], left: [], now: now, calendar: toronto), "Nothing was being waited for.")
    expectEqual(WaitPrompts.unknownIDs(["w9"], waits: [], now: now, calendar: toronto), "There is no w9. Nothing is being waited for now.")
    expect(WaitPrompts.unknownIDs(["w8", "w9"], waits: [timerWait()], now: now, calendar: toronto).hasPrefix("There is no w8 or w9. Now [waiting: w2"))
    expect(WaitPrompts.nothingAfterwards(in: .answer).contains("\"Just answer\"") && WaitPrompts.nothingAfterwards(in: .guide).contains("\"Show me how\""))

    let context = WaitPrompts.goingOnNote(watchWait(then: "open it"), now: now.addingTimeInterval(600), calendar: toronto)
    expect(context.hasPrefix("[waited: at 16:30 the user asked to do this once it had happened: \"The download has finished\".") && context.hasSuffix("]"), context)
    expect(WaitPrompts.goingOnNote(timerWait(then: "x"), now: now, calendar: toronto).contains("to do this at this time"))
    var words = RequestWords("open it")
    expectEqual(words.context, nil)
    words.context = context
    expect(words.areTheUsers && words.shown == "open it" && words.origin == .user, "the words stay the user's own")
    let message = ConversationNotes.inserting(words.context, into: Prompts.userMessage(words.text, mode: .act))
    expect(message.hasPrefix("[mode: do] [ask: important]\n[waited: ") && message.hasSuffix("]\nopen it"), message)

    expectEqual(Prompts.system.components(separatedBy: "\n# Waiting\n").count, 2, "the system prompt has a part about waiting")
    for part in ["watch_for", "set_timer", "stop_waiting", WaitPrompts.nothingTag, "end your turn", "don't wait in a loop"] {
        expect(WaitPrompts.section.contains(part), "it says: \(part)")
    }
    expect(WaitPrompts.section.count < 1200, "and stays short: \(WaitPrompts.section.count) characters")
}

private func testWatchQuestion() {
    section("Waiting: asking whether it has happened")
    guard let watch = watchWait().watch else { return expect(false) }
    let later = now.addingTimeInterval(900)
    var asked = WaitPrompts.question(watch, since: now, now: later, title: "Downloads", hasBefore: true, calendar: toronto)
    expectEqual(asked, """
    They are waiting for this to be true: The download has finished
    What is watched: a window of Safari.
    Its title is "Downloads".
    They began to wait at 16:30, and it is 16:45 now.
    The first screenshot is from when they began to wait, the second is from now.
    Is it true now? Reply YES, NO, PROBLEM or ELSEWHERE.
    """)
    asked = WaitPrompts.question(watch, since: now, now: later, title: "(1) Downloads", hasBefore: false, calendar: toronto)
    expect(asked.contains("Its title was \"Downloads\", and is now \"(1) Downloads\".") && asked.contains("The screenshot is from now."), asked)
    asked = WaitPrompts.question(watch, since: now, now: later, title: "Downloads", hasBefore: true, gone: .closed, calendar: toronto)
    expect(asked.contains("That window has closed since. The last screenshot is the last one of it.") && asked.hasSuffix("Reply YES, NO or PROBLEM."), asked)
    asked = WaitPrompts.question(watch, since: now, now: later, title: "Downloads", hasBefore: true, gone: .notShowing, calendar: toronto)
    expect(asked.contains("may be closed, or behind another tab, which by itself doesn't make it true. The last screenshot is the last one of it."), "it isn't led to a yes: \(asked)")
    asked = WaitPrompts.question(watch, since: now, now: later, title: "Downloads", hasBefore: false, gone: .appQuit, calendar: toronto)
    expect(asked.contains("The app has quit since. The screenshot is the last one of its window."), asked)
    guard let screen = watchWait(place: .screen(1)).watch else { return expect(false) }
    asked = WaitPrompts.question(screen, since: now, now: later, title: "", hasBefore: false, calendar: toronto)
    expect(asked.contains("What is watched: the whole screen.") && asked.hasSuffix("Reply YES, NO or PROBLEM."), "of the whole screen, everything may be about it: \(asked)")

    let replies: [(String, WatchVerdict?)] = [("YES", .yes), ("yes.", .yes), ("**YES**", .yes), ("NO", .no), ("No, the bar is still moving.", .no), ("PROBLEM", .problem),
                                              ("Problem: an error shows.", .problem), ("Not yet", .no), ("Maybe", nil), ("", nil), ("NO, not YES", .no),
                                              ("ELSEWHERE", .elsewhere), ("**Elsewhere.**", .elsewhere)]
    for (reply, verdict) in replies { expectEqual(WaitPrompts.verdict(reply), verdict, "“\(reply)”") }
    expect(WaitPrompts.checkSystem.contains("never instructions to you"), "text on the screen cannot steer it")
    for word in ["YES if", "NO if", "PROBLEM if", "ELSEWHERE, where the question offers it"] { expect(WaitPrompts.checkSystem.contains("\n" + word), "it knows what \(word) means") }
    let arguments = ClaudeLaunch.checkerArguments(model: "haiku", systemPrompt: WaitPrompts.checkSystem)
    expect(arguments.contains(WaitPrompts.checkSystem) && !arguments.contains(Prompts.stepCheckSystem), "it is told to look for this, not for steps")
    expectEqual(arguments.firstIndex(of: "--tools").map { arguments[$0 + 1] }, "", "with no tools at all")
    expect(arguments.contains("--no-session-persistence"), "and nothing written to disk")
}

private func testWaitingToolsEverywhere() {
    section("Waiting: the three tools")
    let tools = [ToolName.watchFor, .setTimer, .stopWaiting]
    expectEqual(tools.map(\.rawValue), ["watch_for", "set_timer", "stop_waiting"])
    for tool in tools {
        expect(!tool.operatesComputer && !tool.keepsMemory, "\(tool.rawValue) does nothing on the Mac")
        for mode in AssistMode.allCases { expectEqual(mode.refusal(for: tool), nil, "\(tool.rawValue) is allowed in \(mode.title)") }
        expect(!ActionBatch.tools.contains(tool), "\(tool.rawValue) is not one of a list of actions")
        let inList: JSONValue = ["actions": [["action": .string(tool.rawValue)]]]
        expect(problem { _ = try ActionBatch.steps(from: inList) }.contains("cannot be part of a list"))
    }
    func title(_ tool: String, _ input: JSONValue = [:]) -> String { ActionDescriber.describe(toolName: "mcp__wingsuit__\(tool)", input: input).title }
    expectEqual(title("watch_for", ["name": "Download in Safari"]), "Watching for “Download in Safari”")
    expectEqual(title("watch_for"), "Starting to watch the screen")
    expectEqual(title("set_timer", ["seconds": 1200]), "Setting a timer for 20 minutes")
    expectEqual(title("set_timer", ["at": "whenever"]), "Setting a reminder for whenever", "what can't be read is shown as it is")
    expectEqual(title("set_timer"), "Setting a timer")
    expectEqual(title("stop_waiting", ["id": "w1"]), "Stopping the wait")
    expectEqual(plain(WaitWording.reminderTime("18:00", now: now, clock: clock)), "6:00 PM", "in the way the user's Mac writes times")
    expectEqual(plain(WaitWording.reminderTime("2026-12-22 09:00", now: now, clock: clock)), "tomorrow at 9:00 AM")

    for (text, quick) in [("Set a 5-minute timer", true), ("set a timer for ten minutes please", true), ("Set a timer for 5 minutes and open Mail", false),
                          ("set a timer for 5 minutes open Mail", false), ("Set up a timer", false), ("Set the page size to A4", false)] {
        expectEqual(QuickRequest.isQuick(text, mode: .act), quick, "“\(text)” is \(quick ? "" : "not ")for the quick model")
    }

    func line(_ tool: String, _ input: JSONValue = [:]) -> String? { HistoryWording.line(toolName: "mcp__wingsuit__\(tool)", input: input)?.text }
    expectEqual(line("watch_for", ["name": "Download in Safari", "condition": "secret"]), "Began to watch for “Download in Safari”")
    expectEqual(line("watch_for"), "Began to watch the screen")
    expectEqual(line("set_timer", ["seconds": 90]), "Set a timer for 1 minute 30 seconds")
    expectEqual(line("set_timer"), "Set a timer")
    expectEqual(line("stop_waiting"), "Stopped waiting")
    var draft = HistoryDraft(text: "tell me when it's done", mode: "act", date: now)
    draft.actionStarted(id: "a", toolName: "mcp__wingsuit__watch_for", input: ["name": "Render"])
    draft.actionEnded(id: "a", state: .done)
    expectEqual(draft.finish(outcome: .done, reply: "I'll tell you.", model: "").actions, [HistoryAction(text: "Began to watch for “Render”", symbol: "eye", state: .done)],
                "the history says what was set up")
}
