import CoreGraphics
import Foundation

/// The numbers Claude knows the controls of an app by. A control keeps its number for as long as the app runs, and no number is
/// ever given twice, in whatever app: so one from an earlier list never comes to mean something else, and after an action
/// only what has changed has to be told.
struct ControlBook {
    /// Where the app's keyboard is, for the list to say so.
    struct Caret: Equatable, Sendable {
        var element: AppElement
        /// How much of the text there is selected, in UTF-16 units: what is typed takes its place.
        var selected = 0

        var words: String {
            selected > 0 ? " (text goes here, in place of the \(selected) characters that are selected)" : " (text goes here)"
        }
    }

    /// A control as Claude was last told of it.
    private struct Told: Equatable {
        var kind: ControlKind
        var name: String
        var value: String?
        var isSelected: Bool
        var caret: Caret?

        init(_ control: WindowControl, caret: Caret? = nil) {
            kind = control.kind
            name = control.name
            value = control.value
            isSelected = control.isSelected
            self.caret = caret
        }
    }

    private var numbers: [AppElement: Int] = [:]
    /// The first number that has never been given. Whoever keeps several books hands it on from one to the next.
    var next = 1
    private var told: [Int: Told] = [:]
    /// What Claude was told is in the window, in order.
    private var listed: [Int] = []
    private var controls: [Int: WindowControl] = [:]
    /// Which are in the window now, in order, as of the last look.
    private(set) var order: [Int] = []
    /// Those the last look didn't get to, as the app was slow: they may well be there still.
    private(set) var unreached: Set<Int> = []
    private var last = WindowContents()

    /// More elements than this aren't kept: the ones that are no longer in the window go first.
    private static let mostKept = 4000

    var isEmpty: Bool { order.isEmpty }

    /// The control with a number, as of the last look it was in.
    func control(_ number: Int) -> WindowControl? { controls[number] }
    func number(of element: AppElement) -> Int? { numbers[element] }
    /// Whether it was in the window at the last look, or may have been.
    func isThere(_ number: Int) -> Bool { order.contains(number) || unreached.contains(number) }

    /// Takes in what a new look at the window found.
    mutating func take(_ contents: WindowContents) {
        let before = Set(order).union(unreached)
        last = contents
        order = contents.controls.map { control in
            let number = numbers[control.element] ?? next
            if number == next {
                numbers[control.element] = number
                next += 1
            }
            controls[number] = control
            return number
        }
        unreached = contents.ranOut || contents.stoppedAnswering ? before.subtracting(order) : []
        guard controls.count > Self.mostKept else { return }
        let kept = Set(order).union(unreached)
        controls = controls.filter { kept.contains($0.key) }
        numbers = numbers.filter { kept.contains($0.value) }
    }

    /// Another window: what was in the one before is neither there nor gone.
    mutating func beginAnew() {
        order = []
        unreached = []
        listed = []
        told = [:]
    }

    // MARK: What Claude is told

    /// “12 button “Save””, “13 text field “Title”: “Shopping””, “14 row “Ideas” (selected)”, “15 button without a name, beside
    /// “Ideas” (at 412, 96)”.
    /// - Parameter spot: where it is in the picture, for one whose name doesn't tell which it is.
    static func line(_ number: Int, _ control: WindowControl, at spot: CGPoint? = nil) -> String {
        var line = "\(number) \(control.kind.words)"
        if !control.name.isEmpty { line += " “\(control.name)”" } else if let beside = control.beside { line += " without a name, beside “\(beside)”" }
        if let palette = control.palette { line += palette.isEmpty ? " in a small window over this one" : " in the small window “\(palette)”" }
        if let spot { line += " (at \(Int(spot.x.rounded())), \(Int(spot.y.rounded())))" }
        if let value = control.value { line += ": \(value)" }
        if control.isSelected { line += " (selected)" }
        return line
    }

    /// The controls for Claude: all of them, or only what is different from what it was told before, when that is
    /// shorter.
    /// - Parameters:
    ///   - caret: where text goes now.
    ///   - spot: where the middle of a control is in the picture, if there is one.
    mutating func listing(whole: Bool, caret: Caret? = nil, spot: (WindowControl) -> CGPoint? = { _ in nil }) -> String {
        func told(_ number: Int) -> Told? { controls[number].map { Told($0, caret: caret?.element == $0.element ? caret : nil) } }
        let now = Dictionary(order.compactMap { number in told(number).map { (number, $0) } }, uniquingKeysWith: { first, _ in first })
        // Two of one kind and name, or one without a name: only where they are tells which is which.
        var times: [String: Int] = [:]
        for number in order { controls[number].map { times["\($0.kind.rawValue) \($0.name)", default: 0] += 1 } }
        func line(_ number: Int) -> String {
            guard let control = controls[number] else { return "" }
            let needsSpot = control.name.isEmpty || times["\(control.kind.rawValue) \(control.name)", default: 0] > 1
            return Self.line(number, control, at: needsSpot ? spot(control) : nil) + (now[number]?.caret?.words ?? "")
        }
        defer {
            self.told = now.merging(self.told.filter { unreached.contains($0.key) }) { now, _ in now }
            listed = order + listed.filter(unreached.contains)
        }
        guard !order.isEmpty else { return Self.nothingListed + remarks }

        let before = Set(listed)
        let changed = order.filter { before.contains($0) && self.told[$0] != now[$0] }
        let new = order.filter { !before.contains($0) }
        let gone = listed.filter { now[$0] == nil && !unreached.contains($0) }
        let different = changed.count + new.count + (gone.isEmpty ? 0 : 1)
        guard !whole, !listed.isEmpty, different <= max(8, order.count * 2 / 5) else {
            return "Its controls, by number:\n" + order.map(line).joined(separator: "\n") + remarks
        }
        guard different > 0 else { return Self.asBefore + remarks }
        var parts: [String] = []
        if !changed.isEmpty { parts.append(changed.map(line).joined(separator: "\n")) }
        if !new.isEmpty { parts.append("New:\n" + new.map(line).joined(separator: "\n")) }
        if !gone.isEmpty { parts.append("Gone: " + Self.runs(gone)) }
        return "Its controls are as before, except:\n" + parts.joined(separator: "\n") + remarks
    }

