import CoreGraphics
import Foundation

/// How long the screen gets to settle after an action, before Claude gets a
/// picture of it, or before the next action of a list.
///
/// Rather than always waiting as long as the slowest app might need, Wingsuit
/// looks shortly after the action, then again every moment, and goes on as soon
/// as two pictures in a row look the same. A blinking caret, a clock or a
/// spinner do not count as changes; a menu, a window or a page do.
struct SettleRule: Equatable {
    /// Seconds after the action before the first look.
    var minimum: Double
    /// Seconds after the action by which the last look is done: the latest
    /// picture is used then, whether the screen has stopped changing or not.
    var maximum: Double
    /// Seconds between one look and the next.
    var interval: Double = 0.1
    /// Whether the screen must first look different from the last picture taken
    /// before the action. An app can take a moment to react: until it does, the
    /// screen looks still, and a picture of it would show nothing happening yet.
    var waitsForChange = false
    /// Seconds after the action until which it goes on looking, past `maximum`, while what was opened plainly
    /// isn't there yet. Nil: no longer than `maximum`.
    var longest: Double?
    /// Whether a page that is still empty counts as not there yet.
    var wantsContent = false
    /// How long the screen gets to come to rest once what was late is there, in seconds.
    static let restAfterArrival = 0.8
    /// How long it is given at least: the window can be there before anything is drawn in it.
    static let drawsWithin = 0.3

    /// No waiting: one picture, at once.
    static let none = SettleRule(minimum: 0, maximum: 0)
    /// After a click or a drag, which can open menus, sheets, windows and pages.
    /// When nothing shows yet, up to the 0.6 s a click always used to get.
    static let pointer = SettleRule(minimum: 0.1, maximum: 0.6, waitsForChange: true)
    /// After scrolling, typing or pressing a key.
    static let light = SettleRule(minimum: 0.1, maximum: 0.5)
    /// After moving the pointer, which is done to bring up a menu or a tip that
    /// shows once the pointer has rested a moment: first look as late as always.
    static let hover = SettleRule(minimum: 0.5, maximum: 1)
    /// After moving the pointer to the very edge of the screen, where a hidden menu bar or Dock slides
    /// out: that begins later than a tip shows, and takes a moment itself.
    static let edge = SettleRule(minimum: 0.8, maximum: 1.6, interval: 0.15)
    /// After an app has opened and come to the front: its window may still be on
    /// its way. First look as late as always.
    static let openedApp = SettleRule(minimum: 0.9, maximum: 2, interval: 0.15)
    /// The same while the app may have no window yet, which is looked at each time: a picture without it would only
    /// have Claude wait and look once more.
    static let startedApp = SettleRule(minimum: 0.9, maximum: 2, interval: 0.15, longest: 2.5)
    /// After an app has come to the front whose window was on the screen all along, behind others: it is there at
    /// once, and only has to be drawn as the one in use.
    static let broughtForward = SettleRule(minimum: 0.2, maximum: 2, interval: 0.15)
    /// After a web page was opened: it may take a while to load. First look as
    /// late as always, and later still while nothing has changed.
    static let openedPage = SettleRule(minimum: 1.8, maximum: 3, interval: 0.2, waitsForChange: true)
    /// The same on the screen, where an empty page is one that is still loading. In a window that others cover, it
    /// may only not have been drawn.
    static let loadingPage = SettleRule(minimum: 1.8, maximum: 3, interval: 0.2, waitsForChange: true, longest: 4, wantsContent: true)
    /// Between the actions of one list: long enough for a menu to open, or a
    /// field to take the keyboard, before the next action.
    static let between = SettleRule(minimum: 0.1, maximum: 0.3, interval: 0.05, waitsForChange: true)

    /// How many pixels of the small grey copy may change from one look to the
    /// next with the screen still counting as still: enough for a caret, a clock
    /// or a spinner, too few for a menu, a window or a page.
    static let changeAllowed = ScreenSignature.appearedPixelsNeeded

    /// Whether the screen looks the same in both pictures.
    static func isStill(_ earlier: ScreenSignature, _ later: ScreenSignature) -> Bool {
        !later.differs(from: earlier, byAtLeast: changeAllowed)
    }

