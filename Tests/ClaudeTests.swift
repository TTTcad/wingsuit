import Foundation

// Unit tests for keeping Claude Code ready, lighter thinking on quick requests, and Auto.

func runClaudeTests() {
    testQuickRequests()
    testControlRequests()
    testAutoModels()
    testRequestSettings()
    testAutoRefusals()
    testRestartPolicy()
}

private func testQuickRequests() {
    section("Quick requests")
    let quick = [
        // English.
        "open Safari", "Open Safari.", "turn the volume up", "scroll down", "click Save", "minimize this window",
        "what app is this", "Can you open Safari?", "please scroll down", "switch to Finder", "go back",
        "go to youtube.com", "refresh the page", "zoom in", "take a screenshot", "new tab", "mute",
        "pause the video", "next song", "minimize this window", "press enter", "double-click the folder", "select all",
        "what’s on my screen?", "Hey, open Safari", "open Safari, thanks", "copy this", "open https://example.com",
        "turn on dark mode", "hide Finder", "volume up", "  OPEN SAFARI  ", "could you please open Safari for me",
        "what time is it", "which tab is open", "right-click the file", "go to google.com now",
        // French.
        "ouvre Safari", "Ouvre Safari, s’il te plaît", "masque cette fenêtre", "monte le son", "baisse le volume",
        "fais défiler vers le bas", "clique sur Enregistrer", "c’est quoi cette app ?", "quelle app est ouverte",
        "mets la vidéo en pause", "peux-tu ouvrir Safari ?", "sélectionne tout", "qu’est-ce que c’est ?",
        "va sur google.com", "coupe le son", "nouvel onglet", "plein écran", "actualise la page",
        "est-ce que tu peux réduire cette fenêtre", "clique sur « Enregistrer » stp",
    ]
    for text in quick {
        expect(QuickRequest.isQuick(text, mode: .act), "quick: \(text)")
    }

    let notQuick = [
        // Nothing, or more than one line.
        "", "   ", "?", "open Safari\ngo to google.com", "Safari",
        // Several steps.
        "open Safari and then search for flights", "open Safari, then go to google.com", "open Safari then search",
        "open Safari. Go to google.com", "open Safari; go to google.com", "open Safari - then google.com",
        "close it after that", "open the downloads folder in Finder and sort by date",
        "open the big blue folder that sits on my desktop", "if it rains, open the weather app",
        // Explaining, planning, writing.
        "Explain this chart", "why is my Mac slow?", "how do I change my wallpaper", "help me write an email",
        "set up my printer", "write a poem about the sea", "compare these two laptops", "summarize this page",
        "translate this", "find my tax documents", "search for cats", "read this page",
        "what is the capital of France", "what does this button do", "show me how to make a pivot table",
        "type hello", "tell me what this says",
        // What cannot be taken back, or needs care.
        "delete this file", "send it", "click Send", "buy this", "close all tabs", "close every window",
        "turn off the Mac", "reply to John", "install Xcode", "click Allow", "log in to my bank", "empty the trash",
        // French.
        "ouvre Safari et ensuite va sur google.com", "ouvre Safari puis cherche des vols",
        "explique-moi ce graphique", "pourquoi mon Mac est lent", "comment changer mon fond d’écran",
        "aide-moi à écrire un courriel", "écris un poème", "compare ces deux ordinateurs", "supprime ce fichier",
        "envoie le message", "ferme tous les onglets", "quelle est la capitale de la France",
        "montre-moi comment faire", "résume cette page", "mets à jour macOS", "mets la facture de mars dans le dossier Factures", "qu’est-ce que le machine learning",
        "clique sur « Envoyer plus tard »",
        // Losing work, or changing what keeps the Mac safe.
        "click Don't Save", "click Don’t Save", "click dont save", "close Xcode without saving", "click Discard",
        "click Overwrite", "click Replace", "click Revert", "click Clear History", "turn off the firewall",
        "turn off FileVault", "turn off the VPN", "turn off Screen Sharing", "turn off iCloud Keychain",
        "click Yes", "click OK", "press Continue", "do not save it", "turn off location services",
        "ferme sans enregistrer", "clique sur Écraser", "clique sur Remplacer", "désactive le pare-feu",
        "ne pas enregistrer", "n’enregistre pas", "clique sur Oui",
        // Quitting or closing can lose what is in the app, the window or the tab.
        "quit Slack", "close this tab", "ferme cet onglet", "est-ce que tu peux fermer cette fenêtre",
        // Two actions, said without a comma.
        "open Safari go to YouTube", "open safari go to youtube", "go to youtube and play the first video",
        "quit Slack open Mail", "close this tab open a new one", "switch to Finder close the window",
        "ouvre Safari va sur YouTube", "ferme cet onglet ouvre Mail", "lance Musique joue ma playlist",
        "double-click the folder open the file",
    ]
    for text in notQuick {
        expect(!QuickRequest.isQuick(text, mode: .act), "not quick: \(text)")
    }
    expect(quick.count + notQuick.count >= 140, "plenty of examples")
    // One action, with words that would start another later in the sentence: still not quick, to be safe.
    expect(!QuickRequest.isQuick("click the switch", mode: .act))
    // But questions about the screen may name them.
    expect(QuickRequest.isQuick("which tab is open", mode: .act))
    expect(QuickRequest.isQuick("go to the next page", mode: .act))

    // Show me how explains every step, so it always thinks fully.
    for text in ["open Safari", "ouvre Safari", "scroll down", "what app is this"] {
        expect(!QuickRequest.isQuick(text, mode: .guide), "Show me how: \(text)")
    }
    // Long is not quick, however simple it sounds.
    expect(!QuickRequest.isQuick("open " + String(repeating: "x", count: QuickRequest.maximumLength), mode: .act))
    expect(QuickRequest.isQuick("open " + String(repeating: "x", count: QuickRequest.maximumLength - 6), mode: .act))
}

