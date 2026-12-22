import Foundation

/// The mark Claude ends a "Show me how" step with, such as [step 2/5]: the step's number,
/// and how many steps Claude expects the task to take. Either may be missing: the plain
/// [step] of earlier versions says only that a step is waiting. [step 2 of 5] is understood too.
struct StepMark: Equatable {
    /// From 1 on, or nil if Claude gave none, or one that makes no sense.
    var number: Int?
    /// Claude's estimate of how many steps there are in all, if it gave one.
    var total: Int?

    /// Numbers above this are taken for a slip, as if there were none.
    static let largest = 99

    /// Not the words of a link in Markdown, such as `[Step 2](https://…)`.
    private static let pattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[\s*step\s*(?:(\d{1,9})\s*(?:(?:/|of)\s*(\d{1,9})\s*)?)?\](?!\(\s*<?https?://)"#,
        options: [.caseInsensitive])

    /// The text without its step marks, and the mark it carries, if any. Every mark is taken
    /// out, with the spaces in front of it. Of several, the last one with a number counts.
    /// Text without a mark is left exactly as it is.
    static func removed(from text: String) -> (text: String, mark: StepMark?) {
        guard let pattern else { return (text, nil) }
        let whole = NSRange(text.startIndex..., in: text)
        let matches = pattern.matches(in: text, range: whole)
        guard !matches.isEmpty else { return (text, nil) }

        var mark: StepMark?
        for match in matches {
            mark = latest(mark, StepMark(number: number(in: text, match.range(at: 1)), total: number(in: text, match.range(at: 2))))
        }

        var shown = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: shown) else { continue }
            // Take the spaces in front of it as well, so "Do this. [step 1/2]" becomes "Do this."
            var start = range.lowerBound
            while start > shown.startIndex, shown[shown.index(before: start)] == " " { start = shown.index(before: start) }
            shown.removeSubrange(start..<range.upperBound)
        }
        return (shown.trimmingCharacters(in: .whitespacesAndNewlines), mark)
    }

    /// Of two marks in a row, the one that counts: the later one, unless only the earlier has a number.
    static func latest(_ earlier: StepMark?, _ later: StepMark) -> StepMark {
        guard let earlier, earlier.number != nil, later.number == nil else { return later }
        return earlier
    }

    private static func number(in text: String, _ range: NSRange) -> Int? {
        guard range.location != NSNotFound, let found = Range(range, in: text),
              let value = Int(text[found]), (1...largest).contains(value) else { return nil }
        return value
    }
}

/// How the step on show came to be shown. It counts the steps Claude left unnumbered.
enum StepMove: Equatable {
    /// The first step shown for a request in the user's own words.
    case start
    /// The step after one the user has done.
    case forward
    /// The step before the one on show, after the user pressed Back.
    case back

    init(_ how: StepDone?) {
        switch how {
        case nil: self = .start
        case .pressedBack?: self = .back
        case .clicked?, .pressedNextStep?, .seen?: self = .forward
        }
    }
}

/// Where the user is in a task Claude shows step by step: “Step 2 of 5”.
struct StepProgress: Equatable {
    /// From 1 on.
    var number: Int
    /// How many steps Claude expects in all, if it said. Never fewer than `number`.
    var total: Int?

    /// As the chat shows it.
    var title: String {
        if let total { return "Step \(number) of \(total)" }
        return "Step \(number)"
    }

    /// Back is offered from the second step on.
    var hasStepBefore: Bool { number > 1 }

    /// The progress once Claude has shown a step: the number Claude gave it, or else one more
    /// (or, after Back, one less) than the step before. Claude may change its estimate of the
    /// total with any step; one it gives no longer holds once the steps go past it. A request in
    /// the user's own words starts counting afresh.
    static func after(_ previous: StepProgress?, mark: StepMark?, move: StepMove) -> StepProgress {
        let before = move == .start ? nil : previous
        let number: Int
        if let given = mark?.number {
            number = given
        } else if let before {
            number = move == .back ? max(before.number - 1, 1) : min(before.number + 1, StepMark.largest)
        } else {
            number = 1
        }
        var total = mark?.total ?? before?.total
        if let estimate = total, estimate < number { total = nil }
        return StepProgress(number: number, total: total)
    }
}
