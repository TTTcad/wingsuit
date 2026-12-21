import Foundation

/// Puts together what the user has said from the reports of speech recognition.
///
/// Every report normally holds everything since the microphone was turned on.
/// Some versions of macOS begin again from nothing after a pause, though, and
/// the words before the pause would be lost.
///
/// A line break in a report is the user's own: recognition can write one where they say “new line”. It stays,
/// also beside such a pause, and never stands for one.
struct SpokenText: Equatable {
    /// Marks such a pause, for whoever needs to tell where it was: a character recognition never writes.
    static let pauseMark: Character = "\u{0C}"

    /// What was said before the pauses.
    private var settled = ""
    private var current = ""
    /// What goes between what was said before such a pause and after it.
    let pause: String

    /// `marksPauses`: `pauseMark` goes between what was said before a pause and after it, when recognition began again
    /// from nothing, to tell where the user may have started saying something new. Otherwise a space does.
    init(marksPauses: Bool = false) {
        pause = marksPauses ? String(Self.pauseMark) : " "
    }

    /// Everything heard so far.
    var text: String { withEnds.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The same, with the line breaks at its ends, which count once something more is said.
    var withEnds: String { Self.joined(settled, current, by: pause) }

    mutating func update(_ report: String) {
        guard !report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let report = report.trimmingCharacters(in: .whitespaces)
        if !settled.isEmpty, Self.words(report).starts(with: Self.words(settled).prefix(3)) {
            settled = ""    // it holds everything again
        } else if Self.isNewStart(report, after: current) {
            settled = withEnds
        }
        current = report
    }

    /// Another microphone has taken over: the reports to come hold only what is
    /// said from now on.
    mutating func startOver() {
        settled = withEnds
        current = ""
    }

    /// What was said before a pause and after it, with `pause` in between. A line break the user said there takes its place.
    static func joined(_ before: String, _ after: String, by pause: String) -> String {
        guard let last = before.last, let first = after.first else { return before + after }
        return before + (last.isNewline || first.isNewline ? "" : pause) + after
    }

    /// Recognition often changes its mind about the last words, or about how a
    /// sentence began. A new start is much shorter and has nothing in common with it.
    private static func isNewStart(_ report: String, after previous: String) -> Bool {
        let old = words(previous)
        let new = words(report)
        guard let first = new.first, old.count >= 3, new.count * 2 <= old.count else { return false }
        return first != old.first
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" }.map(String.init)
    }
}
