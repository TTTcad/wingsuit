import CoreGraphics
import Foundation

// Unit tests for the user's pointer, which Claude borrows and gives back, and for how Claude's
// own cursor moves.

func runCursorTests() {
    testPointerGoesBack()
    testPointerMovedMeanwhile()
    testEventsOnTheirWay()
    testPointerStaysOnTheDisplays()
    testCursorGlides()
    testCursorPresses()
    testWhatClaudeHearsAboutThePointer()
}

private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

private func near(_ a: CGPoint, _ b: CGPoint, within reach: CGFloat = 0.001) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= reach
}

private func testPointerGoesBack() {
    section("The pointer goes back where the user had it")
    let home = CGPoint(x: 210.4, y: 640.2), spot = CGPoint(x: 900.3, y: 120.7)
    var loan = PointerLoan(home: home)
    expect(!loan.wasPut, "nothing has been done with it yet")
    loan.willPut(at: spot, from: home)
    loan.willPut(at: spot, from: spot)    // the press
    loan.willPut(at: spot, from: spot)    // and letting go
    expect(loan.wasPut)
    expectEqual(loan.returnPlace(from: spot, displays: [screen]), home, "to the very place, not a rounded one")

    // Where macOS puts it is rounded: that is no movement of the user's, however many events there are.
    loan = PointerLoan(home: home)
    loan.willPut(at: spot, from: home)
    for _ in 0..<50 { loan.willPut(at: spot, from: CGPoint(x: spot.x.rounded(.down), y: spot.y.rounded(.up))) }
    expectEqual(loan.moved, .zero, "rounding adds up to nothing")
    expectEqual(loan.returnPlace(from: CGPoint(x: 900, y: 121), displays: [screen]), home)

    // A drag: a press, many moves with the button held, and letting go at the end.
    loan = PointerLoan(home: home)
    var last = home
    for step in 0...12 {
        let point = CGPoint(x: 200 + CGFloat(step) * 40, y: 300 + CGFloat(step) * 10)
        loan.willPut(at: point, from: last)
        last = point
    }
    expectEqual(loan.returnPlace(from: last, displays: [screen]), home, "after a drag too")

    // Claude acts right where the user has the pointer.
    loan = PointerLoan(home: home)
    loan.willPut(at: home, from: home)
    expectEqual(loan.returnPlace(from: home, displays: [screen]), home)
    expect(!loan.wasCarriedOff(to: home), "there is nothing to put right then")
}

private func testPointerMovedMeanwhile() {
    section("The pointer goes back, plus the way the user moved the mouse")
    let home = CGPoint(x: 200, y: 600), spot = CGPoint(x: 900, y: 120)
    func moved(_ dx: CGFloat, _ dy: CGFloat, from point: CGPoint) -> CGPoint { CGPoint(x: point.x + dx, y: point.y + dy) }

    var loan = PointerLoan(home: home)
    loan.willPut(at: spot, from: home)
    loan.willPut(at: spot, from: moved(6, -3, from: spot))     // Claude's press puts it back on the spot
    loan.willPut(at: spot, from: moved(10, 0, from: spot))
    expect(near(loan.returnPlace(from: moved(0, 40, from: spot), displays: [screen]), CGPoint(x: 216, y: 637)),
           "every bit of the way counts, also what Claude's next event took back: \(loan.returned ?? .zero)")

    // A hand that sweeps across the screen is not mistaken for an event that is still on its way.
    loan = PointerLoan(home: home)
    loan.willPut(at: spot, from: home)
    loan.willPut(at: spot, from: moved(30, 20, from: spot))
    let swept = moved(60, 40, from: spot)
    expect(!loan.isWaitingForEvent(at: swept) && !loan.isWaitingForEvent(at: moved(30, 20, from: spot)))
    expect(near(loan.returnPlace(from: swept, displays: [screen]), moved(90, 60, from: home)), "\(loan.returned ?? .zero)")

    // During a drag, whose moves put it somewhere else each time.
    loan = PointerLoan(home: home)
    var now = home
    for step in 0...12 {
        let point = CGPoint(x: 300 + CGFloat(step) * 40, y: 300)
        loan.willPut(at: point, from: now)
        now = moved(3, 0, from: point)    // a hand on the mouse all along
    }
    expect(near(loan.returnPlace(from: now, displays: [screen]), moved(39, 0, from: home)), "\(loan.returned ?? .zero)")

    // Once it is worked out, it stays: what the user does after that is simply theirs.
    expectEqual(loan.returnPlace(from: spot, displays: [screen]), moved(39, 0, from: home))

    // Moved somewhere to rest, then on to the next action: home is still home.
    loan = PointerLoan(home: home)
    loan.willPut(at: spot, from: home)
    let item = moved(40, 90, from: spot)
    loan.willPut(at: item, from: spot)
    loan.willPut(at: item, from: item)
    expectEqual(loan.returnPlace(from: item, displays: [screen]), home)
}

