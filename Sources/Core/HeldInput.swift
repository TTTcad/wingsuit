import CoreGraphics
import Foundation

// Keys and mouse buttons the way a hand uses them: down long enough to be noticed, held for a
// while, several keys at once, and a mouse that moves by an amount rather than to a place. Most
// apps only need a short press. Games look at the keyboard and the mouse once for each picture
// they draw, and many take over the mouse and only go by how far it moves.

/// How long things take, in seconds.
enum HandTiming {
    /// How long a key or a mouse button is down for a single press. A game that draws 30 pictures
    /// a second looks at the keyboard every 33 ms: down for any less, it could miss the press.
    static let press = 0.05
    /// The pause before the same key goes down again: as long, so that a game sees it up as well.
    static let betweenPresses = 0.035
    /// The same for several presses in a row anywhere else than in a game, such as down a list or a text: as quick as
    /// apps take them.
    static let quickPress = 0.03
    static let betweenQuickPresses = 0.024
    /// The longest a key or a button is held.
    static let longestHold = 10.0
    /// A key or a button held for no longer than this is an ordinary press.
    static let shortestHold = 0.05
    /// How often it is looked at whether to let go early.
    static let lookInterval = 0.02
    /// The longest a drag takes to get where it goes.
    static let longestDrag = 10.0

    /// "2 seconds", "1 second", "0.5 seconds".
    static func words(_ seconds: Double) -> String {
        let shown = (seconds * 10).rounded() / 10
        if shown == 1 { return "1 second" }
        return (shown == shown.rounded() ? String(Int(shown)) : String(format: "%.1f", shown)) + " seconds"
    }

    /// The time to hold something, from Claude's `hold_seconds`. Nil for an ordinary press.
    static func hold(_ arguments: ToolArguments) throws -> Double? {
        guard let seconds = try arguments.optionalDouble("hold_seconds"), seconds > shortestHold else { return nil }
        return min(seconds, longestHold)
    }
}

/// How a click is made, besides where, which button and how often.
struct ClickHow: Equatable {
    /// Held down for so long. Nil for an ordinary click.
    var seconds: Double?
    /// Made without moving the mouse, at no spot of the screenshot: for games that have taken it over.
    var inPlace = false

    init(checking arguments: ToolArguments) throws {
        seconds = try HandTiming.hold(arguments)
        inPlace = try arguments.optionalBool("in_place") ?? false
        // One of the two is a mistake, and either could be the one that was meant.
        guard !inPlace || !arguments.has("x") && !arguments.has("y") else {
            throw ToolArguments.ArgumentError(description: "Give x and y to click at a spot, or in_place to click without moving the mouse, not both.")
        }
    }

    /// As far as it can be told, for saying what it is.
    init(_ arguments: ToolArguments) {
        self = (try? ClickHow(checking: arguments)) ?? ClickHow()
    }

    private init() {}
}

/// What move_mouse does: put the pointer somewhere, or move it by an amount from where it is.
struct MouseMove: Equatable {
    /// How far to the right and down, in pixels of the screenshot.
    var right: Double
    var down: Double

    /// The furthest in one go, either way.
    static let farthest = 3000.0

    static func isByAmount(_ arguments: ToolArguments) -> Bool {
        arguments.has("by_x") || arguments.has("by_y")
    }

    /// Nil when the pointer is put somewhere.
    static func amount(_ arguments: ToolArguments) throws -> MouseMove? {
        guard isByAmount(arguments) else { return nil }
        guard !arguments.has("x"), !arguments.has("y") else {
            throw ToolArguments.ArgumentError(description: "Give x and y to put the pointer somewhere, or by_x and by_y to move it by an amount, not both.")
        }
        let move = MouseMove(right: try arguments.optionalDouble("by_x") ?? 0, down: try arguments.optionalDouble("by_y") ?? 0)
        guard abs(move.right) >= 0.5 || abs(move.down) >= 0.5 else {
            throw ToolArguments.ArgumentError(description: "by_x and by_y are both 0, so nothing would move.")
        }
        guard abs(move.right) <= farthest, abs(move.down) <= farthest else {
            throw ToolArguments.ArgumentError(description: "by_x and by_y can be at most \(Int(farthest)) either way. Move further in several goes.")
        }
        return move
    }

    /// "300 to the right and 40 up".
    var words: String {
        func part(_ amount: Double, _ forward: String, _ back: String) -> String? {
            let whole = Int(amount.rounded())
            return whole == 0 ? nil : "\(abs(whole)) \(whole > 0 ? forward : back)"
        }
        let parts = [part(right, "to the right", "to the left"), part(down, "down", "up")].compactMap { $0 }
        return parts.isEmpty ? "a little" : parts.joined(separator: " and ")
    }
}

