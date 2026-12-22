import Foundation

/// The words of “Teach Wingsuit…”: what the user sees, and how the steps are said to them.
enum TeachWording {
    /// The menu item, the button in Settings and the chip in the empty chat.
    static let title = "Teach Wingsuit…"
    static let help = "Do a task once while Wingsuit watches, and run it again with a click"
    /// The SF Symbol beside it. The eye is for watching itself.
    static let symbol = "graduationcap"

    // MARK: While Wingsuit watches

    static let watching = "Watching what you do"
    static let start = "Do the task now. Password fields are left out."
    static let done = "Done"
    static let cancel = "Cancel"
    /// After Esc, once there is something to lose. The key can belong to the task, too.
    static let escapeAgain = "Press Esc again to cancel, or just go on."
    /// In the menu bar menu, where there is nothing beside it to say what is done or cancelled.
    static let menuDone = "Done Teaching"
    static let menuCancel = "Cancel Teaching"

    /// Why nothing is noted at the moment.
    enum LookingAway: Equatable {
        case password, offLimits

        var line: String {
            switch self {
            case .password: return "Looking away: a password field is active."
            case .offLimits: return "Looking away: this app is off limits."
            }
        }
    }

    static func steps(_ count: Int) -> String {
        count == 1 ? "1 step" : "\(count) steps"
    }

    // MARK: Why nothing starts meanwhile

    static let busy = "Claude is busy. Teach Wingsuit once it’s done."
    /// When a request, or talking, would start while Wingsuit watches, and while the request is written and checked.
    static let watchingHint = "Wingsuit is watching you do a task. Click Done or Cancel there first."
    static let unfinishedHint = "Finish teaching Wingsuit first: save the request, or cancel."

    // MARK: Why it stopped by itself

    static let timeIsUp = "Wingsuit stopped watching after 10 minutes."
    static let isFull = "Wingsuit stopped watching after \(TeachLimits.steps) steps."

    // MARK: The texts, the request

    static let textsTitle = "What you typed"
    static let textsDetail = "Should Claude type the same text each time, or ask you for it?"
    static let textsNotKeptDetail = "Claude asks you for it whenever the request runs."
    static let notKept = "Wingsuit couldn’t tell for sure what this was, so it didn’t keep the text."
    static let goesToClaude = "Nothing has left your Mac yet. When you continue, Claude gets the steps, the texts you use each time and a few small pictures of where you clicked, to write the request. Wingsuit keeps none of it afterwards."
    static let continueTitle = "Continue"
    /// How many there are, beside the title: more than fit show only by scrolling.
    static func texts(_ count: Int) -> String { count == 1 ? "1 text" : "\(count) texts" }
    static let leaveOut = "Leave this out"
    static let asksForIt = "Claude asks you for it each time."
    /// When Wingsuit stopped by itself and nothing was typed.
    static let stoppedTitle = "Here’s what Wingsuit noted"
    static func stoppedDetail(_ count: Int) -> String {
        count == 0 ? "Nothing is left to turn into a request." : "\(steps(count)). Claude can turn \(count == 1 ? "it" : "them") into a request now."
    }
    static let writing = "Claude is writing it up…"
    /// Says what Claude gets: without texts to look over, nobody was told before.
    static let writingDetail = "From your steps and a few small pictures of them."
    /// While Claude Code is trying again by itself, in the chat's words.
    static func retrying(_ reason: RetryReason) -> String {
        switch reason {
        case .offline: return "No connection. Trying again…"
        case .busy: return "Claude is busy. Trying again…"
        case .limit, .other: return "Trying again…"
        }
    }
    /// It went on trying, and the time is up: what kept it from answering then.
    static func gaveUp(after reason: RetryReason?) -> ClaudeFailure {
        switch reason {
        case .offline?: return ClaudeFailure.classify("Connection error.")
        case .busy?: return ClaudeFailure.classify("Overloaded")
        case .limit?: return ClaudeFailure(kind: .usageLimit, message: "You’ve reached your Claude usage limit for now. Try again later.")
        case .other?, nil: return ClaudeFailure(kind: .busy, message: "Claude took too long to answer. Try again.")
        }
    }
    /// Claude answered something else than a request, such as that it can't tell what the task is.
    static func noRequest(in answer: String) -> String {
        let words = TeachReply.words(in: answer)
        return "Claude didn’t write a request this time. " + (words.isEmpty ? "Try again." : "It said: “\(words)”")
    }
    static let failedTitle = "Claude couldn’t write it up"
    static let failedDetail = "What Wingsuit noted is still here."
    static let tryAgain = "Try Again"
    static let tryAgainHelp = "Have Claude write it once more, from the same notes"
    static let setup = "Setup Checklist…"
    static let requestTitle = "Here’s your request"
    static let requestDetail = "Change anything you like, then save it. Claude finds its way when things have moved."
    static let save = "Save"

    static func alreadySaved(_ name: String) -> String {
        "This is in your saved requests already, as “\(name)”."
    }

    static let tooLong = "A saved request can have up to \(SavedRequest.longestText.formatted(.number.locale(Locale(identifier: "en_US")))) characters. Shorten this one first."
    static func isTooLong(_ request: String) -> Bool {
        request.trimmingCharacters(in: .whitespacesAndNewlines).count > SavedRequest.longestText
    }

