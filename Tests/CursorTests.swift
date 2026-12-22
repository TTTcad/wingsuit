import CoreGraphics
import Foundation

// Unit tests for the user's pointer, which Claude borrows and gives back, and for how Claude's
// own cursor moves.

func runCursorTests() {
    testPointerGoesBack()
    testPointerMovedMeanwhile()
    testEventsOnTheirWay()
    testDragsOnABusyMac()
    testHandMovingMeanwhile()
    testEventsHeldUp()
    testPointerStaysOnTheDisplays()
    testWhosePressItIs()
    testUsersClicksAreCounted()
    testCursorGlides()
    testCursorPresses()
    testWhatClaudeHearsAboutThePointer()
}

private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

private func near(_ a: CGPoint, _ b: CGPoint, within reach: CGFloat = 0.001) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= reach
}

private func moved(_ dx: CGFloat, _ dy: CGFloat, from point: CGPoint) -> CGPoint { CGPoint(x: point.x + dx, y: point.y + dy) }

/// The pointer on a pretend Mac, with a clock of its own. Claude's events get through some time after
/// they are sent, always in order, and a hand may be moving the mouse all along.
private struct PretendPointer {
    var loan: PointerLoan
    var time = 0.0
    let home: CGPoint
    /// How long an event sent at a time takes to get through.
    let delay: (Double) -> Double
    /// How far the hand has moved the mouse by a time.
    let hand: (Double) -> CGVector
    private var arrivals: [(at: Double, place: CGPoint)] = []

    init(home: CGPoint, delay: @escaping (Double) -> Double, hand: @escaping (Double) -> CGVector) {
        (self.home, self.delay, self.hand) = (home, delay, hand)
        loan = PointerLoan(home: home, time: 0)
    }

    /// Where the pointer is now. Events put it on whole points, as an old Mac may.
    var now: CGPoint {
        guard let last = arrivals.last(where: { $0.at <= time }) else { return moved(hand(time).dx, hand(time).dy, from: home) }
        let before = hand(last.at), by = hand(time)
        return moved(by.dx - before.dx, by.dy - before.dy, from: CGPoint(x: last.place.x.rounded(), y: last.place.y.rounded()))
    }

    mutating func send(to place: CGPoint) {
        loan.willPut(at: place, from: now, time: time)
        arrivals.append((max(time + delay(time), (arrivals.last?.at ?? 0) + 0.0001), place))
    }

    /// Time goes by, with a look every few milliseconds, as `PointerLending` has them.
    mutating func rest(_ seconds: Double) {
        let end = time + seconds
        while time + 0.006 < end {
            time += 0.006
            loan.look(at: now, time: time)
        }
        time = end
    }

    /// How far from where the user has it the pointer goes back to, a while after the last event.
    mutating func offWhenBack(after seconds: Double) -> CGFloat {
        rest(seconds)
        for _ in 0..<20 where loan.isWaitingForEvent { rest(0.006) }
        let place = loan.returnPlace(from: now, time: time, displays: [])
        return PointerLoan.distance(place, moved(hand(time).dx, hand(time).dy, from: home))
    }

    /// The pauses are those of `InputController`.
    mutating func click(at spot: CGPoint, times: Int = 1) {
        send(to: spot)
        rest(0.015)
        for click in 1...times {
            send(to: spot)
            rest(0.03)
            send(to: spot)
            if click < times { rest(0.07) }
        }
    }

    mutating func drag(from start: CGPoint, to end: CGPoint) {
        send(to: start)
        rest(0.015)
        send(to: start)
        rest(0.08)
        for step in 1...12 {
            let share = CGFloat(step) / 12
            send(to: CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share))
            rest(0.012)
        }
        rest(0.06)
        send(to: end)
    }

    mutating func scroll(at spot: CGPoint, notches: Int) {
        send(to: spot)
        rest(0.015 + 0.012 * Double(notches))
    }
}

/// A hand that goes one way all the time, in points per second.
private func going(_ dx: CGFloat, _ dy: CGFloat) -> (Double) -> CGVector { { CGVector(dx: dx * CGFloat($0), dy: dy * CGFloat($0)) } }

