import Foundation

/// A Claude model the user can pick. `id` is what is passed to `claude --model`.
struct ModelOption: Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    /// Using it may be charged to paid usage credits instead of the user's plan.
    var mayCostExtra = false
    /// An older version of a model that is offered in a newer one too. The menus show these apart.
    var isEarlierVersion = false
}

enum ModelCatalog {
    /// The names Claude Code always understands. It resolves each to the newest
    /// model of that family, so the choices follow new releases as Claude Code
    /// updates itself.
    static let families: [ModelOption] = [
        ModelOption(id: "sonnet", title: "Sonnet", detail: "Quick and capable"),
        ModelOption(id: "opus", title: "Opus", detail: "Best for long, tricky tasks"),
        ModelOption(id: "haiku", title: "Haiku", detail: "Lightest and quickest"),
        // Whether Fable is part of a plan or paid for separately depends on the
        // plan, and run this way Claude Code charges for it without asking.
        ModelOption(id: "fable", title: "Fable", detail: "Most capable, slowest", mayCostExtra: true),
    ]

    /// What a new install starts on. Before Auto, it was Sonnet.
    static let defaultID = autoID

    /// Names in Claude Code's own list that are not models of their own, or that mean something else here.
    private static let leftOut: Set<String> = ["default", "best", "opusplan", autoID]

    /// The choices for the model menu. `listed` is what the user's Claude Code
    /// says it offers: it supplies the version of each family, and adds any
    /// model that is newer than this app. Each model is there once: the newest
    /// of each family first, then the earlier versions, newest first.
    static func options(listed: [ListedModel]) -> [ModelOption] {
        var options = families.map { family -> ModelOption in
            guard let match = entry(for: family.id, in: listed) else { return family }
            var option = family
            option.title = title(of: match)
            option.mayCostExtra = family.mayCostExtra || mentionsCredits(match)
            return option
        }
        let newest = newestVersions(in: listed)
        var earlier: [(option: ModelOption, family: Int, version: [Int])] = []
        for model in listed {
            guard isModel(model), !families.contains(where: { $0.id == withoutSuffix(model.value) }) else { continue }
            let title = title(of: model)
            guard !(options + earlier.map(\.option)).contains(where: { $0.id == model.value || $0.title == title }) else { continue }
            let identity = identity(of: model)
            let family = families.firstIndex { $0.id == identity?.family }
            var option = ModelOption(id: model.value, title: title, detail: summary(of: model),
                                     mayCostExtra: mentionsCredits(model) || family.map { families[$0].mayCostExtra } ?? false)
            if let identity, !identity.version.isEmpty, let newest = newest[identity.family],
               identity.version.lexicographicallyPrecedes(newest) {
                option.isEarlierVersion = true
                earlier.append((option, family ?? families.count, identity.version))
            } else {
                options.append(option)
            }
        }
        // Of the same version, in the order of the families, or else as listed.
        let sorted = earlier.enumerated().sorted { first, second in
            if first.element.version != second.element.version {
                return second.element.version.lexicographicallyPrecedes(first.element.version)
            }
            return (first.element.family, first.offset) < (second.element.family, second.offset)
        }
        return options + sorted.map(\.element.option)
    }

    /// The choice that stands for the model in use: its own; or, for an exact name such as
    /// “claude-opus-5-6” that was typed in, the one that goes by the same title; or, for a larger
    /// memory, such as “opus[1m]”, the one without it. Nil if there is none.
    static func choice(for id: String, in choices: [ModelOption]) -> ModelOption? {
        let title = displayName(forResolved: id)
        let models = choices.filter { $0.id != autoID }
        return choices.first { $0.id == id } ?? models.first { $0.title == title } ?? models.first { $0.id == withoutSuffix(id) }
    }

    /// Whether an entry of Claude Code's list is a model of its own, rather than a name for another one.
    static func isModel(_ model: ListedModel) -> Bool {
        isPlausibleModelID(model.value) && !leftOut.contains(withoutSuffix(model.value))
    }

    /// Whether Claude Code knows the model, and so has a name for it, such as “Opus 5.6”. It also lists a
    /// model it was started on without knowing it, by the very name it was given: one typed in before
    /// Claude Code has it, or one that doesn't exist. That says nothing about which models there are.
    static func isKnown(_ model: ListedModel) -> Bool {
        model.displayName != model.value || families.contains { $0.id == withoutSuffix(model.value) }
    }

