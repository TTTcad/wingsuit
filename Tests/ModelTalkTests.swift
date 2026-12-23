import Foundation

// Unit tests for what the name of a model is about: Wingsuit's own, or something Claude has asked, works on or has written.

private func option(_ title: String, _ id: String, earlier: Bool = false) -> ModelOption { ModelOption(id: id, title: title, detail: "", isEarlierVersion: earlier) }
private let offered = [option("Auto", ModelCatalog.autoID), option("Sonnet 5.6", "sonnet"), option("Opus 5.6", "opus"), option("Haiku 5.5", "haiku"), option("Fable 5.2", "fable"),
                       option("Opus 5.5", "claude-opus-5-5", earlier: true), option("Sonnet 5.5", "claude-sonnet-5-5", earlier: true)]

private enum Moment: String {
    case idle = "with nothing going on", replied = "right after a reply", asked = "after a question", working = "while Claude works", waiting = "with a step on the screen"
}

/// Whether Wingsuit does it itself, told as the app tells it.
private func isDoneHere(_ text: String, _ moment: Moment, user: String, claude: String, attached: Bool = false) -> Bool {
    var context = InstantTestMac.context()
    context.models = offered
    guard let request = InstantParser.parse(text, knowing: context) else { return false }
    let hasAsked = moment == .asked && DoneNotice.question(in: claude) != nil, hasReplied = moment == .replied || moment == .asked
    let questions = ModelTalk.questions(in: claude)
    let talk = ModelTalk(exchange: user + "\n" + claude, question: hasAsked || hasReplied && !questions.isEmpty ? questions : nil, told: claude,
                         isIdle: moment != .working && moment != .waiting, offered: offered)
    return InstantRules.allows(request, in: .init(isWorking: moment == .working, isWaitingForUser: moment == .waiting, claudeAsked: hasAsked, talk: talk,
                                                  claudeJustReplied: hasReplied, hasAttachments: attached))
}

