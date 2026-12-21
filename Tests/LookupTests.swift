import CoreGraphics
import Foundation

// Unit tests for telling which window a press at a spot meets.

func runLookupTests() {
    section("Which window takes a press")
    let me: Int32 = 10
    func window(_ number: UInt32, pid: Int32) -> WindowFacts {
        WindowFacts(windowID: number, bundleID: nil, appName: "", processID: pid, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 0)
    }
    let chat = window(1, pid: me), history = window(7, pid: me), safari = window(6, pid: 40), vault = window(9, pid: 50)
    /// `taking`: the windows that macOS says would take a press at the spot, front to back. One that lets presses
    /// through is never among them, however much of the screen it covers.
    func met(_ taking: [WindowFacts]) -> (numbers: [UInt32], asked: Int) {
        var asked = 0
        let windows = PressedWindows.met(me: me) { above in
            asked += 1
            guard let above else { return taking.first }
            return taking.firstIndex { $0.windowID == above }.flatMap { taking.dropFirst($0 + 1).first }
        }
        return (windows.map(\.windowID), asked)
    }
    expectEqual(met([safari, vault]).numbers, [6], "the first of another app takes it")
    expectEqual(met([safari, vault]).asked, 1, "and nothing behind it is looked at")
    expectEqual(met([chat, history, vault, safari]).numbers, [1, 7, 9], "Wingsuit's own are named on the way there: the chat steps aside")
    expectEqual(met([chat, history]).numbers, [1, 7], "with nothing but the desktop behind them, only those")
    expectEqual(met([]).numbers, [], "on the desktop, none")
    expectEqual(PressedWindows.met(me: me) { _ in chat }.count, 1, "should macOS name the same window over and over, it ends")
}
