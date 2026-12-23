import CoreGraphics
import Foundation

// “Undo that” and “now close it”, right after Wingsuit has done something itself. What was changed goes back to how it was,
// and what was opened is closed, without asking Claude. Only right after it: once the user has asked Claude for something, or
// Claude has done something, “that” may be anything, and Claude hears what was done here (`InstantNotes`).
//
// What was opened, and how to tell that it is still what the user sees, is in OpenedWindows.swift.

// MARK: - What was changed

/// How loud the Mac is.
struct InstantVolume: Equatable {
    /// From 0 to 1.
    var level: Double
    var isMuted = false
    /// Where the sound goes, by macOS's number: speakers and headphones each have a volume of their own.
    var output: UInt32?

    /// The same for the ear, and on the same output. The smallest step of the Mac's own keys is a sixty-fourth.
    func isAbout(_ other: InstantVolume) -> Bool {
        output == other.output && isMuted == other.isMuted && abs(level - other.level) < 0.01
    }
}

/// What kind of thing was changed that ⌘Z can't take back.
enum InstantChangeKind: String, Equatable, CaseIterable {
    case sound, brightness, darkMode, window
    /// Apps that were hidden.
    case hiding
    /// Which of Claude's models Wingsuit uses.
    case model
}

/// Something that was changed at once: how it was right before, and how it was right after.
enum InstantChange: Equatable {
    /// `to`: what it was set to, and what the Mac made of that.
    case sound(from: InstantVolume, to: [InstantVolume])
    case brightness(from: Double, to: [Double])
    case darkMode(from: Bool, to: Bool)
    case window(WindowChange)
    /// The apps that were hidden, by identifier. `name`: of the one that was; nil for all the others. `wasInFront`: it was the one in use.
    case hiding(apps: [String], name: String?, wasInFront: Bool)
    case model(from: ModelOption, to: ModelOption)
    /// The one that takes over once Claude is done, if any, and the one in use until then.
    case nextModel(from: ModelOption?, to: ModelOption?, inUse: ModelOption)

    /// The screen gets a little brighter or darker by itself as the light in the room changes. That is nobody's doing.
    static let brightnessDrift = 0.03

    var kind: InstantChangeKind {
        switch self {
        case .sound: return .sound
        case .brightness: return .brightness
        case .darkMode: return .darkMode
        case .window: return .window
        case .hiding: return .hiding
        case .model, .nextModel: return .model
        }
    }

    /// False for “Volume up” at full volume, and “dark mode” when it was on.
    var changedSomething: Bool {
        switch self {
        case .sound(let from, let to): return !to.allSatisfy(from.isAbout)
        case .brightness(let from, let to): return to.contains { abs($0 - from) > 0.004 }
        case .darkMode(let from, let to): return from != to
        case .window(let change): return !change.before.isAbout(change.after)
        case .hiding(let apps, _, _): return !apps.isEmpty
        case .model(let from, let to): return from.id != to.id
        case .nextModel(let from, let to, _): return from?.id != to?.id
        }
    }

    /// The two in one, when `next` went on from this: “volume 40% and a bit louder”. Nil if they are about two things.
    func joined(with next: InstantChange) -> InstantChange? {
        switch (self, next) {
        case (.sound(let from, _), .sound(let then, let to)) where from.output == then.output: return .sound(from: from, to: to)
        case (.brightness(let from, _), .brightness(_, let to)): return .brightness(from: from, to: to)
        case (.darkMode(let from, _), .darkMode(_, let to)): return .darkMode(from: from, to: to)
        case (.model(let from, _), .model(_, let to)): return .model(from: from, to: to)
        case (.nextModel(let from, _, let inUse), .nextModel(_, let to, _)): return .nextModel(from: from, to: to, inUse: inUse)
        case (.window(let first), .window(let then)) where first.window == then.window:
            return .window(WindowChange(processID: first.processID, bundleID: first.bundleID, app: first.app, window: first.window, before: first.before, after: then.after))
        default: return nil
        }
    }
}

