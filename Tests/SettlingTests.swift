import CoreGraphics
import Foundation

// How long Wingsuit waits: for what Claude waits for, for an app that opens, and for a page that loads. (How it settles after a
// click is in ClicksTests.swift.) Times are played through, not waited for.

func runSettlingTests() {
    testWaits()
    testWaitsThatMustNotBeShort()
    testWaitsAfterAnAction()
    testWaitTool()
    testEmptyPages()
    testOpening()
}

private let width = ScreenSignature.width, height = ScreenSignature.height

private func plain(_ shade: UInt8) -> ScreenSignature { ScreenSignature(pixels: [UInt8](repeating: shade, count: width * height)) }

private extension ScreenSignature {
    func with(_ x: Int, _ y: Int, _ wide: Int, _ high: Int, shade: UInt8 = 60) -> ScreenSignature {
        var pixels = self.pixels
        for row in y..<(y + high) { for column in x..<(x + wide) { pixels[row * Self.width + column] = shade } }
        return ScreenSignature(pixels: pixels)
    }
    /// Lines of what looks like text from afar.
    func withText(_ lines: Int, from top: Int = 60) -> ScreenSignature {
        var pixels = self.pixels
        for line in 0..<lines {
            for row in 0..<3 { for column in 60..<360 where (column * 7 + line * 3) % 5 < 3 { pixels[(top + line * 7 + row) * Self.width + column] = 80 } }
        }
        return ScreenSignature(pixels: pixels)
    }
}

/// The screen as Claude saw it: an app with a few things in it.
private let before = plain(200).with(0, 13, width, 20, shade: 170).withText(12, from: 80)
/// A browser's window over nearly all of it, with nothing on its page.
private let emptyPage = plain(200).with(0, 13, width, 27, shade: 225).with(20, 20, 200, 4).with(0, 40, width, 260, shade: 255)
private let page = emptyPage.withText(28)
private let menu = before.with(200, 20, 60, 80, shade: 240).with(205, 60, 50, 8, shade: 120)

/// Plays a wait through, as ToolRouter+Wait.swift carries it out. `screen`: what there is to see so many seconds into it.
/// Gives when it was over, whether by itself, and what Claude is told.
private func wait(_ seconds: Double = 10, from seen: ScreenSignature? = before, taking: Double = 0.12, after action: Bool = false,
                  _ screen: (Double) -> ScreenSignature) -> (at: Double, isOver: Bool, words: String, looks: Int) {
    var watch = WaitWatch(before: seen, followsAction: action)
    var now = 0.0, looks = 0
    while now < seconds {
        let picture = screen(now)
        now += taking
        looks += 1
        guard now < seconds else { break }
        if watch.isOver(afterSeeing: picture, at: now) { return (now, true, watch.words(after: now, isOver: true), looks) }
        now += WaitWatch.pause(lookTook: taking)
    }
    return (seconds, false, watch.words(after: seconds, isOver: false), looks)
}

private func blinks(_ time: Double, each seconds: Double) -> Bool { Int(time / seconds) % 2 == 1 }

private func testWaits() {
    section("Waiting for something to come")
    var waited = wait { $0 < 2 ? before : page }
    expect(waited.isOver && waited.at >= 2 + WaitWatch.stillFor && waited.at < 3.7, "a page that comes after 2 s ends a wait of 10: \(waited)")
    expect(waited.words.hasPrefix("Waited 3.") && waited.words.hasSuffix(" seconds: the screen has changed and come to rest."), waited.words)
    waited = wait { $0 < 4 ? before : before.with(100, 100, 27, 27).with(160, 100, 27, 27, shade: 190) }
    expect(waited.isOver && waited.at < 5.8, "so does the other player's move: \(waited)")
    waited = wait { _ in page }
    expect(waited.isOver && waited.at >= WaitWatch.stillFor && waited.at < 1.7, "what came while Claude was still deciding to wait counts: \(waited)")
    waited = wait { page.with(100, 100, blinks($0, each: 0.5) ? 1 : 2, 6) }
    expect(waited.isOver && waited.at < 2.6, "a blinking caret doesn't hold it up: \(waited)")
    waited = wait { page.with(440, 45, 2 + Int($0) % 3 * 2, 4) }
    expect(waited.isOver && waited.at < 2.2, "nor does a small clock: \(waited)")
    waited = wait { page.with(300 + Int($0 * 20) % 4 * 6, 2, 6, 6) }
    expect(waited.isOver && waited.at < 1.7, "nor an icon that moves in the menu bar: \(waited)")
    waited = wait(taking: 0.6) { $0 < 2 ? before : page }
    expect(waited.isOver && waited.at < 6 && waited.looks <= 5, "on a slow Mac, it looks less often, and still ends: \(waited)")
    waited = wait { _ in before }
    expect(waited.looks <= 41, "no more than four looks a second: \(waited.looks)")
    expect(WaitWatch.pause(lookTook: 0.05) == 0.2 && WaitWatch.pause(lookTook: 0.6) == 0.6 && WaitWatch.pause(lookTook: 0.2) == 0.2)
    waited = wait(from: nil) { $0 < 1 ? before : page }
    expect(waited.isOver && waited.at < 2.8, "without an earlier picture, it goes by the screen as the wait began: \(waited)")
    waited = wait(from: nil) { _ in before }
    expect(!waited.isOver, "where nothing comes, it lasts then as well")
}

