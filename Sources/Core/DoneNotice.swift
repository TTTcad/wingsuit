import Foundation

/// The sounds at the end of a request, so that two never play at once: Wingsuit's done sound,
/// a notification's own sound, and the sound that says Wingsuit listens on after the reply.
struct EndOfRequestSounds: Equatable {
    /// "Play a sound when Claude is done" plays. A notification that says it is done is quiet then.
    var doneSound: Bool
    /// A notification about the request, if one is posted, comes without a sound of its own,
    /// whatever it says: the sound for listening on after the reply plays instead.
    var quietNotification: Bool

    /// `listensOnWithSound`: Wingsuit listens on after the reply, and plays its sound for that.
    /// That sound tells the user it is their turn, so it plays alone.
    static func at(_ outcome: RequestOutcome, doneSoundIsOn: Bool, listensOnWithSound: Bool) -> EndOfRequestSounds {
        if listensOnWithSound { return EndOfRequestSounds(doneSound: false, quietNotification: true) }
        return EndOfRequestSounds(doneSound: doneSoundIsOn && outcome.isDone, quietNotification: false)
    }
}

/// What a Mac notification says when a request ends, or Claude waits for the user,
/// while the chat can't be seen. Nothing when it can: then the chat says it all.
struct DoneNotice: Equatable {
    enum Kind: String {
        case done, stopped, didNotFinish, needsAnswer
        /// In "Show me how": Claude has shown a step, and the user is to do it.
        case step
        /// Something the user asked to be told about, such as a timer; see WaitWording.swift.
        case waited
    }

    var kind: Kind
    var title: String
    /// The request it is about, shortened.
    var subtitle: String
    var body: String
    /// False when Wingsuit plays a sound of its own for the same moment, or the user caused it.
    var playsSound: Bool

    /// A question in Claude's reply waits for an answer.
    static let needsAnswerTitle = "Claude needs your answer"
    /// Claude asks for the user's OK before it goes on, as the chat and the menu bar icon say too.
    static let needsOKTitle = "Claude needs your OK"
    /// The switch in Settings: every notification, not only those for a request that is done.
    static let settingTitle = "Notify me when Claude is done or needs me"
    static let settingHelp = "When a request ends, or Claude needs you, while the chat is closed, a notification says so. Click it to open the chat."
    static let stepTitle = "Your turn"
    static let longestBody = 240
    static let longestSubtitle = 60

    /// After a request ended. `doneSoundPlays`: the "Play a sound when Claude is done" sound plays now.
    /// `showsStep`: in "Show me how", it ended with a step on the screen for the user to do, so it isn't done yet.
    /// `quiet`: another of Wingsuit's sounds plays now, such as the one for listening on: no sound at all.
    static func afterRequest(_ outcome: RequestOutcome, reply: String, request: String, chatIsSeen: Bool,
                             isOn: Bool, doneSoundPlays: Bool, showsStep: Bool = false, quiet: Bool = false) -> DoneNotice? {
        guard var notice = noticeAfterRequest(outcome, reply: reply, request: request, chatIsSeen: chatIsSeen, isOn: isOn,
                                              doneSoundPlays: doneSoundPlays, showsStep: showsStep) else { return nil }
        if quiet { notice.playsSound = false }
        return notice
    }

    private static func noticeAfterRequest(_ outcome: RequestOutcome, reply: String, request: String, chatIsSeen: Bool,
                                           isOn: Bool, doneSoundPlays: Bool, showsStep: Bool) -> DoneNotice? {
        guard isOn, !chatIsSeen else { return nil }
        let subtitle = HistoryWording.shortened(ActionDescriber.preview(request, limit: .max), limit: longestSubtitle)
        let quoted = subtitle.isEmpty ? "your request" : "“\(subtitle)”"
        switch outcome {
        case .done:
            let reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            if showsStep {
                // What to do is in the reply; the circles on the screen show where.
                let body = reply.isEmpty ? "Claude is showing you where on your screen." : HistoryWording.shortened(reply, limit: longestBody)
                return DoneNotice(kind: .step, title: stepTitle, subtitle: subtitle, body: body, playsSound: !doneSoundPlays)
            }
            if let question = question(in: reply) {
                let body = reply.count <= longestBody ? reply : question
                return DoneNotice(kind: .needsAnswer, title: needsAnswerTitle, subtitle: subtitle,
                                  body: HistoryWording.shortened(body, limit: longestBody), playsSound: !doneSoundPlays)
            }
            let body = reply.isEmpty ? "Claude finished \(quoted)." : HistoryWording.shortened(reply, limit: longestBody)
            return DoneNotice(kind: .done, title: "Done", subtitle: subtitle, body: body, playsSound: !doneSoundPlays)
        case .stopped:
            // The user stopped it, so it comes quietly.
            return DoneNotice(kind: .stopped, title: "Stopped", subtitle: subtitle,
                              body: "Claude stopped working on \(quoted).", playsSound: false)
        case .didNotFinish(let reason), .failed(let reason):
            let body = reason.isEmpty ? "Claude couldn’t finish \(quoted)." : HistoryWording.shortened(reason, limit: longestBody)
            return DoneNotice(kind: .didNotFinish, title: "Didn’t finish", subtitle: subtitle, body: body, playsSound: true)
        }
    }

    /// Claude asks for the user's OK. `approvalSoundPlays`: the "needs your OK" sound plays now.
    /// The question's words are left out: they can quote text that is about to be typed.
    static func forApproval(request: String, chatIsSeen: Bool, isOn: Bool, approvalSoundPlays: Bool) -> DoneNotice? {
        guard isOn, !chatIsSeen else { return nil }
        let subtitle = HistoryWording.shortened(ActionDescriber.preview(request, limit: .max), limit: longestSubtitle)
        return DoneNotice(kind: .needsAnswer, title: needsOKTitle, subtitle: subtitle,
                          body: "Claude needs your OK before it goes on. Click to answer in the chat.",
                          playsSound: !approvalSoundPlays)
    }

    /// The question a reply ends with, if it ends with one that waits for an answer.
    /// "Anything else?" and the like don't count.
    static func question(in reply: String) -> String? {
        let closing = CharacterSet(charactersIn: "”\"’')]*_»」").union(.whitespacesAndNewlines)
        var end = reply.endIndex
        while end > reply.startIndex, let scalar = reply[reply.index(before: end)].unicodeScalars.first,
              closing.contains(scalar), reply[reply.index(before: end)].unicodeScalars.count == 1 {
            end = reply.index(before: end)
        }
        guard end > reply.startIndex else { return nil }
        let last = reply[reply.index(before: end)]
        guard last == "?" || last == "？" else { return nil }

        // Back to where the sentence starts: after the previous end of a sentence, or a line break.
        var start = reply.index(before: end)
        while start > reply.startIndex {
            let before = reply.index(before: start)
            let character = reply[before]
            if character.isNewline { break }
            if ".!?。！？".contains(character), start < reply.endIndex, reply[start].isWhitespace { break }
            start = before
        }
        let sentence = reply[start..<reply.endIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = sentence.lowercased()
        let pleasantries = ["anything else", "something else", "else i can", "any other questions",
                            "any more help", "any other help", "need more help", "help with anything"]
        guard !pleasantries.contains(where: lowered.contains) else { return nil }
        return sentence.isEmpty ? nil : sentence
    }
}
