import CoreGraphics
import Foundation

/// A window of another app, with its title. The title is never logged.
struct AppWindow: Equatable {
    var facts: WindowFacts
    var title: String
    /// Stage Manager has it at the side: not on the screen, but there.
    var isActive = false

    var id: UInt32 { facts.windowID }
    /// It is there to be seen, by itself or at the side.
    var isThere: Bool { facts.isOnScreen || isActive }
}

/// Which window is watched for the user.
enum WindowChoice {
    // MARK: The app

    /// The app a name stands for, among those open: `names` are all the names each goes by. The same name, give or
    /// take case, accents and a version, counts first; then one that has all its words, such as “Chrome” for “Google
    /// Chrome”, if only one app does. Nil if none does, or more than one.
    static func app(named requested: String, among apps: [(bundleID: String, names: [String])]) -> String? {
        if let same = apps.first(where: { app in
            app.names.contains { OffLimits.namesMatch(requested, $0) } || app.bundleID.caseInsensitiveCompare(requested) == .orderedSame
        }) { return same.bundleID }
        let wanted = words(requested)
        guard !wanted.isEmpty else { return nil }
        let similar = Set(apps.filter { app in
            app.names.contains { name in
                let name = words(name)
                return !name.isEmpty && (wanted.isSubset(of: name) || name.isSubset(of: wanted))
            }
        }.map(\.bundleID))
        return similar.count == 1 ? similar.first : nil
    }

    private static func words(_ name: String) -> Set<String> {
        Set(plain(name).split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init).filter { $0 != "app" })
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: The window

    /// Smaller ones are not what anybody means: tooltips, shadows, helpers.
    static let smallest = CGSize(width: 80, height: 40)
    /// One of an app's usual windows is at least this big.
    private static let smallestUsual = CGSize(width: 160, height: 100)
    /// Above the usual windows, at layer 0, there are floating ones, and dialogs that everything else in the app waits for,
    /// which are here. Menus, the Dock and the menu bar are further up, and the desktop below.
    private static let highestLayer = 8

    /// The window of an app to watch: `titled`, if its title is given, or else its front one, before any that
    /// only float above. `order`: the windows on the screen, front to back.
    static func window(titled title: String?, in windows: [AppWindow], order: [UInt32]) -> AppWindow? {
        let there = windows.filter { window in
            (0...highestLayer).contains(window.facts.layer) && window.facts.frame.width >= smallest.width
                && window.facts.frame.height >= smallest.height
        }
        // In front first; those not on the screen, such as on another Space, last, the biggest of them first.
        let places = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let sorted = there.sorted { first, second in
            switch (places[first.id], places[second.id]) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                if first.isThere != second.isThere { return first.isThere }
                return area(first) > area(second)
            }
        }
        if let title, !title.isEmpty {
            let wanted = plain(title)
            return sorted.first { plain($0.title) == wanted } ?? sorted.first { !$0.title.isEmpty && plain($0.title).contains(wanted) }
                ?? sorted.first { !$0.title.isEmpty && wanted.contains(plain($0.title)) }
        }
        let onScreen = sorted.filter(\.isThere)
        // With none on the screen, one on another Space has to have a title: many apps keep others that never show.
        let front = onScreen.first { $0.facts.layer == 0 && isUsual($0) } ?? onScreen.first
            ?? sorted.first { $0.facts.layer == 0 && isUsual($0) && !$0.title.isEmpty }
        // A sheet or an alert has no title. The window it is over is what matters, and shows with it (`over`): once the
        // sheet has gone, that window goes on being watched.
        guard let front, front.title.isEmpty else { return front }
        return onScreen.first { window in
            window.id != front.id && window.facts.layer == 0 && isUsual(window) && area(window) > area(front) && covers(front, half: window)
        } ?? front
    }

    /// Whether at least half of a window lies over another one.
    private static func covers(_ window: AppWindow, half other: AppWindow) -> Bool {
        let shared = window.facts.frame.intersection(other.facts.frame)
        return !shared.isNull && shared.width * shared.height >= area(window) / 2
    }

    private static func area(_ window: AppWindow) -> CGFloat { window.facts.frame.width * window.facts.frame.height }

    private static func isUsual(_ window: AppWindow) -> Bool {
        window.facts.frame.width >= smallestUsual.width && window.facts.frame.height >= smallestUsual.height
    }

    /// How many of the app's usual windows are on the screen, besides `window`.
    static func others(than window: AppWindow, in windows: [AppWindow]) -> Int {
        windows.filter { $0.id != window.id && $0.isThere && $0.facts.layer == 0 && isUsual($0) }.count
    }

    // MARK: What is over it

    /// The app's other windows in front of the one watched that lie over it. `order`: the windows on the screen, front to
    /// back, looked up only if it matters.
    static func inFront(of window: AppWindow, in windows: [AppWindow], order: @autoclosure () -> [UInt32]) -> [AppWindow] {
        guard window.facts.isOnScreen else { return [] }
        let inTheSamePlace = windows.filter { other in
            other.id != window.id && other.facts.processID == window.facts.processID && other.facts.isOnScreen
                && (0...highestLayer).contains(other.facts.layer) && other.facts.frame.width >= smallest.width
                && other.facts.frame.height >= smallest.height && covers(other, half: window)
        }
        guard !inTheSamePlace.isEmpty else { return [] }
        let order = order()
        guard let place = order.firstIndex(of: window.id) else { return [] }
        let inFront = Set(order[..<place])
        return inTheSamePlace.filter { inFront.contains($0.id) }
    }

    /// Whether a window in front of the one watched is surely a part of what the user sees there: a dialog or a panel, which
    /// float above the usual ones, or a sheet or an alert, which have no title. Never an ordinary window that happens to be
    /// in front: it would hide the one watched. One that this isn't sure of can still be a sheet, whose title nobody sees:
    /// Accessibility knows.
    static func isPart(_ other: AppWindow, of window: AppWindow) -> Bool {
        if other.facts.layer == highestLayer, window.facts.layer < highestLayer { return true }
        // As big as the one watched, it would be all there is to see.
        guard area(other) < area(window) * 0.9 else { return false }
        return other.facts.layer > window.facts.layer || other.title.isEmpty
    }

    // MARK: Which one it is

    /// Whether what Accessibility says of a window is about this one. It has the title to go by, as long as both have one: two
    /// windows that fill the screen are just as big. Some apps add their name to it for Accessibility, such as Chrome.
    static func isSame(_ window: AppWindow, title: String, size: CGSize) -> Bool {
        let sameSize = abs(size.width - window.facts.frame.width) < 2 && abs(size.height - window.facts.frame.height) < 2
        guard !window.title.isEmpty, !title.isEmpty else { return sameSize }
        return title == window.title || (sameSize && title.hasPrefix(window.title + " - "))
    }
}