/// A movement of the mouse, cut into the many small ones a hand makes. A game adds them up.
enum MouseSteps {
    struct Step: Equatable {
        var dx: Int
        var dy: Int

        /// What an event says that leaves the mouse where it is.
        static let still = Step(dx: 0, dy: 0)
    }

    /// About how far each goes, in points, and the pause after it.
    static let usualLength = 12.0
    static let pause = 0.008
    /// However far it goes, no more of them than this, so that it never takes long.
    static let most = 150

    /// `dx` and `dy` in points. The small movements add up to exactly that, in whole points.
    static func split(dx: Double, dy: Double) -> [Step] {
        guard dx.isFinite, dy.isFinite else { return [] }
        let wholeX = Int(dx.rounded()), wholeY = Int(dy.rounded())
        guard wholeX != 0 || wholeY != 0 else { return [] }
        let furthest = Double(max(abs(wholeX), abs(wholeY)))
        let count = min(max(Int((furthest / usualLength).rounded(.up)), 1), most)
        func sofar(_ whole: Int, _ step: Int) -> Int { Int((Double(whole) * Double(step) / Double(count)).rounded()) }
        return (1...count).map { step in
            Step(dx: sofar(wholeX, step) - sofar(wholeX, step - 1), dy: sofar(wholeY, step) - sofar(wholeY, step - 1))
        }
    }

    /// Where the pointer goes with a small movement: along with it, but not near an edge of `area`, the app's
    /// window as far as it is on the display. An app that has taken over the mouse goes by the movement alone,
    /// and doesn't look at where the pointer is. Out of its window, though, the pointer would be over another
    /// app, and right at an edge of the display the menu bar or the Dock would come out.
    static func place(from now: CGPoint, by step: Step, on area: CGRect) -> CGPoint {
        let inner = area.insetBy(dx: min(edgeRoom, area.width / 4), dy: min(edgeRoom, area.height / 4))
        func kept(_ value: CGFloat, _ next: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            // Out there already, it only comes further in.
            min(max(next, min(low, value)), max(high, value))
        }
        return CGPoint(x: kept(now.x, now.x + CGFloat(step.dx), inner.minX, inner.maxX),
                       y: kept(now.y, now.y + CGFloat(step.dy), inner.minY, inner.maxY))
    }

    static let edgeRoom: CGFloat = 80

    /// Where the next small movement sets out from.
    /// - Parameters:
    ///   - now: where the pointer is at this moment.
    ///   - way: where it was at first, and where each movement so far has put it.
    ///   - isTheirs: a game has taken over the mouse. It keeps putting the pointer back in the middle, and may go
    ///     by how far from there it gets.
    static func start(seenAt now: CGPoint, way: [CGPoint], isTheirs: Bool) -> CGPoint {
        // Still somewhere along the way, the last of the movements only haven't got through yet: they aren't
        // to be lost. Anywhere else, somebody has moved it, and it goes on from there.
        guard !isTheirs, let last = way.last, way.contains(where: { hypot($0.x - now.x, $0.y - now.y) < 0.5 }) else { return now }
        return last
    }

    /// How far an event that puts the pointer somewhere says the mouse has moved, in whole points as
    /// macOS keeps it. Added up over many events, nothing is lost to rounding.
    static func moved(from start: CGPoint, to end: CGPoint) -> Step {
        func whole(_ value: CGFloat) -> Int { value.isFinite ? Int(min(max(value, -100_000), 100_000).rounded()) : 0 }
        return Step(dx: whole(end.x) - whole(start.x), dy: whole(end.y) - whole(start.y))
    }
}

/// Places in an app's windows, for something that has no place of its own there.
enum PlacesInApp {
    /// - Parameter windows: the app's windows as far as they are on the display, front to back.
    /// - Returns: spots to try one after the other, as another window can lie over some: the middle of the front window
    ///   first, then further and further out. A small window, such as a palette, comes after those it belongs to.
    static func spots(in windows: [CGRect]) -> [CGPoint] {
        func size(_ window: CGRect) -> CGFloat { window.width * window.height }
        let windows = windows.filter { $0.width >= smallest && $0.height >= smallest }
        let enough = (windows.map(size).max() ?? 0) * 0.3
        return (windows.filter { size($0) >= enough } + windows.filter { size($0) < enough }).flatMap { window in
            ways.map { CGPoint(x: window.midX + $0.x * window.width, y: window.midY + $0.y * window.height) }
        }
    }