private func testPointerGoesBack() {
    section("The pointer goes back where the user had it")
    let home = CGPoint(x: 210.4, y: 640.2), spot = CGPoint(x: 900.3, y: 120.7)
    var loan = PointerLoan(home: home, time: 0)
    expect(!loan.wasPut, "nothing has been done with it yet")
    loan.willPut(at: spot, from: home, time: 0)
    loan.willPut(at: spot, from: spot, time: 0.015)    // the press
    loan.willPut(at: spot, from: spot, time: 0.045)    // and letting go
    expect(loan.wasPut)
    expectEqual(loan.returnPlace(from: spot, time: 0.1, displays: [screen]), home, "to the very place, not a rounded one")

    // Where macOS puts it is rounded: that is no movement of the user's, however many events there are.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    for step in 1...50 { loan.willPut(at: spot, from: CGPoint(x: spot.x.rounded(.down), y: spot.y.rounded(.up)), time: Double(step) * 0.01) }
    expectEqual(loan.moved, .zero, "rounding adds up to nothing")
    expectEqual(loan.returnPlace(from: CGPoint(x: 900, y: 121), time: 0.6, displays: [screen]), home)

    // A drag: a press, many moves with the button held, and letting go at the end.
    loan = PointerLoan(home: home, time: 0)
    var last = home
    for step in 0...12 {
        let point = CGPoint(x: 200 + CGFloat(step) * 40, y: 300 + CGFloat(step) * 10)
        loan.willPut(at: point, from: last, time: Double(step) * 0.012)
        last = point
    }
    expectEqual(loan.returnPlace(from: last, time: 0.3, displays: [screen]), home, "after a drag too")

    // Claude acts right where the user has the pointer.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: home, from: home, time: 0)
    expectEqual(loan.returnPlace(from: home, time: 0.05, displays: [screen]), home)
    expectEqual(loan.placeBeforeLateEvent(now: home, time: 0.06), nil, "there is nothing to put right then")
}

private func testPointerMovedMeanwhile() {
    section("The pointer goes back, plus the way the user moved the mouse")
    let home = CGPoint(x: 200, y: 600), spot = CGPoint(x: 900, y: 120)

    var loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    loan.willPut(at: spot, from: moved(6, -3, from: spot), time: 0.015)     // Claude's press puts it back on the spot
    loan.willPut(at: spot, from: moved(10, 0, from: spot), time: 0.045)
    let back = loan.returnPlace(from: moved(0, 40, from: spot), time: 0.095, displays: [screen])
    expect(near(back, CGPoint(x: 216, y: 637)), "every bit of the way counts, also what Claude's next event took back: \(back)")

    // A slow hand, a point at a time: that adds up to a movement as well.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    for step in 0...40 { loan.look(at: moved(CGFloat(step), 0, from: spot), time: 0.005 + Double(step) * 0.005) }
    expect(near(loan.returnPlace(from: moved(40, 0, from: spot), time: 0.22, displays: [screen]), moved(40, 0, from: home), within: 2), "\(loan.returned ?? .zero)")

    // During a drag, whose moves put it somewhere else each time.
    loan = PointerLoan(home: home, time: 0)
    var now = home
    for step in 0...12 {
        let point = CGPoint(x: 300 + CGFloat(step) * 40, y: 300)
        loan.willPut(at: point, from: now, time: Double(step) * 0.012)
        now = moved(3, 0, from: point)    // a hand on the mouse all along
    }
    expect(near(loan.returnPlace(from: now, time: 0.3, displays: [screen]), moved(39, 0, from: home)), "\(loan.returned ?? .zero)")

    // Once it is worked out, it stays: what the user does after that is simply theirs.
    expectEqual(loan.returnPlace(from: spot, time: 0.31, displays: [screen]), moved(39, 0, from: home))

    // Moved somewhere to rest, then on to the next action: home is still home.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    let item = moved(40, 90, from: spot)
    loan.willPut(at: item, from: spot, time: 2)
    loan.willPut(at: item, from: item, time: 2.015)
    expectEqual(loan.returnPlace(from: item, time: 2.1, displays: [screen]), home)
}