    static let asBefore = "Its controls are as before."
    static let nothingListed = "It lists no controls that could be worked by number. Go by the picture. If a click there can't be done, call bring_to_front."

    /// What else is worth knowing about the list.
    private var remarks: String {
        var remarks: [String] = []
        if last.leftOut > 0 { remarks.append("\(last.leftOut) more, mostly rows, are left out: click those by x and y.") }
        if !unreached.isEmpty {
            remarks.append("The app was slow to say what is in it, so not all of it was looked at. \(Self.runs(Array(unreached))) may be there as before, and can still be used.")
        } else if last.ranOut {
            remarks.append("The app was slow to say what is in it, so some may be missing: click those by x and y.")
        }
        if last.hasSheet { remarks.append("A dialog is open over the window: only what is in the dialog can be used until it is closed.") }
        return remarks.isEmpty ? "" : "\n" + remarks.joined(separator: " ")
    }

    /// “3, 5–8, 12”.
    static func runs(_ numbers: [Int]) -> String {
        var runs: [(first: Int, last: Int)] = []
        for number in numbers.sorted() {
            if let run = runs.last, run.last + 1 == number { runs[runs.count - 1].last = number } else { runs.append((number, number)) }
        }
        return runs.map { $0.first == $0.last ? "\($0.first)" : $0.first + 1 == $0.last ? "\($0.first), \($0.last)" : "\($0.first)–\($0.last)" }
            .joined(separator: ", ")
    }

    // MARK: Whether a number still stands for the same

    /// How a control looked at once more goes with what Claude was told of it.
    enum Likeness: Equatable {
        case same
        /// It may be the same with something about it gone on, such as a share or a time, or another one that has taken its
        /// place: it is if no other control has the name it had (`hasMoved`).
        case alike
        case other
    }

    /// Whether a control still is what Claude was told it is: a row can come to stand for something else, once the
    /// list it is in has moved on. A name that was only words nearby says nothing about it.
    func likeness(_ number: Int, _ now: WindowControl) -> Likeness {
        guard let told = told[number] ?? controls[number].map({ Told($0) }), let known = controls[number], known.kind == now.kind else { return .other }
        if known.nameIsNearby || told.name.isEmpty || now.name.isEmpty || told.name == now.name { return .same }
        guard Self.mayBeSame(told.name, now.name) else { return .other }
        // What it is called now is what another one was: they have moved.
        return self.told.contains { $0.key != number && $0.value.kind == now.kind && $0.value.name == now.name } ? .other : .alike
    }

    /// Whether the name a number was told with now belongs to another control of a window.
    func hasMoved(_ number: Int, in contents: WindowContents) -> Bool {
        guard let told = told[number] ?? controls[number].map({ Told($0) }), let element = controls[number]?.element else { return true }
        return contents.controls.contains { $0.element != element && $0.kind == told.kind && $0.name == told.name }
    }

    /// Whether two names can be those of one control at two times. What is in a row is joined by commas, what tells it from
    /// others first: more of it can have come into sight, a share can have gone on, and the last part, often how long ago
    /// something was, can say something else.
    static func mayBeSame(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        // A name that was cut short is only the beginning of one.
        for (cut, whole) in [(one, other), (other, one)] where cut.hasSuffix("…") && whole.hasPrefix(cut.dropLast()) { return true }
        let (first, second) = (one.components(separatedBy: ", "), other.components(separatedBy: ", "))
        guard first[0] == second[0] else { return false }
        guard first.count == second.count else { return zip(first, second).allSatisfy { $0 == $1 } }
        func withoutDigits(_ part: String) -> String { part.filter { !$0.isNumber } }
        if zip(first, second).allSatisfy({ withoutDigits($0) == withoutDigits($1) }) { return true }
        return first.count >= 3 && max(first.last!.count, second.last!.count) <= 16 && zip(first, second).dropLast().allSatisfy { $0 == $1 }
    }
}