    /// In points. Any less is an icon or a tip rather than a window to do something in.
    private static let smallest: CGFloat = 40

    /// From the middle of a window, in parts of its size: the nearest first.
    private static let ways: [CGPoint] = {
        let parts: [CGFloat] = [-0.4, -0.2, 0, 0.2, 0.4]
        return parts.flatMap { y in parts.map { CGPoint(x: $0, y: y) } }.enumerated()
            .sorted { (hypot($0.element.x, $0.element.y), $0.offset) < (hypot($1.element.x, $1.element.y), $1.offset) }.map(\.element)
    }()
}

/// A key held down along with others: a modifier by itself, such as Shift to run, or any other key.
enum HeldKey: Equatable {
    case modifier(KeyModifier)
    case key(KeyTarget)

    /// The most keys held at the same time: what two hands can do.
    static let most = 5

    /// Reads one entry of `hold_keys`: "w", "space", "shift", or "shift+w" for both.
    static func parse(_ text: String) throws -> [HeldKey] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Modifiers by themselves, which a shortcut can't be.
        let parts = trimmed.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let modifiers = parts.compactMap { KeyModifier.aliases[$0] }
        if !parts.isEmpty, modifiers.count == parts.count { return modifiers.map(HeldKey.modifier) }
        let combo = try KeyCombo.parse(trimmed)
        // A capital letter is only a way to write the key.
        let isCapital = trimmed.count == 1 && combo.modifiers == [.shift]
        let held = isCapital ? [] : KeyModifier.displayOrder.filter(combo.modifiers.contains)
        return held.map(HeldKey.modifier) + [.key(combo.key)]
    }

    /// What people call it.
    var name: String {
        switch self {
        case .modifier(let modifier): return modifier.spokenName
        case .key(let target): return KeyCombo(modifiers: [], key: target).spokenString
        }
    }
}

/// What press_key does: which keys, how often, and for how long.
struct KeyPresses: Equatable {
    /// The key or shortcut that is pressed. Nil when there are only keys to hold.
    var combo: KeyCombo?
    /// Held down all along.
    var held: [HeldKey] = []
    var times = 1
    /// How long each press lasts. Nil for an ordinary one.
    var seconds: Double?

    static let mostTimes = 50

