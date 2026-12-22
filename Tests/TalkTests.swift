import Foundation

/// Talking to Claude while it works: what the words mean, when Claude gives way, and how they reach it.
func runTalkTests() {
    section("What is said while Claude works")
    do {
        func said(_ words: String, question: Bool = false) -> SaidWhileWorking {
            SaidWhileWorking.of(words, question: question ? "Send this email to Sam" : nil)
        }
        expectEqual(said(""), .nothing)
        expectEqual(said(" \n"), .nothing)
        for words in ["stop", "Stop.", "STOP!", "cancel", "Cancel that.", "never mind", "Never mind, thanks", "Nevermind", "arrête",
                      "Arrête !", "arrête ça", "annule", "Annule.", "stop it", "please stop", "stop please", "no, stop", "wait, stop",
                      "Stop everything", "stop right there", "stop, Claude", "Claude, stop", "arrête tout", "arrête-toi", "no wait, never mind",
                      "arrête s'il te plaît", "forget it", "forget that", "laisse tomber", "basta", "detente", "halt sofort"] {
            expectEqual(said(words), .stop, "“\(words)” alone stops Claude")
        }
        for words in ["wait", "Wait!", "no, wait", "Oh wait", "no wait wait", "please wait", "wait a second"] {
            expectEqual(said(words), .addition(words), "“\(words)” is how a correction begins: nothing is stopped, and Claude hears it")
            expectEqual(said(words, question: true), .addition(words), "also with a question on screen, which it doesn't allow")
        }
        for words in ["no, the other one", "No", "yes", "ok", "wait, the other one", "stop the music", "Stop at the second one",
                      "cancel the second order", "never mind the title, change the date", "use the blue one", "not that one",
                      "non, l'autre", "arrête la musique", "annule la deuxième", "para mañana", "right there", "everything",
                      "don't stop", "Claude", "here", "tout"] {
            expectEqual(said(words), .addition(words), "“\(words)” is for Claude")
        }
        expectEqual(said("  the other one \n"), .addition("the other one"), "without the space around it")

        // With Claude's question on screen.
        for words in ["yes", "Yes.", "OK", "Okay!", "go ahead", "Go ahead.", "do it", "oui", "Oui !", "vas-y", "Vas y", "yeah", "sure",
                      "yes, go ahead", "Yes yes", "ok, do it", "yes please", "Please do", "oui, vas-y", "d'accord", "D\u{2019}accord",
                      "allow", "sí", "ja", "sì", "sim", "はい", "네", "好的", "o.k."] {
            expectEqual(said(words, question: true), .allow, "“\(words)” allows it")
            expect(said(words) != .allow, "“\(words)” allows nothing without a question it answers")
        }
        for words in ["no", "No.", "don't", "Don\u{2019}t", "dont", "non", "Non !", "nope", "do not", "don't do it", "no, don't",
                      "Please don't", "no thanks", "non merci", "not now", "ne fais pas ça", "nein", "nee", "não", "いいえ", "だめ", "不要"] {
            expectEqual(said(words, question: true), .dontAllow, "“\(words)” does not")
        }
        for words in ["yes, but to Sam", "no, send it to Sam instead", "ok what does it say", "ahead", "do it later", "yes no",
                      "merci", "yes and then close it", "do", "yesterday", "okay so the thing is", "Okay, but change the subject first",
                      "Yes, to Alex", "yes, only to Sam", "to Sam", "send it to Alex", "don't send it", "Send it to Sam", "it", "absolutely not",
                      "of course not", "natürlich nicht", "bien sûr que non", "No, that's OK", "right there", "not good", "Sam"] {
            expectEqual(said(words, question: true), .addition(words), "“\(words)” is more than an answer, or none")
        }
        // Nearly a yes. It allows nothing, but it isn't taken for a no either.
        for words in ["Yes, send it", "Yes, that's fine", "Sounds good", "Looks good.", "I said yes", "yes, send it to Sam", "go ahead and send it",
                      "Send it", "Send this.", "please send it", "Send it, Claude", "That's OK", "of course", "Fine", "go", "please", "Yes, you can send it now",
                      "yes yes yes yes yes yes yes yes yes yes yes", "certo", "Prima!"] {
            expectEqual(said(words, question: true), .almostAllow, "“\(words)” is nearly a yes")
            expect(said(words) != .almostAllow, "“\(words)” is for Claude without a question it answers")
        }
        for (words, question) in [("Oui, envoie-le", "Envoyer ce courriel à Sam"), ("oui, tu peux l'envoyer", "Envoyer ce courriel à Sam"),
                                  ("Sí, envíalo", "Enviar este correo a Sam"), ("Yes, sending it is fine", "Send this email to Sam"),
                                  ("Click it", "Click “Send”"), ("yes, delete them", "Delete the 3 files in Old Drafts")] {
            expectEqual(SaidWhileWorking.of(words, question: question), .almostAllow, "“\(words)” to “\(question)”")
        }
        for (words, question) in [("Oui, mais à Alex", "Envoyer ce courriel à Sam"), ("Yes, don't save", "Close without saving, don't save the changes"),
                                  ("delete the old ones", "Delete the 3 files in Drafts"), ("Yes, send it", "")] {
            expectEqual(SaidWhileWorking.of(words, question: question), .addition(words), "“\(words)” to “\(question)”")
        }
        // Who it is said to, and an “um” before it, change nothing about an answer.
        for words in ["Yes Claude", "Um, yes", "Oh, OK", "Hey Claude, go ahead", "well, yes"] { expectEqual(said(words, question: true), .allow, words) }
        for words in ["No Claude", "Oh no", "Um, don't"] { expectEqual(said(words, question: true), .dontAllow, words) }
        for words in ["Claude", "um", "hey"] { expectEqual(said(words, question: true), .addition(words), words) }
        for words in ["stop", "cancel", "never mind", "arrête", "annule", "stop everything"] {
            expectEqual(said(words, question: true), .stop, "“\(words)” stops everything, also with a question on screen")
        }
        for answer in ApprovalPhrase.yes { expect(!ApprovalPhrase.no.contains(answer), "\(answer) can't mean both") }
        expect(ApprovalPhrase.yes.allSatisfy { !$0.isEmpty } && ApprovalPhrase.no.allSatisfy { !$0.isEmpty })
    }

    section("“Hey Wingsuit, stop” at once")
    do {
        for words in ["stop", "Stop, that's wrong", "please stop", "no no stop", "arrête", "Arrête tout", "halt",
                      "use the hey Wingsuit stop", "What's the hey Wingsuit, stop it"] {
            expectEqual(StopHeard.of(words, knowing: nil), .now, "“\(words)” stops Claude at once")
        }
        for words in ["", "wait", "wait, the other one", "Quit Safari when you're done", "para mañana", "no", "no the other one",
                      "never", "never mind the title", "open Safari", "don't stop", "stop hey Wingsuit the other one", "please",
                      "so I wanted to stop", "cancel", "Cancel the second one", "annule la deuxième", "Claude, the other one",
                      "ok ok ok ok ok stop"] {
            expectEqual(StopHeard.of(words, knowing: nil), nil, "“\(words)” does not")
        }
        for words in ["wait, stop", "Claude, stop"] { expectEqual(StopHeard.of(words, knowing: nil), .now, "“\(words)” does") }
        for words in ["cancel", "never mind", "annule", "quit"] {
            expectEqual(SaidWhileWorking.of(words, question: nil), .stop, "but “\(words)” does, if that is all that is said")
        }
        // A short quiet is enough only after words that can mean nothing but to stop.
        for words in ["stop", "No, stop.", "Stop it", "arrête tout", "Claude, stop", "wait, stop"] {
            let quiet = SaidWhileWorking.quietThatEnds(words) ?? 9
            expect(quiet < ListeningTimings.microphoneButton.quiet && quiet > ListeningTimings.stillTalking, "after “\(words)”, a short quiet")
        }
        for words in ["Okay", "yes", "Sure", "continue", "No", "don't", "wait", "No, wait", "Oh wait", "cancel", "Cancel that", "forget that", "never mind",
                      "annule", "stop the music", "cancel the second one", ""] {
            expectEqual(SaidWhileWorking.quietThatEnds(words), nil, "after “\(words)” the usual pause: more may follow")
        }

        // Too late, once Claude is done.
        for words in ["stop", "never mind", "cancel that", "wait", "No, wait."] { expect(SaidWhileWorking.cameTooLate(words, answersQuestion: false)) }
        expect(!SaidWhileWorking.cameTooLate("wait, the other one", answersQuestion: false) && !SaidWhileWorking.cameTooLate("no", answersQuestion: false))
        expect(SaidWhileWorking.cameTooLate("yes", answersQuestion: true) && !SaidWhileWorking.cameTooLate("yes", answersQuestion: false))
        expect(!SaidWhileWorking.cameTooLate("the other one", answersQuestion: true))

        // The quiet that ends listening.
        let usual = ListeningTimings.pressOnce
        expectEqual(usual.ending(afterQuiet: nil), usual)
        expectEqual(usual.ending(afterQuiet: 1.2).quiet, 1.2)
        expectEqual(usual.ending(afterQuiet: 9), usual, "never longer than usual")
        expectEqual(usual.ending(afterQuiet: 1.2).verdict(startedAt: 0, now: 3.3, lastWordsAt: 2, lastFillerAt: nil), .done)
        expectEqual(usual.verdict(startedAt: 0, now: 3.3, lastWordsAt: 2, lastFillerAt: nil), .listen(until: 5))
    }

    section("Giving way to the user")
    do {
        var floor = Floor()
        expect(!floor.isTaken(at: 0), "with nobody saying anything, Claude goes on")
        expectEqual(floor.verdict(waitingSince: 0, now: 0), .goAhead)

        floor.talkingBegan()
        expect(floor.isTaken(at: 5))
        expectEqual(floor.verdict(waitingSince: 5, now: 5), .wait, "an action about to start waits for someone talking")
        expectEqual(floor.verdict(waitingSince: 5, now: 5 + Floor.longestWait - 0.01), .wait)
        expectEqual(floor.verdict(waitingSince: 5, now: 5 + Floor.longestWait), .goAhead, "not for ever, with no words to wait for")
        floor.heard(words: false)
        expectEqual(floor.verdict(waitingSince: 5, now: 5 + Floor.longestWait), .goAhead)
        floor.heard(words: true)
        expectEqual(floor.verdict(waitingSince: 5, now: 6), .wait)
        expectEqual(floor.verdict(waitingSince: 5, now: 5 + Floor.longestWait), .tellClaude,
                    "with words, it isn't done: Claude hears that the user is still talking")
        floor.talkingEnded()
        expect(!floor.isTaken(at: 6) && !floor.hasWords, "nothing came of it: it goes ahead")
        expectEqual(floor.verdict(waitingSince: 5, now: 6), .goAhead)
        floor.heard(words: true)
        expect(floor.isTaken(at: 7), "words that come in before the start of listening is told count too")
        floor.talkingEnded()

        // Typing in the chat.
        expect(!floor.isInTextField)
        floor.typed(at: 100)
        expect(floor.isTaken(at: 100) && floor.isTaken(at: 100 + Floor.typingLingers - 0.1), "a click in the text field: they may be thinking")
        expect(!floor.isTaken(at: 100 + Floor.typingLingers), "but not for ever")
        expect(floor.isInTextField && !floor.isTyping(at: 100 + Floor.typingLingers) && floor.isTyping(at: 105), "though the keyboard is still theirs")
        expectEqual(floor.verdict(waitingSince: 103, now: 104), .wait)
        floor.typed(at: 114)
        expectEqual(floor.verdict(waitingSince: 103, now: 116), .tellClaude, "someone who types on and on: Claude is told")
        floor.typed(at: 110)
        expect(floor.isTaken(at: 125), "a key reported late takes nothing back")
        floor.typingEnded()
        expect(!floor.isTaken(at: 126.1) && !floor.isInTextField, "once the chat has lost the keyboard, or the words went")

        // The shortcut, before Wingsuit listens or the chat has the keyboard.
        floor.shortcutPressed(at: 150)
        expect(floor.isTaken(at: 150) && floor.isTaken(at: 150.4), "from the press on")
        expect(!floor.isTaken(at: 150.1 + Floor.pressLingers), "by then it is one or the other, or nothing")
        expectEqual(floor.verdict(waitingSince: 150, now: 150.4), .wait)

        // Both at once.
        floor.typed(at: 200)
        floor.talkingBegan()
        expectEqual(floor.verdict(waitingSince: 200, now: 212), .goAhead, "talking without words counts by itself")
        floor.talkingEnded()
        expectEqual(floor.verdict(waitingSince: 200, now: 205), .wait, "and what is typed counts again afterwards")
    }

    section("Additions on their way to Claude")
    do {
        func addition(_ text: String) -> Addition { Addition(rowID: UUID(), text: text) }
        func texts(_ additions: [Addition]) -> [String] { additions.map(\.text) }

        // Taken in during the turn: Claude asks for a click, the user speaks, the click is not done.
        var queue = AdditionQueue()
        queue.begin(messageID: "R1")
        expect(queue.isSettled && queue.all.isEmpty)
        queue.called("u1", message: "m1")
        queue.add(addition("no, the other one"))
        expect(!queue.isSettled && queue.unanswered.count == 1 && !queue.areUnread, "it waits in the app")
        var message = queue.handOver(messageID: "A1")
        expectEqual(message?.id, "a1")
        expectEqual(message.map { texts($0.additions) }, ["no, the other one"])
        expect(queue.waiting.isEmpty && queue.areUnread, "Claude Code has it, and Claude hasn't read it")
        expect(queue.areOnTheirWay, "not for certain yet")
        queue.arrived("A1")
        expect(!queue.areOnTheirWay)
        expect(!queue.called("u2", message: "m1"), "another call of the same message was decided without it")
        expect(queue.areUnread && queue.isAnnounced("u2") && !queue.isAnnounced("u3"))
        queue.resultIsIn("u1")
        expect(!queue.called("u3", message: "m1"), "also one that comes once the first results are in")
        expect(!queue.claudeSpoke(message: "m1"), "nor do words say anything that are part of that message")
        queue.resultIsIn("u2")
        expect(queue.called("u4", message: "m2"), "the next message is written with it: Claude has read it")
        expect(!queue.areUnread && queue.isSettled && queue.unanswered.isEmpty)
        expect(!queue.called("u5", message: "m2"), "which is news only once")
        expectEqual(queue.turnEnded(answered: ["r1", "a1"], namesAll: true, stillQueued: 0), .isOver, "and Claude Code says so too")
        expectEqual(texts(queue.read), ["no, the other one"])
        expect(queue.handedOver.isEmpty)

        // Words after which Claude only says something.
        queue.begin(messageID: "r2")
        expect(queue.all.isEmpty, "a new request starts with none")
        queue.add(addition("shorter"))
        _ = queue.handOver(messageID: "a2")
        queue.called("u1", message: "m1")
        queue.arrived("a2")
        expect(!queue.claudeSpoke(message: "m2"), "said before the result was in")
        queue.resultIsIn("u1")
        expect(!queue.claudeSpoke(message: "m2"), "nor what is still said in that message")
        expect(queue.claudeSpoke(message: "m3"), "what it says once the result is in, it says having read them")
        expectEqual(queue.turnEnded(answered: [], namesAll: false, stillQueued: nil), .isOver, "with a Claude Code that says nothing")

        // Handed over just as a tool is done: Claude Code may have gone on without it.
        queue.begin(messageID: "r2b")
        queue.called("s1", message: "m1", isOurs: false)
        queue.add(addition("not that one"))
        _ = queue.handOver(messageID: "a2b")
        queue.resultIsIn("s1")
        queue.arrived("a2b")
        expect(!queue.called("u1", message: "m2"), "a result that came before it is known to have arrived says nothing")
        expect(queue.areUnread, "so the next action is held back once more")
        queue.resultIsIn("u1")
        expect(queue.called("u2", message: "m3") && !queue.areUnread, "and the one after isn't")
        // The first of two is due, the other isn't yet.
        queue.begin(messageID: "r2c")
        queue.called("u1", message: "m1")
        queue.add(addition("one"))
        _ = queue.handOver(messageID: "a2c")
        queue.arrived("a2c")
        queue.resultIsIn("u1")
        queue.add(addition("two"))
        _ = queue.handOver(messageID: "a2d")
        queue.arrived("a2d")
        expect(queue.called("u2", message: "m2"), "Claude has read the first")
        expect(queue.areUnread && texts(queue.unanswered) == ["two"], "but not what arrived since")
        queue.arrived("unknown")
        expect(!queue.areOnTheirWay)

        // Without the id of the message: taken to be another.
        queue.begin(messageID: "r3")
        queue.add(addition("a"))
        _ = queue.handOver(messageID: "a3")
        queue.arrived("a3")
        queue.resultIsIn("whatever")
        expect(queue.called("u1", message: nil))

        // Claude Code says it has given Claude the message.
        queue.begin(messageID: "r4")
        queue.add(addition("b"))
        _ = queue.handOver(messageID: "a4")
        expect(!queue.taken("r4") && !queue.taken("someone else's"), "not one of these")
        expect(queue.taken("A4") && !queue.areUnread, "said outright")
        expect(!queue.taken("a4"), "once")

        // The turn ends first: what waits goes then, and starts a turn of its own.
        queue.begin(messageID: "r5")
        queue.add(addition("and print it"))
        expectEqual(queue.turnEnded(answered: ["r5"], namesAll: true, stillQueued: 0), .sendWaiting)
        message = queue.handOver(messageID: "a5")
        expectEqual(message.map { texts($0.additions) }, ["and print it"])
        expect(queue.areUnread)
        queue.anotherTurnBegan()
        expect(!queue.areUnread, "what Claude does in that turn, it does having read it")
        expectEqual(queue.turnEnded(answered: ["a5"], namesAll: true, stillQueued: 0), .isOver)
        expectEqual(texts(queue.all), ["and print it"])

        // Claude Code didn't take it in during the turn after all: it starts another by itself.
        queue.begin(messageID: "r6")
        queue.add(addition("c"))
        _ = queue.handOver(messageID: "a6")
        queue.arrived("a6")
        queue.resultIsIn("u1")
        _ = queue.claudeSpoke(message: "m2")
        expectEqual(queue.turnEnded(answered: ["r6"], namesAll: true, stillQueued: 1), .anotherTurn(isSure: true), "it says one is still to come")
        expect(queue.areUnread && texts(queue.unanswered) == ["c"], "so Claude has not read it, whatever it looked like")
        queue.add(addition("d"))
        queue.anotherTurnBegan()
        expect(!queue.areUnread && !queue.isSettled && texts(queue.waiting) == ["d"], "said meanwhile, that one waits")
        expectEqual(texts(queue.unanswered), ["c", "d"], "should Claude Code end now, nothing would have come of either")
        queue.claudeSpoke(message: "m3")
        expectEqual(texts(queue.unanswered), ["d"], "until Claude says or does something")
        expectEqual(queue.turnEnded(answered: ["a6"], namesAll: true, stillQueued: 0), .sendWaiting, "until that turn is over too")
        expectEqual(texts(queue.all), ["c", "d"], "in the order they were said")

        // Neither answered nor still to come.
        queue.begin(messageID: "r7")
        queue.add(addition("e"))
        _ = queue.handOver(messageID: "a7")
        expectEqual(queue.turnEnded(answered: ["r7"], namesAll: true, stillQueued: 0), .anotherTurn(isSure: false),
                    "on its way in, or lost: it can't be told yet")
        expectEqual(texts(queue.unanswered), ["e"], "and it isn't forgotten")
        queue.begin(messageID: "r8")
        queue.add(addition("f"))
        _ = queue.handOver(messageID: "a8")
        queue.arrived("a8")
        queue.resultIsIn("u1")
        _ = queue.called("u2", message: "m2")
        expectEqual(queue.turnEnded(answered: ["r8"], namesAll: true, stillQueued: 0), .anotherTurn(isSure: false),
                    "also when it looked as if Claude had read it: a Claude Code that names what it answered is believed")
        expectEqual(texts(queue.unanswered), ["f"])
        queue.begin(messageID: "r9")
        queue.add(addition("g"))
        _ = queue.handOver(messageID: "a9")
        queue.arrived("a9")
        queue.resultIsIn("u1")
        _ = queue.claudeSpoke(message: "m2")
        expectEqual(queue.turnEnded(answered: ["r9"], namesAll: false, stillQueued: nil), .isOver, "an older one names only the request")
        expectEqual(texts(queue.read), ["g"])

        // The turn ends with an error. Claude Code names what it gave Claude then too, but Claude may never have got it.
        for (saysBack, reacts) in [(false, false), (true, false), (false, true)] {
            queue.begin(messageID: "r9b")
            queue.called("u1", message: "m1")
            queue.add(addition("too late for that"))
            _ = queue.handOver(messageID: "a9b")
            queue.arrived("a9b")
            queue.resultIsIn("u1")
            if saysBack { queue.taken("a9b") }
            if reacts { queue.claudeSpoke(message: "m2") }
            queue.add(addition("and this"))
            expectEqual(queue.turnEnded(answered: ["r9b", "a9b"], namesAll: true, stillQueued: 0, failed: true), .sendWaiting, "nothing of it starts a turn")
            expectEqual(texts(queue.unanswered), reacts ? ["and this"] : ["too late for that", "and this"],
                        reacts ? "Claude had said something about it" : "nothing came of it: it is not lost, and in order")
        }
        queue.begin(messageID: "r9c")
        queue.add(addition("tell Alex"))
        expectEqual(queue.turnEnded(answered: ["r9c"], namesAll: true, stillQueued: 0), .sendWaiting)
        _ = queue.handOver(messageID: "a9c")
        queue.anotherTurnBegan()
        expect(!queue.areUnread)
        expectEqual(queue.turnEnded(answered: ["a9c"], namesAll: true, stillQueued: 0, failed: true), .isOver)
        expectEqual(texts(queue.unanswered), ["tell Alex"], "also in a turn of its own, which had begun")
        queue.begin(messageID: "r9d")
        for (words, id) in [("one", "a9d"), ("two", "a9e")] {
            queue.add(addition(words))
            _ = queue.handOver(messageID: id)
        }
        expectEqual(queue.turnEnded(answered: ["r9d", "a9d"], namesAll: true, stillQueued: 1, failed: true), .anotherTurn(isSure: true),
                    "one that is still to come is to be withdrawn")
        expectEqual(texts(queue.unanswered), ["one", "two"])
        queue.begin(messageID: "r9e")
        queue.add(addition("i"))
        _ = queue.handOver(messageID: "a9f")
        queue.arrived("a9f")
        queue.resultIsIn("u1")
        queue.called("u2", message: "m2")
        expectEqual(queue.turnEnded(answered: [], namesAll: false, stillQueued: nil, failed: true), .isOver, "and with one that names nothing")
        expect(queue.unanswered.isEmpty, "what Claude acted on counts as read")

        // Several messages, of which the last is still to come.
        queue.begin(messageID: "r10")
        for (words, id) in [("one", "a10"), ("two", "a11"), ("three", "a12")] {
            queue.add(addition(words))
            _ = queue.handOver(messageID: id)
        }
        expectEqual(queue.turnEnded(answered: ["r10", "a10", "a11"], namesAll: true, stillQueued: 1), .anotherTurn(isSure: true))
        expectEqual(texts(queue.read), ["one", "two"])
        expectEqual(texts(queue.unanswered), ["three"])
        expect(!queue.isAllHandedOver(["a10"]) && queue.isAllHandedOver(["A12", "x"]), "withdrawn, nothing is left to start a turn")
        queue.begin(messageID: "r11")
        expect(!queue.isAllHandedOver([]) && !queue.isAllHandedOver(["a12"]), "with none handed over, there is nothing to withdraw")
        for (words, id) in [("one", "a13"), ("two", "a14")] {
            queue.add(addition(words))
            _ = queue.handOver(messageID: id)
        }
        expectEqual(queue.turnEnded(answered: [], namesAll: false, stillQueued: 1), .anotherTurn(isSure: true),
                    "an older one counts them only")
        expectEqual(texts(queue.unanswered), ["one", "two"], "nothing shows that the first was read, so it isn't taken to be")
        expectEqual(queue.turnEnded(answered: [], namesAll: false, stillQueued: 7), .anotherTurn(isSure: true), "a count that makes no sense")

        // Several said before any is handed over go together, in order.
        queue.begin(messageID: "r12")
        queue.add(addition("the blue one"))
        queue.add(addition("no, green"))
        message = queue.handOver(messageID: "a15")
        expectEqual(message.map { Prompts.addition(texts($0.additions)) }, "[added while you work]\nthe blue one\nno, green")
        expectEqual(queue.handOver(messageID: "a16"), nil, "and nothing goes twice")

        // Claude Code is gone: what it could not be handed waits again, ahead of what came since.
        queue.add(addition("and large"))
        if let message { queue.takeBack(message) }
        expectEqual(texts(queue.waiting), ["the blue one", "no, green", "and large"])
        expect(!queue.areUnread)

        // Before the request itself has gone: they go with it.
        queue.begin(messageID: "r13")
        queue.add(addition("no, Chrome"))
        let early = queue.takeForRequest()
        expectEqual(texts(early), ["no, Chrome"])
        expect(queue.isSettled && texts(queue.all) == ["no, Chrome"] && queue.takeForRequest().isEmpty)
        expectEqual(AdditionQueue.request("[mode: do] [ask: important]\nopen Safari", with: early),
                    "[mode: do] [ask: important]\nopen Safari\n\n[added while you work]\nno, Chrome")
        expectEqual(AdditionQueue.request("[mode: do]\nopen Safari", with: []), "[mode: do]\nopen Safari", "none: the message as it is")

        // A tool Claude Code runs by itself, such as a search of the web: it can be told meanwhile.
        queue.begin(messageID: "r14")
        queue.add(addition("only this year"))
        expect(!queue.canGoNow)
        queue.called("s1", message: "m1", isOurs: false)
        expect(queue.canGoNow)
        _ = queue.handOver(messageID: "a17")
        expect(!queue.canGoNow && queue.areUnread)
        queue.arrived("a17")
        queue.resultIsIn("s1")
        expect(queue.claudeSpoke(message: "m2"), "read once the search is done")
        queue.add(addition("and in French"))
        expect(!queue.canGoNow, "with the search over, the next words wait again")

        // Turns of requests given up.
        queue.begin(messageID: "r15")
        queue.add(addition("h"))
        _ = queue.handOver(messageID: "a18")
        queue.begin(messageID: "r16")
        expect(queue.isOfEarlierRequest(answered: ["r15"]) && queue.isOfEarlierRequest(answered: ["R15", "a18"]))
        expect(!queue.isOfEarlierRequest(answered: ["r16"]) && !queue.isOfEarlierRequest(answered: ["r15", "r16"]))
        expect(!queue.isOfEarlierRequest(answered: []) && !queue.isOfEarlierRequest(answered: ["unknown"]),
               "never when it can't be told: a request must not wait for ever")
        for number in 0..<200 { queue.begin(messageID: "n\(number)") }
        expect(queue.isOfEarlierRequest(answered: ["n150"]) && !queue.isOfEarlierRequest(answered: ["r15"]), "only the latest are kept")
    }

    section("Messages sent while Claude works")
    do {
        let line = ClaudeStream.userMessageLine(content: AdditionQueue.content([Addition(rowID: UUID(), text: " no, the other one ")]),
                                                id: "0f8e", whileWorking: true)
        expectEqual(line.last, 0x0A)
        let sent = try? JSONValue.parse(line)
        expectEqual(sent, [
            "type": "user", "uuid": "0f8e", "priority": "next", "origin": ["kind": "human"], "parent_tool_use_id": nil,
            "message": ["role": "user", "content": [["type": "text", "text": "[added while you work]\nno, the other one"]]],
        ], "to be read in the turn going on, as the user's own words")
        let request = try? JSONValue.parse(ClaudeStream.userMessageLine(content: [AttachmentMessage.textBlock("hi")], id: "1a"))
        expectEqual(request, ["type": "user", "uuid": "1a", "parent_tool_use_id": nil,
                              "message": ["role": "user", "content": [["type": "text", "text": "hi"]]]], "a request has only its id")
        var file = Attachment(kind: .textFile, name: "notes.txt")
        file.text = "Buy milk"
        let content = AdditionQueue.content([Addition(rowID: UUID(), text: "use this", attachments: [file]), Addition(rowID: UUID(), text: "please")])
        expectEqual(content.count, 2)
        expect(content[0]["text"]?.stringValue?.contains("notes.txt") == true, "what is attached comes first")
        expectEqual(content[1]["text"], "[added while you work]\nuse this\nplease")
        let id = ClaudeStream.newMessageID()
        expect(UUID(uuidString: id) != nil && id == id.lowercased() && id != ClaudeStream.newMessageID())

        func events(_ text: String) -> [ClaudeEvent] { ClaudeStream.events(fromLine: Data(text.utf8)) }
        func result(_ text: String) -> TurnResult? {
            if case .turnFinished(let result)? = events(text).first { return result } else { return nil }
        }
        var ended = result(#"{"type":"result","subtype":"success","is_error":false,"result":"Done.","user_message_uuid":"a","user_message_uuids":["r","a"],"queued_turn_count":2}"#)
        expectEqual(ended?.answered, ["r", "a"])
        expect(ended?.namesAllAnswered == true && ended?.stillQueued == 2)
        ended = result(#"{"type":"result","subtype":"success","is_error":false,"result":"Done.","user_message_uuid":"r"}"#)
        expect(ended?.answered == ["r"] && ended?.namesAllAnswered == false && ended?.stillQueued == nil, "an older Claude Code")
        ended = result(#"{"type":"result","subtype":"error_during_execution","is_error":true,"user_message_uuids":[7,"a"]}"#)
        expect(ended?.answered == ["a"] && ended?.isError == true)
        expectEqual(events(#"{"type":"user","uuid":"a1","isReplay":true,"message":{"role":"user","content":"[added while you work]\nhi"}}"#),
                    [.messageTaken(id: "a1")], "a message said back")
        expectEqual(events(#"{"type":"user","uuid":"a1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"u1"}]}}"#),
                    [.toolResult(toolUseID: "u1", isError: false)], "a tool's result is not one")
        expectEqual(events(#"{"type":"user","message":{"role":"user","content":"hi"}}"#), [])

        // Stop also withdraws what Claude has not read.
        let interrupt = try? JSONValue.parse(ClaudeStream.interruptLine(requestID: "i1"))
        expectEqual(interrupt, ["type": "control_request", "request_id": "i1", "request": ["subtype": "interrupt", "cancel_queued": true]])
        func answer(_ text: String) -> ControlAnswer? { ClaudeStream.controlAnswer(fromLine: Data(text.utf8)) }
        let receipt = answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"i1","response":{"still_queued":[],"cancelled":["a1"]}}}"#)
        expect(receipt?.stillQueued == [] && receipt?.withdrawn == ["a1"])
        let older = answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"i1","response":{"still_queued":["a1"]}}}"#)
        expect(older?.stillQueued == ["a1"] && older?.withdrawn == nil, "an older one leaves them, and says so")
        let oldest = answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"i1"}}"#)
        expect(oldest?.succeeded == true && oldest?.stillQueued == nil && oldest?.withdrawn == nil)
    }

    section("What Claude is told about additions")
    do {
        expectEqual(Prompts.addition(["no, the other one"]), "[added while you work]\nno, the other one")
        expectEqual(Prompts.addition([" a ", "", "b\nc"]), "[added while you work]\na\nb\nc")
        expect(Prompts.system.contains(Prompts.additionsSection) && Prompts.system.contains("marked \(Prompts.additionTag)"),
               "the prompt says what the tag means")
        expect(Prompts.additionsSection.contains("without starting over") && Prompts.additionsSection.contains("right away"))
        expect(Prompts.additionsSection.contains("If they only say to wait"), "“wait” doesn't stop Claude, so it is told what that means")
        expect(!Prompts.system.contains("\\(additionsSection)"))
    }

    section("Additions in the history")
    do {
        let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
        var draft = HistoryDraft(text: "Reply to Sam", mode: "act", date: start, attached: AttachedKinds(pictures: 1))
        draft.actionStarted(id: "1", toolName: ToolCatalog.qualifiedPrefix + "open_app", input: json(#"{"name":"Mail"}"#))
        draft.added("no, the other Sam")
        draft.added("and add this", attached: AttachedKinds(files: 2))
        let entry = draft.finish(outcome: .done, reply: "Sent.", model: "Sonnet 5.5")
        expectEqual(entry.text, "Reply to Sam")
        expectEqual(entry.additions, ["no, the other Sam", "and add this"], "kept with the request, in order")
        expectEqual(entry.attached, AttachedKinds(files: 2, pictures: 1), "and what went with them is counted")
        expectEqual(entry.attachments, 3)
        expectEqual(entry.wholeText, "Reply to Sam\nno, the other Sam\nand add this")
        let summary = HistoryWording.summary(of: entry, when: "Today")
        expect(summary.hasPrefix("Reply to Sam\nAdded while Claude worked: no, the other Sam\nAdded while Claude worked: and add this\n\nDo it for me"), summary)

        let log = HistoryLog(entries: [entry, HistoryEntry(date: start, text: "Open Safari", mode: "act")])
        expectEqual(HistoryLog.decoded(from: log.encoded()), log, "read back as it was kept")
        expect(!String(decoding: HistoryLog(entries: [HistoryEntry(date: start, text: "Hi", mode: "act")]).encoded(), as: UTF8.self)
            .contains("additions"), "a request without any says nothing of them")
        let damaged = Data(#"{"version":1,"entries":[{"date":820000000,"text":"Hi","additions":["a",3,"b"]},{"date":820000000,"text":"Ho","additions":"x"}]}"#.utf8)
        expectEqual(HistoryLog.decoded(from: damaged)?.entries.map(\.additions), [["a", "b"], []], "what makes no sense is left out")
        expectEqual(HistoryLog.matching("other sam", in: log.entries).map(\.text), ["Reply to Sam"], "found by what was added")

        // Done again, a correction counts from the start.
        let plain = HistoryEntry(date: start, text: "Open Safari", mode: "act", additions: ["no, Chrome"])
        expectEqual(plain.redoPlan(selectionShortcut: nil), .send)
        expectEqual(plain.wholeText, "Open Safari\nno, Chrome")
        if case .attachAgain(let words, _) = entry.redoPlan(selectionShortcut: nil) {
            expectEqual(words, entry.wholeText)
        } else {
            expect(false, "with attachments, they are asked for again")
        }
        var unknown = HistoryDraft(continuing: HistoryEntry(date: start, text: "Old one", mode: "act", attachments: 2))
        unknown.added("with this", attached: AttachedKinds(files: 1))
        let old = unknown.finish(outcome: .done, reply: "", model: "")
        expect(old.attached == nil && old.attachments == 3, "what was not known before is still not")
    }
}
