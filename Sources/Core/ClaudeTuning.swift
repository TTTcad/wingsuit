import Foundation

// How a running Claude Code is set up for each request: which model answers
// (Auto picks a quick one for quick requests), and how much Claude thinks. Changes
// reach a Claude Code that is already running through its control protocol, so it
// never has to be started again for them.

// MARK: - Control requests

/// Claude Code's answer to a control request the app sent.
struct ControlAnswer: Equatable {
    var requestID: String
    var succeeded: Bool
    /// Why it was turned down.
    var error: String?
    /// The model the next request runs on, when Claude Code says: in its answer to a
    /// change of model, whether that went through or not, and in what it reads back.
    var model: String?
    /// The level of thinking the next request runs at, when Claude Code reads it back.
    var effort: String? = nil
    /// How much of the user's plan is used, in the answer to `ClaudeStream.usageRequest()`.
    var usage: PlanUsageAnswer? = nil
    /// In its answer to an interrupt: the messages it will still give Claude afterwards, and those it forgets.
    var stillQueued: [String]? = nil
    var withdrawn: [String]? = nil
}

extension ClaudeStream {
    /// A control request; `request` is what it asks, such as `modelRequest(_:)`.
    static func controlRequestLine(requestID: String, request: JSONValue) -> Data {
        let message: JSONValue = ["type": "control_request", "request_id": .string(requestID), "request": request]
        return message.serialized() + Data([0x0A])
    }

    /// Switches the conversation to another model. Claude Code 2.1.353 answers once
    /// it has switched, with the exact model, and keeps how much Claude thinks. Its
    /// answer names the model the next request runs on, also when it says the switch
    /// failed: such an answer can follow a switch that went through.
    static func modelRequest(_ model: String) -> JSONValue {
        ["subtype": "set_model", "model": .string(model)]
    }

    /// Sets how much Claude thinks from the next request on. In Claude Code 2.1.353 this
    /// outranks the level it was started with (`--effort`), and a change of model keeps it.
    static func effortRequest(_ effort: EffortLevel) -> JSONValue {
        ["subtype": "apply_flag_settings", "settings": ["effortLevel": .string(effort.rawValue)]]
    }

    /// Asks how the next request will run. Claude Code 2.1.353 answers with
    /// `applied.model` and `applied.effort`, the model and level of thinking in effect.
    static func settingsRequest() -> JSONValue {
        ["subtype": "get_settings"]
    }

    /// The answer an output line carries, if it is one.
    static func controlAnswer(fromLine line: Data) -> ControlAnswer? {
        // Most lines are something else, and some are very long: look before reading it all.
        guard line.count < 1_000_000, line.range(of: Data("\"control_response\"".utf8)) != nil,
              let message = try? JSONValue.parse(line), message["type"]?.stringValue == "control_response",
              let response = message["response"], let requestID = response["request_id"]?.stringValue,
              !requestID.isEmpty else { return nil }
        let succeeded = response["subtype"]?.stringValue == "success"
        // What it says comes in "response" when it went through, and beside the error otherwise.
        let said = succeeded ? response["response"] : response
        let applied = said?["applied"]
        return ControlAnswer(requestID: requestID, succeeded: succeeded,
                             error: succeeded ? nil : response["error"]?.stringValue ?? "No reason given",
                             model: (applied?["model"] ?? said?["model"])?.stringValue,
                             effort: applied?["effort"]?.stringValue,
                             usage: succeeded ? PlanUsageAnswer(said) : nil,
                             stillQueued: said?["still_queued"]?.arrayValue?.compactMap(\.stringValue),
                             withdrawn: said?["cancelled"]?.arrayValue?.compactMap(\.stringValue))
    }
}

// MARK: - Auto

/// Which of Auto's two models a conversation uses.
enum AutoTier: String, Equatable {
    /// The quick model, for a conversation that began with a quick request.
    case quick
    /// The stronger one. A conversation that has needed it keeps it.
    case full
}

/// The two models Auto chooses between: the newest Haiku for quick requests,
/// and the newest Sonnet for the rest.
struct AutoModels: Equatable {
    var quick: String
    var full: String
    var quickTitle: String
    var fullTitle: String

    /// Used while this Claude Code has not said which models it offers: the names of the two
    /// families, which every Claude Code takes for the newest model of each that it knows.
    static let fallback = AutoModels(quick: "haiku", full: "sonnet", quickTitle: "Haiku", fullTitle: "Sonnet")