private func testWaitsThatMustNotBeShort() {
    section("Waits that must not end early")
    var waited = wait { _ in before }
    expect(!waited.isOver && waited.words == "Waited the whole 10 seconds: next to nothing on the screen has changed.", "nothing changes: \(waited)")
    waited = wait { before.with(240, 150, 6, blinks($0, each: 0.5) ? 6 : 3) }
    expect(!waited.isOver, "a small thing that blinks is nothing: \(waited)")

    // A page that goes blank, then has its frame, then what Claude waits for.
    waited = wait { $0 < 0.5 ? before : $0 < 2.4 ? emptyPage : $0 < 3.3 ? emptyPage.withText(3) : page }
    expect(waited.isOver && waited.at >= 3.3 + WaitWatch.stillFor, "neither the empty page nor its frame ends it: \(waited)")
    waited = wait { $0 < 0.5 ? before : emptyPage }
    expect(!waited.isOver, "a page that stays empty never does: \(waited)")
    expect(waited.words.hasSuffix("the screen has changed, and may not be done yet."), waited.words)
    waited = wait { time in
        guard time >= 0.5 else { return before }
        let turn = Int(time * 12) % 8
        return time < 5 ? emptyPage.withText(6).with(230 + turn * 2, 200 + (turn * 3) % 8, 5, 5) : page
    }
    expect(waited.isOver && waited.at >= 5 + WaitWatch.stillFor, "a spinner says that it goes on: \(waited)")

    waited = wait { (1..<2.5).contains($0) ? before.with(300, 40, 100, 30, shade: 90).with(0, 0, blinks($0, each: 0.3) ? 60 : 1, 20) : before }
    expect(!waited.isOver, "what came and went leaves the screen as Claude saw it: \(waited)")
    waited = wait { page.with(Int($0 * 40) % 300, 100, 60, 60) }
    expect(!waited.isOver && waited.words.hasSuffix("may not be done yet."), "what never stops moving never ends it: \(waited)")
    waited = wait { page.with(200, 100, 40, 20 + Int($0) % 2 * 12) }
    expect(!waited.isOver, "nor does a large countdown, once a second: \(waited)")
    waited = wait(12) { page.with(20, 45, 10 + Int(min($0, 6) * 24), 2, shade: 200).with(60, 250, 4 + Int(min($0, 6) * 40), 4) }
    expect(waited.isOver && waited.at >= 6 + 0.9, "words that are being written are waited for: \(waited)")
    waited = wait { $0 < 1 ? before : menu.with(100, 200, 40, 10 + Int(min($0, 5) / 0.9) * 8) }
    expect(waited.isOver && waited.at >= 4.5 + WaitWatch.stillFor, "with something new every 0.9 s, it waits for the last of it: \(waited)")
    waited = wait(1.5) { $0 < 1 ? before : page }
    expect(!waited.isOver && waited.at == 1.5, "never longer than Claude said: \(waited)")
    expect(WaitWatch.stillFor > 1 && WaitWatch.stillAfterAction > 2 * WaitWatch.stillFor)
}

private func testWaitsAfterAnAction() {
    section("Waits at the end of a list")
    var waited = wait(after: true) { $0 < 0.2 ? before : menu }
    expect(waited.isOver && waited.at >= 0.2 + WaitWatch.stillAfterAction, "what the click itself showed is no reason to be quick: \(waited)")
    expect(waited.words.hasSuffix(" seconds: nothing more has shown since the action before it."), waited.words)
    waited = wait(after: true) { $0 < 0.2 ? before : $0 < 2.4 ? menu : page }
    expect(waited.isOver && waited.at >= 2.4 + WaitWatch.stillFor && waited.at < 4.1 && waited.words.hasSuffix("the screen has changed and come to rest."),
           "the page the click opens is: \(waited)")
    waited = wait(after: true) { $0 < 3 ? before : page }
    expect(waited.isOver && waited.at < 4.7, "also when the click itself showed nothing: \(waited)")
    waited = wait(after: true) { _ in before }
    expect(!waited.isOver, "and when nothing comes at all, it lasts: \(waited)")

    func places(_ actions: JSONValue) -> [WaitPlace] {
        let steps = (try? ActionBatch.steps(from: ["actions": actions])) ?? []
        return steps.indices.filter { steps[$0].tool == .wait }.map { ActionBatch.waitPlace(at: $0, in: steps) }
    }
    let click: JSONValue = ["action": "click", "x": 1, "y": 2], pause: JSONValue = ["action": "wait", "seconds": 3]
    expectEqual(places([click, pause]), [.afterAction])
    expectEqual(places([click, pause, click]), [.inList], "with more to come, nobody looks before it is done")
    expectEqual(places([click, pause, pause]), [.inList, .afterAction], "nobody has seen what the click did")
    expectEqual(places([pause]), [.byItself])
    expectEqual(places([pause, pause]), [.inList, .byItself])
}

