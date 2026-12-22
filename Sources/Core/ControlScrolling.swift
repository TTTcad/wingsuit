import CoreGraphics
import Foundation

// Scrolling without the wheel: by the scroll bar of what is there, as far as the app has one, or by having it
// bring something further on into view, as web browsers can.

enum ScrollWay: String, Sendable {
    case up, down, left, right

    var isVertical: Bool { self == .up || self == .down }
    /// Towards the end of what is scrolled.
    var isForward: Bool { self == .down || self == .right }
    /// Where the end in that direction is.
    var end: String {
        switch self {
        case .up: return "top"
        case .down: return "bottom"
        case .left: return "left edge"
        case .right: return "right edge"
        }
    }
}

enum ControlScrolling {
    enum Outcome: Equatable, Sendable {
        case done(String)
        /// Neither way is there: a turn of the wheel, sent to the app alone, is left.
        case needsWheel
        case gone
        case noAnswer
    }

    /// How far a notch goes, in points: about three lines, as the wheel does.
    static let pointsPerNotch: CGFloat = 50

    /// Where the bar goes. `room`: how much further what is scrolled is than what can be seen of it, in points; nil if unknown.
    static func place(from now: Double, _ way: ScrollWay, notches: Int, room: CGFloat?) -> Double {
        let step = room.map { $0 > 1 ? Double(CGFloat(notches) * pointsPerNotch / $0) : 0 } ?? Double(notches) * 0.03
        return min(max(now + (way.isForward ? step : -step), 0), 1)
    }

    /// Scrolls what an element is in. The innermost part that has somewhere to go in that direction is meant.
    static func scroll(_ element: AppElement, _ way: ScrollWay, notches: Int, in window: AppElement, _ ui: AppInterface) -> Outcome {
        guard let links = ElementLink.chain(from: element, upTo: window, ui) else { return .gone }
        var isAtEnd = false, showsAll = false
        for area in links where area.role == "AXScrollArea" {
            guard let bar = ui.value(area.element, way.isVertical ? .verticalBar : .horizontalBar)?.element,
                  let facts = try? ui.values(bar, [.value, .isEnabled]).get() else { continue }
            guard facts[.isEnabled]?.flag != false else {
                showsAll = true    // a bar with nothing to do
                continue
            }
            guard let now = facts[.value]?.number, ui.isSettable(bar, .value) else { continue }
            let room = self.room(in: area.element, way, ui)
            let wanted = place(from: now, way, notches: notches, room: room)
            guard abs(wanted - now) > 0.0001 else {
                isAtEnd = true
                continue    // what it is in may still have somewhere to go, as with the wheel
            }
            switch ui.set(bar, .value, .number(wanted)) {
            case nil: break
            case .gone: return .gone
            case .noAnswer: return .noAnswer
            case .notPossible, .notAllowed: continue
            }
            let after = ui.value(bar, .value)?.number ?? wanted
            guard abs(after - now) > 0.0001 else { continue }
            return .done(said(way, isAtEnd: way.isForward ? after > 0.999 : after < 0.001))
        }
        if isAtEnd { return .done("It is at the \(way.end) already.") }
        if way.isVertical, let page = links.first(where: { $0.role == "AXWebArea" }) {
            let around = links.first { $0.role == "AXScrollArea" }?.element ?? window
            if let outcome = bringOn(page.element, way, notches: notches, seen: ui.frame(around) ?? ui.frame(window) ?? .zero, ui) { return outcome }
        }
        return showsAll ? .done("Nothing there scrolls that way: all of it can be seen.") : .needsWheel
    }

    private static func said(_ way: ScrollWay, isAtEnd: Bool) -> String {
        "Scrolled \(way.rawValue)" + (isAtEnd ? ", to the \(way.end)." : ".")
    }

    /// How much more there is than can be seen, in points. Nil if it can't be told.
    private static func room(in area: AppElement, _ way: ScrollWay, _ ui: AppInterface) -> CGFloat? {
        guard let seen = ui.frame(area) else { return nil }
        let parts = (ui.value(area, .children)?.elements ?? []).prefix(20).compactMap { part -> CGRect? in
            guard let facts = try? ui.values(part, [.role, .position, .size]).get(), facts[.role]?.text != "AXScrollBar" else { return nil }
            return AppInterface.frame(facts)
        }
        guard let largest = parts.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        let room = way.isVertical ? largest.height - seen.height : largest.width - seen.width
        // Its bar says that there is more, whatever its size says.
        return room > 1 ? room : nil
    }

    // MARK: Web pages

    /// Has a web page bring something about so far on into view. Nil if there is nothing of the kind.
    private static func bringOn(_ page: AppElement, _ way: ScrollWay, notches: Int, seen: CGRect, _ ui: AppInterface) -> Outcome? {
        guard !seen.isEmpty else { return nil }
        let distance = min(CGFloat(notches) * pointsPerNotch, seen.height * 0.9)
        let target = way == .down ? seen.maxY + distance : seen.minY - distance
        let deadline = ProcessInfo.processInfo.systemUptime + 0.7
        var best: (element: AppElement, frame: CGRect, off: CGFloat)?
        var waiting = [page]
        var looked = 0
        while !waiting.isEmpty, looked < 2500, ProcessInfo.processInfo.systemUptime < deadline {
            let element = waiting.removeFirst()
            looked += 1
            guard let facts = try? ui.values(element, [.position, .size, .children]).get() else { continue }
            waiting += facts[.children]?.elements ?? []
            guard let frame = AppInterface.frame(facts), frame.height > 1, frame.height < seen.height, frame.width > 1 else { continue }
            let edge = way == .down ? frame.maxY : frame.minY
            guard way == .down ? edge > seen.maxY + 4 : edge < seen.minY - 4 else { continue }
            let off = abs(edge - target)
            if best == nil || off < best!.off { best = (element, frame, off) }
        }
        guard let best, ui.actions(best.element).contains(.scrollToVisible) else { return nil }
        switch ui.perform(best.element, .scrollToVisible) {
        case nil, .noAnswer: break
        case .gone, .notPossible, .notAllowed: return nil
        }
        // It moves in its own time.
        for _ in 0..<12 {
            if let now = ui.frame(best.element), abs(now.minY - best.frame.minY) > 2 { return .done(said(way, isAtEnd: false)) }
            Thread.sleep(forTimeInterval: 0.03)
        }
        return nil
    }
}
