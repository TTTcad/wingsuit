import Foundation

// Unit tests for new Claude models: the choices in the menu, Auto, telling of new ones once, and
// looking for the Claude Code they come with.

func runModelsTests() {
    testModelChoices()
    testAutoWithNewModels()
    testFamilyNames()
    testModelNews()
    testClaudeCodeUpdates()
}

/// What Claude Code 2.1.354 answers to `initialize`, on the day Opus 5.6 and Sonnet 5.6 came out,
/// without what Wingsuit doesn't read.
private let answer354 = #"""
{"type":"control_response","response":{"subtype":"success","request_id":"introduction","response":{"commands":[],"models":[
{"value":"default","resolvedModel":"claude-opus-5-6","displayName":"Default (recommended)","description":"Opus 5.6 · For complex work and everyday tasks","supportsEffort":true},
{"value":"opus","resolvedModel":"claude-opus-5-6","displayName":"Opus 5.6","description":"For complex work and everyday tasks","supportsEffort":true},
{"value":"claude-opus-5-5","resolvedModel":"claude-opus-5-5","displayName":"Opus 5.5","description":"For complex work and everyday tasks","supportsFastMode":true},
{"value":"fable","resolvedModel":"claude-fable-5-2","displayName":"Fable 5.2","description":"For your toughest challenges"},
{"value":"sonnet","resolvedModel":"claude-sonnet-5-6","displayName":"Sonnet 5.6","description":"Most efficient for simpler tasks"},
{"value":"claude-sonnet-5-5","resolvedModel":"claude-sonnet-5-5","displayName":"Sonnet 5.5","description":"Most efficient for simpler tasks"},
{"value":"haiku","resolvedModel":"claude-haiku-5-5","displayName":"Haiku 5.5","description":"Fastest for quick answers"},
{"value":"claude-fable-5-1","resolvedModel":"claude-fable-5-1","displayName":"Fable 5.1","description":"For your toughest challenges","overflow":true},
{"value":"claude-haiku-4-5-20251001","resolvedModel":"claude-haiku-4-5-20251001","displayName":"Haiku 4.5","description":"Fastest for quick answers","overflow":true},
{"value":"claude-sonnet-5","resolvedModel":"claude-sonnet-5","displayName":"Sonnet 5","description":"Most efficient for simpler tasks","overflow":true},
{"value":"claude-opus-5","resolvedModel":"claude-opus-5","displayName":"Opus 5","description":"For complex work and everyday tasks","overflow":true},
{"value":"claude-fable-5","resolvedModel":"claude-fable-5","displayName":"Fable 5","description":"For your toughest challenges","overflow":true},
{"value":"claude-opus-4-8","resolvedModel":"claude-opus-4-8","displayName":"Opus 4.8","description":"For complex work and everyday tasks","overflow":true},
{"value":"claude-opus-4-7","resolvedModel":"claude-opus-4-7","displayName":"Opus 4.7","description":"For complex work and everyday tasks","overflow":true},
{"value":"claude-opus-4-6","resolvedModel":"claude-opus-4-6","displayName":"Opus 4.6","description":"For complex work and everyday tasks","overflow":true}
],"account":{}}}}
"""#

private let list354: [ListedModel] = {
    let line = Data(answer354.replacingOccurrences(of: "\n", with: "").utf8)
    guard case .modelsListed(let models)? = ClaudeStream.events(fromLine: line).first else { return [] }
    return models
}()

private func listed(_ value: String, _ resolved: String?, _ name: String, _ description: String = "") -> ListedModel {
    ListedModel(value: value, resolvedModel: resolved, displayName: name, description: description)
}

/// The row Claude Code 2.1.354 adds for a name it doesn't know, when it was started on that: “Sonnet 56” typed in, say.
private func custom(_ id: String) -> ListedModel { listed(id, id, id, "Custom model") }

/// Close to what Claude Code listed the day before: 5.5 was the newest Opus and Sonnet.
private let list353 = [
    listed("default", "claude-opus-5-5", "Default (recommended)", "Opus 5.5 · Best for everyday, complex tasks"),
    listed("opus", "claude-opus-5-5", "Opus 5.5", "Best for everyday, complex tasks"),
    listed("fable", "claude-fable-5-2", "Fable 5.2", "For your toughest challenges"),
    listed("sonnet", "claude-sonnet-5-5", "Sonnet 5.5", "Efficient for routine tasks"),
    listed("haiku", "claude-haiku-5-5", "Haiku 5.5", "Fastest for quick answers"),
    listed("claude-opus-5", "claude-opus-5", "Opus 5", "Older"),
]

// MARK: - The choices

private func testModelChoices() {
    section("Choosing among the models")
    expectEqual(list354.count, 15, "the list is read whole")
    let options = ModelCatalog.options(listed: list354)
    let main = options.filter { !$0.isEarlierVersion }
    let earlier = options.filter(\.isEarlierVersion)
    expectEqual(main.map(\.title), ["Sonnet 5.6", "Opus 5.6", "Haiku 5.5", "Fable 5.2"], "the newest of each family")
    expectEqual(main.map(\.id), ["sonnet", "opus", "haiku", "fable"], "by the family's name, so the choice follows the newest")
    expectEqual(earlier.map(\.title), ["Sonnet 5.5", "Opus 5.5", "Fable 5.1", "Sonnet 5", "Opus 5", "Fable 5", "Opus 4.8", "Opus 4.7",
                                       "Opus 4.6", "Haiku 4.5"], "then the earlier versions, newest first")
    expectEqual(options, main + earlier, "in that order")
    expectEqual(Set(options.map(\.title)).count, options.count, "each model once")
    expectEqual(Set(options.map(\.id)).count, options.count)
    expectEqual(options.count, list354.count - 1, "and none is missing: “default” is another name for one of them")
    expectEqual(options.filter(\.mayCostExtra).map(\.title), ["Fable 5.2", "Fable 5.1", "Fable 5"], "every Fable may cost extra, earlier ones too")
    expectEqual(earlier.first?.detail, "Most efficient for simpler tasks")
    expectEqual(Set(ModelCatalog.options(listed: list354.reversed()).map(\.id)), Set(options.map(\.id)), "however they are listed")
    expectEqual(ModelCatalog.options(listed: list354.reversed()).map(\.title), options.map(\.title))

    // What a choice made before stands for now.
    for (family, title) in [("opus", "Opus 5.6"), ("sonnet", "Sonnet 5.6"), ("haiku", "Haiku 5.5"), ("fable", "Fable 5.2")] {
        expectEqual(ModelCatalog.title(for: family, listed: list354), title, "a family's name follows the newest")
    }
    expectEqual(ModelCatalog.title(for: "opus", listed: list353), "Opus 5.5")
    let choices = ModelCatalog.choices(listed: list354, auto: AutoModels.pick(from: list354))
    expectEqual(choices.first?.title, "Auto")
    let older = ModelCatalog.choice(for: "claude-opus-5-5", in: choices)
    expect(older?.id == "claude-opus-5-5" && older?.title == "Opus 5.5" && older?.isEarlierVersion == true, "an exact older choice stays itself")
    expectEqual(ModelCatalog.startingChoice(stored: "claude-opus-5-5", movedToAuto: true), "claude-opus-5-5")
    expectEqual(ModelCatalog.choice(for: "opus", in: choices)?.title, "Opus 5.6")
    expectEqual(ModelCatalog.choice(for: "auto", in: choices)?.id, "auto")
    // Typed in by its exact name: the model is in the menu once, ticked.
    expectEqual(ModelCatalog.choice(for: "claude-opus-5-6", in: choices)?.id, "opus")
    expectEqual(ModelCatalog.choice(for: "claude-haiku-4-5", in: choices)?.id, "claude-haiku-4-5-20251001")
    expectEqual(ModelCatalog.choice(for: "claude-opus-9", in: choices), nil, "one the list doesn't have gets a line of its own")
    expectEqual(ModelCatalog.choice(for: "claude-opus-5-5", in: ModelCatalog.families), nil, "nothing is known yet: “Opus” may be another one")
    // With a larger memory: the same model, there once.
    for id in ["opus[1m]", "claude-opus-5-6[1m]"] {
        expectEqual(ModelCatalog.choice(for: id, in: choices)?.id, "opus", id)
        expectEqual(ModelCatalog.title(for: id, listed: list354), "Opus 5.6", id)
    }
    expectEqual(ModelCatalog.choice(for: "claude-opus-5-5[1m]", in: choices)?.id, "claude-opus-5-5")
    expectEqual(ModelCatalog.choice(for: "opus[1m]", in: ModelCatalog.families)?.id, "opus", "also before the list is known")
    expectEqual(ModelCatalog.choice(for: "auto[1m]", in: choices), nil, "Auto is no model")
    expectEqual(ModelCatalog.choice(for: "our-gateway[1m]", in: choices), nil)
    expectEqual(ModelCatalog.title(for: "our-gateway[1m]", listed: list354), "our-gateway[1m]")

    // Claude Code also lists what it was started on, whether there is such a model or not.
    expect(list354.allSatisfy(ModelCatalog.isKnown) && !ModelCatalog.isKnown(custom("claude-sonnet-56")) && !ModelCatalog.isKnown(custom("claude-sonnet-56[1m]")))
    expect(ModelCatalog.isKnown(listed("haiku", nil, "haiku")) && ModelCatalog.isKnown(listed("opus[1m]", nil, "opus[1m]")), "a family is known, however it is named")
    let typed = list354 + [custom("claude-sonnet-56")]
    expectEqual(ModelCatalog.options(listed: typed).filter { !$0.isEarlierVersion }.map(\.title), ["Sonnet 5.6", "Opus 5.6", "Haiku 5.5", "Fable 5.2", "Sonnet 56"],
                "in the menu while it is in use")
    expectEqual(ModelCatalog.options(listed: typed).filter(\.isEarlierVersion), earlier)
    expectEqual(ModelCatalog.choice(for: "claude-sonnet-56", in: ModelCatalog.options(listed: typed))?.title, "Sonnet 56")
    expectEqual(ModelCatalog.newestVersions(in: typed), ModelCatalog.newestVersions(in: list354), "but no newest version")

    // A plan where a family is listed with a larger memory only.
    let large = [listed("opus[1m]", "claude-opus-5-6[1m]", "Opus (1M context)", "Opus 5.6 with 1M context"),
                 listed("claude-opus-5-5[1m]", "claude-opus-5-5[1m]", "Opus 5.5 (1M context)")]
    expectEqual(ModelCatalog.options(listed: large).map(\.title), ["Sonnet", "Opus 5.6", "Haiku", "Fable", "Opus 5.5"])
    expectEqual(ModelCatalog.entry(for: "opus", in: large)?.value, "opus[1m]")
    expectEqual(ModelCatalog.entry(for: "sonnet", in: large), nil)
    expectEqual(ModelCatalog.entry(for: "opus", in: large + [listed("opus", "claude-opus-5-6", "Opus 5.6")])?.value, "opus")
    expectEqual(ModelCatalog.entry(for: "opus[1m]", in: large + [listed("opus", "claude-opus-5-6", "Opus 5.6")])?.value, "opus[1m]")
    expectEqual(ModelCatalog.entry(for: "opus[1m]", in: list354)?.value, "opus", "or the one without the larger memory")
    expectEqual(ModelCatalog.entry(for: "claude-opus-4-1", in: list354), nil)
    // A newer version than the family's own name stands for yet is no earlier one. A family new to Wingsuit has its own.
    let ahead = [listed("sonnet", "claude-sonnet-5-6", "Sonnet 5.6"), listed("claude-sonnet-6", "claude-sonnet-6", "Sonnet 6"),
                 listed("claude-saga-1", "claude-saga-1", "Saga 1"), listed("saga", "claude-saga-2", "Saga 2"),
                 listed("claude-sonnet-5-10", "claude-sonnet-5-10", "Sonnet 5.10"), listed("claude-sonnet-5-9", "claude-sonnet-5-9", "Sonnet 5.9")]
    expectEqual(ModelCatalog.options(listed: ahead).filter { !$0.isEarlierVersion }.map(\.title),
                ["Sonnet 5.6", "Opus", "Haiku", "Fable", "Sonnet 6", "Saga 2"])
    expectEqual(ModelCatalog.options(listed: ahead).filter(\.isEarlierVersion).map(\.title), ["Sonnet 5.10", "Sonnet 5.9", "Saga 1"],
                "5.10 comes after 5.9")

    // Which names are Claude's own.
    for (value, resolved) in [("opus", nil), ("opus[1m]", nil), ("claude-saga-1", nil), ("best-one", "us.anthropic.claude-opus-5-6-v1")] {
        expect(ModelCatalog.isClaudes(listed(value, resolved, "x")), value)
    }
    for value in ["gpt-4", "our-gateway", "claude", "claude-3-5-sonnet-20241022"] { expect(!ModelCatalog.isClaudes(listed(value, nil, "Opus 9")), value) }
    expect(ModelCatalog.identity(of: listed("opus", "claude-opus-5-6", "Opus 5.6"))! == ("opus", [5, 6]))
    expect(ModelCatalog.identity(of: listed("haiku", nil, "Haiku 5.5"))! == ("haiku", [5, 5]))
    expect(ModelCatalog.identity(of: listed("haiku", nil, "Haiku"))! == ("haiku", []))
    expect(ModelCatalog.identity(of: listed("1", nil, "2", "3")) == nil)
    expectEqual(ModelCatalog.newestVersions(in: list354), ["opus": [5, 6], "sonnet": [5, 6], "haiku": [5, 5], "fable": [5, 2]])
    expectEqual(ModelCatalog.title(family: "opus", version: [5, 6]), "Opus 5.6")
    expectEqual(ModelCatalog.title(family: "opus", version: []), "Opus")

    // Which names typed in may cost extra.
    let credits = [listed("sonnet", "claude-sonnet-5-5", "Sonnet 5.5"), listed("sonnet[1m]", "claude-sonnet-5-5[1m]", "Sonnet (1M context)", "Requires usage credits"),
                   listed("ballad", "claude-ballad-6", "Ballad 6", "Requires usage credits")]
    for id in ["sonnet[1m]", "claude-sonnet-5-5[1m]", "ballad", "claude-ballad-6", "fable", "claude-fable-9", "Fable[1m]"] {
        expect(ModelCatalog.mayCostExtra(id, listed: credits), id)
    }
    for id in ["sonnet", "claude-sonnet-5-5", "opus[1m]", "claude-opus-9", "our-gateway"] { expect(!ModelCatalog.mayCostExtra(id, listed: credits), id) }
    expect(!ModelCatalog.mayCostExtra("sonnet[1m]", listed: list354) && ModelCatalog.mayCostExtra("claude-fable-5-1", listed: list354))

    // The example in the dialog for another model, always one that can be typed in.
    expect(ModelCatalog.example(listed: list354) == ("Opus 5.6", "claude-opus-5-6"))
    expect(ModelCatalog.example(listed: list353) == ("Opus 5.5", "claude-opus-5-5"))
    expect(ModelCatalog.example(listed: []) == ("Opus 5.6", "claude-opus-5-6"))
    expect(ModelCatalog.example(listed: [listed("opus", nil, "Opus (1M context)")]) == ("Opus 5.6", "claude-opus-5-6"))
}

// MARK: - Auto

private func testAutoWithNewModels() {
    section("Auto with new models")
    let auto = AutoModels.pick(from: list354)
    expectEqual(auto, AutoModels(quick: "claude-haiku-5-5", full: "claude-sonnet-5-6", quickTitle: "Haiku 5.5", fullTitle: "Sonnet 5.6"))
    expectEqual(auto.detail, "Quick requests use Haiku 5.5, the rest use Sonnet 5.6")
    expectEqual(AutoModels.pick(from: list354, avoiding: ["claude-haiku-5-5"]).quick, "claude-haiku-4-5-20251001")
    expectEqual(AutoModels.pick(from: list354, avoiding: ["claude-sonnet-5-6"]).full, "claude-sonnet-5-5", "the one before, while the newest is turned down")
    // Turned down by its family's name, before the list was known: the newest one it stands for, and no other.
    expectEqual(AutoModels.pick(from: list354, avoiding: ["haiku"]).quick, "claude-haiku-4-5-20251001")

    // What was typed in under Other Model… changes nothing, whether there is such a model or not, wherever it is listed.
    for id in ["claude-sonnet-56", "claude-haiku-56", "claude-sonnet-6", "claude-sonnet-56[1m]"] {
        expectEqual(AutoModels.pick(from: list354 + [custom(id)]), auto, id)
        expectEqual(AutoModels.pick(from: [custom(id)] + list354), auto, id)
    }
    expectEqual(AutoModels.pick(from: list354 + [listed("claude-sonnet-6", "claude-sonnet-6", "Sonnet 6", "New")]), auto,
                "nor one Claude Code does know, which the user's plan may not include")
    expectEqual(AutoModels.pick(from: [custom("claude-sonnet-56")]), AutoModels(quick: "sonnet", full: "sonnet", quickTitle: "Sonnet", fullTitle: "Sonnet"),
                "not even with nothing else listed")

    // Once Claude turns one down, Auto goes on with another, as long as there is one.
    func after(_ refused: String..., listed: [ListedModel] = list354) -> String? {
        AutoModels.pick(from: listed, avoiding: Set(refused.dropLast()), andNow: refused.last!)?.summary
    }
    expectEqual(after("claude-haiku-5-5"), "Auto: quick requests use Haiku 4.5, the rest use Sonnet 5.6")
    expectEqual(after("claude-haiku-5-5", "claude-haiku-4-5-20251001"), "Auto: every request uses Sonnet 5.6")
    expectEqual(after("claude-sonnet-5-6"), "Auto: quick requests use Haiku 5.5, the rest use Sonnet 5.5")
    expectEqual(after("claude-haiku-5-5", "claude-sonnet-5-6"), "Auto: quick requests use Haiku 4.5, the rest use Sonnet 5.5")
    expectEqual(after("claude-sonnet-5-6", "claude-sonnet-5-5"), "Auto: quick requests use Haiku 5.5, the rest use Sonnet 5")
    expectEqual(after("claude-sonnet-5-6", "claude-sonnet-5-5", "claude-sonnet-5"), nil, "the last one: “sonnet” would only be the first again")
    expectEqual(after("claude-opus-5-6"), auto.summary, "not one of Auto's")
    // Before the models are known, only the families' names are.
    expectEqual(after("haiku", listed: []), "Auto: every request uses Sonnet")
    expectEqual(after("sonnet", listed: []), nil)
    expectEqual(after("claude-sonnet-5-6", listed: list354.filter { $0.value == "opus" || $0.value == "sonnet" }), nil, "the only one")

    // The name a Claude Code is started on: the family's, so one just updated takes the newest it has.
    expectEqual(ModelCatalog.familyName(for: auto.full, listed: list354), "sonnet")
    expectEqual(ModelCatalog.familyName(for: auto.quick, listed: list354), "haiku")
    expectEqual(ModelCatalog.familyName(for: "claude-sonnet-5-5", listed: list354), "claude-sonnet-5-5", "not for an earlier version, used while the newest is turned down")
    expectEqual(ModelCatalog.familyName(for: "claude-sonnet-5-6", listed: []), "claude-sonnet-5-6")
    expectEqual(ModelCatalog.familyName(for: "sonnet", listed: []), "sonnet")
    expectEqual(ModelCatalog.familyName(for: "sonnet", listed: list354), "sonnet")
}

// MARK: - The families' names

private func testFamilyNames() {
    section("Auto before the models are known")
    let auto = AutoModels.fallback
    expectEqual(auto, AutoModels(quick: "haiku", full: "sonnet", quickTitle: "Haiku", fullTitle: "Sonnet"), "names that never go out of date")
    expectEqual(auto.detail, "Quick requests use Haiku, the rest use Sonnet")
    expectEqual(auto.summary, "Auto: quick requests use Haiku, the rest use Sonnet")
    expectEqual(ModelCatalog.title(for: auto.quick), "Haiku", "not “haiku”")
    for refused in ["haiku", "claude-haiku-5-5"] {
        expectEqual(AutoModels.pick(from: [], avoiding: [refused]).quick, "sonnet", "the family's name may stand for the one turned down")
    }
    expectEqual(AutoModels.pick(from: [], avoiding: ["claude-sonnet-5-5"]), auto)

    // A family's name, and the model Claude Code says it runs.
    expect(ModelCatalog.fits("claude-haiku-5-5", asked: "haiku", listed: []))
    expect(ModelCatalog.fits("claude-haiku-5-5", asked: "haiku", listed: [listed("haiku", nil, "Haiku")]))
    expect(ModelCatalog.fits("claude-haiku-5-5", asked: "haiku", listed: list354))
    expect(!ModelCatalog.fits("claude-haiku-4-5", asked: "haiku", listed: list354), "the list says it stands for another one")
    expect(!ModelCatalog.fits("claude-sonnet-5-6", asked: "haiku", listed: []))
    expect(!ModelCatalog.fits("haiku", asked: "claude-haiku-5-5", listed: []), "an exact name stands for itself only")
    expect(!ModelCatalog.fits("something", asked: "haiku", listed: []))
    expectEqual(ModelCatalog.exactName("sonnet", listed: list354), "claude-sonnet-5-6")
    expectEqual(ModelCatalog.exactName("claude-sonnet-5-6", listed: list354), "claude-sonnet-5-6")
    expectEqual(ModelCatalog.exactName("sonnet", listed: []), "sonnet")

    func settings(_ quick: Bool, _ auto: AutoModels, _ current: ClaudeSettings) -> ClaudeSettings {
        ClaudeSettings.forRequest(quick: quick, chosenModel: "auto", chosenEffort: .medium, thinksLess: false, auto: auto, current: current)
    }
    func agreed(_ model: String) -> ControlAnswer { ControlAnswer(requestID: "a", succeeded: true, error: nil, model: model) }
    let known = AutoModels.pick(from: list354)

    // Started on “sonnet” before its list was known, which then came: it runs that Sonnet already.
    var process = ClaudeProcessState(settings: ClaudeSettings(model: "sonnet", effort: .medium, tier: nil), readsBack: true)
    expectEqual(process.changes(toward: settings(false, known, process.settings), listed: list354), [], "nothing to switch")
    process.settings.tier = nil
    expectEqual(process.changes(toward: settings(true, known, process.settings), listed: list354), [.model("claude-haiku-5-5")])
    // Started on the last list's Sonnet, while this one has a newer: the next request moves to it.
    var updated = ClaudeProcessState(settings: ClaudeSettings(model: "claude-sonnet-5-5", effort: .medium, tier: nil))
    expectEqual(updated.changes(toward: settings(false, known, updated.settings), listed: list354), [.model("claude-sonnet-5-6")])
    expect(updated.runs("claude-sonnet-5-5", listed: list354) && !updated.runs("claude-sonnet-5-6", listed: list354))

    // Without a list at all, everything goes by the families' names, and is asked for once.
    var unlisted = ClaudeProcessState(settings: ClaudeSettings(model: "sonnet", effort: .medium, tier: nil), readsBack: true)
    var changes = unlisted.changes(toward: settings(true, auto, unlisted.settings))
    expectEqual(changes, [.model("haiku")])
    unlisted.apply(changes, answers: [agreed("claude-haiku-5-5")])
    let said = unlisted.takeReadBack(ControlAnswer(requestID: "b", succeeded: true, error: nil, model: "claude-haiku-5-5", effort: "medium"), after: changes)
    expect(said.isEmpty && unlisted.settings.model == "haiku", "what it reads back is no surprise: \(said)")
    expectEqual(unlisted.changes(toward: settings(true, auto, unlisted.settings)), [])
    changes = unlisted.changes(toward: settings(false, auto, unlisted.settings))
    expectEqual(changes, [.model("sonnet")])
    unlisted.apply(changes, answers: [ControlAnswer(requestID: "c", succeeded: false, error: "set_model failed", model: "claude-sonnet-5-6")])
    expect(unlisted.settings.model == "sonnet" && unlisted.refusedModels.isEmpty, "an error that names a Sonnet: it switched")
    unlisted.apply([.model("haiku")], answers: [ControlAnswer(requestID: "d", succeeded: false, error: "No", model: "claude-sonnet-5-6")])
    expect(unlisted.settings.model == "sonnet" && unlisted.refusedModels == ["haiku"], "one that names the model it ran before: it stayed")
    expect(unlisted.refuses("claude-haiku-5-5", listed: list354) && !unlisted.refuses("claude-haiku-4-5-20251001", listed: list354),
           "nor is it asked for that one by its exact name")
}

// MARK: - Telling of new models

private func testModelNews() {
    section("Telling of new models once")
    let auto = AutoModels.pick(from: list354)
    func text(_ news: ModelNews, chosen: String, listed: [ListedModel] = list354) -> String {
        ModelNews.text(news.titles(listed: listed), chosen: chosen, auto: AutoModels.pick(from: listed), listed: listed)
    }

    // The very first list is no news.
    var fresh = ModelNews()
    expectEqual(fresh.note(list354, before: []), [])
    expect(!fresh.hasNews && fresh.seen == ["opus": [5, 6], "sonnet": [5, 6], "haiku": [5, 5], "fable": [5, 2]], "\(fresh)")
    expectEqual(fresh.titles(listed: list354), [])
    // Nor is the same list, or an older one, or the same again after that.
    expectEqual(fresh.note(list354, before: list354), [])
    expectEqual(fresh.note(list353, before: list354), [])
    expectEqual(fresh.note(list354, before: list353), [], "never twice for the same model")
    expect(!fresh.hasNews)

    // The first time with this Wingsuit, the list the last one kept is what was there.
    var news = ModelNews()
    expectEqual(news.note(list354, before: list353), ["Opus 5.6", "Sonnet 5.6"])
    expect(news.hasNews)
    expectEqual(news.titles(listed: list354), ["Opus 5.6", "Sonnet 5.6"], "in Claude Code's order")
    expectEqual(news.titles(listed: list353), [], "not while they are gone again")
    expect(news.hasNews, "but they are told of should they come back")
    expectEqual(text(news, chosen: "opus"), "Claude Opus 5.6 and Sonnet 5.6 are here. Wingsuit now uses Opus 5.6.")
    expectEqual(text(news, chosen: "auto"), "Claude Opus 5.6 and Sonnet 5.6 are here. Auto now uses Sonnet 5.6.")
    expectEqual(text(news, chosen: "claude-opus-5-5"), "Claude Opus 5.6 and Sonnet 5.6 are here. Pick them in Settings › Claude.")
    expectEqual(text(news, chosen: "haiku"), "Claude Opus 5.6 and Sonnet 5.6 are here. Pick them in Settings › Claude.")
    expectEqual(text(news, chosen: "claude-opus-5-6"), "Claude Opus 5.6 and Sonnet 5.6 are here. You’re already using Opus 5.6.")

    // Kept until told, through a restart.
    let kept = (try? JSONEncoder().encode(news)).flatMap { try? JSONDecoder().decode(ModelNews.self, from: $0) }
    expectEqual(kept, news)
    expectEqual(news.note(list354, before: list354), [], "no more news, though still to tell")
    expect(news.hasNews)
    news.told()
    expect(!news.hasNews && news.titles(listed: list354).isEmpty)
    expectEqual(news.note(list354, before: list353), [])

    // One more, before the user has heard of the last.
    let later = list354 + [listed("claude-opus-5-7", "claude-opus-5-7", "Opus 5.7"), listed("claude-saga-1", "claude-saga-1", "Saga 1")]
    var both = ModelNews()
    _ = both.note(list354, before: list353)
    expectEqual(both.note(later, before: list354), ["Opus 5.7", "Saga 1"], "a family new to Wingsuit is news too")
    expectEqual(both.titles(listed: later), ["Sonnet 5.6", "Opus 5.7", "Saga 1"], "only the newest of each")
    expectEqual(text(both, chosen: "auto", listed: later), "Claude Sonnet 5.6, Opus 5.7 and Saga 1 are here. Auto now uses Sonnet 5.6.")
    expectEqual(text(both, chosen: "opus", listed: later), "Claude Sonnet 5.6, Opus 5.7 and Saga 1 are here. Pick them in Settings › Claude.",
                "“opus” still stands for 5.6")

    // Just one.
    var one = ModelNews()
    let newHaiku = list353.filter { $0.value != "haiku" } + [listed("haiku", "claude-haiku-6", "Haiku 6")]
    expectEqual(one.note(newHaiku, before: list353), ["Haiku 6"])
    expectEqual(text(one, chosen: "auto", listed: newHaiku), "Claude Haiku 6 is here. Auto now uses Haiku 6.")
    expectEqual(text(one, chosen: "opus", listed: newHaiku), "Claude Haiku 6 is here. Pick it in Settings › Claude.")
    expectEqual(ModelNews.text(["Haiku 6", "Sonnet 6"], chosen: "auto", auto: AutoModels(quick: "h", full: "s", quickTitle: "Haiku 6", fullTitle: "Sonnet 6"),
                               listed: []), "Claude Haiku 6 and Sonnet 6 are here. Auto now uses Haiku 6 and Sonnet 6.")

    // A name typed in, which Claude Code lists as long as it is used. A model that doesn't exist is no news, and
    // doesn't keep the real ones from being told of.
    for (first, before) in [([ListedModel](), []), (list354, list354 + [custom("claude-sonnet-56")])] {
        var typed = ModelNews()
        _ = typed.note(list354, before: first)
        expectEqual(typed.note(list354 + [custom("claude-sonnet-56"), custom("claude-nope-1")], before: before), [])
        expect(!typed.hasNews && typed.seen == ["opus": [5, 6], "sonnet": [5, 6], "haiku": [5, 5], "fable": [5, 2]], "\(typed)")
        let next = list354.map { $0.value == "sonnet" ? listed("sonnet", "claude-sonnet-6", "Sonnet 6") : $0 }
        expectEqual(typed.note(next, before: list354), ["Sonnet 6"])
    }
    var kept111 = ModelNews()
    expectEqual(kept111.note(list354, before: list353 + [custom("claude-sonnet-56")]), ["Opus 5.6", "Sonnet 5.6"], "nor one in the list the last Wingsuit kept")
    // Typed in early, one that does exist is news once Claude Code knows it.
    var early = ModelNews()
    _ = early.note(list354, before: [])
    expectEqual(early.note(list354 + [custom("claude-opus-5-7")], before: list354), [])
    let known = list354.map { $0.value == "opus" ? listed("opus", "claude-opus-5-7", "Opus 5.7") : $0 }
    expectEqual(early.note(known, before: list354 + [custom("claude-opus-5-7")]), ["Opus 5.7"])
    expectEqual(text(early, chosen: "claude-opus-5-7", listed: known), "Claude Opus 5.7 is here. You’re already using Opus 5.7.")
    expectEqual(text(early, chosen: "opus[1m]", listed: known), "Claude Opus 5.7 is here. Wingsuit now uses Opus 5.7.")

    // Claude Code leaves out what the plan doesn't include: a Fable listed for the first time is no new model.
    var plan = ModelNews()
    _ = plan.note(list353.filter { $0.value != "fable" }, before: [])
    expectEqual(plan.note(list354, before: list353), ["Opus 5.6", "Sonnet 5.6"], "the others are")
    expect(plan.seen["fable"] == [5, 2] && !plan.titles(listed: list354).contains("Fable 5.2"))
    let fable6 = list354.map { $0.value == "fable" ? listed("fable", "claude-fable-6", "Fable 6") : $0 }
    expectEqual(plan.note(fable6, before: list354), ["Fable 6"], "but the next one is")
    let saga = list354 + [listed("saga", "claude-saga-1", "Saga 1")]
    expectEqual(plan.note(saga, before: list354), ["Saga 1"], "and so is a family Wingsuit doesn't know")

    // What isn't a new Claude model.
    var other = ModelNews()
    _ = other.note(list354, before: [])
    let odd = [listed("default", "claude-opus-9", "Default"), listed("opusplan", nil, "Opus 9"), listed("our-gateway", nil, "Opus 9"),
               listed("gpt-9", "gpt-9", "Ballad 9"), listed("sonnet", nil, "Sonnet"), listed("claude-opus-5-5-20260901", nil, "Opus 5.5")]
    expectEqual(other.note(list354 + odd, before: list354), [], "names for others, a company's own, unknown versions and older ones")
    expect(!other.hasNews)
    expectEqual(other.note(odd, before: list354), [], "nor are models that are gone")
    expectEqual(auto.fullTitle, "Sonnet 5.6")
}

// MARK: - Claude Code's updates

private func testClaudeCodeUpdates() {
    section("Claude Code's updates")
    let home = "/Home/x"
    func install(_ path: String, _ file: String? = nil) -> ClaudeCodeInstall { ClaudeCodeInstall.of(path: path, file: file ?? path, home: home) }
    expectEqual(install("/Home/x/.local/bin/claude", "/Home/x/.local/share/claude/versions/2.1.354"), .updatesItself)
    expectEqual(install("/opt/homebrew/bin/claude", "/opt/homebrew/Caskroom/claude-code/2.1.354/claude"), .homebrew)
    expectEqual(install("/usr/local/bin/claude", "/usr/local/Cellar/claude-code/2.1.354/bin/claude"), .homebrew)
    expectEqual(install("/opt/homebrew/bin/claude", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"), .npm,
                "npm that came with Homebrew")
    expectEqual(install("/Home/x/.npm-global/bin/claude", "/Home/x/.npm-global/lib/node_modules/@anthropic-ai/claude-code/cli.js"), .npm)
    expectEqual(install("/Home/x/.bun/bin/claude", "/Home/x/.bun/install/global/node_modules/@anthropic-ai/claude-code/cli.js"), .other)
    expectEqual(install("/Home/x/.volta/bin/claude", "/Home/x/.volta/bin/volta-shim"), .other)
    expectEqual(install("/Home/y/.local/bin/claude"), .other, "somebody else's")
    // What the program is counts, not only where it was found: npm, Bun or Homebrew may put theirs in ~/.local too.
    expectEqual(install("/Home/x/.local/bin/claude", "/Home/x/.local/lib/node_modules/@anthropic-ai/claude-code/cli.js"), .npm)
    expectEqual(install("/Home/x/.local/bin/claude", "/Home/x/.bun/install/global/node_modules/@anthropic-ai/claude-code/cli.js"), .other)
    expectEqual(install("/Home/x/.local/bin/claude", "/opt/homebrew/Caskroom/claude-code/2.1.354/claude"), .homebrew)
    expectEqual(install("/usr/local/bin/claude", "/Home/x/.local/share/claude/versions/2.1.354"), .updatesItself, "Anthropic's own, linked from elsewhere")
    expectEqual(install("/usr/local/bin/claude", "/Home/y/.local/share/claude/versions/2.1.354"), .other)
    expectEqual(install("/Home/x/.local/bin/claude", "/Home/x/.local/share/claude/versions/bundles/2.1.354@b8afcb/claude.app/Contents/MacOS/claude"), .updatesItself)

    // Every four hours, but not in the first two minutes.
    let opened = Date(timeIntervalSinceReferenceDate: 820_000_000)
    func due(_ minutes: Double, next: Double? = nil, asked: Bool = false) -> Bool {
        ClaudeCodeUpdates.isDue(now: opened.addingTimeInterval(minutes * 60), openedAt: opened,
                                next: next.map { opened.addingTimeInterval($0 * 60) }, asked: asked)
    }
    expect(!due(0) && !due(1.9) && due(2) && due(500), "the first time ever")
    expect(!due(1, next: -60) && due(2, next: -60), "due while Wingsuit was closed")
    expect(!due(2, next: 30) && !due(29.9, next: 30) && due(30, next: 30) && due(300, next: 30), "not before it is due")
    expect(due(0, next: 200, asked: true) && due(3, next: 200, asked: true), "asked for: whenever the last one was")
    expect(due(3, next: 60 * 24 * 30) && !due(3, next: 3 + 239), "the Mac's clock was set back a month")
    expect(!due(3, next: 3 + 24 * 60) && due(3, next: 3 + 24 * 60 + 1), "a day is the longest it ever waits")
    expect(due(-60 * 24), "or it was set back since Wingsuit opened")
    expectEqual(ClaudeCodeUpdates.interval, 4 * 60 * 60)

    // One that doesn't work is tried again sooner, but not over and over.
    let hour: TimeInterval = 60 * 60
    func waits(_ seconds: TimeInterval...) -> [Double] {
        var last: TimeInterval?
        return seconds.map { took in
            let wait = ClaudeCodeUpdates.wait(afterFailing: took, last: last)
            last = wait
            return wait / hour
        }
    }
    expectEqual(waits(2, 2, 2, 2, 2, 2), [0.5, 1, 2, 4, 4, 4], "without a connection: up to as often as ever")
    expectEqual(waits(95, 95), [0.5, 1], "or with one that doesn't answer, which Claude Code gives up on after a minute and a half")
    // Claude Code stops a download after ten minutes, and the next one starts from the beginning.
    expectEqual(waits(600, 600, 600, 600, 600), [4, 8, 16, 24, 24], "a download that can't get there: less and less often")
    expectEqual(waits(ClaudeCodeUpdates.timeLimit), [4])
    expectEqual(waits(2, 2, 600, 600, 2, 600), [0.5, 1, 4, 8, 4, 8], "now one, now the other")
    func looks(took: TimeInterval) -> Int {
        var looks = 0, at: TimeInterval = 0, last: TimeInterval?
        while at < 7 * 24 * hour {
            looks += 1
            let wait = ClaudeCodeUpdates.wait(afterFailing: took, last: last)
            (at, last) = (at + took + wait, wait)
        }
        return looks
    }
    expect(looks(took: 600) <= 10, "about once a day, \(looks(took: 600)) in a week, not 36 a day")
    expect(ClaudeCodeUpdates.timeLimit > 3 * 600, "Claude Code ends a look by itself, also when it tries a download three times")

    // The line in Settings.
    func line(_ install: ClaudeCodeInstall, version: String? = "2.1.354", looking: Bool = false) -> String {
        ClaudeCodeUpdates.settingsLine(version: version, install: install, isLooking: looking)
    }
    expectEqual(line(.updatesItself), "Claude Code 2.1.354 updates by itself, which brings new Claude models.")
    expectEqual(line(.homebrew), "Claude Code 2.1.354: for new Claude models, update it with Homebrew.")
    expectEqual(line(.npm), "Claude Code 2.1.354: for new Claude models, update it with npm.")
    expectEqual(line(.other), "Claude Code 2.1.354: for new Claude models, keep it up to date.")
    expectEqual(line(.updatesItself, version: nil), "Claude Code updates by itself, which brings new Claude models.")
    expectEqual(line(.updatesItself, looking: true), "Checking Claude Code 2.1.354 for updates…")
    expectEqual(line(.updatesItself, version: nil, looking: true), "Checking Claude Code for updates…")
    // The window has room for about 75 letters on a line. A second line, there only between looks, would make it jump.
    for install in [ClaudeCodeInstall.updatesItself, .homebrew, .npm, .other] {
        for looking in [false, true] { expect(line(install, version: "2.1.1354", looking: looking).count <= 72, line(install, looking: looking)) }
    }
}