    init(_ arguments: ToolArguments) throws {
        for entry in try arguments.optionalArray("hold_keys") ?? [] {
            guard let text = entry.stringValue else {
                throw ToolArguments.ArgumentError(description: "hold_keys may contain names of keys, such as \"w\" or \"shift\".")
            }
            for key in try HeldKey.parse(text) where !held.contains(key) { held.append(key) }
        }
        if let keys = try arguments.optionalString("keys"), !keys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // A modifier by itself can be held, though not pressed as a shortcut.
            if let alone = try? HeldKey.parse(keys), alone.allSatisfy(\.isModifier), arguments.has("hold_seconds") {
                for key in alone where !held.contains(key) { held.append(key) }
            } else {
                var parsed = try KeyCombo.parse(keys)
                // Held down, a key is only a key: a capital letter is just a way to write it.
                if arguments.has("hold_seconds") || !held.isEmpty,
                   keys.trimmingCharacters(in: .whitespacesAndNewlines).count == 1 { parsed.modifiers.remove(.shift) }
                combo = parsed
            }
        } else if held.isEmpty {
            // As for any argument that is missing.
            combo = try KeyCombo.parse(try arguments.string("keys"))
        }
        guard held.count <= HeldKey.most else {
            throw ToolArguments.ArgumentError(description: "hold_keys can hold \(HeldKey.most) keys down at most.")
        }
        // The key that is pressed is not held down as well.
        if let combo { held.removeAll { $0 == .key(combo.key) || $0.modifier.map(combo.modifiers.contains) == true } }
        times = min(max(try arguments.optionalInt("repeat") ?? 1, 1), Self.mostTimes)
        seconds = try HandTiming.hold(arguments)
        if combo == nil {
            times = 1
            // Keys that are only held need a time.
            if seconds == nil { seconds = 1 }
        }
        if let seconds, seconds * Double(times) > HandTiming.longestHold + 0.001 {
            throw ToolArguments.ArgumentError(description: "That would hold keys for \(HandTiming.words(seconds * Double(times))). Keep hold_seconds times repeat to \(Int(HandTiming.longestHold)) at most.")
        }
    }

    /// Whether anything in it is more than a press of a key or a shortcut.
    var isPlain: Bool { held.isEmpty && seconds == nil }

    /// Whether it may change what is in front rather than work in it, as ⌘Tab does.
    var isShortcut: Bool {
        let modifiers = combo?.modifiers ?? []
        // Held by itself, Control is a key like any other in many games, to crouch for example.
        return modifiers.contains(.command) || modifiers.contains(.control) || held.contains(.modifier(.command))
    }

    /// Whether the keys pressed after it may rightly go somewhere else than before it: a shortcut, Return or Esc can
    /// bring another window or app to the front.
    var mayMoveKeyboard: Bool {
        let keys = held + [combo.map { HeldKey.key($0.key) }].compactMap { $0 }
        return isShortcut || keys.contains(.key(.named(.returnKey))) || keys.contains(.key(.named(.escape)))
    }

    // MARK: In words

    private var heldNames: String { Self.joined(held.map(\.name)) }

    /// What is pressed, with the modifier keys that are held for it: for the user, Tab with Command held is ⌘⇥. Any
    /// other key that is held meanwhile comes after it.
    private func pressed(_ words: (KeyCombo) -> String) -> String {
        guard var combo else { return "a key" }
        combo.modifiers.formUnion(held.compactMap(\.modifier))
        let others = held.filter { !$0.isModifier }.map(\.name)
        return words(combo) + (others.isEmpty ? "" : " while holding \(Self.joined(others))")
    }

    /// Every key that is down at the same time, by name.
    private func allNames(_ combo: (KeyCombo) -> String) -> String {
        Self.joined(held.map(\.name) + [self.combo.map(combo)].compactMap { $0 })
    }

    static func joined(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }

    /// A key by itself reads better by its name; a shortcut the way menus write it, for example ⌘S.
    static func short(_ combo: KeyCombo) -> String {
        if combo.modifiers.isEmpty { return combo.spokenString }
        return combo.displayString
    }

    /// Beside Claude's cursor: “Pressing ⌘S”, “Holding W and Space”.
    var label: String {
        if seconds != nil { return "Holding " + allNames(Self.short) }
        return "Pressing " + pressed(Self.short)
    }

    /// As a step in the chat: “Pressing Command-S”, “Holding W and Space”.
    var title: String {
        if seconds != nil { return "Holding " + allNames(\.spokenString) }
        return "Pressing " + pressed(\.spokenString)
    }

    /// For the user to allow: “Hold down W and Space for 2 seconds”.
    var question: String {
        let often = times > 1 ? " \(times) times" : ""
        guard let seconds else {
            return "Press \(combo?.spokenString ?? "a key")\(often)" + (held.isEmpty ? "" : " while holding down \(heldNames)")
        }
        return "Hold down \(allNames(\.spokenString)) for \(HandTiming.words(seconds))" + (times > 1 ? "," + often : "")
    }

    /// For the history: “Held W and Space for 2 seconds”.
    var done: String {
        let often = times > 1 ? " \(times) times" : ""
        guard let seconds else {
            return "Pressed \(combo.map(Self.short) ?? "a key")\(often)" + (held.isEmpty ? "" : " while holding \(heldNames)")
        }
        return "Held \(allNames(Self.short)) for \(HandTiming.words(seconds))" + (times > 1 ? "," + often : "")
    }
}

extension HeldKey {
    var isModifier: Bool { modifier != nil }

    var modifier: KeyModifier? {
        if case .modifier(let modifier) = self { return modifier }
        return nil
    }
}

/// How the user's own hand has moved the mouse, added up from its events (`UsersHand`).
///
/// macOS counts mouse events too, but macOS 27 brings that count up to date only every half second: a movement
/// would be noticed late, and one from before then taken for one that is going on.
struct HandMoves: Equatable {
    /// How many movements there have been.
    private(set) var count = 0
    /// How far they have come from where they began, in points.
    private(set) var way = CGVector.zero

    /// Come this far, it is a hand that takes the mouse: not a bump of the table, nor a hand that only lies on it.
    static let takes: CGFloat = 30

    /// macOS has some mouse events of its own, which say that nothing has moved.
    mutating func moved(by step: CGVector) {
        guard step.dx.isFinite, step.dy.isFinite, step.dx != 0 || step.dy != 0 else { return }
        count += 1
        way.dx += step.dx
        way.dy += step.dy
    }

    /// Whether the user has moved the mouse at all since `before`.
    func hasMoved(since before: HandMoves) -> Bool { count != before.count }

    /// Whether the user has taken the mouse since `before`.
    func hasTaken(since before: HandMoves) -> Bool {
        hypot(way.dx - before.way.dx, way.dy - before.way.dy) >= Self.takes
    }
}
