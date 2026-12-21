import CoreGraphics
import Foundation

// Unit tests for fixes to how Claude acts: quick requests that are not quick, and
// whether the screen changed at the circled spots while the user decided.

func runActingTests() {
    testQuickRequestsThatAreNot()
    testSpotsThatChanged()
    testOffLimitsHiddenAgain()
}

private func testQuickRequestsThatAreNot() {
    section("Quick requests: two steps, and what can't be taken back")
    let notQuick = [
        // Two actions, said without a comma.
        "scroll down click the first result", "open notes type hello", "press tab type hello",
        "scroll to the bottom click load more", "click the field type hello", "select the text copy it",
        "clique sur le champ tape bonjour", "fais défiler vers le bas clique sur le premier",
        // Money, code, other people, or losing work.
        "click Sell", "click Trade", "click Withdraw", "click Cash out", "click Swap", "click Stake", "click Bid",
        "click merge pull request", "click Deploy", "click Commit", "click Run", "click Execute",
        "click Cancel subscription", "click Move to Bin", "press command backspace", "press cmd backspace",
        "press cmd-backspace", "click repost", "click Call", "click Leave conversation", "clique sur vendre",
        "click Invest", "click Push", "click Retweet", "click FaceTime", "click Unfollow", "click Join",
        "press command Q", "press cmd w", "press ⌘Q", "quit Safari", "close the window", "exit Slack",
        "hang up", "quitte Safari", "ferme la fenêtre", "clique sur Retirer", "appelle Marie",
        "clique sur Résilier", "click Redeem",
    ]
    for text in notQuick {
        expect(!QuickRequest.isQuick(text, mode: .act), "not quick: \(text)")
    }
    // The name of what to click or press, right after the verb, is not a second action.
    let quick = [
        "click Copy", "click Open", "press Play", "click on Paste", "tap Select", "clique sur Copier", "double-click Open",
        "exit full screen", "leave full screen", "quitte le plein écran", "press enter", "click Save",
    ]
    for text in quick {
        expect(QuickRequest.isQuick(text, mode: .act), "quick: \(text)")
    }
    // But only right after the verb: further on, the word starts a second action, to be safe.
    expect(!QuickRequest.isQuick("click the switch", mode: .act))
    expect(!QuickRequest.isQuick("click Copy click Paste", mode: .act))
    expect(!QuickRequest.isQuick("copy paste it", mode: .act), "copying is no name of a thing to click")
}

private func testSpotsThatChanged() {
    section("The screen at the circled spots, before and after the user decided")
    let width = ScreenSignature.width
    let height = ScreenSignature.height
    /// A grey screen with a dark box on it, in signature pixels.
    func screen(box: (x: Int, y: Int, w: Int, h: Int)? = nil, value: UInt8 = 40) -> ScreenSignature {
        var pixels = [UInt8](repeating: 200, count: width * height)
        if let box {
            for y in box.y..<(box.y + box.h) {
                for x in box.x..<(box.x + box.w) where x >= 0 && y >= 0 && x < width && y < height {
                    pixels[y * width + x] = value
                }
            }
        }
        return ScreenSignature(pixels: pixels)
    }
    // A spot in the middle of a 1440×900 display: 10 signature pixels hold 30 points.
    let display = CGSize(width: 1440, height: 900)
    let middle = CGPoint(x: 720, y: 450)
    let corner = CGPoint(x: 30, y: 30)
    let plain = screen()
    expect(!SpotCheck.changed(plain, plain, at: middle, on: display), "the same screen has not changed")
    // A row of a list moves down under the spot.
    let row = screen(box: (x: 200, y: 145, w: 80, h: 8))
    let rowMoved = screen(box: (x: 200, y: 153, w: 80, h: 8))
    expect(SpotCheck.changed(row, rowMoved, at: middle, on: display), "a row that moved under the spot")
    expect(!SpotCheck.changed(row, rowMoved, at: corner, on: display), "far from the spot, nothing counts")
    // A blinking caret right at the spot is not a change: a text field is often where Claude clicks.
    let caret = screen(box: (x: 240, y: 147, w: 1, h: 6))
    expect(!SpotCheck.changed(plain, caret, at: middle, on: display), "a blinking caret at the spot")
    // A window or a sheet that came over it is.
    let sheet = screen(box: (x: 150, y: 100, w: 200, h: 120), value: 120)
    expect(SpotCheck.changed(plain, sheet, at: middle, on: display), "a sheet that came over the spot")
    // A spot at the very edge of the display is looked at within it.
    let edge = CGPoint(x: 0, y: 0)
    expect(!SpotCheck.changed(plain, plain, at: edge, on: display), "a spot in the corner")
    expect(SpotCheck.changed(plain, screen(box: (x: 0, y: 0, w: 12, h: 12)), at: edge, on: display), "and a change there")
    // Pictures of different sizes can't be compared: they count as changed.
    expect(SpotCheck.changed(plain, ScreenSignature(pixels: [0, 1, 2]), at: middle, on: display), "pictures that don't match")
    // A bigger display has more points to a signature pixel: the same 30 points around the spot are looked at.
    let big = CGSize(width: 2880, height: 1800)
    let small = screen(box: (x: 240, y: 150, w: 4, h: 4))
    expect(SpotCheck.changed(plain, small, at: CGPoint(x: 1440, y: 900), on: big), "a change filling the circle on a big display")
    expect(!SpotCheck.changed(plain, small, at: middle, on: display), "is a small one on a smaller display")
    // What the user saw in the circle is what counts, so the area is the circle's.
    expectEqual(SpotCheck.reach, 30)
}

private func testOffLimitsHiddenAgain() {
    section("Off-limits apps that came forward")
    let hidden = OffLimits.hiddenAgain("Zyx Vault")
    expect(hidden.hasPrefix("That brought Zyx Vault to the front") && hidden.contains("Wingsuit hid it again")
           && hidden.contains("Don't use it"), hidden)
    let late = OffLimits.openedLate("Zyx Vault")
    expect(late.hasPrefix("Not done: Zyx Vault") && late.contains("hid it again") && late.contains("screenshot"), late)
}