private func testWaitTool() {
    section("The wait tool")
    func call(_ arguments: JSONValue) -> WaitCall? { try? WaitCall(ToolArguments(arguments)) }
    expect(call([:])?.seconds == 1 && call([:])?.isWhole == false)
    expect(call(["seconds": 99])?.seconds == 10 && call(["seconds": 0])?.seconds == 0.2)
    expect(call(["seconds": 5, "whole_time": true])?.isWhole == true && call(["whole_time": false])?.isWhole == false)
    expect(call(["seconds": "soon"]) == nil && call(["whole_time": "perhaps"]) == nil, "what isn't right is said")
    let tool = ToolCatalog.tools.first { $0.name == ToolName.wait.rawValue }
    expectEqual(tool?.inputSchema["properties"]?["whole_time"]?["type"], "boolean")
    expect(tool?.description.contains("ends by itself once the screen has changed") == true && tool?.description.contains("the longest it may last") == true, tool?.description ?? "missing")
    let list = ToolCatalog.tools.first { $0.name == ToolName.doActions.rawValue }?.description ?? ""
    expect(list.contains("Put a wait for something that is to come last"), list)
    let watch = WaitWatch(before: before)
    expect(!watch.hasLooked && !watch.hasChanged)
    expectEqual(watch.words(after: 5, isOver: false, inWindow: true), "Waited the whole 5 seconds: next to nothing in the window has changed.")
    expectEqual(watch.words(after: 1.34, isOver: true, inWindow: true), "Waited 1.3 seconds: the window has changed and come to rest.")
}

private func testEmptyPages() {
    section("Pages that are still empty")
    expect(emptyPage.isEmptyPage(after: before), "a window with nothing on its page")
    expect(emptyPage.with(236, 170, 8, 8, shade: 120).isEmptyPage(after: before), "or a spinner")
    expect(!page.isEmptyPage(after: before) && !emptyPage.withText(6, from: 130).isEmptyPage(after: before), "with some text, it isn't empty")
    let sparse = (0..<14).reduce(emptyPage) { $0.with(180 + $1 * 9, 130, 5, 10, shade: 120) }
    expect(!sparse.isEmptyPage(after: before), "nor is one with little more than a name on it, in a window that fills a large display")
    expect(!before.isEmptyPage(after: before) && !before.isEmptyPage(after: page), "nor is what Claude saw already, or an app that is back")
    expect(!before.with(180, 100, 100, 60, shade: 250).isEmptyPage(after: before), "a small window is no page")
    expect(!ScreenSignature(pixels: [1, 2]).isEmptyPage(after: before), "nor is a picture of another size")
    expect(!page.stirs(since: page) && page.with(100, 100, 1, 6).stirs(since: page) && !page.with(440, 1, 12, 8).stirs(since: page) && page.stirs(since: ScreenSignature(pixels: [1])))
}