    /// Whether it goes by a name of Claude's own: one of the families, or an exact one such as “claude-opus-5-6”.
    static func isClaudes(_ model: ListedModel) -> Bool {
        let name = withoutSuffix(model.value)
        return families.contains { $0.id == name }
            || [name, model.resolvedModel ?? ""].contains { displayName(forResolved: $0) != $0 }
    }

    /// What Claude Code lists for a name, such as a family's, “opus”: the entry of that name, or
    /// else the one for the same model with a larger memory, “opus[1m]”, or without it.
    static func entry(for name: String, in listed: [ListedModel]) -> ListedModel? {
        listed.first { $0.value == name } ?? listed.first { withoutSuffix($0.value) == withoutSuffix(name) }
    }

    /// Which family and version a listed model is, such as opus and [5, 6]: from its exact name if
    /// there is one, else from the names shown. The version is empty if it isn't known.
    static func identity(of model: ListedModel) -> (family: String, version: [Int])? {
        let exact = model.resolvedModel.flatMap { isPlausibleModelID($0) ? $0 : nil }
        let names: [String] = [exact, model.value, model.displayName,
                               model.description.components(separatedBy: "·").first].compactMap { $0 }
        let parsed = names.compactMap(AutoModels.familyAndVersion)
        guard let family = parsed.first?.family else { return nil }
        return (family, parsed.first { $0.family == family && !$0.version.isEmpty }?.version ?? [])
    }

    /// The newest version of each family among the models listed, by family. Left out are those whose
    /// version isn't known, and those Claude Code itself doesn't know.
    static func newestVersions(in listed: [ListedModel]) -> [String: [Int]] {
        var newest: [String: [Int]] = [:]
        for model in listed where isModel(model) && isKnown(model) {
            guard let (family, version) = identity(of: model), !version.isEmpty else { continue }
            if let known = newest[family], !known.lexicographicallyPrecedes(version) { continue }
            newest[family] = version
        }
        return newest
    }

    /// A family and version for the user, such as “Opus 5.6”.
    static func title(family: String, version: [Int]) -> String {
        let name = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? name : "\(name) \(version.map(String.init).joined(separator: "."))"
    }

    /// A model's name for the user, e.g. "Sonnet 5.6", or just "Sonnet" while the version is unknown.
    static func title(for id: String, listed: [ListedModel] = []) -> String {
        if id == autoID { return "Auto" }
        return choice(for: id, in: options(listed: listed))?.title ?? displayName(forResolved: id)
    }

    /// A model to give as an example where a name can be typed in: the newest Opus, as its title and its exact name.
    static func example(listed: [ListedModel]) -> (title: String, id: String) {
        let title = title(for: "opus", listed: listed)
        let id = normalizedID(title)
        return id.hasPrefix("claude-") ? (title, id) : ("Opus 5.6", "claude-opus-5-6")
    }

    /// "opus[1m]" gives "opus": the suffix asks for a larger memory, not for another model.
    private static func withoutSuffix(_ value: String) -> String {
        value.firstIndex(of: "[").map { String(value[..<$0]) } ?? value
    }

    private static func title(of model: ListedModel) -> String {
        if let resolved = model.resolvedModel {
            let name = displayName(forResolved: resolved)
            if name != resolved { return name }
        }
        return model.displayName
    }

    /// Claude Code describes a model in a few words, such as “Most efficient for simpler tasks”, or like
    /// "Sonnet 5.5 · Efficient for routine tasks · $2/$10 per Mtok". The part in the middle says what it is good for.
    private static func summary(of model: ListedModel) -> String {
        let parts = model.description.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        let useful = parts.first { part in
            !part.isEmpty && !part.contains("$") && !part.hasPrefix(title(of: model)) && !part.hasPrefix(model.displayName)
        }
        return useful ?? "New from Claude"
    }

    private static func mentionsCredits(_ model: ListedModel) -> Bool {
        (model.description + " " + model.displayName).lowercased().contains("usage credits")
    }

    /// Whether a model whose name was typed in may be charged to paid usage credits, as far as that name or
    /// Claude Code's list says: “sonnet[1m]” may be where “sonnet” is not.
    static func mayCostExtra(_ id: String, listed: [ListedModel]) -> Bool {
        if let option = options(listed: listed).first(where: { $0.id == id }) { return option.mayCostExtra }
        return id.lowercased().contains("fable")
            || listed.contains { ($0.value == id || $0.resolvedModel == id) && mentionsCredits($0) }
    }