private func testControlRequests() {
    section("Control requests")
    let effort = ClaudeStream.controlRequestLine(requestID: "wingsuit-1", request: ClaudeStream.effortRequest(.low))
    expectEqual(effort.last, 0x0A)
    expectEqual(effort.filter { $0 == 0x0A }.count, 1, "one line")
    expectEqual(try? JSONValue.parse(effort),
                ["type": "control_request", "request_id": "wingsuit-1",
                 "request": ["subtype": "apply_flag_settings", "settings": ["effortLevel": "low"]]],
                "the shape Claude Code 2.1.353 accepts")
    expectEqual(ClaudeStream.effortRequest(.medium)["settings"]?["effortLevel"], "medium")
    expectEqual(ClaudeStream.effortRequest(.high)["settings"]?["effortLevel"], "high")
    let model = ClaudeStream.controlRequestLine(requestID: "wingsuit-2", request: ClaudeStream.modelRequest("claude-haiku-5-5"))
    expectEqual(try? JSONValue.parse(model),
                ["type": "control_request", "request_id": "wingsuit-2",
                 "request": ["subtype": "set_model", "model": "claude-haiku-5-5"]])
    expectEqual(ClaudeSettingsChange.model("claude-sonnet-5-5").request, ClaudeStream.modelRequest("claude-sonnet-5-5"))
    expectEqual(ClaudeSettingsChange.effort(.high).request, ClaudeStream.effortRequest(.high))

    // The answers, the way Claude Code 2.1.353 gave them on this Mac.
    func answer(_ text: String) -> ControlAnswer? { ClaudeStream.controlAnswer(fromLine: Data(text.utf8)) }
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-3"}}"#),
                ControlAnswer(requestID: "wingsuit-3", succeeded: true, error: nil, model: nil))
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-4","response":{"model":"claude-haiku-5-5"}}}"#),
                ControlAnswer(requestID: "wingsuit-4", succeeded: true, error: nil, model: "claude-haiku-5-5"))
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"error","request_id":"wingsuit-5","error":"Model 'claude-nope-1' not found","error_code":"not_found","model":"claude-haiku-5-5"}}"#),
                ControlAnswer(requestID: "wingsuit-5", succeeded: false, error: "Model 'claude-nope-1' not found", model: "claude-haiku-5-5"))
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"error","request_id":"wingsuit-6"}}"#)?.error,
                "No reason given")
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"success"}}"#), nil, "no id, nobody waits for it")
    expectEqual(answer(#"{"type":"assistant","message":{"content":[{"type":"text","text":"a \"control_response\" in words"}]}}"#), nil)
    expectEqual(answer(#"{"type":"control_request","request_id":"q","request":{"subtype":"can_use_tool"}}"#), nil)
    expectEqual(answer("not json, but \"control_response\""), nil)
    expectEqual(answer(""), nil)
    // The events read from the same lines are as before: answers are read on their own.
    expectEqual(ClaudeStream.events(fromLine: Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-4","response":{"model":"claude-haiku-5-5"}}}"#.utf8)), [])

    // What it reads back, the way Claude Code 2.1.353 gave it on this Mac (shortened).
    expectEqual(ClaudeStream.settingsRequest(), ["subtype": "get_settings"])
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-7","response":{"applied":{"model":"claude-haiku-5-5","effort":"low"},"effective":{"effortLevel":"low"},"sources":[]}}}"#),
                ControlAnswer(requestID: "wingsuit-7", succeeded: true, error: nil, model: "claude-haiku-5-5", effort: "low"))
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"wingsuit-8","response":{"effective":{}}}}"#),
                ControlAnswer(requestID: "wingsuit-8", succeeded: true, error: nil, model: nil, effort: nil), "nothing applied said")
    // A switch that went through can still be answered with an error; the answer names the model all the same.
    expectEqual(answer(#"{"type":"control_response","response":{"subtype":"error","request_id":"wingsuit-9","error":"set_model failed","model":"claude-haiku-5-5"}}"#),
                ControlAnswer(requestID: "wingsuit-9", succeeded: false, error: "set_model failed", model: "claude-haiku-5-5"))

    // The change a request asked for, for answers that come late.
    expectEqual(ClaudeSettingsChange(request: ClaudeStream.modelRequest("claude-haiku-5-5")), .model("claude-haiku-5-5"))
    expectEqual(ClaudeSettingsChange(request: ClaudeStream.effortRequest(.low)), .effort(.low))
    expectEqual(ClaudeSettingsChange(request: ClaudeStream.settingsRequest()), nil)
    expectEqual(ClaudeSettingsChange(request: ["subtype": "apply_flag_settings", "settings": ["effortLevel": "max"]]), nil)
    expectEqual(ClaudeSettingsChange(request: ["subtype": "set_model"]), nil)

    // Only a Claude Code known to say how it runs is asked.
    expect(ClaudeLaunch.readsBack(version: "2.1.353"))
    expect(ClaudeLaunch.readsBack(version: "2.2.0"))
    expect(!ClaudeLaunch.readsBack(version: "2.1.352"))
    expect(!ClaudeLaunch.readsBack(version: "2.1.284"))
    expect(!ClaudeLaunch.readsBack(version: nil))
}

private func testAutoModels() {
    section("Auto")
    func listed(_ value: String, _ resolved: String?, _ name: String, _ description: String = "") -> ListedModel {
        ListedModel(value: value, resolvedModel: resolved, displayName: name, description: description)
    }
    // Close to what Claude Code 2.1.353 lists on this Mac.
    let today = [
        listed("default", "claude-opus-5-5", "Default (recommended)", "Opus 5.5 · Best for everyday, complex tasks"),
        listed("sonnet", "claude-sonnet-5-5", "Sonnet 5.5", "Sonnet 5.5 · Efficient for routine tasks"),
        listed("sonnet[1m]", "claude-sonnet-5-5[1m]", "Sonnet (1M context)", "Sonnet 5.5 with 1M context · Requires usage credits"),
        listed("opus", "claude-opus-5-5", "Opus 5.5", "Opus 5.5 · Best for long, tricky tasks"),
        listed("haiku", "claude-haiku-5-5", "Haiku 5.5", "Haiku 5.5 · Fastest for quick answers"),
        listed("fable", "claude-fable-5-2", "Fable 5.2", "Fable 5.2 · Most capable · Requires usage credits"),
        listed("claude-haiku-4-5-20251001", "claude-haiku-4-5-20251001", "Haiku 4.5", "Haiku 4.5 · Older"),
        listed("claude-sonnet-4-5-20250929", "claude-sonnet-4-5-20250929", "Sonnet 4.5", "Sonnet 4.5 · Older"),
    ]
    let picked = AutoModels.pick(from: today)
    expectEqual(picked, AutoModels(quick: "claude-haiku-5-5", full: "claude-sonnet-5-5", quickTitle: "Haiku 5.5", fullTitle: "Sonnet 5.5"))
    expectEqual(picked.detail, "Quick requests use Haiku 5.5, the rest use Sonnet 5.5")
    expectEqual(picked.summary, "Auto: quick requests use Haiku 5.5, the rest use Sonnet 5.5")
    expectEqual(picked.model(for: .quick), "claude-haiku-5-5")
    expectEqual(picked.model(for: .full), "claude-sonnet-5-5")
    expectEqual(AutoModels.pick(from: today.reversed()), picked, "the order of the list does not matter")

    // New releases are picked up by themselves, as soon as Claude Code has the family's name stand for them.
    let others = today.filter { $0.value != "haiku" && $0.value != "sonnet" }
    let newer = others + [listed("haiku", "claude-haiku-6", "Haiku 6", "Haiku 6 · Newer still"), listed("sonnet", "claude-sonnet-6-1", "Sonnet 6.1", "")]
    let newest = AutoModels(quick: "claude-haiku-6", full: "claude-sonnet-6-1", quickTitle: "Haiku 6", fullTitle: "Sonnet 6.1")
    expectEqual(AutoModels.pick(from: newer), newest)
    let exact = [listed("claude-haiku-6", "claude-haiku-6", "Haiku 6", "Haiku 6 · Newer still"), listed("claude-sonnet-6-1", nil, "Sonnet 6.1", "")]
    expectEqual(AutoModels.pick(from: today + exact), picked, "not one listed only by its exact name: a trial, say, or typed in")
    expectEqual(AutoModels.pick(from: others + exact), newest, "without the family's own name, the newest of the others")
    // Never one that may use paid credits.
    let paid = [listed("haiku", "claude-haiku-6", "Haiku 6", "Haiku 6 · Requires usage credits"),
                listed("claude-haiku-4-5-20251001", "claude-haiku-4-5-20251001", "Haiku 4.5", ""),
                listed("sonnet", "claude-sonnet-5-5", "Sonnet 5.5", "")]
    expectEqual(AutoModels.pick(from: paid).quick, "claude-haiku-4-5-20251001")
    expectEqual(AutoModels.pick(from: paid).quickTitle, "Haiku 4.5")
    expectEqual(AutoModels.pick(from: [listed("sonnet[1m]", "claude-sonnet-6[1m]", "Sonnet (1M context)", "")]).full, "sonnet",
                "a larger memory is not another model")
    // Before Claude Code has said what it offers.
    expectEqual(AutoModels.pick(from: []), AutoModels.fallback)
    expectEqual(AutoModels.fallback, AutoModels(quick: "haiku", full: "sonnet", quickTitle: "Haiku", fullTitle: "Sonnet"))
    // Without a Haiku it may use, quick requests go to the Sonnet too.
    let noHaiku = AutoModels.pick(from: [listed("sonnet", "claude-sonnet-5-5", "Sonnet 5.5", ""), listed("opus", "claude-opus-5-5", "Opus 5.5", "")])
    expectEqual(noHaiku.quick, "claude-sonnet-5-5")
    expectEqual(noHaiku.detail, "Every request uses Sonnet 5.5")
    expectEqual(noHaiku.summary, "Auto: every request uses Sonnet 5.5")
    // A model Claude turned down is left alone.
    expectEqual(AutoModels.pick(from: today, avoiding: ["claude-haiku-5-5"]).quick, "claude-haiku-4-5-20251001")
    expectEqual(AutoModels.pick(from: today, avoiding: ["claude-haiku-5-5", "claude-haiku-4-5-20251001"]).quick, "claude-sonnet-5-5")
    expectEqual(AutoModels.pick(from: [], avoiding: ["claude-haiku-5-5"]).quick, "sonnet")
    // Names without the exact model behind them.
    expectEqual(AutoModels.pick(from: [listed("haiku", nil, "Haiku 5.5", "")]).quick, "haiku")
    expectEqual(AutoModels.pick(from: [listed("haiku", nil, "Haiku 5.5", "")]).quickTitle, "Haiku 5.5")
    expectEqual(AutoModels.pick(from: [listed("haiku", nil, "Haiku", "")]).quickTitle, "Haiku")
    expectEqual(AutoModels.pick(from: [listed("haiku", nil, "Haiku", ""), listed("claude-haiku-4-5", "claude-haiku-4-5", "Haiku 4.5", "")]).quick,
                "haiku", "the family's own name stands for its newest model")
    expectEqual(AutoModels.pick(from: [listed("default", "claude-haiku-9", "Default", ""), listed("auto", "claude-haiku-9", "Auto", "")]).quick,
                "sonnet", "names that stand for something else are not taken")

    expect(AutoModels.familyAndVersion("claude-haiku-4-5-20251001")! == ("haiku", [4, 5]))
    expect(AutoModels.familyAndVersion("us.anthropic.claude-sonnet-5-5[1m]")! == ("sonnet", [5, 5]))
    expect(AutoModels.familyAndVersion("Sonnet 5.5")! == ("sonnet", [5, 5]))
    expect(AutoModels.familyAndVersion("Haiku 6 ")! == ("haiku", [6]))
    expect(AutoModels.familyAndVersion("haiku")! == ("haiku", []))
    expect(AutoModels.familyAndVersion("claude-3-5-sonnet-20241022") == nil)
    expect(AutoModels.familyAndVersion("") == nil)

    // In the menu and in Settings, Auto comes first.
    let choices = ModelCatalog.choices(listed: today, auto: picked)
    expectEqual(choices.first, ModelOption(id: "auto", title: "Auto", detail: "Quick requests use Haiku 5.5, the rest use Sonnet 5.5"))
    expectEqual(Array(choices.dropFirst()), ModelCatalog.options(listed: today))
    expect(!ModelCatalog.options(listed: today + [listed("auto", "claude-x-1", "Auto", "")]).contains { $0.id == "auto" },
           "a model Claude Code calls “auto” does not get mixed up with Auto")
    expectEqual(ModelCatalog.title(for: ModelCatalog.autoID, listed: today), "Auto")
    expectEqual(ModelCatalog.defaultID, ModelCatalog.autoID, "Auto is the default")
    expect(ModelCatalog.isPlausibleModelID(ModelCatalog.autoID))

    // The stored choice, once Auto is the default.
    expectEqual(ModelCatalog.startingChoice(stored: nil, movedToAuto: false), "auto", "a new install")
    expectEqual(ModelCatalog.startingChoice(stored: "sonnet", movedToAuto: false), "auto", "the default before Auto")
    expectEqual(ModelCatalog.startingChoice(stored: "sonnet", movedToAuto: true), "sonnet", "Sonnet chosen again afterwards")
    expectEqual(ModelCatalog.startingChoice(stored: "opus", movedToAuto: false), "opus", "any other choice is kept")
    expectEqual(ModelCatalog.startingChoice(stored: "haiku", movedToAuto: false), "haiku")
    expectEqual(ModelCatalog.startingChoice(stored: "claude-sonnet-5-5", movedToAuto: false), "claude-sonnet-5-5", "typed in by hand")
    expectEqual(ModelCatalog.startingChoice(stored: "auto", movedToAuto: false), "auto")
    expectEqual(ModelCatalog.startingChoice(stored: "auto", movedToAuto: true), "auto")
    expectEqual(ModelCatalog.startingChoice(stored: nil, movedToAuto: true), "auto")
    expectEqual(ModelCatalog.startingChoice(stored: "", movedToAuto: false), "auto")
    expectEqual(ModelCatalog.startingChoice(stored: "two words", movedToAuto: true), "auto")
    expectEqual(ModelCatalog.startingChoice(stored: "--dangerously-skip-permissions", movedToAuto: false), "auto")
}

private func testRequestSettings() {
    section("Settings for each request")
    let auto = AutoModels(quick: "claude-haiku-5-5", full: "claude-sonnet-5-5", quickTitle: "Haiku 5.5", fullTitle: "Sonnet 5.5")
    func settings(_ quick: Bool?, model: String = "auto", effort: EffortLevel = .medium, thinksLess: Bool = true,
                  current: ClaudeSettings? = nil) -> ClaudeSettings {
        ClaudeSettings.forRequest(quick: quick, chosenModel: model, chosenEffort: effort, thinksLess: thinksLess,
                                  auto: auto, current: current)
    }
    let haiku = "claude-haiku-5-5", sonnet = "claude-sonnet-5-5"

    // Auto, ahead of any request: the stronger model, until a request decides.
    expectEqual(settings(nil), ClaudeSettings(model: sonnet, effort: .medium, tier: nil))
    // The first request decides.
    expectEqual(settings(true), ClaudeSettings(model: haiku, effort: .low, tier: .quick))
    expectEqual(settings(false), ClaudeSettings(model: sonnet, effort: .medium, tier: .full))
    let warm = ClaudeSettings(model: sonnet, effort: .medium, tier: nil)
    expectEqual(settings(true, current: warm), ClaudeSettings(model: haiku, effort: .low, tier: .quick))
    expectEqual(settings(false, current: warm), ClaudeSettings(model: sonnet, effort: .medium, tier: .full))
    // Up, never down.
    let quickOne = ClaudeSettings(model: haiku, effort: .low, tier: .quick)
    expectEqual(settings(true, current: quickOne), quickOne)
    expectEqual(settings(false, current: quickOne), ClaudeSettings(model: sonnet, effort: .medium, tier: .full))
    let fullOne = ClaudeSettings(model: sonnet, effort: .medium, tier: .full)
    expectEqual(settings(true, current: fullOne), ClaudeSettings(model: sonnet, effort: .low, tier: .full))
    expectEqual(settings(false, current: fullOne), fullOne)
    // With the switch off, every request thinks at the chosen level.
    expectEqual(settings(true, thinksLess: false), ClaudeSettings(model: haiku, effort: .medium, tier: .quick))
    expectEqual(settings(true, effort: .high, thinksLess: false, current: fullOne).effort, .high)
    expectEqual(settings(true, effort: .high).effort, .low)
    expectEqual(settings(false, effort: .high).effort, .high)
    expectEqual(settings(true, effort: .low).effort, .low)
    // A model of the user's own choosing stays.
    expectEqual(settings(true, model: "opus"), ClaudeSettings(model: "opus", effort: .low, tier: nil))
    expectEqual(settings(false, model: "opus", current: ClaudeSettings(model: "opus", effort: .low, tier: nil)),
                ClaudeSettings(model: "opus", effort: .medium, tier: nil))
    expectEqual(settings(nil, model: "claude-opus-5-5", effort: .high), ClaudeSettings(model: "claude-opus-5-5", effort: .high, tier: nil))

    // What is sent to a running one, and what it is set to afterwards.
    var process = ClaudeProcessState(settings: warm)
    var changes = process.changes(toward: settings(true, current: process.settings))
    expectEqual(changes, [.model(haiku), .effort(.low)])
    expectEqual(process.settings.tier, .quick, "the first request has decided")
    process.apply(changes, answers: [ControlAnswer(requestID: "a", succeeded: true, error: nil, model: haiku),
                                     ControlAnswer(requestID: "b", succeeded: true, error: nil, model: nil)])
    expectEqual(process.settings, ClaudeSettings(model: haiku, effort: .low, tier: .quick))
    expectEqual(process.changes(toward: settings(true, current: process.settings)), [], "nothing is sent when nothing changes")
    changes = process.changes(toward: settings(false, current: process.settings))
    expectEqual(changes, [.model(sonnet), .effort(.medium)])
    process.apply(changes, answers: [ControlAnswer(requestID: "c", succeeded: true, error: nil, model: sonnet),
                                     ControlAnswer(requestID: "d", succeeded: true, error: nil, model: nil)])
    expectEqual(process.changes(toward: settings(true, current: process.settings)), [.effort(.low)], "the model stays up")

    // Turned down: carried on without, and not asked again.
    var refusing = ClaudeProcessState(settings: warm)
    changes = refusing.changes(toward: settings(true, current: refusing.settings))
    refusing.apply(changes, answers: [ControlAnswer(requestID: "e", succeeded: false, error: "No", model: sonnet),
                                      ControlAnswer(requestID: "f", succeeded: false, error: "No", model: nil)])
    expectEqual(refusing.settings, ClaudeSettings(model: sonnet, effort: .medium, tier: .quick))
    expect(refusing.refusedModels == [haiku] && refusing.refusesEffort && refusing.answersControls)
    expectEqual(refusing.changes(toward: settings(true, current: refusing.settings)), [])
    expectEqual(refusing.changes(toward: settings(false, current: refusing.settings)), [], "already on the stronger model")
    // Unanswered: nothing more is asked of that process.
    var silent = ClaudeProcessState(settings: warm)
    changes = silent.changes(toward: settings(true, current: silent.settings))
    silent.apply(changes, answers: [nil, nil])
    expect(!silent.answersControls && silent.settings.model == sonnet)
    expectEqual(silent.changes(toward: settings(false, current: silent.settings)), [])
    var partly = ClaudeProcessState(settings: warm)
    changes = partly.changes(toward: settings(true, current: partly.settings))
    partly.apply(changes, answers: [ControlAnswer(requestID: "g", succeeded: true, error: nil, model: haiku)])
    expect(partly.settings.model == haiku && partly.settings.effort == .medium && !partly.answersControls,
           "an answer that is missing counts as unanswered")

    // A switch answered with an error goes by the model the answer names: Claude Code 2.1.353
    // notes that its fixed error can follow a switch that went through, and names the model for that.
    func failed(_ model: String?) -> ControlAnswer { ControlAnswer(requestID: "h", succeeded: false, error: "set_model failed", model: model) }
    var applied = ClaudeProcessState(settings: warm)
    applied.apply([.model(haiku)], answers: [failed(haiku)])
    expect(applied.settings.model == haiku && applied.refusedModels.isEmpty, "an error that names the new model: it switched")
    expectEqual(applied.changes(toward: settings(false, current: applied.settings)), [.model(sonnet)],
                "so a bigger request asks for the stronger model again")
    var stayed = ClaudeProcessState(settings: warm)
    stayed.apply([.model(haiku)], answers: [failed(sonnet)])
    expect(stayed.settings.model == sonnet && stayed.refusedModels == [haiku], "an error that names the old model: it stayed")
    var unnamed = ClaudeProcessState(settings: warm)
    unnamed.apply([.model(haiku)], answers: [failed(nil)])
    expect(unnamed.settings.model == sonnet && unnamed.refusedModels == [haiku], "an error that names none: it stayed")
    var elsewhere = ClaudeProcessState(settings: warm)
    elsewhere.apply([.model(haiku)], answers: [failed("claude-opus-5-5")])
    expect(elsewhere.settings.model == "claude-opus-5-5" && elsewhere.refusedModels == [haiku], "an error that names a third model")
    expectEqual(elsewhere.changes(toward: settings(false, current: elsewhere.settings)), [.model(sonnet)], "which a bigger request moves away from")
    let aliases = [ListedModel(value: "haiku", resolvedModel: "claude-haiku-5-5", displayName: "Haiku", description: "")]
    var alias = ClaudeProcessState(settings: warm)
    alias.apply([.model("haiku")], answers: [failed("claude-haiku-5-5")], listed: aliases)
    expect(alias.settings.model == "haiku" && alias.refusedModels.isEmpty, "a name Claude Code lists, and the exact model it stands for")

    // What it reads back counts.
    var read = ClaudeProcessState(settings: warm, readsBack: true)
    changes = read.changes(toward: settings(true, current: read.settings))
    read.apply(changes, answers: [ControlAnswer(requestID: "i", succeeded: true, error: nil, model: haiku),
                                  ControlAnswer(requestID: "j", succeeded: true, error: nil, model: nil)])
    var said = read.takeReadBack(ControlAnswer(requestID: "k", succeeded: true, error: nil, model: haiku, effort: "low"), after: changes)
    expect(said.isEmpty && read.settings == ClaudeSettings(model: haiku, effort: .low, tier: .quick) && !read.refusesEffort,
           "as expected: \(said)")
    // Agreed to think less, but did not.
    var stubborn = ClaudeProcessState(settings: warm, readsBack: true)
    changes = stubborn.changes(toward: settings(true, current: stubborn.settings))
    stubborn.apply(changes, answers: [ControlAnswer(requestID: "l", succeeded: true, error: nil, model: haiku),
                                      ControlAnswer(requestID: "m", succeeded: true, error: nil, model: nil)])
    said = stubborn.takeReadBack(ControlAnswer(requestID: "n", succeeded: true, error: nil, model: haiku, effort: "medium"), after: changes)
    expect(stubborn.settings.effort == .medium && stubborn.refusesEffort && said.count == 1, "\(said)")
    expectEqual(stubborn.changes(toward: settings(true, current: stubborn.settings)), [], "and is not asked again")
    // Says it runs another model than it agreed to.
    var moved = ClaudeProcessState(settings: warm, readsBack: true)
    changes = moved.changes(toward: settings(true, current: moved.settings))
    moved.apply(changes, answers: [ControlAnswer(requestID: "o", succeeded: true, error: nil, model: haiku),
                                   ControlAnswer(requestID: "p", succeeded: true, error: nil, model: nil)])
    _ = moved.takeReadBack(ControlAnswer(requestID: "q", succeeded: true, error: nil, model: sonnet, effort: "low"), after: changes)
    expectEqual(moved.settings.model, sonnet)
    // With a model of the user's own choosing, only the thinking is taken: its name need not be an exact one.
    var own = ClaudeProcessState(settings: ClaudeSettings(model: "opus", effort: .medium, tier: nil), readsBack: true)
    changes = own.changes(toward: settings(true, model: "opus", current: own.settings))
    own.apply(changes, answers: [ControlAnswer(requestID: "r", succeeded: true, error: nil, model: nil)])
    said = own.takeReadBack(ControlAnswer(requestID: "s", succeeded: true, error: nil, model: "claude-opus-5-5[1m]", effort: "low"), after: changes)
    expect(own.settings == ClaudeSettings(model: "opus", effort: .low, tier: nil) && said.isEmpty, "\(own.settings) \(said)")
    // One that cannot say is not asked again; one that does not answer is asked nothing more.
    var cannot = ClaudeProcessState(settings: warm, readsBack: true)
    said = cannot.takeReadBack(ControlAnswer(requestID: "t", succeeded: false, error: "Unknown request", model: nil), after: [])
    expect(!cannot.readsBack && cannot.answersControls && said.count == 1)
    var quiet = ClaudeProcessState(settings: warm, readsBack: true)
    _ = quiet.takeReadBack(nil, after: [])
    expect(!quiet.answersControls)
    // A level it names that the app does not know.
    var unknown = ClaudeProcessState(settings: warm, readsBack: true)
    changes = unknown.changes(toward: settings(true, current: unknown.settings))
    unknown.apply(changes, answers: [ControlAnswer(requestID: "u", succeeded: true, error: nil, model: haiku),
                                     ControlAnswer(requestID: "v", succeeded: true, error: nil, model: nil)])
    _ = unknown.takeReadBack(ControlAnswer(requestID: "w", succeeded: true, error: nil, model: haiku, effort: "max"), after: changes)
    expect(unknown.refusesEffort, "a change of thinking that did not happen is not asked for again")

    // An answer that comes late: it does answer, and what it says counts.
    var slow = ClaudeProcessState(settings: warm, readsBack: true)
    changes = slow.changes(toward: settings(true, current: slow.settings))
    slow.apply(changes, answers: [nil, nil])
    expect(!slow.answersControls && slow.settings.model == sonnet)
    slow.takeLateAnswer(ControlAnswer(requestID: "x", succeeded: true, error: nil, model: haiku), to: ClaudeStream.modelRequest(haiku))
    expect(slow.answersControls && slow.settings.model == haiku, "the late switch is known")
    expectEqual(slow.changes(toward: settings(false, current: slow.settings)), [.model(sonnet)],
                "so the next bigger request moves it back up (the thinking it did not answer stays as it was known)")
    slow.takeLateAnswer(ControlAnswer(requestID: "y", succeeded: true, error: nil, model: nil), to: ClaudeStream.effortRequest(.low))
    expectEqual(slow.settings.effort, .low)
    slow.takeLateAnswer(ControlAnswer(requestID: "z", succeeded: true, error: nil, model: haiku, effort: "high"), to: ClaudeStream.settingsRequest())
    expectEqual(slow.settings, ClaudeSettings(model: haiku, effort: .high, tier: .full))
    var lateRefusal = ClaudeProcessState(settings: warm)
    lateRefusal.apply([.model(haiku)], answers: [nil])
    lateRefusal.takeLateAnswer(failed(sonnet), to: ClaudeStream.modelRequest(haiku))
    expect(lateRefusal.answersControls && lateRefusal.settings.model == sonnet && lateRefusal.refusedModels == [haiku])
    lateRefusal.takeLateAnswer(ControlAnswer(requestID: "?", succeeded: true, error: nil, model: nil), to: ["subtype": "something_else"])
    expect(lateRefusal.answersControls && lateRefusal.settings.model == sonnet, "an answer to something else changes nothing")

    // The same model, named two ways.
    expect(ModelCatalog.sameModel("claude-haiku-5-5", "claude-haiku-5-5", listed: []))
    expect(ModelCatalog.sameModel("Claude-Haiku-5-5", "claude-haiku-5-5", listed: []))
    expect(ModelCatalog.sameModel("haiku", "claude-haiku-5-5", listed: aliases))
    expect(ModelCatalog.sameModel("claude-haiku-5-5", "haiku", listed: aliases))
    expect(!ModelCatalog.sameModel("haiku", "claude-haiku-5-5", listed: []))
    expect(!ModelCatalog.sameModel("claude-sonnet-5-5", "claude-haiku-5-5", listed: aliases))
    expect(!ModelCatalog.sameModel("claude-opus-5-5", "claude-opus-5-5[1m]", listed: []), "a larger memory is another model to Claude Code")
}

private func testAutoRefusals() {
    section("Models Auto leaves alone")
    let now = Date()
    expectEqual(AutoRefusals.current(nil, now: now), [])
    expectEqual(AutoRefusals.current(["claude-haiku-5-5"], now: now), [], "an older way of storing it is not read")
    let stored = AutoRefusals.adding("claude-haiku-5-5", to: nil, now: now)
    expectEqual(AutoRefusals.current(stored, now: now), ["claude-haiku-5-5"])
    expectEqual(AutoRefusals.current(stored, now: now.addingTimeInterval(6 * 24 * 60 * 60)), ["claude-haiku-5-5"], "for a while")
    expectEqual(AutoRefusals.current(stored, now: now.addingTimeInterval(AutoRefusals.lifetime + 1)), [], "but not for ever")
    expectEqual(AutoRefusals.current(stored, now: now.addingTimeInterval(-AutoRefusals.lifetime - 1)), [],
                "nor when the clock was set back a long way")
    let two = AutoRefusals.adding("claude-haiku-4-5", to: stored, now: now.addingTimeInterval(60))
    expectEqual(AutoRefusals.current(two, now: now.addingTimeInterval(120)), ["claude-haiku-5-5", "claude-haiku-4-5"])
    let later = AutoRefusals.adding("claude-haiku-6", to: two, now: now.addingTimeInterval(AutoRefusals.lifetime + 30))
    expectEqual(Set(later.keys), ["claude-haiku-4-5", "claude-haiku-6"], "what has run out is left out")
    expectEqual(AutoModels.pick(from: [], avoiding: AutoRefusals.current(stored, now: now)).quick, "sonnet")
}

private func testRestartPolicy() {
    section("Keeping Claude Code ready")
    let now = Date()
    expect(ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: true, signedOut: false, earlierRestarts: [], now: now))
    expect(!ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: false, signedOut: false, earlierRestarts: [], now: now),
           "one that never got as far as answering would most likely fail again")
    expect(!ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: true, signedOut: true, earlierRestarts: [], now: now))
    let recent = [now.addingTimeInterval(-30), now.addingTimeInterval(-120)]
    expect(ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: true, signedOut: false, earlierRestarts: recent, now: now))
    expect(!ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: true, signedOut: false,
                                                            earlierRestarts: recent + [now.addingTimeInterval(-5)], now: now),
           "not over and over")
    let longAgo = (1...5).map { now.addingTimeInterval(-ClaudeRestartPolicy.window - Double($0)) }
    expect(ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: true, signedOut: false, earlierRestarts: longAgo, now: now),
           "what happened long ago does not count")
}