    static let noRoom = "Wingsuit keeps up to \(SavedRequestList.limit) saved requests. Delete one in Settings, under Saved, then click Save again."

    static func saved(_ name: String) -> String { "Saved “\(shortened(name))”" }
    static let savedDetail = "Run it with a click from Saved Requests, in the menu bar or the ⋯ menu here."
    static let savedShort = "It’s in Saved Requests now."
    static let tryIt = "Try It Now"

    // MARK: Names

    /// A shortcut that brings another app forward, as macOS writes it.
    static let appSwitcher = "⌘⇥"

    /// Keys that change how a text looks, as macOS writes them.
    static let keysForLooks: Set<String> = ["⌘B", "⌘I", "⌘U"]
    /// Keys that belong to writing a text when the user then goes on with it in the same field: they select, take back, put the
    /// caret somewhere else, take what is offered or close a list of it.
    static let keysForWriting: Set<String> = Set(["⌘A", "⌘Z", "⇧⌘Z", "⌃A", "⌃B", "⌃D", "⌃E", "⌃F", "⌃H", "⌃K"]
        + [NamedKey.tab, .escape, .up, .down].map(\.spokenName))

    /// A name of a control or a window as it is noted: on one line, without what can't be seen, and not too long.
    static func cleaned(_ name: String, limit: Int = TeachLimits.name) -> String {
        // Nor what apps and web pages draw their icons with: letters of no script.
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter {
            (!CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0))
                && !(0xE000..<0xF8FF).contains($0.value) && $0.value < 0xF0000
        }))
        let line = visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? shortened(line, limit: limit) : line
    }

    private static func shortened(_ text: String, limit: Int = 40) -> String {
        ActionDescriber.preview(text, limit: limit)
    }

    /// What a slider or a stepper is set to: how far along it is for one from 0 to 1, or else the number, with the scale.
    static func setting(_ value: Double, from least: Double?, to most: Double?) -> String {
        func number(_ value: Double) -> String {
            abs(value) < 1e9 ? (value == value.rounded() ? String(Int(value)) : String(format: "%g", (value * 100).rounded() / 100)) : "\(value)"
        }
        guard let least, let most, most > least, abs(least) < 1e6, abs(most) < 1e6 else { return number(value) }
        if least == 0, most == 1 { return "\(Int((value * 100).rounded()))%" }
        return "\(number(value)) on a scale from \(number(least)) to \(number(most))"
    }

    // MARK: A step, for the user

    /// The step noted last, as the bar shows it: “Clicked “New Message” in Mail”.
    static func line(for step: TaughtStep) -> String {
        let place = step.place.app.isEmpty ? "" : " in \(shortened(step.place.app))"
        switch step.action {
        case .click(let control, let button, let times, _):
            var verb = ["Clicked", "Double-clicked", "Triple-clicked"][min(max(times, 1), 3) - 1]
            if button == .right { verb = "Right-clicked" }
            if button == .middle { verb = "Middle-clicked" }
            if control?.kind == .dockIcon { return "\(verb) \(quoted(control) ?? "an icon") in the Dock" }
            if let control, control.kind != .option, let result = step.result { return "\(done(result, with: named(control)))\(place)" }
            return "\(verb)\(control.map { " " + named($0) } ?? "")\(place)"
        case .menu(let path, _):
            return "Chose \(path.isEmpty ? "from a menu" : shortened(path.joined(separator: " › ")))\(place)"
        case .drag(let from, _, _):
            if let from, let result = step.result { return "\(done(result, with: named(from)))\(place)" }
            return "Dragged\(from.map { " " + named($0) } ?? "")\(place)"
        case .found(let control):
            return "\(quoted(control).map { "Found \($0)" } ?? "Typed to find something")\(place)"
        case .typing(_, let field):
            return "Typed\(field.flatMap(quoted).map { " in \($0)" } ?? place)"
        case .key(let name, let times):
            return "Pressed \(name)\(times > 1 ? " \(times) times" : "")\(place)"
        case .scroll:
            return "Scrolled\(place)"
        case .appeared(let opened):
            return "\(opened ? "Opened" : "Switched to") \(step.place.app.isEmpty ? "an app" : shortened(step.place.app))"
        }
    }

    /// What came of using a switch, a slider and the like.
    private static func done(_ result: ControlState, with name: String) -> String {
        switch result {
        case .on: return "Turned on \(name)"
        case .off: return "Turned off \(name)"
        case .mixed: return "Clicked \(name)"
        case .open: return "Opened \(name)"
        case .closed: return "Closed \(name)"
        case .value(let value): return "Set \(name) to \(shortened(value))"
        }
    }

    private static func quoted(_ control: TaughtControl?) -> String? {
        guard let control, !control.name.isEmpty else { return nil }
        return "“\(shortened(control.name))”"
    }

    private static func named(_ control: TaughtControl) -> String {
        if control.kind.isWindowButton { return "the \(control.kind.words)" }
        let article = "aeiou".contains(control.kind.words.first ?? "b") ? "an" : "a"
        return quoted(control) ?? "\(article) \(control.kind.words)"
    }

    /// Where a text was typed, over it in the list: ““Subject” in Mail”.
    static func place(of text: TaughtText) -> String {
        let app = text.place.app.isEmpty ? "an app" : text.place.app
        return quoted(text.field).map { "\($0) in \(app)" } ?? "In \(app)"
    }
}
