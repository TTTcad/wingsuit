import Foundation

// What the last look at 1.4.0 found: a word that is enough for a picture of the screen, and isn't for the screen itself; and requests about what is
// on a page, which had lost their picture.

func runAgain14Tests() {
    testWhatIsPlainlyInFront()
    testPictureWithWhatIsOnThePage()
    testPictureInTheBackground()
}

/// With the switch for the background on, this is what lets Claude use the screen without a question.
private func testWhatIsPlainlyInFront() {
    section("Again: what is plainly in front of the user")
    let inFront = [
        "archive this", "Archive this.", "Please archive this email", "Can you archive this one?", "archive this and open the next one", "Archive this, then tell Bob I'm off", "delete this one", "Delete these emails", "delete these files",
        "reply to this email", "Reply to this email that I'll be late", "reply to this: thanks, see you on Friday", "Reply to this email: I'm off this Friday", "respond to these comments",
        "close this window", "Close this tab, please", "close this", "close the window", "Close the window now", "minimize that window", "open this link", "Open these files in Preview", "open this in Safari",
        "summarize this page", "translate this", "Translate this into French", "Translate this page. Thanks!", "fix this paragraph", "shorten this text", "proofread this", "copy this to my notes", "save this as a PDF", "Convert this to a table",
        "make this shorter", "make this shorter than the last one", "make this red and that blue", "make this full screen", "rends ça public", "Make this window bigger", "make this a bit longer", "make these bold", "turn this into a table", "share this with Bob", "forward this to Anna", "send this email", "send this photo to Anna", "print this page", "print this",
        "move this to the Archive folder", "rename this file", "mark this as unread", "click this button", "click the button", "Click the blue button at the top", "refresh the page", "translate the page into French", "fill in this form", "accept this", "unsubscribe from this",
        "What’s on my screen?", "Look at my screen", "close everything on my screen", "select this whole paragraph", "download these attachments", "OK, now archive this", "check this box", "Fill this in for me: Alex Morgan, size M", "fill in this form: Alex Morgan", "remplis ce formulaire : Alex Morgan", "mark these emails as read", "translate this text into French and send it to Bob", "duplicate these slides", "Would you please close this?",
        "archive ça", "Archive ce mail", "archive ce mail et ouvre le suivant", "Réponds à ce message", "réponds à ce mail que je serai en retard", "Réponds à ça : merci, à vendredi", "supprime ces fichiers", "ferme cette fenêtre", "ferme la fenêtre", "Ferme la fenêtre, stp",
        "Traduis ça en anglais", "traduis cette page", "résume cet article", "corrige ce texte", "Peux-tu fermer cet onglet ?", "peux-tu répondre à ce mail", "ouvre ce lien", "clique sur le bouton", "Clique sur ce bouton", "clique sur le bouton rouge", "rends ça plus court",
        "rends ce texte plus court", "imprime ce document", "déplace ça dans Archives", "S’il te plaît, supprime ça", "envoie ce mail", "envoie cette photo à Anna", "actualise la page", "agrandis cette image", "Qu’est-ce qu’il y a sur mon écran ?", "regarde mon écran", "renomme ce fichier",
    ]
    for words in inFront { expect(MeantInFront.isPlain(words), words) }

    let everyday = [
        // As in the findings.
        "write in my notes that I'm off this Friday", "add this to my shopping list: milk", "Add this to my shopping list milk", "add this too: eggs", "Add these too", "tell Bob I'll be here until five", "Écris à Anna que je ne serai pas là ce vendredi",
        "send this to Anna: see you at five", "Send this to Anna", "Send this message to Anna, I'm late",
        // This day, this week, these days.
        "cancel this Friday’s meeting", "move this Friday's meeting to Monday", "Move this week's meetings to next week", "delete this morning's alarm", "Open this month's budget", "close this year's list", "archive this week's newsletters", "print this Friday's tickets", "clear this afternoon", "what's on this weekend",
        "déplace la réunion de ce vendredi", "ouvre le budget de ce mois", "supprime ce rappel de lundi", "imprime les billets pour ce soir", "qu'est-ce qu'il y a ce soir ?",
        // What is told, written or kept.
        "tell Anna this is great", "Tell Bob the crack on my screen is fixed", "write that these are the last ones", "Remind me to print this page", "remind Bob to close the window", "remember this", "Remember this: the code is blue", "note this down", "Write this down: call the bank", "make a note of this", "take a note: archive this email",
        "Mark this down, I owe Bob five", "fill this Friday with meetings", "mark this on my calendar", "check this out", "copy this down", "Turn this up", "turn this off at ten", "translate this to French I love you", "don't archive this", "Reply to this Friday's invitation", "traduis ça en anglais je t'aime beaucoup trop",
        "text Sam that this works", "message Anna: open this link", "say this in French: I'm here", "ask Bob what he makes of this", "email Anna this photo", "Post this: hello", "put this on my list", "type this: hello", "Create a reminder for this", "call this number", "schedule this for Monday", "book this for two",
        "dis à Bob que je suis ici", "Dis à Anna que cette page est super", "ajoute ça à ma liste : du lait", "ajoute ça aussi", "note ça", "note ceci : appeler la banque", "rappelle-moi de fermer la fenêtre", "Écris ici : bonjour", "mets ça dans ma liste", "envoie ça à Anna", "Envoie ce message à Anna : j'arrive", "retiens ça",
        // What comes next, with a colon, in quotes, on the next line or after a full stop.
        "translate this: good morning", "Translate this. Good morning, everyone.", "translate this\nGood morning", "summarize this “All happy families are alike”", "Fix this: teh cat", "save this: my locker is number 12", "delete these: invoices, letters", "Correct this sentence: I has a dog", "copy this: 1234", "sort this: b, a, c",
        "traduis ceci : bonjour", "Corrige cette phrase : je suis allé", "traduis « bonjour »",
        // Something else, or nothing that is on a screen.
        "make this Friday special", "make this black Friday count", "make this red dress a gift idea", "make this clear to Bob", "make this dinner special", "make this a habit", "Open this evening's playlist", "play this song by Queen", "turn this house into a home", "close the window in the kitchen", "open the page about Rome", "what does this mean?", "Is this right?", "who is this", "add milk to my list",
        "now close it", "make it bold", "delete that", "click OK", "open Safari", "Here we go", "I'm here", "that one", "this", "these", "here", "ici", "c'est ici", "c'est quoi", "Est-ce que c'est bien ?", "ce que je veux, c'est du lait", "dis-moi ce que tu en penses", "search the web for this summer's festivals",
        "find out why there are lines on my screen", "How do I share my screen?", "order a new screen protector for this phone", "Sort my notes here", "Work here", "", "  ", ":", "this:",
    ]
    for words in everyday { expect(!MeantInFront.isPlain(words), words) }
    for words in ["archive this", "send this photo to Anna", "reply to this email", "traduis ça"] { expect(!MeantInFront.isPlain(words, attachments: 1), "with a file attached, that is meant: \(words)") }
    expect(!MeantInFront.isPlain("add milk " + String(repeating: "and archive this email ", count: 20_000)), "however much there is")
    let numbers = "Move this to 5:30, see https://example.com/a and version 2.5"
    expectEqual(MeantInFront.Beginning(of: numbers).end, .nothing, "colons and dots inside a word say nothing")
    expect(MeantInFront.isPlain(numbers))
}

