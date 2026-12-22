import CoreGraphics
import Foundation

// Unit tests for what the live tests found on a real Mac (Sources/App/SelfTestLive*.swift).

func runLiveTests() {
    section("The pointer goes back to the nearest whole point")
    let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Where macOS puts the pointer: it drops what is after the point.
    func lands(_ place: CGPoint, on displays: [CGRect]) -> CGPoint {
        let asked = PointerLoan.wholePoint(nearest: place, on: displays)
        return CGPoint(x: asked.x.rounded(.down), y: asked.y.rounded(.down))
    }
    expectEqual(lands(CGPoint(x: 260.3984375, y: 314.75), on: [display]), CGPoint(x: 260, y: 315), "as seen on a real Mac, where it came back to 260, 314")
    expectEqual(lands(CGPoint(x: 260, y: 315), on: [display]), CGPoint(x: 260, y: 315), "a whole point stays as it is")
    var farthest: CGFloat = 0
    for x in stride(from: 700, to: 702, by: 0.0625) {
        for y in stride(from: 400, to: 402, by: 0.0625) {
            let place = CGPoint(x: x, y: y)
            farthest = max(farthest, PointerLoan.distance(place, lands(place, on: [display])))
        }
    }
    expect(farthest < 0.71, "never further off than half a point each way: \(farthest)")

    // Right at the edges, it stays on the display it was on.
    expectEqual(lands(CGPoint(x: 1439.9, y: 899.6), on: [display]), CGPoint(x: 1439, y: 899), "the far corner")
    expectEqual(lands(CGPoint(x: 0.2, y: 0.4), on: [display]), .zero, "the near one")
    let left = CGRect(x: -1920, y: -180, width: 1920, height: 1080)
    expectEqual(lands(CGPoint(x: -0.3, y: 500.7), on: [display, left]), CGPoint(x: -1, y: 501), "on a display to the left, not over onto the main one")
    expectEqual(lands(CGPoint(x: -1919.8, y: -179.6), on: [display, left]), CGPoint(x: -1920, y: -180), "its near corner")
    expectEqual(lands(CGPoint(x: 0.4, y: 10.2), on: [display, left]), CGPoint(x: 0, y: 10), "beside it, on the main one")

    // Over many clicks, nothing adds up. As in PointerLending: until the user moves the pointer from
    // where it was put back, its home stays the place that was meant.
    let home = CGPoint(x: 611.7, y: 507.6), spot = CGPoint(x: 300, y: 200)
    var meant = home, pointer = home, time = 0.0
    var places: [CGPoint] = []
    var before: PointerLoan?
    for _ in 0..<200 {
        var loan = PointerLoan(home: meant, now: pointer, time: time, after: before)
        loan.willPut(at: spot, from: pointer, time: time + 0.01)
        loan.look(at: spot, time: time + 0.02)
        meant = loan.returnPlace(from: spot, time: time + 0.1, displays: [display])
        pointer = lands(meant, on: [display])
        places.append(pointer)
        before = loan
        time += 1
    }
    expect(places.allSatisfy { $0 == CGPoint(x: 612, y: 508) }, "after 200 clicks it is still where it was after the first: \(places.last ?? .zero)")
    expect(PointerLoan.distance(meant, home) < 0.001, "and its home hasn't moved: \(meant)")
}
