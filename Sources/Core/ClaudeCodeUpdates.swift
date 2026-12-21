import Foundation

// Claude Code's own updates, which new Claude models come with: how it got on this Mac, when
// Wingsuit has it look for a newer version, and what Settings says about it.

/// How Claude Code got on this Mac, which says how it is updated.
enum ClaudeCodeInstall: Equatable {
    /// Anthropic's own build in ~/.local, which can update itself: Wingsuit has it do so.
    case updatesItself
    case homebrew
    case npm
    /// Some other way.
    case other

    /// `path`: where it was found. `file`: the program behind it, with links followed. `home`: the user's home folder.
    static func of(path: String, file: String, home: String) -> ClaudeCodeInstall {
        // What the program is comes first: npm can be set to put its own in ~/.local as well.
        if file.contains("/Caskroom/") || file.contains("/Cellar/") { return .homebrew }
        // Also in Homebrew's folder, when npm came with Homebrew. Bun keeps such a folder too, in one of its own.
        if file.contains("/node_modules/") { return file.contains("/.bun/") ? .other : .npm }
        if path.hasPrefix("\(home)/.local/") || file.hasPrefix("\(home)/.local/share/claude/") { return .updatesItself }
        return .other
    }
}

/// When Wingsuit has a Claude Code that updates itself look for a newer version.
enum ClaudeCodeUpdates {
    /// The first time after Wingsuit opens, once everything that starts then has settled.
    static let firstLook: TimeInterval = 2 * 60
    /// Then this often.
    static let interval: TimeInterval = 4 * 60 * 60
    /// But this soon after a look that couldn't even be made, as without a connection; see `wait(afterFailing:last:)`.
    static let retry: TimeInterval = 30 * 60
    /// Claude Code gives up on a connection that doesn't answer after a minute and a half. A look that goes
    /// wrong later than this had got as far as downloading the newer version, a few hundred megabytes.
    static let quickFailure: TimeInterval = 2 * 60
    /// However often looks go wrong, the next one comes after this long at the latest.
    static let longestWait: TimeInterval = 24 * 60 * 60
    /// How long a look may take. Claude Code gives up on a download by itself, and tidies up after it, which it
    /// can't do when it is stopped: this is only for one that never ends. Nobody has to wait for it.
    static let timeLimit: TimeInterval = 60 * 60

    /// How long until the next look, after one that didn't work and took `seconds`: twice as long each time,
    /// from half an hour up to the usual four hours. After a download that came to nothing, it is from four
    /// hours up to a day: each starts from the beginning, so on a slow connection it may never get there, and
    /// would use up a lot of data. `last`: the wait before this look, if the one before it didn't work either.
    static func wait(afterFailing seconds: TimeInterval, last: TimeInterval?) -> TimeInterval {
        let hadBegunToDownload = seconds >= quickFailure
        let shortest = hadBegunToDownload ? interval : retry
        let longest = hadBegunToDownload ? longestWait : interval
        return min(longest, max(shortest, (last ?? 0) * 2))
    }

    /// Whether to look now. `next`: when the next look is due, if there was one before. `asked`: the
    /// user has asked for one.
    static func isDue(now: Date, openedAt: Date, next: Date?, asked: Bool) -> Bool {
        if asked { return true }
        // The Mac's clock may be set to another time: then neither date says anything any more.
        guard abs(now.timeIntervalSince(openedAt)) >= firstLook else { return false }
        guard let next else { return true }
        return now >= next || next.timeIntervalSince(now) > longestWait
    }

    /// The line about Claude Code in Settings › General › Updates. Short enough for one line of the window
    /// whatever it says, so that a look, which starts and ends by itself, never changes the window's height.
    static func settingsLine(version: String?, install: ClaudeCodeInstall, isLooking: Bool) -> String {
        let name = version.map { "Claude Code \($0)" } ?? "Claude Code"
        if isLooking { return "Checking \(name) for updates…" }
        switch install {
        case .updatesItself: return "\(name) updates by itself, which brings new Claude models."
        case .homebrew: return "\(name): for new Claude models, update it with Homebrew."
        case .npm: return "\(name): for new Claude models, update it with npm."
        case .other: return "\(name): for new Claude models, keep it up to date."
        }
    }
}