private func testOpening() {
    section("Apps and pages that open")
    /// Plays a settling through: what there is to see, and whether there is a window, so many seconds after the action.
    func play(_ rule: SettleRule, before: ScreenSignature? = nil, taking: Double = 0.1, isThere: (Double) -> Bool = { _ in true },
              _ screen: (Double) -> ScreenSignature) -> (at: Double, used: ScreenSignature, hadWindow: Bool) {
        var watch = SettleWatch(rule, before: before)
        var now = watch.firstPause
        while true {
            let there = isThere(now), picture = screen(now)
            now += taking
            guard let pause = watch.pause(afterSeeing: picture, at: now, lookTook: taking, isThere: there) else { return (now, picture, there) }
            now += pause
        }
    }
    let now = play(.broughtForward) { $0 < 0.35 ? before : page }
    expect(now.at < 0.9 && now.used == page, "a window that was there all along: \(now.at) s")
    let usual = play(.startedApp) { _ in page }, asBefore = play(.openedApp) { _ in page }
    expect(usual.at == asBefore.at && usual.at >= 0.9, "an app with its window up is looked at as ever: \(usual.at) s")
    let late = play(.startedApp, isThere: { $0 >= 1.8 }) { $0 < 1.8 ? before : $0 < 2 ? emptyPage : page }
    expect(late.hadWindow && late.used == page && late.at >= 1.8 + SettleRule.drawsWithin && late.at < 2.8, "one that takes longer is waited for, until its window is drawn: \(late.at) s")
    let latest = play(.startedApp, isThere: { $0 >= 2.3 }) { $0 < 2.3 ? before : page }
    expect(latest.hadWindow && latest.at < 3.3, "\(latest.at)")
    let never = play(.startedApp, isThere: { _ in false }) { _ in before }
    expect(never.at >= 2 && never.at <= 2.5, "one without a window isn't waited for for long: \(never.at) s")
    let restless = play(.startedApp, isThere: { $0 >= 2.3 }) { page.with(Int($0 * 200) % 300, 100, 60, 60) }
    expect(restless.at <= 2.5 + SettleRule.restAfterArrival + 0.01, "nor one that never stops moving: \(restless.at) s")

    let quick = play(.loadingPage, before: before) { _ in page }, quickBefore = play(.openedPage, before: before) { _ in page }
    expect(quick.at == quickBefore.at && quick.at >= 1.8, "a page that is there is looked at as ever: \(quick.at) s")
    let slow = play(.loadingPage, before: before) { $0 < 1 ? before : $0 < 3 ? emptyPage : page }
    expect(slow.used == page && slow.at < 4, "one that is still empty is waited for: \(slow.at) s")
    let blank = play(.loadingPage, before: before) { $0 < 1 ? before : emptyPage }
    expect(blank.used == emptyPage && blank.at >= 3 && blank.at <= 4, "for so long: \(blank.at) s")
    expect(play(.openedPage, before: before) { $0 < 1 ? before : emptyPage }.at < 2.5, "but not in the background, where a window may only not have been drawn")
    expect(play(.loadingPage, before: before) { _ in before }.at <= 3, "a page that opened nowhere to be seen, as long as ever")

    // By the windows on the screen.
    func window(_ id: UInt32, of app: Int32, _ frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600), layer: Int = 0) -> WindowFacts {
        WindowFacts(windowID: id, bundleID: nil, appName: "", processID: app, frame: frame, layer: layer)
    }
    let mail = window(1, of: 10), notes = window(2, of: 20), bar = window(9, of: 99, CGRect(x: 0, y: 0, width: 1440, height: 25), layer: 24)
    expect(OpenedWindow.wasThere(of: 20, before: [bar, mail, notes], now: [bar, notes, mail]), "it only came to the front")
    // Asked for “Chrome Canary” with Chrome in front, or for an app that takes longer than Wingsuit waits for it to come forward.
    expect(!OpenedWindow.wasThere(of: 10, before: [bar, mail, notes], now: [bar, mail, notes]), "an app that was in front already may not be the one that opens")
    expect(!OpenedWindow.wasBehind(10, before: [bar, mail, notes]) && OpenedWindow.wasBehind(20, before: [bar, mail, notes]))
    expect(!OpenedWindow.wasBehind(20, before: [mail]) && !OpenedWindow.wasBehind(99, before: [bar, mail]), "nor does an icon in the menu bar make a window")
    expect(!OpenedWindow.wasThere(of: 20, before: [bar, mail, notes], now: [bar, mail, notes]), "not before its window is in front")
    expect(!OpenedWindow.wasThere(of: 20, before: [mail], now: [notes, mail]) && !OpenedWindow.wasThere(of: 20, before: [mail, notes], now: [window(3, of: 20), notes, mail]),
           "a new window has to be drawn first")
    expect(!OpenedWindow.wasThere(of: 20, before: [mail, notes], now: [window(2, of: 20, CGRect(x: 0, y: 0, width: 300, height: 300)), mail]), "and so has one that changes")
    expect(!OpenedWindow.wasThere(of: 20, before: [], now: []) && !OpenedWindow.wasThere(of: 20, before: [mail], now: [mail]))
    let tip = window(4, of: 20, CGRect(x: 0, y: 0, width: 60, height: 20)), panel = window(5, of: 20, layer: 3), desktop = window(6, of: 20, layer: -20)
    expect(OpenedWindow.isThere(of: 20, before: [mail], now: [notes, mail]) && OpenedWindow.isThere(of: 20, before: [mail], now: [panel, mail]))
    expect(!OpenedWindow.isThere(of: 20, before: [mail], now: [mail]) && !OpenedWindow.isThere(of: 20, before: [mail], now: [tip, desktop, mail]), "a tip or the desktop is no window to work in")
    expect(OpenedWindow.isThere(of: 20, before: [mail], now: [window(7, of: 30), mail]), "some apps have a helper show it")
}
