import Foundation

// Unit tests for sending sooner what sounds finished: which words do, in English and French, and when listening ends for them.

/// What was heard, and what of it was known when, as a listener has it.
private struct Heard {
    /// The voice ended, and the words were last changed.
    var voice = 2.0, words = 2.3
    var more: (inout QuickEnd.Facts) -> Void = { _ in }
    var mayChangeUntil = 0.0

    var facts: QuickEnd.Facts {
        var facts = QuickEnd.Facts(lastWordsAt: words, lastVoiceAt: voice, voiceEndedAt: voice, lastSoundAt: voice)
        more(&facts)
        return facts
    }
    func verdict(at now: Double, _ timings: ListeningTimings = .pressOnce) -> ListeningTimings.Verdict {
        let facts = facts
        return timings.endingSooner(facts, mayChangeUntil: mayChangeUntil)
            .verdict(startedAt: 0, now: now, lastWordsAt: facts.lastWordsAt, lastFillerAt: facts.lastFillerAt, lastVoiceAt: facts.lastVoiceAt, voicedSince: facts.voicedSince)
    }
    /// When it goes, looked at whenever the listener would. Nil: not within a while.
    var goesAt: Double? {
        var now = words
        for _ in 0..<50 {
            switch verdict(at: now) {
            case .listen(let until): now = until
            case .done: return now
            default: return nil
            }
        }
        return nil
    }
}