private func testEventsOnTheirWay() {
    section("Events of Claude's that take a moment to get through")
    let home = CGPoint(x: 200, y: 600), spot = CGPoint(x: 900, y: 120)
    var loan = PointerLoan(home: home, time: 0)
    expect(!loan.isWaitingForEvent, "nothing was sent")
    loan.willPut(at: spot, from: home, time: 0)
    loan.look(at: home, time: 0.005)
    expect(loan.isWaitingForEvent, "the pointer hasn't stirred yet")
    // The press goes out before the move has got through: the pointer is still at home, which is no movement.
    loan.willPut(at: spot, from: home, time: 0.015)
    expectEqual(loan.moved, .zero, "the way to the spot is not taken for the user's")
    loan.willPut(at: spot, from: CGPoint(x: 204, y: 600), time: 0.045)
    expectEqual(loan.moved, CGVector(dx: 4, dy: 0), "but what they moved it by at home is theirs")
    expect(loan.isWaitingForEvent)
    loan.look(at: spot, time: 0.05)
    expect(!loan.isWaitingForEvent, "and now it has got there")
    expect(near(loan.returnPlace(from: spot, time: 0.1, displays: [screen]), CGPoint(x: 204, y: 600)), "\(loan.returned ?? .zero)")

    // Nothing got through at all, as when the permission is gone: the pointer never left.
    loan = PointerLoan(home: home, time: 0)
    for step in 0..<3 { loan.willPut(at: spot, from: home, time: Double(step) * 0.02) }
    expectEqual(loan.returnPlace(from: home, time: 0.2, displays: [screen]), home)

    expect(PointerLoan.restAfterAction >= 0.04 && PointerLoan.restAfterAction <= 0.06, "a moment for the app that was clicked")
    expect(PointerLoan.restAfterMenuClick > PointerLoan.restAfterAction && PointerLoan.restAfterMenuClick <= 0.2,
           "and a little more for one that opens a menu where the pointer is")
    expect(PointerLoan.restAfterScroll >= 0.1 && PointerLoan.restAfterScroll <= 0.2, "and for the last turns of the wheel")
}

private func testDragsOnABusyMac() {
    section("Nobody touches the mouse: the pointer goes home exactly, however late events get through")
    let home = CGPoint(x: 300, y: 700), start = CGPoint(x: 200, y: 200)
    let ends = [CGPoint(x: 900, y: 450), CGPoint(x: 260, y: 200), CGPoint(x: 212, y: 203), CGPoint(x: 700, y: 200), CGPoint(x: 180, y: 640)]
    // Less than the time from one move of a drag to the next, and one to five times that.
    for milliseconds in [1.0, 6, 11, 13, 16, 22, 30, 40, 60] {
        for end in ends {
            var mac = PretendPointer(home: home, delay: { _ in milliseconds / 1000 }, hand: { _ in .zero })
            mac.drag(from: start, to: end)
            expectEqual(mac.offWhenBack(after: PointerLoan.restAfterAction), 0, "a drag to \(end), each event \(milliseconds) ms late")
        }
        for times in 1...2 {
            var mac = PretendPointer(home: home, delay: { _ in milliseconds / 1000 }, hand: { _ in .zero })
            mac.click(at: start, times: times)
            expectEqual(mac.offWhenBack(after: PointerLoan.restAfterAction), 0, "\(times) clicks, each event \(milliseconds) ms late")
        }
    }
    // Now late, now not.
    for seed in 0..<40 {
        let delay: (Double) -> Double = { time in 0.002 + 0.05 * abs(sin(time * 53 + Double(seed))) }
        var mac = PretendPointer(home: home, delay: delay, hand: { _ in .zero })
        mac.drag(from: start, to: ends[seed % ends.count])
        expectEqual(mac.offWhenBack(after: PointerLoan.restAfterAction), 0, "a drag to \(ends[seed % ends.count]), events late by turns (\(seed))")
    }
}