    /// Whether one picture is all it takes, with nothing to compare it with.
    var looksOnce: Bool { maximum <= minimum }
}

/// Follows one settling, look by look.
struct SettleWatch {
    let rule: SettleRule
    /// The last picture from before the action, when the rule waits for a change.
    private let before: ScreenSignature?
    /// The picture before this one, once what was opened is there.
    private var previous: ScreenSignature?
    /// Whether a picture has looked different from the one before the action.
    private var sawChange = false
    /// Seconds after the action by which the last look is done, as things stand.
    private var latest: Double
    /// Seconds after the action from which a still screen will do: later than at once for what was late.
    private var earliest = 0.0
    /// How many pictures have been looked at so far.
    private(set) var looks = 0

    /// `before`: the last picture taken before the action, if there is one.
    init(_ rule: SettleRule, before: ScreenSignature? = nil) {
        self.rule = rule
        self.before = rule.waitsForChange ? before : nil
        latest = rule.maximum
    }

    /// Seconds to wait after the action before the first look.
    var firstPause: Double { max(rule.minimum, 0) }

    /// Takes in the newest picture, seen `elapsed` seconds after the action, which
    /// took `lookTook` seconds to take. Returns how long to wait before the next
    /// look, or nil when this picture is the one to use: the screen has stopped
    /// changing, or another look would end past the most the rule allows.
    /// `isThere`: whether what was opened has a window by now, as far as that is known.
    mutating func pause(afterSeeing signature: ScreenSignature, at elapsed: Double, lookTook: Double = 0, isThere: Bool = true) -> Double? {
        looks += 1
        let isThere = isThere && !(rule.wantsContent && before.map(signature.isEmptyPage(after:)) ?? false)
        let last = previous
        // Two pictures that agree say nothing while there is nothing to see.
        previous = isThere ? signature : nil
        if let longest = rule.longest, !isThere {
            // The next look may find it half drawn: it gets a moment more to come to rest.
            let next = elapsed + rule.interval + max(lookTook, 0)
            latest = max(rule.maximum, next <= longest ? next + SettleRule.restAfterArrival : elapsed)
            earliest = next + SettleRule.drawsWithin
        }
        if let before, !sawChange, !SettleRule.isStill(before, signature) { sawChange = true }
        if let last, SettleRule.isStill(last, signature), before == nil || sawChange, elapsed >= earliest { return nil }
        // The next look takes about as long as this one did, and must be done in time.
        let room = latest - elapsed - max(lookTook, 0)
        guard room > 0.001 else { return nil }
        return min(rule.interval, room)
    }
}

/// Whether an app that was told to open has its window on the screen by now.
enum OpenedWindow {
    /// Smaller ones are tips, badges and the like, in points.
    private static let smallest: CGFloat = 100

    private static func isLarge(_ window: WindowFacts) -> Bool { window.frame.width >= smallest && window.frame.height >= smallest }
    private static func isForWork(_ window: WindowFacts) -> Bool { window.layer == 0 && isLarge(window) }

    /// Whether it had windows on the screen, behind another app's. An app that was in front already may not be the one that
    /// was told to open, which can still be starting: its windows say nothing.
    static func wasBehind(_ app: Int32, before: [WindowFacts]) -> Bool {
        before.first(where: isForWork)?.processID != app && before.contains { isForWork($0) && $0.processID == app }
    }

    /// Whether the app has come to the front with the very windows that were on the screen before, behind others: nothing
    /// is on its way. `before` and `now`: the windows on the screen, front to back.
    static func wasThere(of app: Int32, before: [WindowFacts], now: [WindowFacts]) -> Bool {
        guard wasBehind(app, before: before), now.first(where: isForWork)?.processID == app else { return false }
        return now.filter { isForWork($0) && $0.processID == app }.allSatisfy { window in
            before.contains { $0.windowID == window.windowID && $0.frame == window.frame }
        }
    }

    /// Whether there is a window of it, one that stays above others included. One that has come since counts whoever has
    /// it: some apps leave their windows to a helper.
    static func isThere(of app: Int32, before: [WindowFacts], now: [WindowFacts]) -> Bool {
        now.contains { window in
            window.processID == app ? window.layer >= 0 && isLarge(window)
                : isForWork(window) && !before.contains { $0.windowID == window.windowID }
        }
    }
}