func runSoundsFinishedTests() {
    func finished(_ language: String, _ list: String) {
        for text in list.split(separator: "\n").map(String.init) {
            expect(SoundsFinished.isFinished(text, language: language), "“\(text)” sounds finished")
            // Recognition may write the end of the sentence, or not yet, and begins with a small letter or a capital.
            expect(SoundsFinished.isFinished(text.lowercased() + (text.last?.isLetter == true ? "." : ""), language: language), "“\(text)” does with a full stop, too")
        }
    }
    func goesOn(_ language: String, _ list: String) {
        for text in list.split(separator: "\n").map(String.init) {
            expect(!SoundsFinished.isFinished(text, language: language), "“\(text)” may go on")
            if text.last?.isLetter == true { expect(!SoundsFinished.isFinished(text + ".", language: language), "“\(text).” may go on, whatever recognition puts there") }
        }
    }

    /// A whole request, with a bar wherever somebody would pause: none of what was said by then sounds finished.
    func pauses(_ language: String, _ list: String) {
        for request in list.split(separator: "\n") {
            let pieces = request.components(separatedBy: " | ")
            for count in 1..<pieces.count {
                let said = pieces.prefix(count).joined(separator: " ")
                expect(!SoundsFinished.isFinished(said, language: language), "“\(said)” may go on with “\(pieces[count])”")
            }
        }
    }

    section("What sounds finished, in English")
    finished("en", """
        Click the blue button
        Click the first link
        Click the second one
        Click on the settings icon
        Click the button on the right
        Click the red button at the top
        Click the sign in button
        Press the play button
        Choose the first option
        Select the second paragraph
        Open the second link
        Open my calendar
        Open the settings menu
        Can you open my calendar
        Could you please open my downloads folder
        Okay, open my calendar
        Open my calendar please
        Open my calendar, please
        Open the second link, thanks
        Hey Wingsuit, open my calendar
        I want you to open my calendar
        Close this window
        Please close this window
        Close the second tab
        Close this tab
        Quit this app
        Open the second link and scroll down to the comments
        Close this window, then go back to the previous page
        Scroll down to the comments
        Scroll down to the bottom
        Scroll to the top of the page
        Scroll back up
        Scroll to the right
        Go back to the previous page
        Go to the next page
        Go to my inbox
        Scroll down to the comments section
        Go to the settings tab
        Read the whole article
        Explain the second paragraph of this article
        Explain the error message
        What is the title of this page
        Click the first link in this email
        Switch to the other window
        Hide the sidebar
        Minimize this window
        Zoom in on this picture
        Enlarge this
        Make this bigger
        Make it a bit smaller
        Make the text bigger
        Explain this
        Can you explain this
        Explain this to me
        Explain this paragraph
        Explain this error message
        Could you explain this error
        Summarize this
        Summarize this page
        Summarize this article
        Can you summarize this page
        Read me this article
        Read this email
        Read this article out loud
        Translate this page into French
        Can you translate this page into French
        Copy this link
        What is this
        What's this
        What is this button
        What's this icon
        What is this error
        What is this page about
        What app is this
        What's on my screen
        What does this mean
        What does this button do
        What does this error mean
        What does the red light mean
        How does this work
        How much does this cost
        Where is my cursor
        Where's my downloads folder
        Where are my downloads
        How do I fix this
        How do I fix it
        How do I change my wallpaper
        How do I close this window
        Show me how to change my wallpaper
        """)

    section("What may go on, in English")
    // A word that needs another.
    goesOn("en", """
        Open the
        Open my calendar and
        Open my calendar and then
        Open my calendar and see
        Open my calendar and please
        Click on the
        Click on the button with
        Click the blue
        Click the first
        Click the second
        Click the other
        Click the one
        Click the button
        Close the window
        Go to the page
        Open the Settings
        Open a document
        Open the file I downloaded
        Open the file I downloaded yesterday
        Click the button in the top
        Turn on the lights in the living
        Click the link that
        Click the link that says
        Click the button next to
        Click the biggest
        Go to the
        Go to the next
        Go to Anna's
        Scroll down to
        Click the right
        Switch to the
        Turn the brightness
        Turn off
        Can you turn off
        Open Safari and turn off
        Translate this page
        Translate this page to
        Open it because
        Open my calendar so
        Can you
        Can you open
        Can you please open the
        I want you to
        Show me how
        Show me how to
        Show me how to change
        Show me how to change my
        Show me where
        Explain why
        What
        What is
        What's
        What is the
        What is the best
        What is the name
        What is the difference
        What is the difference between cats
        What is the capital
        What is wrong
        What are the best restaurants
        What is the best way to get to Paris
        What is the weather
        How much does it cost
        How do I change the font
        How do I change the font of this
        How do I turn off notifications for this
        Where can I find the photos I imported
        How old is the president of the United
        What does this
        What does this button
        What does the
        When does the store
        When is the next
        Why is my computer
        Why does my computer
        How is
        How do
        How do I
        How do I open
        How do I change my
        How do I turn off
        How long does it take
        Where is the button
        Is the store
        Is it possible to
        Is there a
        Is there a way
        Do I need to
        Will it
        """)
    // Somebody thinking, or a word broken off.
    goesOn("en", """
        Open my calendar,
        Open my calendar -
        Open my cal-
        Open my calendar…
        Open my calendar...
        Open my calendar um
        Open my calendar, uh
        Click the blue button, so
        Click the blue button, okay
        Click the blue button and, um
        Um
        So
        """)
    // One word or two, which may be a beginning.
    goesOn("en", """
        Open
        Open Safari
        Okay, open Safari
        Open Safari please
        Click this
        Click on this
        Scroll down
        Go back
        YouTube
        Yes
        No
        The other one
        No, the other one
        """)
    // What people make up as they speak: words for somebody, things to look for, names.
    goesOn("en", """
        Write an email to Anna
        Write an email that says I will be late tomorrow
        Can you write a letter to my landlord
        Open Notes and write down the shopping list
        Open Notes to write a letter
        Send Anna a message
        Send a message to Anna saying I'm on my way
        Tell Anna I will be late
        Reply that I can't come
        Reply to this email
        Type hello world
        Note that the meeting is tomorrow
        Add milk to the shopping list
        Add milk, eggs, bread
        Remind me to call Anna tomorrow
        Remind me in twenty minutes
        Set a timer for ten minutes
        Start a timer
        Create an event tomorrow at noon
        Create a folder called Invoices
        Open the folder called Invoices
        Open the folder
        Open the app
        Open a new email
        Make a new folder
        Book a table for tonight
        Search for flights to Paris
        Search for cheap flights
        Find a banana bread recipe
        Open Safari and find a banana bread recipe
        Look up the weather in Paris
        Play some jazz
        Compare these two phones
        Tell me when the download finishes
        When the download finishes
        When he answers open the chat
        If it rains tomorrow
        Can I ask you something
        Can I ask you a question
        Do you know Anna
        My name is Anna
        I have a problem with my computer
        Change the title to hello
        Rename this file
        Move this file
        Put this in my documents folder
        """)
    // Doing too much can't be taken back, and the rest may make it less.
    goesOn("en", """
        Delete this file
        Can you delete this file
        Could you please remove this page
        Delete the old files
        Delete all my emails
        Empty the trash
        Remove this page
        Close all the windows
        Close every tab
        Buy this book
        """)
    pauses("en", """
        Can we delete these emails | from last year
        Can I delete this | without losing my photos
        How do I delete this | from my phone
        How do I delete my account | on this site
        Click the delete button | next to the old backup
        Click the send button | after checking the spelling
        Click the post button | after checking the spelling
        Click the confirm button | once the total is right
        Turn off my computer | when the download is done
        Turn off this computer | in an hour
        Can you turn off my laptop | when the download is done
        Quit everything on my Mac | but Safari
        Close my computer | once the update is done
        Restart my Mac | tonight
        Shut down this computer | after the update
        Turn off the wifi | for ten minutes
        Turn off the notifications | for Slack
        """)
    // Several at once, before an exception can be said.
    pauses("en", """
        Close the other tabs | except the one with my email
        Close the other tab | and the one after it
        Quit my apps | except Safari
        Quit these apps | but keep Notes
        Close these windows | but not the first one
        Close my tabs | but keep this one
        Close the windows on the left | but not the biggest
        Close all of these windows | except this one
        Close both windows | and the menu
        Hide the other windows | except Safari
        """)
    // Numbers, spelling, lists and steps.
    goesOn("en", """
        Call 514
        Call five one four
        Open tab 3
        Open page three
        Scroll down to page 12
        How much is 30 times 4
        How much is thirty
        Open the file A
        Open the file A B C
        Go to w w w
        Click the red and blue button
        Open Safari, Mail
        Open Safari, Mail and Notes
        Open Safari and Notes
        Open Safari, go to YouTube, go to my subscriptions
        First open my calendar
        First, open my calendar
        Open the page “Welcome
        Open the page: welcome home
        Go to example.com/new
        """)
    expect(!SoundsFinished.isFinished("Open the big blue window behind the small red window of the other app beside the green window on the left of my second screen", language: "en"),
           "whoever says that much in one go pauses in it")
    expect(!SoundsFinished.isFinished("", language: "en") && !SoundsFinished.isFinished(" . ", language: "en") && !SoundsFinished.isFinished("please", language: "en")
           && !SoundsFinished.isFinished("thank you", language: "en") && !SoundsFinished.isFinished("and and and", language: "en"), "nothing much is nothing finished")

    // Known shapes only: a question lacks more than its last word shows. What for, in “the main reason”, than what, in “cheaper”, which week, in “this”.
    goesOn("en", """
        When was the last time
        Who was the first person
        Who is the richest man
        What is the tallest building
        What is the main reason
        What is the exchange rate
        What is the square root
        What is the right time
        When is the next bus
        How much is the cheapest flight
        How many days are there
        How many planets are there
        What is there
        What is 5 times
        What is twenty percent
        How much is 20 dollars
        How much is twenty dollars
        What is 70 degrees
        How long is 5 miles
        What's the weather this
        What's the weather like this
        What's on my calendar this
        Is it going to rain this
        Will it rain this
        Is it safe to drink
        Is it possible to print
        Which is faster
        Which one is cheaper
        What is bigger
        Who is older Drake
        How do I turn my computer
        How do I turn my screen
        How can I switch my keyboard
        How do I translate this page
        How do I translate this
        How do I turn this
        Can I turn my screen
        How do I transfer my photos
        How do I import my bookmarks
        How do I export this
        How do I save this file
        How do I sync my phone
        How do I upload my video
        How do I stop my computer
        How do I prevent my computer
        How do I use my phone
        How do I merge these files
        How do I pair my headphones
        Show me how to transfer my photos
        Show me how to use my phone
        Show me how to stop my computer
        How to transfer my photos
        I want to go to Paris
        I want to go to Japan
        I'd like to go to the movies tonight
        I want to quit my job
        I want to start my own business
        I want to open a bank account
        I would like to read more books
        Show me pictures
        Show me restaurants
        Show me flights
        Show me some pictures
        Show me cheap flights
        Show me good restaurants
        Show me something
        Show me a cute picture
        Open some music
        Go find flights to Paris
        Go search for flights to Paris
        Go write a message to Anna
        Go look up my flight to Paris
        Press command shift
        Press control option
        Go to page
        Scroll down to page
        Go to slide
        Go to line
        Go to chapter
        Go to step
        Open this file using
        Explain this paragraph using
        Show me my files based
        Show me the results according
        Explain this paragraph in simple
        Read this article starting
        Explain this to someone
        How far is Paris
        How far is it
        Explain my bill compared
        Should I use Chrome
        What are the main symptoms
        What is Drake
        What is a good restaurant
        What's a good movie
        Are there any good restaurants
        Click the blue button once
        Open the email with subject
        Summarize the main points
        Summarize the key points
        Translate to French
        Explain the following sentence
        Translate the following into French
        How do I go back
        How hard is it
        How long is the flight from Paris
        What is this used
        Should I update my Mac now or wait
        Translate this page into French but skip
        """)
    // A correction that is just beginning, which recognition writes without a comma as often as not.
    pauses("en", """
        Click the blue button no | the red one
        Click the blue button no wait | the red one
        Click the blue button wait | the red one
        Click the blue button sorry | the red one
        Click the blue button oops | the green one
        Click the blue button oh | I meant the green one
        Click the blue button rather | the red one
        Click the blue button hold on | not that one
        Close this window actually | keep it open
        Close this window no wait | the other one
        Open my calendar sorry | my mail
        """)
    // What to explain, read out or translate is still to be said.
    pauses("en", """
        Explain to me | how compound interest works
        Can you explain to me | how this works
        Can you explain | in simple terms | what this means
        Explain in simple terms | what this means
        Explain in detail | what this function does
        Explain me in detail | how this works
        Summarize in French | the second section
        Can you read to me | the second paragraph
        Can you describe to me | what's on the screen
        Translate this | into French
        Translate this into French | I would like a coffee
        Translate this sentence into Spanish | where is the train station
        Translate this word into Italian | butterfly
        Translate this text into German | good morning
        Translate this phrase to English | c'est la vie
        Read this sentence | where is the train station
        Explain this sentence | the quick brown fox
        Explain this expression | break a leg
        What does this word mean | serendipity
        """)
    // Something to write, look for or list, however it begins.
    pauses("en", """
        Start an email to Anna | telling her I'll be late
        Open a new email to Anna | telling her I'll be late
        Start writing a letter to my landlord | about the heating
        Start typing dear Anna | thank you for the flowers
        Start a shopping list with milk | eggs and bread
        Start a search for cheap flights to Paris | in July
        Start a new presentation | about our budget
        Open a new Word document | and type hello
        Open a new Google Doc | and type hello
        Open a blank document | and write a letter
        Open a new page | and write a poem
        Start a new conversation | with Anna
        Click the search bar | and type pizza near me
        """)
    // Where to is still to come.
    pauses("en", """
        Copy these photos | to my USB stick
        Copy this file | to my desktop
        Copy this folder | to my USB stick
        Copy the first paragraph | into a new document
        Move this window | to the left
        Download this picture | to my desktop
        """)
    // Which one it is, in the place where it is, is still to come.
    pauses("en", """
        Click the button on this page | that says confirm
        Click the link in this email | that says unsubscribe
        Click the link in this article | about climate change
        Open the email in my inbox | from the bank
        Close that window | that just popped up
        """)
    // Any word may tell what is written on a button, and is only the beginning for anything else: whose, about what, for what.
    pauses("en", """
        Click the news article | about the election
        Click the YouTube video | about bread
        Click the group chat | with my family
        Open the Wikipedia article | about volcanoes
        Open the Slack conversation | with Tom
        Open the invoices folder | on my desktop
        Go to the Wikipedia page | of Albert Einstein
        Go to the Facebook page | of my school
        Go to my profile | on LinkedIn
        Go back to the YouTube video | about bread
        Choose the cheapest option | with free returns
        Summarize the email thread | with my landlord
        Summarize the YouTube video | about bread
        Explain the quadratic formula | with an example
        Read me the news article | about the storm
        What is the area code | for Montreal
        What is the postal code | of the Eiffel Tower
        What is the chemical symbol | for gold
        What is the official website | of the Olympics
        What is the Zoom link | for my class
        What is the dinner menu | at the cafeteria
        Close the Safari tab | with the recipe
        Quit the Mail app | once everything is sent
        """)
    // Somebody who can't think of the word, or asks what a person meant.
    pauses("en", """
        What's that | thing you open wine bottles with
        What's that app | that lets you edit videos
        What's that website | where you can compare flights
        What does the author mean | by the green light
        What does this man mean | by that
        What does the company do | with my data
        What does this app do | with my photos
        Where is the export button | in Final Cut
        """)
    // How much, and where to; and what to write, once the app or the button is there.
    pauses("en", """
        Shrink this picture | to 800 pixels
        Translate this page into Chinese | traditional
        Copy this address | into my contacts
        Open the Notes app | and write down the shopping list
        Open the Spotify app | and play some jazz
        Click the message button | and write hello
        Click the comment button | and write great job
        Click the donate button | once it says ten dollars
        Click the replace button | only for the first one
        Click the leave button | when they are done
        """)
    // Somebody or something with a name, a place or a time: another word may come, and nobody can tell from the words.
    pauses("en", """
        Open Safari and go to YouTube | and search for cat videos
        Open Safari, then go to apple.com | and buy a phone
        Open Notes, please | and write down the shopping list
        I want you to open System Settings | and turn off notifications
        Go to the home page | of the New York Times
        Go to the main page | of Wikipedia
        Go to the end | of the third paragraph
        Open the last email | from my landlord
        Read me the last message | from Anna
        Open the last conversation | with Anna
        Go to the profile | of my sister
        Open her calendar | for next week
        Highlight the second paragraph | in yellow
        Summarize the last email | from my boss
        Open this file | in Preview
        Open this page | in Chrome
        Open the photo | of the beach
        Open the page this article | links to
        Open the page that this article | links to
        Switch to the left | tab
        Select the text from the first paragraph | to the last one
        Show me my photos | from last summer
        Show me my calendar | for next week
        Show me the weather forecast | for Paris
        What time is it | in Tokyo
        What time is it in San | Francisco
        What's the weather | in Paris | tomorrow
        What's the weather today | in Montreal
        What's the weather like tomorrow | in Montreal
        Is it going to rain tomorrow | in Montreal
        Will it rain tomorrow | afternoon
        What's on my calendar today | after lunch
        What is going on | with my screen
        Who is the president of France | and how old is he
        Who is Anna | Miller
        How old is Anna | Miller
        How tall is the Eiffel Tower | in feet
        When is my next meeting | with Tom
        When does the store close | on Sundays
        Where can I find my downloads | from yesterday
        Should I update my Mac | now or wait
        How do I install this app | on my phone
        How do I turn off the wifi | for ten minutes
        How do I open the settings menu | in this app
        How can I turn off the notifications | for Slack
        How to change the size of my window | with the keyboard
        What does this button do if | I hold it
        What does it mean when | the light blinks
        What does it mean | when the light blinks
        """)

    section("What sounds finished, in French")
    finished("fr", """
        Clique sur le bouton bleu
        Clique sur le premier lien
        Clique sur la page suivante
        Clique sur le bouton à droite
        Clique sur le bouton rouge en haut à droite
        Appuie sur le bouton de droite
        Choisis la deuxième option
        Ouvre le deuxième lien
        Ouvre mon calendrier
        Ouvre mes téléchargements
        Ouvre l’onglet suivant
        Peux-tu ouvrir mon calendrier
        Est-ce que tu peux ouvrir mon calendrier
        Pouvez-vous ouvrir mon calendrier
        Ouvre mon calendrier s'il te plaît
        Ouvre mon calendrier, s’il vous plaît
        Ouvre mon calendrier, merci
        Ferme cette fenêtre
        Tu peux fermer cette fenêtre
        Ferme cet onglet
        Ferme le deuxième onglet
        Quitte cette application
        Ouvre le deuxième lien et descends jusqu'aux commentaires
        Va à la page suivante
        Va dans mes téléchargements
        Va aux commentaires
        Descends jusqu'aux commentaires
        Descends en bas de la page
        Remonte en haut de la page
        Défile jusqu’à la section suivante
        Retourne à la page précédente
        Reviens à la page précédente
        Passe à la vidéo suivante
        Cache la barre latérale
        Agrandis ça
        Agrandis cette fenêtre
        Rends ça plus grand
        Mets ça plus gros
        Mets le texte un peu plus gros
        Explique ça
        Explique-moi ça
        Explique-moi ce paragraphe
        Peux-tu m'expliquer cette erreur
        Résume ça
        Résume cette page
        Peux-tu résumer cette page
        Peux-tu me résumer cet article
        Lis-moi ce courriel
        Traduis cette page en anglais
        Copie ce lien
        C'est quoi ça
        C'est quoi ce bouton
        C'est quoi ce message
        Qu'est-ce que c'est que ça
        Qu'est-ce que ça veut dire
        Ça veut dire quoi
        Qu'est-ce que ce bouton fait
        Que veut dire ce message
        À quoi sert ce bouton
        Qu'est-ce qu'il y a sur mon écran
        Où est ma souris
        Où sont mes téléchargements
        Comment réparer ça
        Comment changer mon fond d'écran
        Comment je fais pour changer mon fond d'écran
        Montre-moi comment changer mon fond d'écran
        """)
    finished("fr-CA", "Ouvre mon calendrier")
    finished("fr-Latn-CA", "Ouvre mon calendrier")

    section("What may go on, in French")
    goesOn("fr", """
        Ouvre
        Ouvre le
        Ouvre Safari
        Ouvre mon calendrier et
        Ouvre mon calendrier et puis
        Ouvre mon calendrier et ajoute
        Ouvre mon calendrier pour
        Ouvre mon calendrier euh
        Ouvre mon calendrier, donc
        Ouvre mon calendrier,
        Ouvre l'app
        Ouvre l'application
        Ouvre le dossier
        Ouvre le premier
        Ouvre la dernière
        Ouvre le nouveau
        Clique sur
        Clique sur le
        Clique sur le bouton
        Clique sur le bouton rouge en haut
        Ferme la fenêtre
        Lance le jeu
        Lance le jeu auquel
        Clique sur le petit
        Clique sur le bouton qui
        Clique sur le bouton à
        Clique sur le bouton avec
        Va sur la
        Va à la
        Peux-tu
        Peux-tu ouvrir
        Peux-tu ouvrir la
        Est-ce que
        Est-ce que tu peux
        Est-ce que le magasin
        Je veux que tu
        Traduis cette page
        Traduis cette page en
        Montre-moi comment
        Montre-moi comment changer
        Montre-moi comment changer mon
        Comment
        Comment changer
        Comment ouvrir la
        Quelle est la
        Quelle est la meilleure façon d'aller de Montréal
        Comment changer la police
        Quelle est la différence
        Quelle est la différence entre un chat
        Quelle est la capitale
        Quel temps fait
        Qu'est-ce que
        Qu'est-ce que ce bouton
        C'est quoi
        C'est quoi la
        C'est quoi le nom
        Où est
        Où est le
        Où est le bouton
        Pourquoi mon ordinateur
        Écris un courriel à Anna
        Écris un courriel qui dit que je serai en retard
        Ouvre Notes et écris la liste d'épicerie
        Ouvre Notes pour écrire une lettre
        Envoie un message à Anna
        Dis à Anna que je serai en retard
        Réponds que je ne peux pas venir
        Ajoute du lait à la liste
        Rappelle-moi d'appeler Anna demain
        Mets un minuteur de dix minutes
        Crée un dossier qui s'appelle Factures
        Cherche une recette de pain aux bananes
        Trouve un vol pour Paris
        Joue de la musique
        Quand le téléchargement est fini
        Quand il répond ouvre le clavardage
        Dis-moi quand c'est fini
        Supprime ce fichier
        Peux-tu supprimer ce fichier
        Vide la corbeille
        Ferme toutes les fenêtres
        Appelle le cinq un quatre
        Ouvre la page 3
        Ouvre la page trois
        Ouvre Safari, Mail et Notes
        Ouvre Safari et Notes
        Clique sur le bouton rouge et bleu
        D'abord ouvre mon calendrier
        Oui
        Non, l'autre
        """)

    goesOn("fr", """
        J'aimerais ouvrir mon calendrier
        Montre-moi des photos
        Montre-moi des recettes
        Montre-moi quelque chose
        Montre-moi quelques photos
        Affiche des photos
        Quel est le plus grand pays
        Quelle est la plus haute montagne
        Qui est le premier homme
        Quel est le principal problème
        Quelle est la principale raison
        Quand est la prochaine réunion
        C'est quoi le plus grand pays
        C'est quoi la principale raison
        Comment transférer mes photos
        Comment importer mes favoris
        Comment empêcher mon ordinateur
        Comment arrêter mon ordinateur
        Comment utiliser mon téléphone
        Comment enregistrer ce fichier
        Comment synchroniser mon téléphone
        Comment je peux transférer mes photos
        Comment tourner mon écran
        Va écrire un message à Anna
        Va chercher une recette en ligne
        Va chercher un vol en Italie
        Je veux aller à Paris
        J'aimerais aller au cinéma
        Je voudrais quitter mon travail
        Je veux lancer mon entreprise
        Je voudrais ouvrir un compte bancaire
        Clique sur celui
        Clique sur celle
        Clique sur ceux
        Clique sur le bouton à côté
        Clique sur le bouton au-dessus
        Clique sur le bouton en dessous
        Clique sur le bouton rouge à côté
        Qui est en train
        Ouvre mon calendrier afin
        Ouvre mon calendrier sinon
        C'est quoi un bon restaurant
        Quelles sont les principales causes
        Où est la pharmacie la plus proche
        Quelle est la racine carrée
        Résume cette vidéo à partir
        Traduis cette page en anglais mais garde
        """)
    pauses("fr", """
        Clique sur le bouton bleu non | le rouge
        Clique sur le bouton bleu attends | le rouge
        Clique sur le bouton bleu pardon | le vert
        Clique sur le bouton bleu enfin | le vert
        Clique sur le bouton bleu plutôt | le vert
        Clique sur le bouton bleu oh | non
        Ferme cette fenêtre non attends | garde-la
        Explique-moi | comment ça marche
        Explique en détail | cette fonction
        Explique-moi en détail | ce que ça fait
        Résume en français | la deuxième section
        Lis-moi | le deuxième paragraphe
        Traduis ça en espagnol | où est la gare
        Traduis cette phrase en anglais | je voudrais un café
        Traduis ce mot en italien | papillon
        Lis cette phrase | où est la gare
        Explique cette phrase | il pleut des cordes
        Qu'est-ce que ce mot veut dire | dans cette phrase
        Ouvre un nouveau courriel à Anna | pour lui dire que je serai en retard
        Commence un courriel à Anna | pour lui dire que je serai en retard
        Lance une recherche | pour des vols
        Démarre une liste | avec du lait
        Ouvre un nouveau document | et écris une lettre
        Clique sur la barre de recherche | et écris pizza
        """)
    pauses("fr", """
        Éteins mon ordinateur | quand le téléchargement est fini
        Arrête mon ordinateur | dans une heure
        Ferme mon ordinateur | quand le téléchargement est fini
        Redémarre mon Mac | ce soir
        Clique sur le bouton supprimer | à côté du vieux fichier
        Comment supprimer mon compte | sur ce site
        Ferme les autres onglets | sauf Gmail
        Ferme l'autre onglet | et celui d'après
        Ferme mes applications | sauf Safari
        Quitte mes applications | sauf Notes
        Ferme ces fenêtres | mais pas la première
        Désactive le wifi | jusqu'à demain
        Désactive les notifications | de Slack
        Copie ces photos | sur ma clé USB
        Copie ce fichier | sur mon bureau
        Déplace ce fichier | dans mes documents
        Ouvre l'app Notes | et écris du lait
        Ouvre Safari s'il te plaît | et va sur YouTube
        Ouvre Safari et va sur YouTube | et cherche des vidéos de chats
        Ouvre le dernier courriel | de mon patron
        Ouvre la page d'accueil | de Radio-Canada
        Va sur le profil | de ma sœur
        Ouvre le calendrier | de l'équipe
        Ouvre la dernière conversation | avec Anna
        Ouvre la page que cet article | mentionne
        Ouvre ce fichier | dans Aperçu
        Va sur YouTube | et cherche du jazz
        Va sur ma page | de profil
        Va à la fin | du troisième paragraphe
        Montre-moi mon calendrier | de la semaine prochaine
        Montre-moi mes photos | de l'été dernier
        Quelle heure est-il | à Tokyo
        Quel temps fait-il demain | à Québec
        Quelle est la capitale du Canada | et combien de gens y habitent
        Qui est le président de la France | et quel âge a-t-il
        Comment installer mon imprimante | sur un autre ordinateur
        """)
    pauses("fr", """
        Clique sur le bouton de cette fenêtre | qui dit enregistrer
        Clique sur le lien dans ce courriel | qui dit confirmer
        Clique sur le lien de cet article | sur le climat
        Ouvre mon profil | sur LinkedIn
        Va sur mon profil | Facebook
        Va sur la page Wikipédia | d'Albert Einstein
        Ouvre la première application | de la liste
        Qu'est-ce que c'est | un trou noir
        Ça sert à quoi | ce bouton
        À quoi ça sert | un pare-feu
        Qu'est-ce que l'auteur veut dire | par là
        Qu'est-ce que mon médecin veut dire | par bénin
        C'est quoi cette application | qui permet de monter des vidéos
        C'est quoi ce site | où on compare les vols
        C'est quoi le code postal | de la tour Eiffel
        Que fait cette application | avec mes photos
        Où est le bouton bleu | dans Zoom
        Réduis cette image | à la moitié
        Réduis ça | de vingt pour cent
        Traduis cette page en chinois | traditionnel
        Copie cette adresse | dans mes contacts
        """)

    section("Other languages, and the wrong one")
    for language in ["es", "de", "it", "pt-BR", "nl", "ja", "ko", "zh", "sr-Latn", "", "eng-lish"] {
        expect(!SoundsFinished.isFinished("Open my calendar", language: language) && !SoundsFinished.knows(language), "in “\(language)”, nothing is told")
    }
    expect(SoundsFinished.knows("en-Latn-US") && SoundsFinished.knows("fr"))
    expect(SoundsFinished.isFinished("Open my calendar", language: "en-Latn-CA") && SoundsFinished.isFinished("Open my calendar", language: "EN_us"))
    expect(!SoundsFinished.isFinished("Open my calendar", language: "fr") && !SoundsFinished.isFinished("Ouvre mon calendrier", language: "en"),
           "each language knows its own words only")
    expect(!SoundsFinished.isFinished("Öffne meinen Kalender", language: "de") && !SoundsFinished.isFinished("Abre mi calendario", language: "es"))

    section("When what sounds finished goes")
    let usual = ListeningTimings.pressOnce
    expect(ListeningTimings.quietOnceFinished >= 1.2 && ListeningTimings.quietOnceFinished <= 1.5 && usual.quiet == 3, "half the usual quiet")
    expect(ListeningTimings.quietAfterFinishedWords > ListeningTimings.stillTalking, "and never what still changes, which would not go by itself")
    expectEqual(Heard().verdict(at: 2.3), .listen(until: 3.5), "a second and a half after the voice")
    expectEqual(Heard().verdict(at: 3.49), .listen(until: 3.5))
    expectEqual(Heard().verdict(at: 3.5), .done)
    expectEqual(Heard(words: 2.9).goesAt.map { ($0 * 100).rounded() / 100 }, 4.0, "recognition is late with the last word: a while after that, too")
    expect(!usual.mayStillBeTalking(now: Heard(words: 2.9).goesAt ?? 0, lastWordsAt: 2.9, lastFillerAt: nil), "and what goes is sent, not held back as cut short")
    expectEqual(Heard(words: 1.9).goesAt, 3.5, "the last word written while it was still being said")
    expectEqual(Heard(mayChangeUntil: 4.2).goesAt, 4.2, "another recognition may still have more to say")
    expectEqual(Heard(mayChangeUntil: 99).goesAt, 5.3, "but never later than usual")
    expectEqual(Heard().verdict(at: 3.5, .microphoneButton), .done, "the same rule, whatever the timings")
    var short = usual
    short.quiet = 1
    expectEqual(short.endingSooner(Heard().facts, mayChangeUntil: 0), short, "a shorter quiet stays")

    // In any doubt, everything is as it was: the quiet counts from the words.
    func asBefore(_ name: String, words: Double = 2.3, voice: Double = 2, line: UInt = #line, _ change: @escaping (inout QuickEnd.Facts) -> Void = { _ in }) {
        let heard = Heard(voice: voice, words: words, more: change)
        expectEqual(usual.endingSooner(heard.facts, mayChangeUntil: 0), usual, name, line: line)
    }
    asBefore("a whispered request: nobody knows when it ended") { ($0.lastVoiceAt, $0.voiceEndedAt, $0.lastSoundAt) = (nil, nil, nil) }
    asBefore("whispered after something said aloud", words: 6)
    asBefore("the voice goes on, and recognition is behind", voice: 2.7)
    asBefore("a television nobody can tell from the user", voice: 5)
    asBefore("an “umm” after the words", voice: 2.6) { $0.lastFillerAt = 2.6; $0.lastWordsAt = 2.4 }
    asBefore("an “umm”, after which the words before it are only written another way", words: 2.8, voice: 2.6) { ($0.lastFillerAt, $0.newWordsAt) = (2.6, 2.3) }
    expectEqual(Heard(words: 2.8) { $0.newWordsAt = 2.3 }.goesAt.map { ($0 * 100).rounded() / 100 }, 3.9, "without an “umm”, that only makes it a little later")
    expectEqual(Heard(words: 2.8) { ($0.lastFillerAt, $0.newWordsAt) = (1.9, 2.3) }.goesAt.map { ($0 * 100).rounded() / 100 }, 3.9, "nor does it with one before the last word")
    asBefore("the last word of what was said before the shortcut was pressed, to add something") { $0.takenOverAt = 2.1 }
    asBefore("the same, still being said as it was pressed", words: 2.8, voice: 2.5) { $0.takenOverAt = 2.1 }
    expectEqual(Heard(voice: 4, words: 4.3) { $0.takenOverAt = 2.1 }.goesAt, 5.5, "what was said since goes sooner")
    asBefore("a whole command has a quiet of its own") { $0.command = CommandQuiet(seconds: 1.5) }
    asBefore("no words yet") { $0.lastWordsAt = nil }
    expectEqual(Heard { $0.lastFillerAt = 1.9 }.goesAt, 3.5, "a long “-ow” in “window” is no “umm”: the word is written after it")

    // Somebody begins to talk again just then.
    expectEqual(Heard { $0.voicedSince = 3.45 }.verdict(at: 3.5), .listen(until: 3.45 + VoiceActivity.shortestVoice + ListeningTimings.soundComesWithin),
                "voiced sound just then is given the moment it takes to tell")
    expect(Heard { $0.lastVoiceAt = 3.4; $0.voiceEndedAt = 3.4 }.verdict(at: 3.5) != .done, "a voice just then is waited for")
    expectEqual(Heard { $0.lastSoundAt = 3.45 }.verdict(at: 3.5), .listen(until: 3.45 + QuickEnd.momentToTell), "and so is an “s”")
    expectEqual(Heard { $0.lastSoundAt = 9 }.goesAt, 3.5 + QuickEnd.longestHoldForSound, "but the clatter of a keyboard holds it up only so long")

    // The voice as it is heard: a pause within the request, a cough, and somebody going on.
    do {
        var activity = VoiceActivity()
        activity.hear(-60, at: 0)
        func hear(_ level: Double, voiced: Double, from: Double, to: Double) {
            for tenth in Int((from * 10).rounded())..<Int((to * 10).rounded()) { activity.hear(level, voicedFor: voiced, at: Double(tenth + 1) / 10) }
        }
        func ending(_ words: Double) -> ListeningTimings {
            usual.endingSooner(QuickEnd.Facts(lastWordsAt: words, lastVoiceAt: activity.lastVoiceAt, voiceEndedAt: activity.voiceEndedAt, lastSoundAt: activity.lastUserSoundAt,
                                              lastFillerAt: activity.lastFillerAt, voicedSince: activity.voicedSince), mayChangeUntil: 0)
        }
        hear(-30, voiced: 0.2, from: 0.5, to: 2)
        hear(-60, voiced: 0, from: 2, to: 3)
        expect(abs(ending(2.3).quiet - 1.2) < 0.001, "“open my calendar”, and a second of quiet: \(ending(2.3).quiet)")
        // “…and add a meeting” begins before anything of it is written.
        hear(-30, voiced: 0.2, from: 3, to: 3.4)
        expectEqual(ending(2.3), usual, "the user goes on: the usual quiet, until it is known with what")
        hear(-60, voiced: 0, from: 3.4, to: 4)
        expect(ending(3.7).quiet < 1.3, "and with new words, it counts from there")

        activity = VoiceActivity()
        activity.hear(-60, at: 0)
        hear(-30, voiced: 0.2, from: 0.5, to: 2)
        hear(-60, voiced: 0, from: 2, to: 3)
        activity.hear(-25, voicedFor: 0, at: 3.1)
        hear(-60, voiced: 0, from: 3.1, to: 3.5)
        expect(abs(ending(2.3).quiet - 1.2) < 0.001, "a cough in the pause changes nothing: \(ending(2.3).quiet)")
    }

    section("Written another way at the end of the phrase")
    for (before, after) in [("open my calendar", "Open my calendar."), ("And play some jazz", "Play some jazz"), ("Que du lait et du pain", "Du lait et du pain"), ("stop", "Stop.")] {
        expect(SoundsFinished.saysNoMore(after, than: before), "“\(after)” says no more than “\(before)”")
    }
    for (before, after) in [("open my calendar", "Open my calendar and"), ("open my calendar", "Open my calendars"), ("scroll down", "Scroll down scroll down"), ("", "Open"),
                            ("open my calendar", ""), ("Call Anna", "Call Anna Miller"), ("close the win", "close the window")] {
        expect(!SoundsFinished.saysNoMore(after, than: before), "“\(after)” may say more than “\(before)”")
    }

    // Which counts for an “umm” after the words: only what somebody says after it shows that they have thought.
    for (before, after) in [("click the blue button", "Click the blue button."), ("Click the blue button um", "Click the blue button."), ("Click the blue button", "Click the blue button um"),
                            ("click the blew button", "Click the blue button"), ("hide the side bar", "Hide the sidebar"), ("hide the sidebar", "Hide the side bar"),
                            ("Clique sur le bouton euh", "Clique sur le bouton"), ("open my calendar", "")] {
        expect(!SoundsFinished.saysMore(after, than: before), "nobody has said more from “\(before)” to “\(after)”")
    }
    for (before, after) in [("Click the blue", "Click the blue button"), ("close the win", "Close the window"), ("hide the side bar", "Hide the sidebar now"), ("", "Open"),
                            ("Click the blue button um", "Click the blue button and scroll down")] {
        expect(SoundsFinished.saysMore(after, than: before), "somebody has, from “\(before)” to “\(after)”")
    }
}