private func testEventsOnTheirWay() {
    section("Events of Claude's that take a moment to get through")
    let home = CGPoint(x: 200, y: 600), spot = CGPoint(x: 900, y: 120)
    var loan = PointerLoan(home: home)
    expect(!loan.isWaitingForEvent(at: home), "nothing was sent")
    loan.willPut(at: spot, from: home)
    expect(loan.isWaitingForEvent(at: home), "the pointer hasn't stirred yet")
    expect(!loan.isWaitingForEvent(at: spot), "and now it has got there")
    // The press goes out before the move has got through: the pointer is still at home, which is no movement.
    loan.willPut(at: spot, from: home)
    expectEqual(loan.moved, .zero, "the way to the spot is not taken for the user's")
    loan.willPut(at: spot, from: CGPoint(x: 204, y: 600))
    expectEqual(loan.moved, CGVector(dx: 4, dy: 0), "but what they moved it by at home is theirs")
    expect(near(loan.returnPlace(from: spot, displays: [screen]), CGPoint(x: 204, y: 600)), "\(loan.returned ?? .zero)")

    // Put back, and carried off once more by one that came late.
    expect(loan.wasCarriedOff(to: spot) && loan.wasCarriedOff(to: CGPoint(x: 903, y: 118)), "right where the event put it")
    expect(!loan.wasCarriedOff(to: CGPoint(x: 204, y: 600)), "not while it is back")
    expect(!loan.wasCarriedOff(to: CGPoint(x: 500, y: 400)) && !loan.wasCarriedOff(to: CGPoint(x: 880, y: 140)),
           "anywhere else, the user has moved it: that is never undone")
    loan = PointerLoan(home: home)
    loan.willPut(at: spot, from: home)
    expect(!loan.wasCarriedOff(to: spot), "nor before it has been put back at all")

    // Claude's spot is right beside where the user has the pointer: no tug-of-war over a few points.
    loan = PointerLoan(home: home)
    loan.willPut(at: CGPoint(x: 206, y: 600), from: home)
    _ = loan.returnPlace(from: CGPoint(x: 206, y: 600), displays: [screen])
    expect(!loan.wasCarriedOff(to: CGPoint(x: 205, y: 600)))

    // Nothing got through at all, as when the permission is gone: the pointer never left.
    loan = PointerLoan(home: home)
    for _ in 0..<3 { loan.willPut(at: spot, from: home) }
    expectEqual(loan.returnPlace(from: home, displays: [screen]), home)

    expect(PointerLoan.restAfterAction >= 0.04 && PointerLoan.restAfterAction <= 0.06, "a moment for the app that was clicked")
    expect(PointerLoan.restAfterMenuClick > PointerLoan.restAfterAction && PointerLoan.restAfterMenuClick <= 0.2,
           "and a little more for one that opens a menu where the pointer is")
}

private func testPointerStaysOnTheDisplays() {
    section("The pointer stays on the displays")
    let left = CGRect(x: -1920, y: -180, width: 1920, height: 1080)    // beside the main one, a little higher
    let both = [screen, left]
    func kept(_ x: CGFloat, _ y: CGFloat, _ displays: [CGRect]) -> CGPoint { PointerLoan.kept(CGPoint(x: x, y: y), on: displays) }

    expectEqual(kept(700, 400, [screen]), CGPoint(x: 700, y: 400))
    expectEqual(kept(1439.6, 899.6, [screen]), CGPoint(x: 1439.6, y: 899.6), "right up to the edge")
    expectEqual(kept(1500, 400, [screen]), CGPoint(x: 1439, y: 400))
    expectEqual(kept(-30, 950, [screen]), CGPoint(x: 0, y: 899))
    expectEqual(kept(-30, 400, both), CGPoint(x: -30, y: 400), "that is on the display beside it")
    expectEqual(kept(-30, 899.5, both), CGPoint(x: -30, y: 899.5))
    expectEqual(kept(-800, 980, both), CGPoint(x: -800, y: 899), "below the higher one")
    expectEqual(kept(700, -60, both), CGPoint(x: 700, y: 0), "above the main one, nearer to it than to the other")
    // The display the pointer was on has been unplugged.
    expectEqual(kept(-900, 300, [screen]), CGPoint(x: 0, y: 300))
    expectEqual(kept(-900, 300, []), CGPoint(x: -900, y: 300), "no displays to go by")
    expectEqual(kept(-900, 300, [.zero, screen]), CGPoint(x: 0, y: 300), "one that is nowhere doesn't count")

    // The user pushes the mouse towards the edge while Claude has the pointer.
    var loan = PointerLoan(home: CGPoint(x: 1400, y: 450))
    loan.willPut(at: CGPoint(x: 300, y: 300), from: loan.home)
    expectEqual(loan.returnPlace(from: CGPoint(x: 420, y: 300), displays: [screen]), CGPoint(x: 1439, y: 450))
}