/// What is on the page or in the document is meant when a request says what to do, and not to what.
private func testPictureWithWhatIsOnThePage() {
    section("Again: the picture of what is on the page")
    for words in ["translate into French", "Translate into French, please", "translate to Brazilian Portuguese", "Can you translate into French?", "traduis en français", "Traduis en français stp", "peux-tu traduire en anglais ?", "convert to PDF", "Convert to black and white", "explain what went wrong", "Explain what's wrong",
                  "explain what happened", "explain what to do", "explain why nothing happens", "explain question 4", "Explain question four", "Explique-moi la question 4", "explique question 4", "explain step 2 to me", "translate slide 3", "translate page 12", "traduis page 3", "explain cell B4", "translate everything", "Translate all the comments",
                  "traduis tout", "translate selected text", "explain in simple terms", "never mind the popup, click OK", "Never mind the popup, click OK.", "no thanks, click Cancel", "No thanks. Close the window", "forget about Notes, use Pages", "Never mind that, close it", "never mind the popup and click OK", "Oh no, never mind, open the file",
                  "never mind the popup click ok", "oublie Notes, utilise Pages", "non merci, clique sur Annuler", "No thanks, never mind, close the window", "Forget this network", "never mind that window – press Cancel"] {
        expect(FirstLook.isWorthIt(words, mode: .act), words)
    }
    for words in ["tell me a joke", "search the web for flights to Rome", "Convert 5 miles to kilometres", "convert to euros 50 dollars", "translate good morning into Japanese", "Translate into Japanese: good morning", "translate into Japanese “good morning”", "translate into Japanese good morning", "translate this: good morning",
                  "Traduis en japonais : bonjour", "explain what inflation is", "Explain why the sky is blue", "explain how a volcano works", "explain number theory", "explain everything about black holes", "explain to a child how rainbows form", "explain in simple terms how a volcano works", "Explique-moi tout sur Napoléon", "explique comment marche un volcan",
                  "look up all flights to Rome", "define entropy", "google step by step recipes", "No thanks", "no thanks, I'm good", "No thank you, that's all.", "never mind", "Never mind, thanks", "never mind, I'll do it myself", "Forget it", "forget it, thanks", "Forget what I said about Sam", "forget what I said about Sam, he's fine", "No thanks, not now",
                  "forget about Sam and Anna", "never mind, what's the weather in Paris?", "never mind, tell me a joke", "oublie tout, merci", "Non merci, c'est bon", "oublie que je préfère Safari"] {
        expect(!FirstLook.isWorthIt(words, mode: .act), words)
    }
    for words in ["What's on this Friday?", "What should I cook this Friday?", "Que faire ce samedi ?", "Translate this: bonjour", "Who won these last weeks?"] { expect(!FirstLook.isWorthIt(words, mode: .answer), "nothing on the screen is meant: \(words)") }
    for words in ["What does this mean?", "What does this “beta” mean?", "Is this right?", "never mind, what's this?"] { expect(FirstLook.isWorthIt(words, mode: .answer), words) }
    for words in ["Forget this network", "forget a network", "translate into French"] { expect(FirstLook.isWorthIt(words, mode: .guide), "how that is done is shown on the screen: \(words)") }
}

/// Where Claude works in a window of its own, a picture of the whole screen is only for what the user points at.
private func testPictureInTheBackground() {
    section("Again: the picture beside work in the background")
    for words in ["Archive this one", "archive this in the background", "what does this mean?", "Fill this in for me: Alex Morgan, size M", "add this photo to my album", "What’s on my screen?", "ajoute cette photo à mon album", "send this to Anna"] {
        expect(FirstLook.isWorthIt(words, mode: .act, isInBackground: true), words)
    }
    for words in ["add this too: eggs", "add this to my shopping list: milk", "add this to my list milk", "write in my notes that I'm off this Friday", "tell Bob I'll be here until five", "Écris à Anna que je ne serai pas là ce vendredi", "ajoute ça : du lait", "open the first message", "translate into French", "never mind the popup, click OK"] {
        expect(!FirstLook.isWorthIt(words, mode: .act, isInBackground: true), words)
    }
}