    /// A readable name for the model Claude Code reports it is using:
    /// "claude-sonnet-5-5" gives "Sonnet 5.5". Unrecognised names come back unchanged.
    static func displayName(forResolved model: String) -> String {
        var name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }   // "[1m]" context suffix
        if let dot = name.lastIndex(of: "."), name[name.index(after: dot)...].hasPrefix("claude-") {
            name = String(name[name.index(after: dot)...])                               // "us.anthropic." prefix
        }
        guard name.hasPrefix("claude-") else { return model }
        var parts = name.dropFirst("claude-".count).split(separator: "-").map(String.init)
        guard let family = parts.first, !family.isEmpty, family.allSatisfy(\.isLetter) else { return model }
        parts.removeFirst()
        // Version numbers follow the family; an eight-digit release date is left out.
        let numbers = parts.prefix { $0.allSatisfy(\.isNumber) && $0.count <= 2 }.prefix(2)
        let title = family.prefix(1).uppercased() + family.dropFirst()
        return numbers.isEmpty ? title : "\(title) \(numbers.joined(separator: "."))"
    }

    /// Turns a model name the way a person writes it into the way Claude Code
    /// wants it: "Opus 5.5" gives "claude-opus-5-5", and "Sonnet" gives "sonnet".
    /// Anything else comes back as it was typed.
    static func normalizedID(_ text: String) -> String {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        var current = ""
        for character in typed.lowercased() {
            if " -_.".contains(character) {
                if !current.isEmpty { parts.append(current) }
                current = ""
            } else {
                // "opus5" is "opus" and "5".
                if character.isNumber, let last = current.last, !last.isNumber {
                    parts.append(current)
                    current = ""
                }
                current.append(character)
            }
        }
        if !current.isEmpty { parts.append(current) }

        if parts.first == "claude" { parts.removeFirst() }
        guard let family = parts.first, family.allSatisfy({ $0.isASCII && $0.isLetter }),
              parts.dropFirst().allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return typed }
        return parts.count == 1 ? family : "claude-" + parts.joined(separator: "-")
    }

    /// Whether text could be a model name: no spaces or shell-looking characters.
    static func isPlausibleModelID(_ text: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._:[]@/")
        return !text.isEmpty && text.count <= 100 && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy(allowed.contains)
    }
}

/// How much thinking Claude does per step. Less is faster.
enum EffortLevel: String, CaseIterable {
    case low, medium, high

    static let standard = EffortLevel.medium

    var title: String {
        switch self {
        case .low: return "Quick"
        case .medium: return "Balanced"
        case .high: return "Thorough"
        }
    }

    var detail: String {
        switch self {
        case .low: return "Fastest answers"
        case .medium: return "Right for most things"
        case .high: return "Slower, for tricky tasks"
        }
    }
}

struct ClaudeLaunchOptions: Equatable {
    var model: String
    var effort: EffortLevel
    var mcpConfigPath: String
    var systemPrompt: String
    /// Whether Claude may search the web, with Claude Code's own tool for that: see `WebLookup`.
    var webLookups = false
}

enum ClaudeLaunch {
    /// The first Claude Code that knows Sonnet 5.5. In an older one, "sonnet" means an older Sonnet.
    static let minimumVersion = "2.1.284"

    /// Arguments for a long-lived Claude Code process that reads requests from
    /// its standard input and can use nothing but this app's own tools, and the
    /// web search if `webLookups` is on: no shell, no file access, no other tool servers.
    ///
    /// The conversation is not written to disk, so screenshots of the user's
    /// screen are never stored. The user's own Claude Code settings, hooks and
    /// skills are left out: they are meant for coding sessions. (Their written
    /// instructions and saved memories are left out by `environment`.)
    static func arguments(_ options: ClaudeLaunchOptions) -> [String] {
        [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--model", options.model,
            "--effort", options.effort.rawValue,
            "--tools", options.webLookups ? WebLookup.toolName : "",
            "--mcp-config", options.mcpConfigPath,
            "--strict-mcp-config",
            "--allowedTools", "mcp__\(ToolCatalog.serverName)" + (options.webLookups ? ",\(WebLookup.toolName)" : ""),
            "--system-prompt", options.systemPrompt,
            "--no-session-persistence",
            "--setting-sources", "",
            "--disable-slash-commands",
        ]
    }

    /// Arguments for a short-lived Claude Code process that looks at the
    /// pictures it is sent and answers in a word. It has no tools at all, no
    /// tool servers, and nothing of the user's own Claude Code settings. `systemPrompt`: what it is to look for.
    static func checkerArguments(model: String, systemPrompt: String = Prompts.stepCheckSystem) -> [String] {
        [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--model", model,
            "--effort", EffortLevel.low.rawValue,
            "--tools", "",
            "--strict-mcp-config",
            "--system-prompt", systemPrompt,
            "--no-session-persistence",
            "--setting-sources", "",
            "--disable-slash-commands",
        ]
    }