private func check(_ moment: Moment, _ user: String = "", _ claude: String = "", attached: Bool = false, here: String = "", forClaude: String = "") {
    func phrases(_ list: String) -> [String] { list.split(whereSeparator: { $0 == "|" || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    for (list, expected) in [(here, true), (forClaude, false)] {
        for phrase in phrases(list) {
            expect(isDoneHere(phrase, moment, user: user, claude: claude, attached: attached) == expected,
                   "“\(phrase)” is \(expected ? "done here" : "for Claude") \(moment.rawValue): “\(user)” – “\(claude)”")
        }
    }
}

func testModelTalk() {
    section("Models: whose “use Opus” is about")
    let unmistakable = "switch Wingsuit to Opus|use Opus in Wingsuit|change Wingsuit's model to Haiku|passe à Opus dans Wingsuit"
    check(.idle, here: """
        switch to Opus|use Opus|use Haiku|switch to Haiku|change to Haiku|go back to Sonnet|use Sonnet instead|switch to Fable|switch to Auto|switch back to Auto|switch to the latest Sonnet
        yes, use Opus|ok, switch to Opus|passe à Opus|utilise Haiku|passe à Auto|reviens à Auto|passe au dernier Sonnet|oui, passe à Opus|passe en mode Opus|change de modèle, Opus|\(unmistakable)
        """, forClaude: """
        passe en mode auto|passe au mode auto|passe en auto|bascule en auto|bascule en mode auto|reviens en mode auto|repasse en auto|change en auto|switch to mode auto|passe sur auto
        passe du modèle Haiku|change le modèle de Haiku|change le modèle du Haiku|passe du modèle Sonnet|use haiku one|go back to sonnet one|switch to haiku one|switch to Opus one
        """)

    // What Claude has just written.
    for (user, claude) in [("Write a sonnet about my cat.", "Soft paws at dawn.\nThe end."), ("Écris trois haïkus sur la neige", "Voici.\n1. Neige du matin\n2. Neige du soir\n3. Plus de neige"),
                           ("Tell me a fable", "A fox saw some grapes."), ("Write me a poem", "Snow falls."), ("Write lyrics about snow", "Snow falls on the town."),
                           ("Recite Sonnet 18", "Shall I compare thee to a summer’s day.")] {
        check(.replied, user, claude, here: """
            switch to Opus|use Opus|switch to Auto|switch to the Haiku model|switch to Haiku 5.5|switch to Claude Haiku|passe au modèle Haiku|passe à Opus|\(unmistakable)
            """, forClaude: """
            change to haiku|switch to haiku|use haiku|go back to sonnet|use haiku one|utilise le dernier haïku|reviens au dernier sonnet|utilise haïku|passe à haïku|use the new sonnet
            """)
    }
    for (user, claude) in [("What model are you?", "Sonnet 5.6, made by Anthropic."), ("Which is quicker, Haiku or Opus?", "Haiku is."), ("What’s the weather?", "Sunny."), ("Quel modèle utilises-tu ?", "Sonnet 5.6."),
                           ("What is Haiku good at?", "It is Claude at its quickest.")] {
        check(.replied, user, claude, here: "switch to Haiku|use Haiku|switch to Opus|go back to Sonnet|passe à Haiku|switch to Auto")
    }

    // The answer to a question that is open, or leaves a choice.
    for (user, claude) in [("Write a poem about snow in Notes.", "Sure. What style would you like?"), ("Change how the Mac looks", "Which appearance do you want?"),
                           ("Export this", "Which audio codec should I export with?"), ("Export this", "Should it be MP3 or something better?"), ("Fais un résumé", "Tu préfères une liste ou un tableau ?"),
                           ("Exporte ça", "Quel format veux-tu ?"), ("Exporte ça", "Dans quoi je l’exporte ?"), ("Exporte ça", "Qu’est-ce que tu veux comme format ?"), ("Name it", "What would you like to call it?"),
                           ("It broke", "What should I do?"), ("Name it", "What should it be called? I can also pick a name. Shall I?")] {
        check(.asked, user, claude, here: "switch to the Opus model|switch to Opus 5.6|passe au modèle Opus|set the model to Auto|volume up|\(unmistakable)", forClaude: """
            use haiku|use Opus|switch to Opus|use sonnet|switch to auto|utilise haïku|passe à Auto|utilise Opus|yes, use haiku|use Opus instead
            """)
    }
    // Also where the question isn't the end of it, for as long as Claude has just replied.
    for (user, claude) in [("Export this song", "Which audio codec should I use?\n- AAC\n- Opus\n- MP3"), ("Export this song", "Which codec should I use? Tell me and I’ll go on."),
                           ("Exporte la chanson", "Quel format veux-tu ?\n1. MP3\n2. Opus")] {
        check(.replied, user, claude, here: "switch to the Opus model|volume up|\(unmistakable)", forClaude: "use Opus|switch to Opus|passe à Opus|use Haiku|yes, use the Opus model")
    }
    // Nor does it take an “or” to leave a choice.
    for (user, claude) in [("Export this song", "Should I export it as MP3?"), ("Change the look", "Should I turn on Dark Mode?"), ("Exporte ça", "Dois-je utiliser le format MP3 ?")] {
        check(.asked, user, claude, here: "switch to the Opus model|volume up|\(unmistakable)", forClaude: "use Opus|switch to Auto|passe à Auto|utilise Opus")
    }
    // “Anything else?” asks for nothing, whatever it goes on with.
    for claude in ["Done. Anything else?", "It’s sent. Is there anything else you want to know or do?", "Done. Need more help with it or something else? Just ask."] {
        check(.asked, "Send it", claude, here: "switch to Opus|use Haiku|switch to Auto|passe à Opus|ok, switch to Opus")
    }
    // A yes or a no isn't given by naming a model.
    for (user, claude) in [("Rename my files", "I found 12 files. Should I rename them all?"), ("What model are you?", "Sonnet 5.6. Want me to look something up?"), ("Continue", "Veux-tu que je continue ?"),
                           ("Hi", "Done. What can I do for you now?"), ("Hi", "Hello! How can I help you today?"), ("Hi", "Hi. What would you like me to do next?"), ("Salut", "Que puis-je faire pour toi ?"),
                           ("Salut", "Comment puis-je t’aider aujourd’hui ?"), ("Salut", "Qu’est-ce que je peux faire pour vous ?")] {
        check(.asked, user, claude, here: """
            switch to Opus|use Opus|use Haiku|switch to Auto|passe à Sonnet|passe à Opus|so, switch to Opus|hey, switch to Opus|can you switch to Opus?|please switch to Opus|okay Wingsuit, switch to Opus
            bon, passe à Opus|please mute|volume up|turn the volume down, okay?|turn the volume down, right now|switch to Opus, okay?|baisse le son, d'accord ?|\(unmistakable)
            """, forClaude: """
            Yes, and use Opus|OK, switch to Opus|sure, use Haiku|yeah, switch to Auto|right, switch to Opus|alright, use the Opus model|go ahead and switch to Opus|yes, and turn the volume up|ok, mute
            Oui, passe à Opus|ouais, utilise Opus|d'accord, passe à Opus|vas-y, passe à Opus|oui, et monte le son|yes, switch Wingsuit to Opus|use Opus instead|ok, turn the volume down, okay?|turn the volume up, and yes
            """)
    }
    // With no question open, a yes is only a manner of speaking.
    check(.working, "Tidy up my downloads", here: "ok, switch to Opus|yes, use Haiku|okay, volume up|oui, passe à Opus")

    // What was asked is about models.
    for (user, claude) in [("Make a table", "Should I put Opus or Sonnet in it?"), ("Write a Python script that asks Claude a question.", "Which version of Claude should it use?"), ("Write a script", "Should it use a small model?"),
                           ("Compare Opus and Haiku", "Opus thinks more, Haiku is quicker. Want me to use one of them?"), ("Écris un script", "Quel modèle d’IA dois-je utiliser ?"), ("Write a script", "Which LLM should it call?")] {
        check(.asked, user, claude, here: unmistakable, forClaude: "use Opus|switch to Opus|use the Opus model|use Opus 5.5|use Haiku|utilise Opus|passe au modèle Opus")
    }

    // While Claude works, another model comes next, unless it may be about that work.
    for user in ["Tidy up my downloads", "Make a 3D model of a chair in Blender", "Ouvre le modèle de facture", "J’ai ouvert le modèle de facture, remplis-le", "Move the cursor to the left", "Hey Claude, close the window"] {
        for moment in [Moment.working, .waiting] {
            check(moment, user, here: """
                switch to Opus|use Opus|use Haiku|switch to Sonnet|change to Fable|switch to Auto|go back to Auto|switch to the Opus model|passe à Opus|utilise Sonnet|passe à Auto|\(unmistakable)
                """, forClaude: "use Opus instead|use Haiku instead|utilise plutôt Opus|use Opus too|use Opus as well|use Opus too, please")
        }
    }
    // Opus is a kind of sound file as well.
    for user in ["Convert this song to MP3", "Export the audio with another codec"] {
        for moment in [Moment.working, .waiting] { check(moment, user, here: "switch to the Opus model|use Haiku|switch to Auto|\(unmistakable)", forClaude: "use Opus|switch to Opus|utilise Opus") }
    }
    check(.working, "Tidy up my downloads", here: "use the Opus model instead|use Opus instead of Sonnet")
    for user in ["Open the Claude app and start a new chat", "Go to claude.ai and start a chat", "Open Cursor and fix the bug", "Pick a faster one in ChatGPT", "Change the AI model in this app", "Compare Sonnet with the others",
                 "Write a Python script that asks Claude a question", "Ouvre Claude et commence une discussion", "Quel modèle d’IA est le plus rapide ?", "Try it in LM Studio",
                 "Put this in the Claude chat", "Demande à Claude de le résumer", "Add a chatbot to my website"] {
        check(.working, user, here: unmistakable, forClaude: "use Opus|switch to Opus|switch to Haiku|use the Opus model|switch to Opus 5.5|passe à Opus|utilise le modèle Opus")
    }
    for user in ["Write a poem about snow", "Écris une histoire sur un chat", "Write an email to my sister", "Rédige un mot pour Julie", "Find two sonnets by Shakespeare"] {
        check(.working, user, here: "switch to Opus|use Opus|switch to the Haiku model|use Haiku 5.5|switch to Auto|passe à Opus|\(unmistakable)", forClaude: "use haiku|use haiku instead|switch to sonnet|change to haiku|utilise haïku")
    }
    check(.working, "Set the white balance to automatic in Photos", here: "switch to Opus|set the model to Auto|use Haiku", forClaude: "switch to Auto|passe à Auto|go back to Auto")
    check(.waiting, "Show me how to change the appearance", "Click Light, Dark or Auto.", here: "switch to Opus|use Haiku|set the model to Auto", forClaude: "switch to Auto|passe à Auto")

    // Claude has said how to change the model: whoever then says just that isn't sent round in circles.
    check(.replied, "Write a sonnet about snow, then use Haiku", "Here it is. To change the model, say “switch to Haiku”.", here: "switch to Haiku|passe à Haiku|switch to Opus", forClaude: "go back to sonnet")
    check(.asked, "Use Opus for the table", "I can’t change the model I run on. Once I’m done, say \"switch to Opus\". Which color should the table be?", here: "switch to Opus", forClaude: "switch to Haiku|yes, switch to Opus")
    check(.working, "Compare Opus and Sonnet", "Dis «\u{00A0}passe à Opus\u{00A0}» quand j’aurai fini.", here: "passe à Opus", forClaude: "passe à Sonnet")
    check(.asked, "Fix the script", "Should I switch to Opus in the script?", forClaude: "switch to Opus|use Opus|yes, switch to Opus")

    // Said a while ago, and with more since, it still holds.
    check(.working, "Write a story, and use Haiku for it", "I can’t change my model. Once I’m done, say something like “switch to Haiku”.\nI’ll write the story now.", here: "switch to Haiku|passe à Haiku",
          forClaude: "switch to Sonnet")
    // What is on the screen is nothing to say.
    check(.working, "Pick a faster one in the Claude app", "I clicked “Switch to Haiku”.", here: unmistakable, forClaude: "switch to Haiku|use Haiku")

    let example = "switch Wingsuit to Opus"
    expect(Prompts.system.contains("You can't change which Claude model you run on") && Prompts.system.contains("\"\(example)\""), "Claude is told what the user can say")
    check(.replied, "Use Opus", "I can’t do that myself, but once I’m done you can say \"\(example)\", or choose it in the model menu.", here: "\(example)|switch to Opus")
    // It is always understood, wherever Claude says so.
    for moment in [Moment.idle, .replied, .asked, .working, .waiting] {
        check(moment, "Compare Opus and Sonnet in a poem", "Which model should be first?", here: "\(example)|passe Wingsuit à Opus|switch Wingsuit to Haiku|passe Wingsuit à Haiku|switch Wingsuit to auto")
    }

    // What is attached stays for the next request. A poem's name may be about it.
    check(.idle, attached: true, here: "switch to Opus|use Opus|switch to Auto|switch to the Haiku model|switch to Haiku 5.5|passe à Opus|passe au modèle Sonnet|\(unmistakable)",
          forClaude: "use haiku|use sonnet|switch to haiku|utilise haïku|volume up|switch to Opus and set the volume to 30")

    // An app or a site that has models of its own.
    check(.idle, here: """
        open Notes and switch to Opus|ouvre Notes et passe à Opus|switch to Opus and open Safari|switch to Opus and open Claude|set the volume to 30 and switch to Opus|open Claude and switch Wingsuit to Opus
        """, forClaude: """
        open Claude and switch to Opus|open Claude and use the Opus model|ouvre Claude et passe à Opus|go to claude.ai and switch to Opus|open Safari and switch to Opus|open Terminal and use Opus
        open a new tab and switch to Opus|open Chrome, then use the Opus model|go to YouTube and switch to Opus|open Visual Studio Code and use Sonnet 5.5|open Claude and switch to Auto
        """)
    for (name, id, expected) in [("Claude", "com.anthropic.claudefordesktop", true), ("ChatGPT", "com.openai.chat", true), ("Cursor", "com.todesktop.230313mzl4w4u92", true), ("Terminal", "com.apple.Terminal", true),
                                 ("Visual Studio Code", "com.microsoft.VSCode", true), ("PyCharm", "com.jetbrains.pycharm", true), ("Safari", "com.apple.Safari", true), ("LM Studio", "ai.elementlabs.lmstudio", true),
                                 ("Notes", "com.apple.Notes", false), ("Calendar", "com.apple.iCal", false), ("Mail", "com.apple.mail", false), ("Finder", InstantApp.finderID, false), ("Pages", "com.apple.iWork.Pages", false)] {
        expectEqual(InstantModels.areChosen(in: InstantApp(bundleID: id, name: name)), expected, name)
    }

    expectEqual(ModelTalk.questions(in: "I like Opus 5.6. Which one? Or this?\nDone. (Shall I go on?)\nBye"), "Which one?\nOr this?\n(Shall I go on?")
    expectEqual(ModelTalk.questions(in: "Done."), "")
    expectEqual(ModelTalk.questions(in: "Done. Anything else?"), "")

    // “Use Sonnet instead”, right after “switch to Haiku”, is about that.
    var context = InstantTestMac.context()
    context.models = offered
    for text in ["use Sonnet instead", "utilise plutôt Sonnet"] {
        guard let request = InstantParser.parse(text, knowing: context) else { expect(false, text); continue }
        for isWorking in [true, false] {
            let talk = ModelTalk(hasAsked: !isWorking)
            expect(InstantRules.allows(request, in: .init(isWorking: isWorking, claudeAsked: !isWorking, talk: talk, choseModelLast: true)), text)
            expect(!InstantRules.allows(request, in: .init(isWorking: isWorking, claudeAsked: !isWorking, talk: talk)), text)
        }
    }

    // A name without a version, of several words, is one like the others.
    let preview = option("Mythos Preview", "claude-mythos-preview")
    context.models = offered + [preview]
    if let request = InstantParser.parse("use Mythos Preview", knowing: context) {
        expect(InstantRules.allows(request, in: .init()) && InstantRules.allows(request, in: .init(isWorking: true)))
        expect(!InstantRules.allows(request, in: .init(claudeAsked: true, talk: ModelTalk(isAboutModels: true, hasAsked: true, asksWhich: true))), "“Opus or Mythos Preview?”")
    } else {
        expect(false, "“use Mythos Preview” is understood")
    }
}