private func testCursorGlides() {
    section("Claude's cursor glides, briefly")
    let start = CGPoint(x: 100, y: 100)
    func seconds(_ distance: CGFloat) -> Double { CursorGlide.seconds(from: start, to: CGPoint(x: 100 + distance, y: 100)) }
    expectEqual(seconds(0), 0, "it is there already")
    var last = 0.0
    for distance in stride(from: CGFloat(1), through: 3000, by: 50) {
        let now = seconds(distance)
        expect(now >= CursorGlide.quickest && now <= CursorGlide.slowest && now >= last, "\(distance) points: \(now) s")
        last = now
    }
    expectEqual(seconds(5000), CursorGlide.slowest, "never longer, however far")
    expect(CursorGlide.quickest >= 0.08 && CursorGlide.slowest <= 0.16, "too short to wait for, long enough to follow")
    expectEqual(CursorGlide.seconds(from: start, to: CGPoint(x: CGFloat.nan, y: 1)), 0)

    // It comes into view beside its target, on the display, in every corner of it too.
    let size = screen.size
    for target in [CGPoint(x: 700, y: 400), .zero, CGPoint(x: 1439, y: 0), CGPoint(x: 0, y: 899), CGPoint(x: 1439, y: 899), CGPoint(x: 1405, y: 860)] {
        let entry = CursorGlide.entry(for: target, on: size)
        let away = hypot(entry.x - target.x, entry.y - target.y)
        expect(CGRect(origin: .zero, size: size).contains(entry) && away > 20 && away < 80, "\(target) from \(entry)")
    }
    expect(CursorGlide.entry(for: CGPoint(x: 700, y: 400), on: size).x > 700, "from the lower right, the way the arrow points")

    expectEqual(CursorGlide.staysFor, 6)
    expectEqual(CursorGlide.fadeOut, 0.25)
    expect(CursorGlide.fadeIn < CursorGlide.fadeOut)
}

private func testCursorPresses() {
    section("Claude's cursor presses")
    func isInOrder(_ steps: CursorGlide.Steps) -> Bool {
        steps.values.count == steps.times.count && steps.times.first == 0 && steps.times.last == 1
            && zip(steps.times, steps.times.dropFirst()).allSatisfy { $0 <= $1 } && steps.seconds > 0
    }
    let once = CursorGlide.press(times: 1), twice = CursorGlide.press(times: 2), thrice = CursorGlide.press(times: 3)
    expectEqual(once.values, [1, CursorGlide.pressedScale, 1], "down, and up again")
    expectEqual(twice.values, [1, CursorGlide.pressedScale, 1, CursorGlide.pressedScale, 1], "a double-click presses twice")
    expectEqual(thrice.values.filter { $0 < 1 }.count, 3)
    for steps in [once, twice, thrice] { expect(isInOrder(steps), "\(steps)") }
    expect(abs(twice.seconds - 2 * once.seconds) < 0.0001 && once.seconds < 0.2)
    expectEqual(CursorGlide.press(times: 0), once)
    expectEqual(CursorGlide.press(times: 9), thrice)
    expect(CursorGlide.pressedScale > 0.8 && CursorGlide.pressedScale < 1, "a small press")

    // A drag that begins while the cursor is still gliding there: it gets there, waits, and travels along.
    let drag = CursorGlide.drag(glideLeft: 0.06, hold: 0.08, travel: 0.16)
    expect(isInOrder(drag) && abs(drag.seconds - 0.24) < 0.0001, "\(drag)")
    expectEqual(drag.values, [0, 0, 0, 1], "it sets out only once the drag does")
    expect(abs(drag.times[1] * drag.seconds - 0.06) < 0.0001 && abs(drag.times[2] * drag.seconds - 0.08) < 0.0001)
    expect(isInOrder(CursorGlide.drag(glideLeft: 0, hold: 0.08, travel: 0.16)))
    let late = CursorGlide.drag(glideLeft: 0.2, hold: 0.08, travel: 0.16)
    expect(isInOrder(late) && abs(late.seconds - 0.36) < 0.0001, "not before it is there")
    expect(isInOrder(CursorGlide.drag(glideLeft: -1, hold: 0, travel: 0)))
}

private func testWhatClaudeHearsAboutThePointer() {
    section("What Claude hears about the pointer")
    let prompt = Prompts.system
    expect(prompt.contains("The pointer in a screenshot is the user's own. After each of your actions it is back where they had it"),
           "its place says nothing about where Claude clicked")
    expect(prompt.contains("When the user says \"this\" or \"here\", it is usually what the pointer is on."))
    expect(prompt.contains("Nor does the cursor that shows the user where you click."), "Claude's own cursor is never in a screenshot")
    expectEqual(prompt.components(separatedBy: "The pointer in a screenshot").count, 2, "said once")

    let hover = ToolCatalog.tools.first { $0.name == ToolName.moveMouse.rawValue }?.description ?? ""
    expect(hover.contains("the pointer goes back to where the user had it") && hover.contains("move there and click it in one do_actions list"),
           hover)
}