    /// The model that checks steps: the quickest. Should the user's Claude Code
    /// not offer it, the model they chose is used instead.
    static let checkerModel = "haiku"

    /// Settings Claude Code reads from its environment.
    static let environment: [String: String] = [
        // Screenshots come back from the tools as images; make sure the size
        // limit for tool results never cuts one off.
        "MAX_MCP_OUTPUT_TOKENS": "200000",
        // Waiting for the user to answer an approval can take minutes. (For Wingsuit's own tools, the "timeout" in
        // `mcpConfig` goes before this.)
        "MCP_TOOL_TIMEOUT": "900000",
        // Give Claude the app's tools from the start instead of having it search for them.
        "ENABLE_TOOL_SEARCH": "false",
        // Leave out the user's CLAUDE.md files and saved memories: they are about their coding projects.
        "CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1",
        "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
        // Summarise a long conversation after roughly 60 screenshots. That is well
        // before a request could grow past the 32 MB Claude accepts, and it keeps
        // each step quick.
        "CLAUDE_CODE_AUTO_COMPACT_WINDOW": "120000",
    ]

    /// Whether a variable already in the environment must not reach Claude Code.
    ///
    /// Anything that would point it at a different account or service than its
    /// own sign-in is removed, so the app always uses the Claude login the user
    /// set up. That includes a login handed over in the environment
    /// (CLAUDE_CODE_OAUTH_TOKEN): the checklist could neither show nor fix that
    /// one. Settings that change how tool servers are treated are removed as
    /// well, so Claude Code behaves the same however the app was started.
    static func removesFromEnvironment(_ name: String) -> Bool {
        if name == "CLAUDE_CONFIG_DIR" { return false }    // where the user's own sign-in is kept
        return name.hasPrefix("ANTHROPIC_") || name.hasPrefix("CLAUDE") || name.hasPrefix("MCP_")
            || name == "MAX_MCP_OUTPUT_TOKENS" || name == "ENABLE_TOOL_SEARCH"
    }

    /// The file handed to `--mcp-config`. Claude Code starts `executablePath`
    /// as the tool server; that process relays to the running app.
    static func mcpConfig(executablePath: String, port: UInt16, token: String) -> JSONValue {
        let server: JSONValue = [
            "type": "stdio",
            "command": .string(executablePath),
            "args": ["--mcp-bridge"],
            "env": [
                "WINGSUIT_PORT": .string(String(port)),
                "WINGSUIT_TOKEN": .string(token),
            ],
            // Offer the tools to Claude straight away, not only once it looks for them.
            "alwaysLoad": true,
            // How long a tool may take, in milliseconds, in place of MCP_TOOL_TIMEOUT. A day: a large folder can take hours to
            // copy to another disk, and would be given up and cleared away. Only Wingsuit's own tools go by it, and Stop ends
            // each of them at once.
            "timeout": .int(24 * 60 * 60 * 1000),
        ]
        return ["mcpServers": .object([ToolCatalog.serverName: server])]
    }

    /// Places Claude Code is commonly installed, most preferred first. The
    /// self-updating build in ~/.local/bin comes before package-manager copies.
    static func candidateCLIPaths(home: String) -> [String] {
        [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(home)/.npm-global/bin/claude",
            "\(home)/.bun/bin/claude",
            "\(home)/.volta/bin/claude",
        ]
    }

    /// Reads the output of `claude auth status`. Returns nil when it cannot tell.
    static func parseAuthStatus(_ output: String) -> Bool? {
        if let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end,
           let json = try? JSONValue.parse(String(output[start...end])),
           let loggedIn = json["loggedIn"]?.boolValue {
            return loggedIn
        }
        let lower = output.lowercased()
        if lower.contains("not logged in") || lower.contains("logged out") { return false }
        if lower.contains("logged in") { return true }
        return nil
    }

    /// "2.1.273 (Claude Code)" gives "2.1.273".
    static func parseVersion(_ output: String) -> String? {
        let firstWord = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0.isNewline }).first.map(String.init) ?? ""
        let parts = firstWord.split(separator: ".")
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        return firstWord
    }

    /// Compares versions number by number, so "2.1.99" comes before "2.1.284".
    static func isVersion(_ version: String, atLeast minimum: String) -> Bool {
        let have = version.split(separator: ".").map { Int($0) ?? 0 }
        let need = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(have.count, need.count) {
            let left = index < have.count ? have[index] : 0
            let right = index < need.count ? need[index] : 0
            if left != right { return left > right }
        }
        return true
    }
}