extension Array where Element == InstantChange {
    /// What one request changes, one thing after the other.
    mutating func note(_ change: InstantChange) {
        if let index = lastIndex(where: { $0.kind == change.kind }), let both = self[index].joined(with: change) {
            self[index] = both
        } else {
            append(change)
        }
    }
}

/// What came of putting one thing back.
enum InstantBack: Equatable {
    case sound(InstantVolume)
    case brightness(Double)
    case darkMode(Bool)
    case window(WindowState)
    /// The app that shows again; nil for all the others.
    case hiding(String?)
    /// The one in use again.
    case model(String)
    /// No other takes over once Claude is done, or the one asked for before that: the one in use stays, or this one comes next.
    case modelStays(String)
    case modelWaits(String)
    /// The user has changed it since, so it stays as it is now. `level`: of the sound and the brightness.
    case leftAlone(InstantChangeKind, level: Double?)
    /// The same for the sound, which is off now.
    case staysMuted
    /// It didn't work.
    case failed(InstantChangeKind)

    var isBack: Bool {
        switch self {
        case .leftAlone, .staysMuted, .failed: return false
        default: return true
        }
    }

    var kind: InstantChangeKind {
        switch self {
        case .sound, .staysMuted: return .sound
        case .brightness: return .brightness
        case .darkMode: return .darkMode
        case .window: return .window
        case .hiding: return .hiding
        case .model, .modelStays, .modelWaits: return .model
        case .leftAlone(let kind, _), .failed(let kind): return kind
        }
    }
}

// MARK: - What was done last

/// When the user last did something by hand in another app, as far as Wingsuit has been following that. When, and nothing else.
struct UsersWork: Equatable {
    /// They typed something there, or deleted it.
    var wroteAt: Date?
    /// They clicked there, or pressed any key.
    var workedAt: Date?

    func hasWritten(since date: Date) -> Bool { wroteAt.map { $0 > date } ?? false }
    func hasWorked(since date: Date) -> Bool { workedAt.map { $0 > date } ?? false }
}

/// What Wingsuit has done itself, as far as it can still be put back or closed: only for as long as nothing else has come
/// in between.
struct InstantLastDone {
    static let mostSteps = 20
    /// “That” is what was just done for this long, in seconds.
    static let secondsItIsMeant = 120.0
    /// While Claude works, it is something Claude does soon after that. And “cancel that” stops Claude.
    static let secondsItIsMeantWhileWorking = 30.0

    /// What each request changed, the last one last. “Undo that” takes back one at a time, as ⌘Z does: “volume up” said three
    /// times takes three to undo, and each says how loud it is then. All at once, there would be no way to take back only the
    /// last one, which is what most people want when it got too loud.
    private(set) var steps: [[InstantChange]] = []
    private(set) var opened: InstantOpened?
    /// The last thing done was putting something back.
    private(set) var wentBack = false
    /// The user did something by hand in between, such as archiving a mail: with all of the steps back, “that” may be about it.
    private var hasWorkedBetween = false
    /// When any of it was last done.
    private(set) var at: Date?

    /// Something else was done, or asked: “that” is that then.
    mutating func forget() { self = InstantLastDone() }

