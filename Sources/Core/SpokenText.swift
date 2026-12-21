import Foundation

/// Puts together what the user has said from the reports of speech recognition.
///
/// Every report normally holds everything since the microphone was turned on.
/// Some versions of macOS begin again from nothing after a pause, though, and
/// the words before the pause would be lost.
struct SpokenText: Equatable {
    /// What was said before the pauses.
    private var settled = ""
    private var current = ""
    /// What goes between what was said before such a pause and after it.
    let pause: String

    /// `pause`: what goes between what was said before a pause and after it, when recognition began again
    /// from nothing. A space; or a line break, to tell where the user may have started saying something new.
    init(pause: String = " ") {
        self.pause = pause
    }

    /// Everything heard so far.
    var text: String {
        settled.isEmpty ? current : current.isEmpty ? settled : settled + pause + current
    }

    mutating func update(_ report: String) {
        let report = report.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !report.isEmpty else { return }
        if !settled.isEmpty, Self.words(report).starts(with: Self.words(settled).prefix(3)) {
            settled = ""    // it holds everything again
        } else if Self.isNewStart(report, after: current) {
            settled = text
        }
        current = report
    }

    /// Another microphone has taken over: the reports to come hold only what is
    /// said from now on.
    mutating func startOver() {
        settled = text
        current = ""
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