    func model(for tier: AutoTier) -> String {
        tier == .quick ? quick : full
    }

    /// For the model menu, e.g. “Quick requests use Haiku 5.5, the rest use Sonnet 5.6”.
    var detail: String {
        quick == full ? "Every request uses \(fullTitle)" : "Quick requests use \(quickTitle), the rest use \(fullTitle)"
    }

    /// For Settings, e.g. “Auto: quick requests use Haiku 5.5, the rest use Sonnet 5.6”.
    var summary: String {
        quick == full ? "Auto: every request uses \(fullTitle)" : "Auto: quick requests use \(quickTitle), the rest use \(fullTitle)"
    }

    /// Picks a Haiku and a Sonnet from the models Claude Code offers: those it has the
    /// families' names stand for, which follow new releases, or else the newest of the
    /// others. A model that may be paid for with usage credits is never picked, nor one in
    /// `refused`: one that Claude turned down before. Without a Haiku to use, quick requests
    /// go to the Sonnet as well.
    static func pick(from listed: [ListedModel], avoiding refused: Set<String> = []) -> AutoModels {
        let full = newest("sonnet", in: listed, avoiding: refused) ?? (fallback.full, fallback.fullTitle)
        let quick: (id: String, title: String)
        if let found = newest("haiku", in: listed, avoiding: refused) {
            quick = found
        } else if listed.isEmpty, !refused.contains(where: { familyAndVersion($0)?.family == fallback.quick }) {
            // Not known yet. The family's name may well stand for a Haiku that was turned down.
            quick = (fallback.quick, fallback.quickTitle)
        } else {
            quick = full
        }
        return AutoModels(quick: quick.id, full: full.id, quickTitle: quick.title, fullTitle: full.title)
    }

    /// The models to use once Claude has turned `refused` down too, besides those in `earlier`. Nil if it
    /// was the last Sonnet: the family's name, used without one, stands for a Sonnet turned down already.
    static func pick(from listed: [ListedModel], avoiding earlier: Set<String>, andNow refused: String) -> AutoModels? {
        let all = earlier.union([refused])
        if familyAndVersion(refused)?.family == fallback.full, newest(fallback.full, in: listed, avoiding: all) == nil { return nil }
        return pick(from: listed, avoiding: all)
    }

    private static func newest(_ family: String, in listed: [ListedModel],
                               avoiding refused: Set<String>) -> (id: String, title: String)? {
        var best: (id: String, title: String, rank: [Int])?
        for model in listed {
            // Names that stand for some other model, ones Claude Code doesn't know (typed in, and perhaps made
            // up), larger memories, and anything that may cost extra are left out.
            guard ModelCatalog.isModel(model), ModelCatalog.isKnown(model),
                  !model.value.contains("["), !(model.resolvedModel ?? "").contains("["),
                  !(model.description + " " + model.displayName).lowercased().contains("usage credits") else { continue }
            let id = model.resolvedModel.flatMap { ModelCatalog.isPlausibleModelID($0) ? $0 : nil } ?? model.value
            guard !refused.contains(where: { ModelCatalog.sameModel($0, id, listed: listed) }),
                  let identity = ModelCatalog.identity(of: model), identity.family == family else { continue }
            // Claude Code has the family's own name stand for the newest one to use. Another it lists by its
            // exact name may be a trial, or typed in by the user and not part of their plan.
            let rank = model.value == family ? [Int.max] : identity.version.isEmpty ? [-1] : identity.version
            if let best, !best.rank.lexicographicallyPrecedes(rank) { continue }
            best = (id, ModelCatalog.title(family: family, version: identity.version), rank)
        }
        return best.map { ($0.id, $0.title) }
    }

    /// “claude-haiku-4-5-20251001” gives haiku and 4.5; “Sonnet 5.5”, sonnet and 5.5; “haiku”, haiku and no version.
    static func familyAndVersion(_ name: String) -> (family: String, version: [Int])? {
        var text = name.trimmingCharacters(in: .whitespaces).lowercased()
        if let bracket = text.firstIndex(of: "[") { text = String(text[..<bracket]) }
        if let dot = text.lastIndex(of: "."), text[text.index(after: dot)...].hasPrefix("claude-") {
            text = String(text[text.index(after: dot)...])
        }
        let parts: [String]
        if text.hasPrefix("claude-") {
            parts = text.dropFirst("claude-".count).split(separator: "-").map(String.init)
        } else {
            parts = text.split(whereSeparator: { $0 == " " || $0 == "." }).map(String.init)
        }
        guard let family = parts.first, !family.isEmpty, family.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        // Version numbers follow the family; an eight-digit release date is left out.
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) && $0.count <= 2 }.prefix(2).compactMap { Int($0) }
        return (family, Array(version))
    }
}