    /// A request was carried out here, with this to show for it.
    mutating func note(_ commands: [InstantCommand], changes: [InstantChange], opened: [InstantOpened], work: UsersWork, at now: Date) {
        let hasWorked = hasWorkedBetween || at.map(work.hasWorked) ?? false
        if case .putBack(let kinds)? = commands.first, commands.count == 1 {
            // Nothing was left: that makes it no newer.
            guard kinds.contains(where: { !$0.isEmpty }) else { return }
            (self.opened, wentBack, hasWorkedBetween, at) = (nil, true, hasWorked, now)
        } else if !changes.isEmpty, commands.allSatisfy({ $0.changes != nil }) {
            // Something else came in between, or a while went by.
            if let at, work.hasWritten(since: at) || now.timeIntervalSince(at) >= Self.secondsItIsMeant { steps = [] }
            hasWorkedBetween = !steps.isEmpty && hasWorked
            steps = (steps + [changes]).suffix(Self.mostSteps)
            (self.opened, wentBack, at) = (nil, false, now)
        } else if opened.count == 1, commands.filter(\.opensSomething).count == 1,
                  commands.allSatisfy({ $0.opensSomething || $0.changes != nil || [.media, .answer, .timer].contains($0.kind) }) {
            (steps, self.opened, wentBack, hasWorkedBetween, at) = ([], opened.first, false, false, now)
        } else {
            forget()
        }
    }

    /// The windows of the app that something was opened in, a moment later: see `InstantOpened.look`.
    mutating func look(at windows: AppWindows) { opened?.look(at: windows) }

    /// What the last request changed, which is no longer here then. Nil if that was nothing.
    mutating func takeStep() -> [InstantChange]? {
        while let last = steps.popLast() {
            if last.contains(where: \.changedSomething) { return last }
            // “Volume up” at full volume changed nothing. The one before it did, if that was about the volume too.
            guard let before = steps.last, Set(before.map(\.kind)) == Set(last.map(\.kind)) else { return nil }
        }
        return nil
    }

    /// What “undo that” and “close it” stand for at `now`; nil if nothing here.
    /// - Parameters:
    ///   - claudeEndedAt: when Claude was last done with a request.
    ///   - filesChangedAt: when Claude last changed files, and was done with that, for as long as the chat offers to undo it. “Undo that” is
    ///     about what came last.
    func meant(at now: Date, claudeEndedAt: Date?, filesChangedAt: Date?, work: UsersWork) -> InstantJustDone? {
        guard let at, now.timeIntervalSince(at) < Self.secondsItIsMeant, claudeEndedAt.map({ $0 < at }) ?? true else { return nil }
        var meant = InstantJustDone(opened: opened != nil)
        // What the user has written since is what they undo then, with ⌘Z. That is also what “undo” by itself may be for once they
        // have done anything in an app.
        if !work.hasWritten(since: at), filesChangedAt.map({ $0 < at }) ?? true {
            meant.steps = steps.reversed().map { Set($0.map(\.kind)) }
            // With something done by hand since, before all of it went back or after, “that” may be about it: a mail they archived.
            meant.isAllBack = wentBack && steps.isEmpty && filesChangedAt == nil && !hasWorkedBetween && !work.hasWorked(since: at)
            // Also with all of it back and something else that “undo” may be about: that is for Claude then, and never for ⌘Z.
            meant.undoIsThis = !work.hasWorked(since: at) && (!steps.isEmpty || wentBack)
            meant.wentBack = wentBack
        }
        return meant.isNothing ? nil : meant
    }

    /// The same while Claude works: nothing, as “that” is for Claude then, unless the last thing done here was to choose the model that comes next.
    func meantWhileWorking(at now: Date) -> InstantJustDone? {
        guard let at, now.timeIntervalSince(at) < Self.secondsItIsMeantWhileWorking else { return nil }
        let latest = steps.reversed().prefix { step in step.allSatisfy { if case .nextModel = $0 { return true } else { return false } } }
        return latest.contains { $0.contains(where: \.changedSomething) } ? InstantJustDone(steps: [[.model]], claudeWorks: true) : nil
    }
}

