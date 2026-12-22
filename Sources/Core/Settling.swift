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
    /// After a web page was opened: it may take a while to load. First look as
    /// late as always, and later still while nothing has changed.
    static let openedPage = SettleRule(minimum: 1.8, maximum: 3, interval: 0.2, waitsForChange: true)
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
    private var previous: ScreenSignature?
    /// Whether a picture has looked different from the one before the action.
    private var sawChange = false
    /// How many pictures have been looked at so far.
    private(set) var looks = 0

    /// `before`: the last picture taken before the action, if there is one.
    init(_ rule: SettleRule, before: ScreenSignature? = nil) {
        self.rule = rule
        self.before = rule.waitsForChange ? before : nil
    }

    /// Seconds to wait after the action before the first look.
    var firstPause: Double { max(rule.minimum, 0) }

    /// Takes in the newest picture, seen `elapsed` seconds after the action, which
    /// took `lookTook` seconds to take. Returns how long to wait before the next
    /// look, or nil when this picture is the one to use: the screen has stopped
    /// changing, or another look would end past the most the rule allows.
    mutating func pause(afterSeeing signature: ScreenSignature, at elapsed: Double, lookTook: Double = 0) -> Double? {
        looks += 1
        defer { previous = signature }
        if let before, !sawChange, !SettleRule.isStill(before, signature) { sawChange = true }
        if let previous, SettleRule.isStill(previous, signature), before == nil || sawChange { return nil }
        // The next look takes about as long as this one did, and must be done in time.
        let room = rule.maximum - elapsed - max(lookTook, 0)
        guard room > 0.001 else { return nil }
        return min(rule.interval, room)
    }
}