/// Models Claude turned down while Auto used them, and when. Auto leaves such a model
/// alone for a week, the plan may have changed by then, or until the user gives it
/// another try: by picking Auto again, or with the button in Settings.
enum AutoRefusals {
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    /// The models to leave alone at `now`, from what is stored: a model's name, and when it was turned down.
    static func current(_ stored: Any?, now: Date) -> Set<String> {
        guard let dates = stored as? [String: Date] else { return [] }
        return Set(dates.filter { abs(now.timeIntervalSince($0.value)) < lifetime }.keys)
    }

    /// What to store once `model` has been turned down at `now`. What has run out is left out.
    static func adding(_ model: String, to stored: Any?, now: Date) -> [String: Date] {
        var dates = (stored as? [String: Date] ?? [:]).filter { abs(now.timeIntervalSince($0.value)) < lifetime }
        dates[model] = now
        return dates
    }
}

extension ModelCatalog {
    /// Picks a model for each request: a quick one for quick requests, a stronger one for the rest.
    static let autoID = "auto"

    /// The exact model a name stands for, as Claude Code lists it: “claude-haiku-5-5” for “haiku”.
    /// The name itself if the list doesn't say.
    static func exactName(_ name: String, listed: [ListedModel]) -> String {
        listed.first { $0.value == name }?.resolvedModel ?? name
    }

    /// The other way round: the family's name, such as “haiku”, if Claude Code lists it as standing for the
    /// model of that exact name. The name itself if not, as for an earlier version.
    static func familyName(for exact: String, listed: [ListedModel]) -> String {
        families.first { family in listed.contains { $0.value == family.id && $0.resolvedModel == exact } }?.id ?? exact
    }

    /// Whether two names stand for the same model: the same name in other letters, or a name
    /// Claude Code lists and the exact model it stands for, such as “haiku” and “claude-haiku-5-5”.
    static func sameModel(_ first: String, _ second: String, listed: [ListedModel]) -> Bool {
        first.lowercased() == second.lowercased()
            || exactName(first, listed: listed).lowercased() == exactName(second, listed: listed).lowercased()
    }

    /// Whether `named`, the model Claude Code says it runs, is the one `asked` for: the same model,
    /// or, for a family's name such as “haiku” that its list doesn't explain, any model of that
    /// family, as the name stands for the one Claude Code has.
    static func fits(_ named: String, asked: String, listed: [ListedModel]) -> Bool {
        if sameModel(named, asked, listed: listed) { return true }
        guard families.contains(where: { $0.id == asked }), exactName(asked, listed: listed) == asked else { return false }
        return AutoModels.familyAndVersion(named)?.family == asked
    }

    /// The choices for the model menu: Auto, then the models themselves.
    static func choices(listed: [ListedModel], auto: AutoModels) -> [ModelOption] {
        [ModelOption(id: autoID, title: "Auto", detail: auto.detail)] + options(listed: listed)
    }

    /// The model to use when the app starts, and whether that has to be stored. Auto
    /// took the place of Sonnet as the default: a Mac where nothing was chosen, or
    /// where Sonnet was (the default before Auto), moves to Auto once. Any other
    /// choice is kept, and so is Sonnet when it is chosen again afterwards.
    static func startingChoice(stored: String?, movedToAuto: Bool) -> String {
        let stored = stored ?? ""
        guard isPlausibleModelID(stored) else { return autoID }
        return !movedToAuto && stored == "sonnet" ? autoID : stored
    }
}

// MARK: - A running Claude Code

/// What a running Claude Code is set to.
struct ClaudeSettings: Equatable {
    var model: String
    var effort: EffortLevel
    /// With Auto: which of its models the conversation uses, once its first request has decided.
    var tier: AutoTier?