private func testHandMovingMeanwhile() {
    section("A hand that moves the mouse all along: the pointer goes back about as far as it went")
    let quick: (Double) -> Double = { _ in 0.001 }
    // Back towards home, past it even: it isn't taken for an event that hasn't got through.
    var mac = PretendPointer(home: CGPoint(x: 576, y: 500), delay: quick, hand: going(-700, 0))
    mac.scroll(at: CGPoint(x: 800, y: 500), notches: 10)
    var off = mac.offWhenBack(after: PointerLoan.restAfterScroll)
    expect(off < 10, "scrolling, with the hand going back towards home: \(off) points off")
    mac = PretendPointer(home: CGPoint(x: 560, y: 500), delay: quick, hand: going(-900, 0))
    mac.click(at: CGPoint(x: 800, y: 500))
    off = mac.offWhenBack(after: PointerLoan.restAfterMenuClick)
    expect(off < 15, "a right-click, with the hand going back towards home: \(off) points off")

    // Quicker than the moves of a short drag, in every direction.
    for (speed, name) in [(CGFloat(700), "8 points a step"), (1200, "14 points a step")] {
        for (dx, dy) in [(CGFloat(1), CGFloat(0)), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, -0.7)] {
            for length in [CGFloat(60), 150, 400] {
                mac = PretendPointer(home: CGPoint(x: 400, y: 600), delay: quick, hand: going(dx * speed, dy * speed))
                mac.drag(from: CGPoint(x: 700, y: 300), to: CGPoint(x: 700 + length, y: 300))
                off = mac.offWhenBack(after: PointerLoan.restAfterAction)
                expect(off < 60, "a drag of \(length) points, the hand going \(dx), \(dy) at \(name): \(off) points off, of \(speed * 0.35)")
            }
        }
    }
    // A hand on a busy Mac: not exact, but never thrown across the screen.
    for milliseconds in [8.0, 14, 25, 40] {
        for (dx, dy) in [(CGFloat(400), CGFloat(0)), (-400, 0), (0, 400), (250, -250)] {
            for end in [CGPoint(x: 900, y: 450), CGPoint(x: 600, y: 200), CGPoint(x: 350, y: 200)] {
                mac = PretendPointer(home: CGPoint(x: 300, y: 700), delay: { _ in milliseconds / 1000 }, hand: going(dx, dy))
                mac.drag(from: CGPoint(x: 200, y: 200), to: end)
                off = mac.offWhenBack(after: PointerLoan.restAfterAction)
                expect(off < 130, "a drag to \(end), events \(milliseconds) ms late, the hand going \(dx), \(dy): \(off) points off")
            }
        }
    }
}