// MARK: - Waiting

/// What Claude gives the wait tool.
struct WaitCall: Equatable {
    /// The longest it waits.
    var seconds: Double
    /// It lasts that long whatever the screen shows.
    var isWhole: Bool

    static let longest = 10.0
    static let shortest = 0.2

    init(_ arguments: ToolArguments) throws {
        seconds = min(max(try arguments.optionalDouble("seconds") ?? 1, Self.shortest), Self.longest)
        isWhole = try arguments.optionalBool(Self.whole) ?? false
    }

    /// The name of the argument that says so.
    static let whole = "whole_time"
}

/// Where in Claude's work a wait is.
enum WaitPlace: Equatable {
    /// By itself. Claude decided on it a moment after its last picture, and looks at the next one.
    case byItself
    /// The last of a list, after an action that nobody has seen the outcome of, and that may only now begin to show.
    case afterAction
    /// More of the list follows, planned for how things are once the whole time is over, and done before anybody looks.
    case inList
}

/// Follows a wait, look by look. Claude waits for something to come, such as a page, an app or a move in a game, and says
/// how long that may take. The wait is over as soon as it seems to be there: the screen has changed since Claude saw it,
/// and has come to rest. Until then, it goes on, as long as Claude said.
struct WaitWatch {
    /// How long the screen must have been still, in seconds. Longer than a second, so that what changes every second, such as
    /// a countdown, never counts as still, and longer than a page mostly takes from its frame to what goes in it. Any less
    /// would save little: a picture that comes too early costs Claude another look, two or three seconds.
    static let stillFor = 1.1
    /// The same while only the action right before the wait has shown: the page it opens or the answer to a move may be yet
    /// to come.
    static let stillAfterAction = 2.5
    /// So long after an action, in seconds, what shows is its own doing: as long as the picture after a click waits for it.
    static let actionShows = SettleRule.pointer.maximum
    /// From one look to the next, in seconds, with the time a look takes. A caret, which blinks about twice a second, is seen
    /// to hold still in between; a spinner isn't.
    static let interval = 0.25
    /// So many times nothing at all must have moved from one look to the next. Once can be chance: something that turns or
    /// fades can happen to look the same.
    static let quietLooksNeeded = 2

    /// The screen as Claude saw it last. Without that, as the wait began.
    private var before: ScreenSignature?
    private let followsAction: Bool
    /// The screen as the action before the wait left it.
    private var left: ScreenSignature?
    /// The screen as it came to rest, and when that was.
    private var rest: (screen: ScreenSignature, since: Double)?
    /// How many times nothing at all has moved since, from one look to the next.
    private var quietLooks = 0
    private var last: ScreenSignature?
    /// Whether the screen is another than Claude saw, as of the last look.
    private(set) var hasChanged = false
    var hasLooked: Bool { last != nil }
    private var onlyActionShows: Bool { followsAction && left.flatMap { left in last.map { SettleRule.isStill(left, $0) } } ?? false }

    init(before: ScreenSignature?, followsAction: Bool = false) {
        self.before = before
        self.followsAction = followsAction
    }

    /// Takes in the newest picture, seen `elapsed` seconds into the wait. Returns whether what Claude waits for seems to
    /// be there.
    mutating func isOver(afterSeeing screen: ScreenSignature, at elapsed: Double) -> Bool {
        let before = self.before ?? screen
        self.before = before
        if left == nil || elapsed <= Self.actionShows { left = screen }
        // Compared with how it came to rest, not only with the look before: what changes little by little is seen as well.
        if let rest, SettleRule.isStill(rest.screen, screen) {
            if let last, !screen.stirs(since: last) { quietLooks += 1 }
        } else {
            rest = (screen, elapsed)
            quietLooks = 0
        }
        last = screen
        hasChanged = !SettleRule.isStill(before, screen)
        guard hasChanged, quietLooks >= Self.quietLooksNeeded, let rest, elapsed - rest.since >= (onlyActionShows ? Self.stillAfterAction : Self.stillFor) else { return false }
        return !screen.isEmptyPage(after: before)
    }