    /// The settings for a request. `quick` is nil for a Claude Code started ahead of
    /// any request; `current` is how the running one is set, or nil for a new one.
    ///
    /// Quick requests think less when `thinksLess` is on. With Auto, a conversation's
    /// first request picks its model: the quick one if that request is quick, the
    /// stronger one otherwise. A later request that is not quick moves the
    /// conversation up to the stronger model, and nothing moves it back down.
    static func forRequest(quick: Bool?, chosenModel: String, chosenEffort: EffortLevel, thinksLess: Bool,
                           auto: AutoModels, current: ClaudeSettings?) -> ClaudeSettings {
        let effort = thinksLess && quick == true ? EffortLevel.low : chosenEffort
        guard chosenModel == ModelCatalog.autoID else {
            return ClaudeSettings(model: chosenModel, effort: effort, tier: nil)
        }
        let tier: AutoTier?
        switch (current?.tier, quick) {
        case (.full?, _): tier = .full
        case (let decided, nil): tier = decided
        case (let decided, true?): tier = decided ?? .quick
        case (_, false?): tier = .full
        }
        return ClaudeSettings(model: auto.model(for: tier ?? .full), effort: effort, tier: tier)
    }
}

/// A change to send before a request.
enum ClaudeSettingsChange: Equatable {
    case model(String)
    case effort(EffortLevel)

    var request: JSONValue {
        switch self {
        case .model(let model): return ClaudeStream.modelRequest(model)
        case .effort(let effort): return ClaudeStream.effortRequest(effort)
        }
    }

    /// The change a control request the app sent asks for; nil for any other request.
    init?(request: JSONValue) {
        switch request["subtype"]?.stringValue {
        case "set_model":
            guard let model = request["model"]?.stringValue else { return nil }
            self = .model(model)
        case "apply_flag_settings":
            guard let effort = request["settings"]?["effortLevel"]?.stringValue.flatMap(EffortLevel.init(rawValue:)) else { return nil }
            self = .effort(effort)
        default:
            return nil
        }
    }
}

/// What the app knows of a running Claude Code: how it is set, and how it has answered.
struct ClaudeProcessState: Equatable {
    var settings: ClaudeSettings
    /// Requests sent to it so far.
    var requests = 0
    var refusedModels: Set<String> = []
    var refusesEffort = false
    /// False once it left a control request unanswered: nothing more is asked of it,
    /// until an answer that comes late shows that it does answer, if slowly.
    var answersControls = true
    /// It is asked how it runs after each change (`ClaudeStream.settingsRequest()`), so that
    /// what the app knows follows what it does. False for a Claude Code that cannot say.
    var readsBack = false
    /// It had not started up by the time a request could wait for it no longer. Until it
    /// says something, requests go to it as they are, without waiting again.
    var startUpTimedOut = false
    /// It has searched the web. What it found stays in the conversation, and with it the order to end replies with a
    /// list of sources in Markdown, also those that need no search of their own; see `WebLookup.plainReply`.
    var hasSearchedTheWeb = false
    /// What it said it can do when it started, by its own names for it.
    var capabilities: Set<String> = []
    /// It says how much of the plan is used when asked, and goes on with other things meanwhile.
    var reportsPlanUsage: Bool { capabilities.contains(ClaudeStream.usageCapability) }

    /// What to send so the next request runs with `wanted`. Records the conversation's tier, decided now.
    /// `listed` tells which exact model each name Claude Code lists stands for: one started on “sonnet”,
    /// before the exact names were known, runs the newest Sonnet already.
    mutating func changes(toward wanted: ClaudeSettings, listed: [ListedModel] = []) -> [ClaudeSettingsChange] {
        settings.tier = wanted.tier
        guard answersControls else { return [] }
        var changes: [ClaudeSettingsChange] = []
        if !runs(wanted.model, listed: listed), !refuses(wanted.model, listed: listed) { changes.append(.model(wanted.model)) }
        if wanted.effort != settings.effort, !refusesEffort { changes.append(.effort(wanted.effort)) }
        return changes
    }

    /// Whether the next request runs on `model`.
    func runs(_ model: String, listed: [ListedModel]) -> Bool {
        ModelCatalog.fits(settings.model, asked: model, listed: listed) || ModelCatalog.fits(model, asked: settings.model, listed: listed)
    }

    /// Whether it has turned `model` down before.
    func refuses(_ model: String, listed: [ListedModel]) -> Bool {
        refusedModels.contains { ModelCatalog.sameModel($0, model, listed: listed) }
    }