/// What words such as “undo that” and “close it” stand for now: for reading them (`InstantContext`).
struct InstantJustDone: Equatable {
    /// What is put back with each “undo that”, the next one first.
    var steps: [Set<InstantChangeKind>] = []
    /// All of it has been put back. ⌘Z would take back what the user has written then, which nobody means who says “undo that” once more.
    var isAllBack = false
    /// “Undo” by itself is about it as well.
    var undoIsThis = false
    /// Something was put back last, so that “redo” is about that, and not about a text.
    var wentBack = false
    /// Something was opened that can be closed.
    var opened = false
    /// Claude is at work meanwhile, so that only what is plainly about what was done here counts.
    var claudeWorks = false

    var isNothing: Bool { steps.isEmpty && !isAllBack && !wentBack && !opened }
}

// MARK: - The words

/// The ways to say “undo that” and “now close it”. They count only while there is something to put back or to close; otherwise
/// they are read as ever: “undo” is ⌘Z, “cancel that” stops Claude, and “close it” is for Claude, who looks first.
enum InstantAfterwards {
    enum Wish: Equatable {
        /// What was changed goes back to how it was. `saysThat`: “undo that”, rather than “undo”, which may be about a text. The kind of
        /// thing, if they named it.
        case putBack(saysThat: Bool, InstantChangeKind? = nil)
        case close
    }

    /// What `keys` say as a whole, without the polite words around them.
    static func wish(_ keys: [String]) -> (wish: Wish, language: InstantLanguage)? {
        // “The undo” is a thing.
        keys.first == "the" ? nil : known[keys.filter { $0 != "the" }.joined(separator: " ")]
    }

    /// Words before it that say nothing more: “no, undo that”, “oups, annule ça”.
    static let secondThoughts: [[String]] = InstantLists.phrases("""
        no|nope|nah|oops|whoops|ouch|wait|actually|sorry|never mind|nevermind|hang on|hold on
        non|oups|attends|attendez|finalement|en fait|pardon|desole|mince|zut
        """).sorted { $0.count > $1.count }

    /// Written like the phrases of `InstantPhrases`: `a/b` is either, `[a]` may be left out, and `_` stands between words that
    /// belong together. Without “the”, which says nothing here.
    private static let patterns: [(InstantLanguage, Wish, [String])] = {
        let it = "it/that/things/everything"
        let before = "how/what/where/like/way it/things/they was/were [before]"
        func named(_ things: String, back verbs: String = "put/bring/set/change") -> [String] {
            ["undo \(things) [change]", "\(verbs) \(things) back [again]", "put/bring/set/change/turn \(things) back [to] \(before)"]
        }
        func namedInFrench(_ things: String, _ it: String) -> [String] {
            ["remets \(things) comme avant", "remets \(things) comme c/\(it) etait [avant]"]
        }
        return [
            (.english, .putBack(saysThat: false), ["undo [this]", "undo last_one/last_thing/last_change/last_action/last_command"]),
            (.english, .putBack(saysThat: true), [
                "undo that/it [change/again]", "undo what you [just] did/changed/ve_done", "undo last_thing you [just] did",
                "put/change/set/switch/bring/move \(it) back [again]", "put/change/set/turn/bring/move \(it) back [to] \(before)",
                "take that/it back", "go back to \(before)", "back to \(before)", "make it \(before)", "make it like before",
                "how/like/as it was [before]", "like before", "revert [that/it]", "reverse/restore that/it", "cancel that/it",
            ]),
            (.english, .putBack(saysThat: true, .sound), named("volume")),
            // “Bring the sound back” turns it on again, whatever was done before.
            (.english, .putBack(saysThat: true, .sound), named("sound/audio", back: "put/set/change")),
            (.english, .putBack(saysThat: true, .brightness), named("brightness/screen_brightness")),
            (.english, .putBack(saysThat: true, .window), ["put/bring/move window/this_window/that_window back [again]",
                                                           "put/bring/move window/this_window/that_window back [to] \(before)"]),
            (.english, .putBack(saysThat: true, .model), named("model", back: "put/set/change/switch")
                + ["switch/go/change back to previous_model/last_model/old_model"]),
            // Not “shut it down”, which may be about the Mac.
            (.english, .close, ["close it/that/this [again/down/up]", "close it/that back [up]", "shut it/that/this [again]"]),

            (.french, .putBack(saysThat: false), ["annule", "annule [la/le] derniere_action/derniere_modification/dernier_changement/derniere_chose"]),
            (.french, .putBack(saysThat: true), [
                "annule/defais/defaire/defaites ca/cela/le/la", "annule/defais ce que tu as fait", "annule/defais ce que tu viens de faire/fais",
                "annule ce_changement/cette_action", "remets [ca/le/la/les/tout] comme avant", "remets [ca/le/la/les/tout] comme c_etait [avant]",
                "remets [ca/le/la/les/tout] comme il/elle etait [avant]", "remets ca/le/la en_place/a_sa_place", "reviens comme avant",
                "reviens comme c_etait [avant]", "comme avant", "comme c_etait avant",
            ]),
            (.french, .putBack(saysThat: true, .sound), namedInFrench("le_son/le_volume/volume", "il")),
            (.french, .putBack(saysThat: true, .brightness), namedInFrench("la_luminosite/luminosite", "elle")),
            (.french, .putBack(saysThat: true, .window), namedInFrench("la_fenetre/cette_fenetre/fenetre", "elle")
                + ["remets la_fenetre/cette_fenetre ou elle etait [avant]", "remets la_fenetre/cette_fenetre en_place/a_sa_place"]),
            (.french, .putBack(saysThat: true, .model), namedInFrench("le_modele/modele", "il")
                + ["reviens/retourne/repasse au modele_precedent/modele_d_avant", "reviens/retourne/repasse a l ancien_modele"]),
            (.french, .close, ["ferme/referme [moi] ca/cela/le/la", "le/la ferme/refermer"]),
        ]
    }()