private func testEventsHeldUp() {
    section("Events of Claude's that get through only once the pointer is back")
    let home = CGPoint(x: 200, y: 600), spot = CGPoint(x: 900, y: 120)
    func back() -> PointerLoan {
        var loan = PointerLoan(home: home, time: 0)
        loan.willPut(at: spot, from: home, time: 0)
        loan.willPut(at: spot, from: spot, time: 0.015)
        loan.willPut(at: spot, from: spot, time: 0.045)
        _ = loan.returnPlace(from: spot, time: 0.1, displays: [screen])
        return loan
    }
    var loan = back()
    expectEqual(loan.placeBeforeLateEvent(now: home, time: 0.11), nil, "it is back")
    expectEqual(loan.placeBeforeLateEvent(now: spot, time: 0.12), home, "carried off: right where the event puts it")
    expectEqual(loan.placeBeforeLateEvent(now: spot, time: 0.13), home, "still, as long as it hasn't been put back")
    expectEqual(loan.placeBeforeLateEvent(now: home, time: 0.14), nil)

    // The user has moved on by then, before or after it was carried off.
    loan = back()
    for step in 1...5 { expectEqual(loan.placeBeforeLateEvent(now: moved(CGFloat(step) * 12, 0, from: home), time: 0.1 + Double(step) * 0.01), nil) }
    expectEqual(loan.placeBeforeLateEvent(now: spot, time: 0.16), moved(60, 0, from: home), "it goes back to where the user has it by now")
    expectEqual(loan.placeBeforeLateEvent(now: moved(60, 0, from: home), time: 0.17), nil)
    expectEqual(loan.placeBeforeLateEvent(now: moved(9, -4, from: spot), time: 0.18), moved(69, -4, from: home), "no hand leaps that far")

    // The user goes where Claude clicked, or right past it: that is never undone.
    loan = back()
    var place = home, time = 0.1
    while PointerLoan.distance(place, spot) > 0.5 {
        let left = PointerLoan.distance(place, spot), step = min(max(left * 0.12, 1), 30)
        place = moved((spot.x - place.x) / left * step, (spot.y - place.y) / left * step, from: place)
        time += 0.01
        expectEqual(loan.placeBeforeLateEvent(now: place, time: time), nil, "\(left) points away")
    }

    // A spot that is no great way off: right there is right there, though a hand could have made it.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: moved(34, 0, from: home), from: home, time: 0)
    _ = loan.returnPlace(from: moved(34, 0, from: home), time: 0.05, displays: [screen])
    expectEqual(loan.placeBeforeLateEvent(now: home, time: 0.06), nil)
    expectEqual(loan.placeBeforeLateEvent(now: moved(34, 0, from: home), time: 0.07), home)

    // Claude's spot is right beside where the user has the pointer: no tug-of-war over a few points.
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: CGPoint(x: 206, y: 600), from: home, time: 0)
    _ = loan.returnPlace(from: CGPoint(x: 206, y: 600), time: 0.05, displays: [screen])
    expectEqual(loan.placeBeforeLateEvent(now: CGPoint(x: 206, y: 600), time: 0.06), nil)
    loan = PointerLoan(home: home, time: 0)
    loan.willPut(at: spot, from: home, time: 0)
    expectEqual(loan.placeBeforeLateEvent(now: spot, time: 0.01), nil, "nor before it has been put back at all")

    // All of a drag's last moves may be held up, not only its end.
    loan = PointerLoan(home: home, time: 0)
    for step in 0...4 { loan.willPut(at: CGPoint(x: 500 + CGFloat(step) * 50, y: 300), from: step == 0 ? home : CGPoint(x: 500, y: 300), time: Double(step) * 0.012) }
    _ = loan.returnPlace(from: CGPoint(x: 500, y: 300), time: 0.2, displays: [screen])
    expectEqual(loan.returned, home)
    expectEqual(loan.placeBeforeLateEvent(now: CGPoint(x: 600, y: 300), time: 0.21), home)
    expectEqual(loan.placeBeforeLateEvent(now: CGPoint(x: 700, y: 300), time: 0.22), home)

    // One of the action before gets through during the next: it is not the user who has moved the pointer.
    let next = CGPoint(x: 500, y: 700)
    loan = PointerLoan(home: home, time: 0.3, after: back())
    loan.look(at: home, time: 0.305)
    loan.look(at: spot, time: 0.31)
    loan.willPut(at: next, from: spot, time: 0.312)
    loan.look(at: next, time: 0.32)
    expectEqual(loan.returnPlace(from: next, time: 0.4, displays: [screen]), home)
    // Or it was only just put back when the next action begins, and gets home a moment later.
    loan = PointerLoan(home: home, now: spot, time: 0.1, after: back())
    loan.look(at: home, time: 0.102)
    loan.willPut(at: next, from: home, time: 0.103)
    loan.look(at: next, time: 0.108)
    expectEqual(loan.returnPlace(from: next, time: 0.2, displays: [screen]), home)
    // And when nothing was held up, that changes nothing.
    loan = PointerLoan(home: home, time: 0.3, after: back())
    loan.willPut(at: next, from: home, time: 0.31)
    loan.look(at: moved(8, 0, from: next), time: 0.32)
    expect(!loan.isWaitingForEvent)
    expect(near(loan.returnPlace(from: moved(8, 0, from: next), time: 0.4, displays: [screen]), moved(8, 0, from: home)), "\(loan.returned ?? .zero)")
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
    var loan = PointerLoan(home: CGPoint(x: 1400, y: 450), time: 0)
    loan.willPut(at: CGPoint(x: 300, y: 300), from: loan.home, time: 0)
    expectEqual(loan.returnPlace(from: CGPoint(x: 420, y: 300), time: 0.1, displays: [screen]), CGPoint(x: 1439, y: 450))
}

/// The mouse buttons as macOS 27 tells of them. Whether one is down, and each press of the user's, is known
/// at once. When the last press was, and how many there have been, comes only at every half second, with
/// Claude's among them, and the time is rounded down to the half second before.
private struct PretendButtons {
    var presses = MousePresses()
    private(set) var isDown = false
    private var all: [Double] = []

    /// When the last press was, by macOS's own clock, as anybody who asks for it hears at `time`.
    func lastPress(askedAt time: Double) -> Double? {
        all.last { ($0 * 2).rounded(.down) / 2 + 0.5 <= time }.map { ($0 * 2).rounded(.down) / 2 }
    }

