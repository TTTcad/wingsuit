import Foundation

// Helpers: for a big request whose parts don't depend on each other, Claude can hand one or two of the parts to another Claude
// each. Each of those works in one app of its own in the background, and knows nothing but its part. The Claude the user talks
// to is called the lead here. It starts them, hears what came of them, and answers the user (HelperCenter.swift).

enum Helpers {
    /// Big requests are done sooner with them: measured on 27 December 2026 with Sonnet 5.6 (WINGSUIT_HELPER_RUNS in SelfTestRealClaude.swift).
    static let isOnByDefault = true
    /// How many work at a time, besides the lead.
    static let atOnce = 2
    static let perRequest = 6
}

/// How far a helper may go. The tests set smaller ones.
struct HelperLimits: Equatable {
    /// From the moment the lead asked for it.
    var seconds = 600.0
    var actions = 100
    var calls = 200
}

/// A helper at work, as the user sees it.
struct HelperOnShow: Equatable, Identifiable {
    /// No other helper has it for as long as Wingsuit runs. Never 0, which stands for the lead.
    let id: Int
    /// 1, 2 and so on within the request: what the lead calls it.
    let number: Int
    /// 0 or 1: which of the two colours it has.
    let seat: Int
    /// The name of the app it works in. Until it is there, the one that the lead gave.
    var app: String
    /// What it is to do, such as “Adding the list”.
    let label: String
    /// What it does right now, in Claude's own words. Nil while it has given none for that: then `label` says enough.
    var step: String?
}

/// Why a helper was stopped.
enum HelperStop: Equatable {
    /// With Stop, or because the Mac was locked.
    case byUser
    case byLead
    /// The user now wants to be asked before changes, which a helper can't do.
    case asksMoreOften
    /// The user said no to something, or didn't answer.
    case refused
    case requestOver
}

/// How a helper ended.
enum HelperEnd: Equatable {
    case done
    /// Why, in words for the lead.
    case gaveUp(String)
    case outOfTime
    case outOfSteps
    case stopped(HelperStop)
}

/// What the lead is told of a helper that has ended.
struct HelperReport: Equatable {
    let number: Int
    let app: String
    let label: String
    let end: HelperEnd
    /// Its last message. Empty if it said nothing.
    let text: String
    let actions: Int
    /// The title of the window it worked in. Empty if that has none, or it never got to one.
    var window = ""
    /// The last picture it had of that window. Nil if it never got one.
    var picture: MCPContent?
}

extension AskLevel {
    /// With the two careful levels the user wants to see each change before it is made, and a helper can't ask.
    var allowsHelpers: Bool { self == .never || self == .important }
}