    private static let known: [String: (wish: Wish, language: InstantLanguage)] = {
        var known: [String: (Wish, InstantLanguage)] = [:]
        for (language, wish, written) in patterns {
            for phrase in written.flatMap(InstantPhrases.phrases(of:)) where known[phrase] == nil { known[phrase] = (wish, language) }
        }
        return known
    }()

    /// Whether a question of Claude's is about undoing something: “Shall I leave it, or undo that?”
    static func isAsked(in question: String) -> Bool { InstantText.words(of: question).contains { undoing.contains($0.key) } }
    private static let undoing: Set<String> = [
        "undo", "undoing", "undone", "revert", "reverse", "restore", "back", "cancel",
        "annule", "annuler", "defaire", "defasse", "remette", "remettre", "retablir", "retablisse", "revenir", "revienne",
    ]

    /// For the unit tests: every phrase there is.
    static var phrases: [(phrase: String, wish: Wish, language: InstantLanguage)] {
        known.map { ($0.key, $0.value.wish, $0.value.language) }.sorted { $0.0 < $1.0 }
    }
}

// MARK: - What Claude is told

extension InstantAfterwards {
    /// What else Claude should know of what was done here, in case “undo that” or “close it” goes to it after all: how things were
    /// before, and what was opened. Never more than that. Nil if there is nothing to say.
    static func note(_ changes: [InstantChange], _ opened: [InstantOpened]) -> String? {
        let lines = changes.compactMap(before) + opened.compactMap(\.note)
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    private static func before(_ change: InstantChange) -> String? {
        switch change {
        case .sound(let from, _): return "The volume was \(percent(from.level))\(from.isMuted ? ", and muted," : "") before."
        case .brightness(let from, _): return "The brightness was \(percent(from)) before."
        case .darkMode(let from, _): return "Dark Mode was \(from ? "on" : "off") before."
        case .model(let from, _): return "It was \(from.title) before."
        case .window, .hiding, .nextModel: return nil
        }
    }

    private static func percent(_ level: Double) -> String { "\(Int((min(max(level, 0), 1) * 100).rounded()))%" }
}