    /// How long to wait before the next look, after one that took `lookTook` seconds: no more than half of the time goes
    /// into looking, however slow the Mac is.
    static func pause(lookTook: Double) -> Double {
        max(interval - lookTook, lookTook, 0.1)
    }

    /// What Claude is told: how long it waited, and why it ended, so that it doesn't wait again for nothing.
    /// - Parameters:
    ///   - isOver: it ended by itself. Otherwise the whole time has passed.
    ///   - inWindow: it is about the window Claude works in in the background, and not about the screen.
    func words(after seconds: Double, isOver: Bool, inWindow: Bool = false) -> String {
        let time = HandTiming.words(seconds), what = inWindow ? "window" : "screen"
        if isOver {
            return "Waited \(time): " + (onlyActionShows ? "nothing more has shown since the action before it." : "the \(what) has changed and come to rest.")
        }
        return "Waited the whole \(time): " + (hasChanged ? "the \(what) has changed, and may not be done yet." : "next to nothing \(inWindow ? "in" : "on") the \(what) has changed.")
    }
}

extension ScreenSignature {
    /// The part of the small copy that has to have changed for it to be about a whole page, and not a menu or a message.
    static let shareOfPage = 0.25
    /// Of so few in every thousand pixels it doesn't matter what is on a page: a spinner, or the pointer. A page with little
    /// on it, such as a search engine's, has more, but not much more in a window that fills a large display.
    static let specksOnPage = 4

    /// Whether a page or a window has come since `before` with next to nothing on it: one that is still loading, as a rule.
    /// Its toolbar isn't looked at: that is there long before the page is.
    func isEmptyPage(after before: ScreenSignature) -> Bool {
        let width = Self.width, height = Self.height
        guard pixels.count == width * height, before.pixels.count == pixels.count else { return false }
        // Where it has changed, a line that has only a clock or a caret in it left out.
        var rows = [Int](repeating: 0, count: height), columns = [Int](repeating: 0, count: width)
        pixels.withUnsafeBufferPointer { now in
            before.pixels.withUnsafeBufferPointer { then in
                for row in 0..<height {
                    for column in 0..<width where abs(Int(now[row * width + column]) - Int(then[row * width + column])) > Self.pixelThreshold {
                        rows[row] += 1
                        columns[column] += 1
                    }
                }
            }
        }
        guard let top = rows.firstIndex(where: { $0 > 20 }), let bottom = rows.lastIndex(where: { $0 > 20 }),
              let left = columns.firstIndex(where: { $0 > 12 }), let right = columns.lastIndex(where: { $0 > 12 }),
              Double((bottom - top + 1) * (right - left + 1)) >= Self.shareOfPage * Double(width * height) else { return false }
        // Below the toolbar, and not up to the edges, where the window ends.
        let inner = (top: top + (bottom - top) / 4, bottom: bottom - (bottom - top) / 20,
                     left: left + (right - left) / 20, right: right - (right - left) / 20)
        var drawn = 0
        pixels.withUnsafeBufferPointer { now in
            for row in inner.top..<inner.bottom {
                for column in inner.left..<inner.right {
                    let index = row * width + column, shade = Int(now[index])
                    if abs(shade - Int(now[index + 1])) > Self.pixelThreshold || abs(shade - Int(now[index + width])) > Self.pixelThreshold { drawn += 1 }
                }
            }
        }
        return drawn * 1000 < (inner.bottom - inner.top) * (inner.right - inner.left) * Self.specksOnPage
    }

    /// How far down from the top a menu bar can reach, in rows of the small copy.
    static let menuBarRows = 13

    /// Whether anything at all has moved, a caret or a spinner included. Not in the menu bar, where a clock or another icon
    /// can go on all day.
    func stirs(since other: ScreenSignature) -> Bool {
        guard pixels.count == other.pixels.count else { return true }
        let first = pixels.count == Self.width * Self.height ? Self.menuBarRows * Self.width : 0
        var moved = 0
        return pixels.withUnsafeBufferPointer { now in
            other.pixels.withUnsafeBufferPointer { then in
                for index in first..<now.count where abs(Int(now[index]) - Int(then[index])) > Self.pixelThreshold {
                    moved += 1
                    if moved >= Self.changedPixelsNeeded { return true }
                }
                return false
            }
        }
    }
}
