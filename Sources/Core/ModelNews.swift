import Foundation

/// Newer Claude models, told of once: which of those Claude Code lists are newer than any seen
/// before, which of them the user hasn't been told about yet, and the words for it. Kept in the
/// settings, so that no model is ever told of twice.
struct ModelNews: Codable, Equatable {
    /// The newest version of each family seen so far, such as “opus” and [5, 6]. It only ever goes up.
    private(set) var seen: [String: [Int]] = [:]
    /// Those the user is still to be told about, the same way.
    private(set) var untold: [String: [Int]] = [:]
    var hasNews: Bool { !untold.isEmpty }

    /// Takes in what Claude Code lists now. A family in a newer version than any seen before is news,
    /// and so is a family new to Wingsuit; an older version, or a model that is gone, is not. Nor is one
    /// of the families Wingsuit has always offered when it is first listed: Claude Code leaves out what
    /// the user's plan doesn't include, so it is their plan that is new, and the model may be an old one.
    /// The very first list is no news either: it is simply what there is. `before`: the list kept until
    /// now, which counts as seen. Returns the news, such as “Opus 5.6” and “Sonnet 5.6”.
    mutating func note(_ listed: [ListedModel], before: [ListedModel]) -> [String] {
        // Nothing is kept yet by a Wingsuit that didn't tell of new models: then the list it kept says what was there.
        if seen.isEmpty {
            for model in Self.offered(in: before) { seen[model.family] = model.version }
        }
        let isFirstList = seen.isEmpty
        var news: [String] = []
        for (family, version) in Self.offered(in: listed) {
            let known = seen[family]
            if let known, !known.lexicographicallyPrecedes(version) { continue }
            seen[family] = version
            let isNew = known != nil || !ModelCatalog.families.contains { $0.id == family }
            guard isNew, !isFirstList else { continue }
            untold[family] = version
            news.append(ModelCatalog.title(family: family, version: version))
        }
        return news
    }

    /// The user has been told.
    mutating func told() {
        untold = [:]
    }

    /// The new models the user is still to be told about, as far as Claude Code offers them now, in its order.
    func titles(listed: [ListedModel]) -> [String] {
        guard !untold.isEmpty else { return [] }
        return Self.offered(in: listed).filter { untold[$0.family] == $0.version }
            .map { ModelCatalog.title(family: $0.family, version: $0.version) }
    }

    /// What the user is told about the models named: that they are here, and whether Wingsuit uses one
    /// of them now, by the model chosen (`chosen`), or else where to pick one. For example “Claude Opus
    /// 5.6 and Sonnet 5.6 are here. Wingsuit now uses Opus 5.6.”
    static func text(_ new: [String], chosen: String, auto: AutoModels, listed: [ListedModel]) -> String {
        let here = "Claude \(joined(new)) \(new.count == 1 ? "is" : "are") here."
        let usesAuto = chosen == ModelCatalog.autoID
        let inUse = usesAuto ? [auto.quickTitle, auto.fullTitle] : [ModelCatalog.title(for: chosen, listed: listed)]
        let used = new.filter(inUse.contains)
        if used.isEmpty { return "\(here) Pick \(new.count == 1 ? "it" : "them") in Settings › Claude." }
        // An exact name, typed in before Claude Code listed the model, brought it here earlier.
        if !usesAuto, ModelCatalog.displayName(forResolved: chosen) != chosen { return "\(here) You’re already using \(joined(used))." }
        return "\(here) \(usesAuto ? "Auto" : "Wingsuit") now uses \(joined(used))."
    }

    /// “A”, “A and B”, or “A, B and C”.
    static func joined(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The newest version of each family of Claude's that Claude Code lists, in its order. Left out are
    /// models whose version isn't known, any that a company's setup adds under a name of its own, and
    /// what Claude Code lists only because it was started on it: “Sonnet 56”, say, typed in by mistake.
    /// Taken for news, that would also keep a real Sonnet 6 from ever being told of.
    private static func offered(in listed: [ListedModel]) -> [(family: String, version: [Int])] {
        let models = listed.filter { ModelCatalog.isModel($0) && ModelCatalog.isKnown($0) && ModelCatalog.isClaudes($0) }
        let newest = ModelCatalog.newestVersions(in: models)
        var offered: [(family: String, version: [Int])] = []
        for model in models {
            guard let identity = ModelCatalog.identity(of: model), newest[identity.family] == identity.version,
                  !offered.contains(where: { $0.family == identity.family }) else { continue }
            offered.append(identity)
        }
        return offered
    }
}