    mutating func claudePresses(at time: Double) { presses.claudePressed(); isDown = true; all.append(time) }
    /// Its release goes out. `getsThrough`: at once, as it does as a rule.
    mutating func claudeLetsGo(at time: Double, getsThrough: Bool = true) {
        look(at: time)    // down, a few milliseconds before
        presses.claudeLetGo(at: time)
        if getsThrough { isDown = false }
    }
    /// An event of Claude's gets through that was held up.
    mutating func getsThrough(isDown: Bool) { self.isDown = isDown }
    /// `isPassedOn`: macOS has told Wingsuit of it already, which can take a moment longer than the button itself.
    mutating func userPresses(at time: Double, on target: MousePresses.Target = .elsewhere(window: 7), isPassedOn: Bool = true) {
        isDown = true
        all.append(time)
        if isPassedOn { presses.userPressed(.init(target: target, at: time)) }
    }
    mutating func userLetsGo() { isDown = false }
    mutating func look(at time: Double) { presses.look(aButtonIsDown: isDown, now: time) }
    /// Whether the user holds one, as `UsersMouse` asks.
    mutating func userHoldsOne(at time: Double) -> Bool {
        look(at: time)
        return presses.userHoldsOne(aButtonIsDown: isDown)
    }
}

private func testWhosePressItIs() {
    section("Whose press of a mouse button it is, on a Mac whose clock tells only every half second")
    // Claude clicks at any moment, and any time after that the user presses a button and keeps it down.
    var tooLate = 0
    for clicked in stride(from: 10.0, to: 10.5, by: 0.03) {
        for later in stride(from: 0.04, through: 1.2, by: 0.04) {
            var mac = PretendButtons()
            mac.claudePresses(at: clicked)
            expect(!mac.userHoldsOne(at: clicked + 0.01) && mac.presses.claudesIsUnderWay, "Claude's own button is not the user's")
            mac.claudeLetsGo(at: clicked + 0.03)
            let pressed = clicked + 0.03 + later
            expect(!mac.userHoldsOne(at: pressed - 0.005) && !mac.presses.claudesIsUnderWay)
            mac.userPresses(at: pressed, isPassedOn: false)
            expect(mac.userHoldsOne(at: pressed), "Claude clicked at \(clicked), the user pressed \(later) s later: theirs from the first moment on")
            // By macOS's own clock, that press isn't there yet, or was before Claude's.
            if (mac.lastPress(askedAt: pressed + 0.01) ?? 0) <= clicked { tooLate += 1 }
            mac.userLetsGo()
            expect(!mac.userHoldsOne(at: pressed + 1))
        }
    }
    expect(tooLate > 100, "that clock would have told too late, \(tooLate) times")

    // Pressed so soon after Claude let go that no look came in between: known by being passed on.
    var mac = PretendButtons()
    mac.claudePresses(at: 10)
    mac.claudeLetsGo(at: 10.03)
    mac.userPresses(at: 10.031, isPassedOn: false)
    expect(!mac.userHoldsOne(at: 10.035), "it may still be Claude's")
    mac.presses.userPressed(.init(target: .elsewhere(window: 7), at: 10.031))
    expect(mac.userHoldsOne(at: 10.036), "and a moment later it is known for the user's")

    // Claude's own release takes its time, or never gets through: that isn't taken for the user's hand.
    mac = PretendButtons()
    mac.claudePresses(at: 10)
    mac.claudeLetsGo(at: 10.03, getsThrough: false)
    for step in 0..<200 { expect(!mac.userHoldsOne(at: 10.03 + Double(step) * 0.01) && mac.presses.claudesIsUnderWay) }
    mac.getsThrough(isDown: false)
    expect(!mac.userHoldsOne(at: 12.1) && !mac.presses.claudesIsUnderWay)
    mac.userPresses(at: 13, isPassedOn: false)
    expect(mac.userHoldsOne(at: 13))
    // Nor is an old press of theirs: Claude has pressed one since.
    mac = PretendButtons()
    mac.userPresses(at: 9)
    mac.userLetsGo()
    mac.claudePresses(at: 10)
    mac.claudeLetsGo(at: 10.03, getsThrough: false)
    expect(!mac.userHoldsOne(at: 10.05))

    /// Claude has clicked before, and it was seen.
    func clickedBefore() -> MousePresses {
        var presses = MousePresses()
        presses.claudePressed()
        presses.look(aButtonIsDown: true, now: 9)
        presses.claudeLetGo(at: 9.03)
        presses.look(aButtonIsDown: false, now: 9.04)
        expect(!presses.claudesIsUnderWay)
        return presses
    }
    // Not even Claude's press has got through when it lets go: all the buttons are up, and still it isn't over.
    var presses = clickedBefore()
    presses.claudePressed()
    presses.look(aButtonIsDown: false, now: 10.01)
    presses.claudeLetGo(at: 10.03)
    presses.look(aButtonIsDown: false, now: 10.04)
    expect(presses.claudesIsUnderWay)
    presses.look(aButtonIsDown: true, now: 10.2)
    expect(!presses.userHoldsOne(aButtonIsDown: true), "held up on its way, it is Claude's all the same")
    presses.look(aButtonIsDown: false, now: 10.21)
    expect(!presses.claudesIsUnderWay)
    presses.look(aButtonIsDown: true, now: 10.3)
    expect(presses.userHoldsOne(aButtonIsDown: true), "the next one is the user's")

    // Both clicks of a double-click of Claude's are held up, and get through one after the other.
    presses = clickedBefore()
    for (pressed, letGo) in [(10.0, 10.03), (10.1, 10.13)] {
        presses.claudePressed()
        presses.look(aButtonIsDown: false, now: pressed + 0.01)
        presses.claudeLetGo(at: letGo)
        presses.look(aButtonIsDown: false, now: letGo + 0.005)
    }
    for (isDown, time) in [(true, 10.15), (false, 10.18), (true, 10.25)] {
        presses.look(aButtonIsDown: isDown, now: time)
        expect(!presses.userHoldsOne(aButtonIsDown: isDown) && presses.claudesIsUnderWay, "\(time)")
    }
    presses.look(aButtonIsDown: false, now: 10.28)
    expect(!presses.claudesIsUnderWay)

    // It was never seen, as when Wingsuit itself was busy just then: it is over after a while. And on a
    // Mac that never shows Claude's presses, nothing waits for one.
    for showsThem in [true, false] {
        presses = showsThem ? clickedBefore() : MousePresses()
        presses.claudePressed()
        presses.claudeLetGo(at: 10.03)
        presses.look(aButtonIsDown: false, now: 10.3)
        expectEqual(presses.claudesIsUnderWay, showsThem)
        presses.look(aButtonIsDown: false, now: 10.03 + MousePresses.latestArrival + 0.01)
        expect(!presses.claudesIsUnderWay)
        presses.look(aButtonIsDown: true, now: 11)
        expect(presses.userHoldsOne(aButtonIsDown: true))
    }

    // Held since before Claude did anything at all.
    mac = PretendButtons()
    mac.userPresses(at: 5, isPassedOn: false)
    expect(mac.userHoldsOne(at: 5))

    // A double-click of the user's.
    mac = PretendButtons()
    mac.claudePresses(at: 10)
    mac.claudeLetsGo(at: 10.03)
    mac.userPresses(at: 10.4)
    mac.userLetsGo()
    expect(!mac.userHoldsOne(at: 10.41) && mac.presses.userJustPressedOne(now: 10.41) && mac.presses.userJustPressedOne(now: 10.6), "the second click may follow")
    expect((mac.lastPress(askedAt: 10.41) ?? 0) <= 10, "which macOS's clock doesn't know of yet")
    expect(!mac.presses.userJustPressedOne(now: 10.7), "or not")
    for own in [MousePresses.Target.chat, .wingsuit] {
        mac.userPresses(at: 12, on: own)
        mac.userLetsGo()
        expect(!mac.presses.userJustPressedOne(now: 12.01), "Claude goes on right after a click on Allow")
    }
}

private func testUsersClicksAreCounted() {
    section("The user's clicks, which decide where typed text may go")
    var presses = MousePresses()
    presses.claudePressed()
    presses.claudeLetGo(at: 0.5)
    expect(presses.count == 0 && presses.countOffChat == 0 && presses.last == nil, "Claude's own never count")
    presses.userPressed(.init(target: .chat, at: 1))
    expect(presses.count == 1 && presses.countOffChat == 0, "the chat never takes the keyboard while Claude works")
    presses.userPressed(.init(target: .wingsuit, at: 2))
    presses.userPressed(.init(target: .elsewhere(window: nil), at: 3))
    expect(presses.count == 3 && presses.countOffChat == 2)
    expectEqual(presses.last, .init(target: .elsewhere(window: nil), at: 3))
    presses.forgetLast()
    expect(presses.last == nil && presses.countOffChat == 2, "a new request knows of no press yet, and counts on")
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