    /// Takes in the answers to `changes`, in the same order; nil where none came in time.
    /// `listed` tells which exact model each name Claude Code lists stands for.
    mutating func apply(_ changes: [ClaudeSettingsChange], answers: [ControlAnswer?], listed: [ListedModel] = []) {
        for (index, change) in changes.enumerated() {
            guard let answer = index < answers.count ? answers[index] : nil else {
                answersControls = false
                continue
            }
            take(answer, to: change, listed: listed)
        }
    }

    /// Takes in the answer to one change.
    mutating func take(_ answer: ControlAnswer, to change: ClaudeSettingsChange, listed: [ListedModel] = []) {
        switch change {
        case .model(let model):
            // The answer names the model the next request runs on, whatever it says of the
            // switch: one it says failed can have gone through all the same.
            if answer.succeeded {
                settings.model = model
            } else if let named = answer.model, ModelCatalog.fits(named, asked: model, listed: listed) {
                settings.model = model
            } else {
                refusedModels.insert(model)
                if let named = answer.model, !ModelCatalog.fits(named, asked: settings.model, listed: listed) {
                    settings.model = named    // on yet another model
                }
            }
        case .effort(let effort):
            if answer.succeeded { settings.effort = effort } else { refusesEffort = true }
        }
    }

    /// Takes in what it read back after `changes` were made: the model and the level of
    /// thinking the next request runs with. These count, whatever it answered before.
    /// A change of thinking it agreed to but did not make is not asked for again. Returns
    /// what turned out other than expected, for the log.
    mutating func takeReadBack(_ answer: ControlAnswer?, after changes: [ClaudeSettingsChange],
                               listed: [ListedModel] = []) -> [String] {
        guard let answer else {
            answersControls = false
            return []
        }
        guard answer.succeeded else {
            readsBack = false    // it cannot say: the answers to the changes are all there is
            return ["it cannot say how it runs"]
        }
        var surprises: [String] = []
        if let said = answer.effort, said != settings.effort.rawValue {
            if changes.contains(.effort(settings.effort)) {
                refusesEffort = true
                surprises.append("it agreed to think at \(settings.effort.rawValue) but thinks at \(said)")
            } else {
                surprises.append("it thinks at \(said)")
            }
            if let level = EffortLevel(rawValue: said) { settings.effort = level }
        }
        // Only Auto switches models. Claude Code reads back an exact name, also after a family's.
        if settings.tier != nil, let said = answer.model, !ModelCatalog.fits(said, asked: settings.model, listed: listed) {
            surprises.append("it runs \(said)")
            settings.model = said
        }
        return surprises
    }

    /// An answer that came after the app had given up waiting for it, to `request`. Such a
    /// Claude Code does answer, if slowly: what it says is taken in, and the next request
    /// may ask it for changes again.
    mutating func takeLateAnswer(_ answer: ControlAnswer, to request: JSONValue, listed: [ListedModel] = []) {
        answersControls = true
        if let change = ClaudeSettingsChange(request: request) {
            take(answer, to: change, listed: listed)
        } else if request == ClaudeStream.settingsRequest() {
            _ = takeReadBack(answer, after: [], listed: listed)
        }
    }
}

// MARK: - Keeping one ready

enum ClaudeRestartPolicy {
    /// At most this many automatic starts within `window`.
    static let maximumRestarts = 3
    static let window: TimeInterval = 10 * 60

    /// Whether to start Claude Code again by itself after it ended without being
    /// asked to. Not when it never got as far as saying anything (it would most likely
    /// fail again), not when it was signed out, and not over and over.
    static func restartsAfterUnexpectedExit(hadAnswered: Bool, signedOut: Bool, earlierRestarts: [Date], now: Date) -> Bool {
        guard hadAnswered, !signedOut else { return false }
        return earlierRestarts.filter { now.timeIntervalSince($0) < window }.count < maximumRestarts
    }
}

extension ClaudeLaunch {
    /// The first Claude Code known to say how it runs (`ClaudeStream.settingsRequest()`).
    /// An older one is not asked: it might leave the question unanswered, and so keep a
    /// request waiting.
    static let readBackVersion = "2.1.353"

    static func readsBack(version: String?) -> Bool {
        guard let version else { return false }
        return isVersion(version, atLeast: readBackVersion)
    }
}
