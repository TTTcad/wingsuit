import Foundation

// Claude Code, run with `--output-format stream-json`, prints one JSON object
// per line. This file turns those lines into the few events the app cares
// about, and builds the lines the app sends back.

struct TurnResult: Equatable {
    var isError: Bool
    /// Claude's closing text on success, or the error message.
    var text: String
    var subtype: String
    var sessionID: String?
    /// Why the turn ended, in Claude Code's own terms, e.g. "completed" or "prompt_too_long".
    var terminalReason: String?
    /// The messages this turn answered, by the ids they were sent with. Empty for a Claude Code that doesn't say.
    var answered: [String] = []
    /// It names every one of them. An older Claude Code names only one, and not one it took in along the way.
    var namesAllAnswered = false
    /// How many messages of the user's still wait for a turn of their own; nil for one that doesn't say.
    var stillQueued: Int?
}

/// Why Claude Code is about to try a request again.
enum RetryReason: Equatable {
    case offline, busy, limit, other
}

/// A model this Claude Code offers, the way it describes the model itself.
struct ListedModel: Equatable, Codable {
    /// What to pass to `--model`, e.g. "sonnet" or "opus[1m]".
    var value: String
    /// The exact model that name stands for today, e.g. "claude-sonnet-5-5".
    var resolvedModel: String?
    var displayName: String
    var description: String
}

enum ClaudeEvent: Equatable {
    /// The session is up. `bridgeConnected` is true once the tool server is connected, false if it
    /// failed, and nil when it is not listed or is still connecting. `tools` names every tool
    /// Claude has been given in this session.
    case sessionStarted(sessionID: String, model: String, bridgeConnected: Bool?, tools: [String])
    /// `messageID`: which message of Claude's it is part of, as for the tools it asks for in it.
    case assistantText(String, messageID: String? = nil)
    /// `messageID` is the same for all the tools Claude asks for in one go.
    case toolUse(id: String, name: String, input: JSONValue, messageID: String?)
    case toolResult(toolUseID: String, isError: Bool)
    /// Claude Code has given Claude a message it was sent while a turn was going on, by the id it was sent with.
    case messageTaken(id: String)
    case turnFinished(TurnResult)
    /// Claude could not be reached or is busy; Claude Code is waiting to try again by itself.
    case retrying(attempt: Int, maximum: Int, reason: RetryReason)
    /// Claude Code has started (or finished) summarising a long conversation to make room.
    case tidying(Bool)
    /// The models this Claude Code offers, in answer to `introductionRequestLine`.
    case modelsListed([ListedModel])
    /// What this Claude Code says it can do, by its own names for it, in the same answer.
    case introduced(capabilities: Set<String>)
    /// How close the limit of the user's plan that counts for this request is to being used up.
    case planLimit(PlanLimitNews)
    /// Claude Code is asking whether a tool may be used. It must be answered, or the turn waits forever.
    case permissionRequest(requestID: String, toolName: String, input: JSONValue)
    /// Claude Code asked for something this app does not provide. It must be answered with an error.
    case unsupportedRequest(requestID: String)
}

enum ClaudeStream {
    /// What takes the place of a remark that was cut short.
    private static let unfinishedNote = "This part of the response was interrupted before it finished."

