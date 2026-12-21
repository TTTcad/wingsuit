import Foundation

/// A Claude model the user can pick. `id` is what is passed to `claude --model`.
struct ModelOption: Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    /// Using it may be charged to paid usage credits instead of the user's plan.
    var mayCostExtra = false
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
    /// model that is newer than this app.
    static func options(listed: [ListedModel]) -> [ModelOption] {
        var options = families.map { family -> ModelOption in
            guard let match = listed.first(where: { $0.value == family.id })
                ?? listed.first(where: { withoutSuffix($0.value) == family.id }) else { return family }
            var option = family
            option.title = title(of: match)
            option.mayCostExtra = family.mayCostExtra || mentionsCredits(match)
            return option
        }
        for model in listed {
            let name = withoutSuffix(model.value)
            guard isPlausibleModelID(model.value), !leftOut.contains(name),
                  !families.contains(where: { $0.id == name }) else { continue }
            let title = title(of: model)
            guard !options.contains(where: { $0.id == model.value || $0.title == title }) else { continue }
            options.append(ModelOption(id: model.value, title: title, detail: summary(of: model),
                                       mayCostExtra: mentionsCredits(model)))
        }
        return options
    }

    /// A model's name for the user, e.g. "Sonnet 5.5", or just "Sonnet" while the version is unknown.
    static func title(for id: String, listed: [ListedModel] = []) -> String {
        if id == autoID { return "Auto" }
        return options(listed: listed).first { $0.id == id }?.title ?? displayName(forResolved: id)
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

    /// Claude Code describes a model like "Sonnet 5.5 · Efficient for routine tasks · $2/$10 per Mtok".
    /// The part in the middle says what it is good for.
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
}

enum ClaudeLaunch {
    /// The first Claude Code that knows Sonnet 5.5. In an older one, "sonnet" means an older Sonnet.
    static let minimumVersion = "2.1.284"

    /// Arguments for a long-lived Claude Code process that reads requests from
    /// its standard input and can use nothing but this app's own tools: no
    /// shell, no file access, no other tool servers.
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
            "--tools", "",
            "--mcp-config", options.mcpConfigPath,
            "--strict-mcp-config",
            "--allowedTools", "mcp__\(ToolCatalog.serverName)",
            "--system-prompt", options.systemPrompt,
            "--no-session-persistence",
            "--setting-sources", "",
            "--disable-slash-commands",
        ]
    }

    /// Arguments for a short-lived Claude Code process that looks at the
    /// pictures it is sent and answers in a word. It has no tools at all, no
    /// tool servers, and nothing of the user's own Claude Code settings.
    static func checkerArguments(model: String) -> [String] {
        [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--model", model,
            "--effort", EffortLevel.low.rawValue,
            "--tools", "",
            "--strict-mcp-config",
            "--system-prompt", Prompts.stepCheckSystem,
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
        // Waiting for the user to answer an approval can take minutes.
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