/// What is known, from one look to the next, of where a watched window is.
///
/// macOS says whether a window is on the screen, but not why it isn't: it can be on another Space, where macOS still has
/// a picture of it; closed, as some apps keep a closed window for later; or a tab behind another one, as every tab of an
/// app such as Terminal is a window of its own. If it went while the user stayed where they were, it isn't on another
/// Space, unless they put it there by hand.
struct WindowTrail: Equatable {
    enum Whereabouts: Equatable {
        /// On another Space, as far as can be told.
        case elsewhere
        /// Closed, or a tab behind another one.
        case notShowing
        /// macOS doesn't list it any more: it is closed for good.
        case closed
        /// It has only just gone: the next looks tell.
        case unsure
    }

    /// How long it has to be gone before that means anything, in seconds: macOS tells of another Space a moment later.
    static let untilSure = 4.0
    /// Looks further apart than this say nothing together: the Mac may have been asleep in between.
    private static let longestBetweenLooks = 60.0

    /// How often the user had gone to another Space when it was last on the screen. Nil: it hasn't been so far.
    private(set) var seenAt: Int?
    /// Since when looks have found it off the screen while the user stayed, and since when it isn't listed.
    private var goneSince: Double?
    private var unlistedSince: Double?
    private var lookedAt = -Double.infinity
    /// It went while the user stayed. That stays so when they go to another Space later, until it shows again.
    private var isNotShowing = false

    init(seenAt: Int? = nil) {
        self.seenAt = seenAt
    }

    /// It is on the screen. `space`: how often the user has gone to another Space so far; nil if they did just now, so
    /// nobody knows which one it was seen on.
    mutating func seen(space: Int?) {
        self = WindowTrail(seenAt: space ?? seenAt)
    }

    /// It isn't on the screen because it is minimized or its app is hidden: that says nothing of where it will be next.
    mutating func isExplained() {
        self = WindowTrail(seenAt: seenAt)
    }

    /// It goes on changing, as only a window does that is still drawn: so it is somewhere.
    mutating func isStillDrawn() {
        self = WindowTrail()
    }

    /// It isn't on the screen, for neither of those reasons. `time`: now, on a clock that only goes forward.
    mutating func missed(isListed: Bool, space: Int, at time: Double, untilSure: Double = untilSure) -> Whereabouts {
        if time - lookedAt > Self.longestBetweenLooks { (goneSince, unlistedSince) = (nil, nil) }
        lookedAt = time
        guard isListed else {
            // Not at once: the list is never quite of one moment.
            unlistedSince = unlistedSince ?? time
            return time - (unlistedSince ?? time) >= untilSure ? .closed : .unsure
        }
        unlistedSince = nil
        if isNotShowing { return .notShowing }
        guard seenAt == space else {
            goneSince = nil
            return .elsewhere
        }
        goneSince = goneSince ?? time
        guard time - (goneSince ?? time) >= untilSure else { return .unsure }
        isNotShowing = true
        return .notShowing
    }
}