    /// Events carried by one output line. Unknown or irrelevant lines give none.
    static func events(fromLine line: Data) -> [ClaudeEvent] {
        guard let message = try? JSONValue.parse(line), let type = message["type"]?.stringValue else {
            return []
        }

        switch type {
        case "system":
            switch message["subtype"]?.stringValue {
            case "init":
                break
            case "api_retry":
                return [.retrying(attempt: message["attempt"]?.intValue ?? 1,
                                  maximum: message["max_retries"]?.intValue ?? 0,
                                  reason: retryReason(message))]
            case "status":
                return [.tidying(message["status"]?.stringValue == "compacting")]
            default:
                return []
            }
            let servers = message["mcp_servers"]?.arrayValue ?? []
            let ours = servers.first { $0["name"]?.stringValue == ToolCatalog.serverName }
            let connected: Bool?
            switch ours?["status"]?.stringValue {
            case "connected": connected = true
            case "failed": connected = false
            default: connected = nil
            }
            return [.sessionStarted(
                sessionID: message["session_id"]?.stringValue ?? "",
                model: message["model"]?.stringValue ?? "",
                bridgeConnected: connected,
                tools: (message["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
            )]

        case "assistant":
            // API failures arrive as a made-up assistant message; the closing
            // "result" line carries the same text, so it is reported once, there.
            if message["error"] != nil || message["message"]?["model"]?.stringValue == "<synthetic>" {
                return []
            }
            let blocks = message["message"]?["content"]?.arrayValue ?? []
            let messageID = message["message"]?["id"]?.stringValue
            return blocks.compactMap { block -> ClaudeEvent? in
                switch block["type"]?.stringValue {
                case "text":
                    let text = (block["text"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : .assistantText(text, messageID: messageID)
                case "thinking":
                    // The newest models send their longer remarks between two steps this way, and Claude
                    // Code marks them. Without that mark the text is reasoning, which is not for the user.
                    guard message["thinking_display"]?.stringValue == "updates" else { return nil }
                    let note = (block["thinking"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return note.isEmpty || note == unfinishedNote ? nil : .assistantText(note, messageID: messageID)
                case "tool_use":
                    guard let id = block["id"]?.stringValue, let name = block["name"]?.stringValue else { return nil }
                    return .toolUse(id: id, name: name, input: block["input"] ?? .object([:]), messageID: messageID)
                default:
                    return nil
                }
            }

        case "user":
            let blocks = message["message"]?["content"]?.arrayValue ?? []
            let results = blocks.compactMap { block -> ClaudeEvent? in
                guard block["type"]?.stringValue == "tool_result",
                      let id = block["tool_use_id"]?.stringValue else { return nil }
                return .toolResult(toolUseID: id, isError: block["is_error"]?.boolValue ?? false)
            }
            // One of the app's own messages, said back as Claude gets it.
            if results.isEmpty, let id = message["uuid"]?.stringValue { return [.messageTaken(id: id)] }
            return results

        case "result":
            let subtype = message["subtype"]?.stringValue ?? ""
            let isError = message["is_error"]?.boolValue ?? (subtype != "success")
            var text = message["result"]?.stringValue ?? ""
            if text.isEmpty, isError {
                let errors = (message["errors"]?.arrayValue ?? []).compactMap(\.stringValue)
                text = errors.joined(separator: " ")
            }
            // An older Claude Code names only one of the messages a turn answered.
            let listed = (message["user_message_uuids"]?.arrayValue ?? []).compactMap(\.stringValue)
            let answered = listed.isEmpty ? [message["user_message_uuid"]?.stringValue].compactMap { $0 } : listed
            return [.turnFinished(TurnResult(
                isError: isError,
                text: text,
                subtype: subtype,
                sessionID: message["session_id"]?.stringValue,
                terminalReason: message["terminal_reason"]?.stringValue,
                answered: answered,
                namesAllAnswered: !listed.isEmpty,
                stillQueued: message["queued_turn_count"]?.intValue
            ))]

        case "control_request":
            guard let requestID = message["request_id"]?.stringValue else { return [] }
            let request = message["request"] ?? .object([:])
            if request["subtype"]?.stringValue == "can_use_tool", let toolName = request["tool_name"]?.stringValue {
                return [.permissionRequest(requestID: requestID, toolName: toolName,
                                           input: request["input"] ?? .object([:]))]
            }
            return [.unsupportedRequest(requestID: requestID)]

        case "rate_limit_event":
            return PlanLimitNews(message["rate_limit_info"]).map { [.planLimit($0)] } ?? []

        case "control_response":
            // The only answer read here is the one that lists the models, and what this Claude Code can do.
            let said = message["response"]?["response"]
            let capabilities = said?["capabilities"]?.arrayValue.map { Set($0.compactMap(\.stringValue)) }
            let introduction = capabilities.map { [ClaudeEvent.introduced(capabilities: $0)] } ?? []
            guard let listed = said?["models"]?.arrayValue else { return introduction }
            let models = listed.compactMap { entry -> ListedModel? in
                guard let value = entry["value"]?.stringValue, ModelCatalog.isPlausibleModelID(value) else { return nil }
                return ListedModel(value: value, resolvedModel: entry["resolvedModel"]?.stringValue,
                                   displayName: entry["displayName"]?.stringValue ?? value,
                                   description: entry["description"]?.stringValue ?? "")
            }
            return (models.isEmpty ? [] : [.modelsListed(models)]) + introduction

        default:
            return []
        }
    }

    private static func retryReason(_ message: JSONValue) -> RetryReason {
        switch message["error"]?.stringValue {
        case "rate_limit", "billing_error":
            return .limit
        case "overloaded", "server_error":
            return .busy
        default:
            // No answer at all, rather than an answer saying no.
            return message["error_status"]?.intValue == nil ? .offline : .other
        }
    }

    // MARK: Lines sent to Claude Code (`--input-format stream-json`)

    static func userMessageLine(_ text: String) -> Data {
        userMessageLine(text, jpegImages: [])
    }

    /// A message with pictures first, then the words about them.
    static func userMessageLine(_ text: String, jpegImages: [Data]) -> Data {
        var content: [JSONValue] = jpegImages.map { image in
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                         "data": .string(image.base64EncodedString())]]
        }
        content.append(["type": "text", "text": .string(text)])
        return userMessageLine(content: content)
    }

    /// A message made of content blocks, such as a request with its attachments. With `id`, Claude Code says which
    /// turn answered it. `whileWorking`: something the user added during a turn. Claude gets it in that turn, as
    /// soon as the tools it asked for are done; if the turn ends first, the message starts the next one.
    static func userMessageLine(content: [JSONValue], id: String? = nil, whileWorking: Bool = false) -> Data {
        var message: [String: JSONValue] = [
            "type": "user",
            "message": ["role": "user", "content": .array(content)],
            "parent_tool_use_id": nil,
        ]
        if let id { message["uuid"] = .string(id) }
        if whileWorking {
            message["priority"] = "next"
            // The user's own words. Only messages marked so are counted in what a result says is still to come.
            message["origin"] = ["kind": "human"]
        }
        return JSONValue.object(message).serialized() + Data([0x0A])
    }

    /// An id for a message, as Claude Code writes them.
    static func newMessageID() -> String { UUID().uuidString.lowercased() }

    /// Answers a permission request. Only this app's own tools are ever allowed, and the web search while it is on.
    static func permissionResponseLine(requestID: String, toolName: String, input: JSONValue, webLookups: Bool = false) -> Data {
        let decision: JSONValue = toolName.hasPrefix(ToolCatalog.qualifiedPrefix) || (webLookups && toolName == WebLookup.toolName)
            ? ["behavior": "allow", "updatedInput": input]
            : ["behavior": "deny", "message": "That tool is not available in Wingsuit."]
        let message: JSONValue = [
            "type": "control_response",
            "response": ["subtype": "success", "request_id": .string(requestID), "response": decision],
        ]
        return message.serialized() + Data([0x0A])
    }

    static func unsupportedResponseLine(requestID: String) -> Data {
        let message: JSONValue = [
            "type": "control_response",
            "response": ["subtype": "error", "request_id": .string(requestID), "error": "Not supported by Wingsuit."],
        ]
        return message.serialized() + Data([0x0A])
    }

    /// Asks Claude Code to introduce itself. It answers at once, without
    /// contacting Claude, and its answer lists the models it offers.
    static func introductionRequestLine(requestID: String) -> Data {
        let message: JSONValue = [
            "type": "control_request",
            "request_id": .string(requestID),
            "request": ["subtype": "initialize"],
        ]
        return message.serialized() + Data([0x0A])
    }

    /// Asks Claude Code to stop the turn in progress, and to forget the messages it has not given Claude yet, which
    /// would otherwise start a turn of their own afterwards. One before 2.1.219 only does the first.
    static let interruptRequest: JSONValue = ["subtype": "interrupt", "cancel_queued": true]

    static func interruptLine(requestID: String) -> Data {
        controlRequestLine(requestID: requestID, request: interruptRequest)
    }
}

// MARK: - Errors, in words a person can act on

enum ClaudeFailureKind: Equatable {
    case signedOut
    /// Signed in, but with an account that may not use Claude Code, usually for want of a paid plan.
    case noAccess
    case usageLimit
    /// Claude is overloaded or briefly out of order. Nothing to do with the user's account.
    case busy
    case offline
    /// The conversation no longer fits. Only a new one helps.
    case conversationTooLong
    /// The chosen model does not exist or is not available to this account.
    case model
    /// Claude declined to answer.
    case refused
    case other
}

struct ClaudeFailure: Equatable {
    var kind: ClaudeFailureKind
    var message: String

    /// Works out what went wrong from Claude Code's own message. The order
    /// matters: several messages mention more than one of these things.
    /// `limitResets`: when the limit of the plan that is used up starts again, if that is known,
    /// in words such as “Friday at 10 AM”. Otherwise Claude Code's own words say when.
    static func classify(_ rawText: String, terminalReason: String? = nil, limitResets: String? = nil) -> ClaudeFailure {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")

        func mentions(_ needles: String...) -> Bool {
            needles.contains { lower.contains($0) }
        }

        if terminalReason == "prompt_too_long" || terminalReason == "image_error"
            || mentions("prompt is too long", "request too large", "dimension limit for many-image") {
            return ClaudeFailure(kind: .conversationTooLong,
                                 message: "This conversation got too long for Claude to carry on. Ask again and Claude starts fresh.")
        }
        if mentions("experiencing high load"), let model = model(in: lower, followedBy: " is experiencing") {
            return ClaudeFailure(kind: .busy,
                                 message: "\(model) is very busy right now. Wait a minute, or pick another model at the top of this window.")
        }
        if mentions("not your usage limit", "temporarily limiting", "temporary capacity", "overloaded", "experiencing high load", "api error: 5") {
            return ClaudeFailure(kind: .busy,
                                 message: "Claude is very busy right now. Wait a minute, then try again.")
        }
        // Only the user, or whoever runs their account, can sort these out, so they are passed on as written.
        if mentions("organization has disabled", "account is on hold", "restricted by your organization") {
            return ClaudeFailure(kind: .other, message: shortened(text))
        }
        if mentions("usage policy", "unable to respond to this request", "safeguards flagged", "can't respond to this message",
                    "can't help with this. start a new session") {
            return ClaudeFailure(kind: .refused,
                                 message: "Claude's safety checks stopped this request, which can happen with harmless ones too. Try asking in a different way, or start a new conversation.")
        }
        if mentions("does not have access to claude", "doesn't have access to claude", "can't use your claude subscription") {
            return ClaudeFailure(kind: .noAccess,
                                 message: "Claude didn't accept this account. Wingsuit needs one with a paid Claude plan, such as Pro or Max.")
        }
        if mentions("you've hit your"), let model = model(in: lower, followedBy: " limit") {
            if let limitResets {
                return ClaudeFailure(kind: .usageLimit,
                                     message: "You've reached your limit for \(model). \(PlanUsageWording.sentence("It resets \(limitResets)")) You can pick another model at the top of this window.")
            }
            return ClaudeFailure(kind: .usageLimit,
                                 message: "You've reached your limit for \(model). You can pick another model at the top of this window. Claude Code says: “\(shortened(text, limit: 200))”")
        }
        if (mentions("you've hit your") && mentions("limit", "budget"))
            || mentions("usage limit", "limit reached", "spend limit", "rate limit", "rate_limit", "too many requests",
                        "out of extra usage", "usage credits", "credit balance") {
            // What is spent on top of the plan has limits of its own, which the plan's don't tell about.
            if let limitResets, !mentions("spend", "budget", "credit", "extra usage") {
                return ClaudeFailure(kind: .usageLimit,
                                     message: "You've reached your Claude usage limit for now. \(PlanUsageWording.sentence("It resets \(limitResets)"))")
            }
            return ClaudeFailure(kind: .usageLimit,
                                 message: "You've reached your Claude usage limit for now. Claude Code says: “\(shortened(text, limit: 200))”")
        }
        if mentions("issue with the selected model", "model_not_found", "not a recognized model",
                    "is not available with the claude")
            || (mentions("model") && mentions("not found", "isn't recognized", "doesn't recognize")) {
            return ClaudeFailure(kind: .model,
                                 message: "Claude can't use that model. It may not exist, or your plan may not include it.")
        }
        // The sign-in is fine, but another Claude Code is renewing it at this moment, or was interrupted while it did.
        if mentions("another claude code process") {
            return ClaudeFailure(kind: .other, message: "Claude Code is still renewing your sign-in. Wait a minute, then try again.")
        }
        // Turned away for a reason that signing in again does not change, such as the country the request comes from.
        if mentions("api error: 403"), !mentions("token", "oauth", "log in", "login") {
            return ClaudeFailure(kind: .other, message: "Claude turned this request away. Claude Code says: “\(shortened(text))”")
        }
        if mentions("failed to authenticate", "not logged in", "/login", "login expired", "oauth token", "oauth session",
                    "invalid api key", "authentication_error", "unauthorized", "please log in", "api error: 401") {
            return ClaudeFailure(kind: .signedOut,
                                 message: "You're signed out of Claude. Sign in, then try again.")
        }
        if mentions("enotfound", "econnrefused", "econnreset", "etimedout", "ehostunreach", "enetunreach",
                    "fetch failed", "network error", "network is unreachable", "connection error", "connection refused",
                    "connection dropped", "unable to connect", "can't reach", "getaddrinfo", "no internet",
                    "request timed out", "check your internet") {
            return ClaudeFailure(kind: .offline,
                                 message: "Couldn't reach Claude. Check your internet connection and try again.")
        }
        if text.isEmpty {
            return ClaudeFailure(kind: .other, message: "Something went wrong. Try again.")
        }
        if lower.hasPrefix("api error") {
            return ClaudeFailure(kind: .other, message: "Claude couldn't answer. Claude Code says: “\(shortened(text))”")
        }
        return ClaudeFailure(kind: .other, message: shortened(text))
    }

    /// The name of the model that a message, in lower case, says this about.
    private static func model(in lower: String, followedBy rest: String) -> String? {
        ["opus", "sonnet", "haiku", "fable"].first { lower.contains($0 + rest) }?.capitalized
    }

    private static func shortened(_ text: String, limit: Int = 280) -> String {
        let singleLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard singleLine.count > limit else { return singleLine }
        return String(singleLine.prefix(limit)) + "…"
    }
}
