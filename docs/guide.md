# The Wingsuit guide

Everything Wingsuit does, in detail. For a quick look at it, see the [first page](../README.md).

Ask your Mac for something, out loud or by typing, and Claude does it for you, shows you how, or just answers.

Wingsuit lives in the menu bar. Claude looks at your screen, then clicks and types for you, circles where to click and walks you through it one step at a time, or answers your question. It uses your own Claude plan through [Claude Code](https://code.claude.com/docs/en/overview), so there’s no API key to set up.

> Wingsuit is an independent project. It is not made by or affiliated with Anthropic.

**Contents:** [What it does](#what-it-does) · [Simple things, instantly](#simple-things-instantly) · [Talking to Wingsuit](#talking-to-wingsuit) · [Showing Claude what you mean](#showing-claude-what-you-mean) · [While Claude works](#while-claude-works) · [Tell me when… and timers](#tell-me-when-and-timers) · [Claude and its models](#claude-and-its-models) · [Memory](#memory) · [Off-limits apps](#off-limits-apps) · [Folders Claude can work in](#folders-claude-can-work-in) · [History and saved requests](#history-and-saved-requests) · [Teaching Wingsuit](#teaching-wingsuit) · [Get started](#get-started) · [Updates](#updates) · [Settings](#settings) · [Privacy](#privacy) · [Tests](#tests) · [How it works](#how-it-works) · [License](#license)

## What it does

Above the text field in the chat, pick how Claude should help:

- **Do it for me.** Claude looks at the screen, then clicks, types, scrolls, drags, presses keys, and opens apps and web pages until the task is done.
- **Show me how.** Claude circles where to click and explains each step, and you do it yourself. Wingsuit sees when you’ve done a step and moves on by itself, or you press **Next Step**. The chat shows where you are, like “Step 2 of 5”, and **Back** shows the step before again.
- **Just answer.** Claude looks at the screen or searches the web if it needs to, and answers in words. It doesn’t click or circle anything.

Then ask, for example “What’s on my screen?”, “Open my Downloads folder” or “Show me how to turn on Dark Mode”.

**It looks things up.** Ask about something that changes, like the news, the weather, prices or opening hours, and Claude searches the web, in every mode, and says in a few words where the answer comes from. Ask for the link or for its sources, and it writes out the addresses. The chat shows what it searches for. If you’d rather it didn’t, turn off **Look things up on the web** in Settings.

The chat floats at the bottom of the screen until you drag it somewhere else, and moves aside when Claude circles something behind it. The menu bar icon shows what’s going on: Wingsuit listening, Claude working, Claude needing your OK, or Claude having replied. A small ring means that Wingsuit is waiting for something you asked about, and a bell that it has news for you. Make it yours in Settings, with an accent color, a Small, Standard or Large chat, and a Soft, Pulse, Rainbow or Line glow around the screen while Claude works.

## Simple things, instantly

Some things don’t need Claude. Wingsuit does them itself, the moment you ask, typed or out loud, in English or French:

| | For example |
| --- | --- |
| **Apps** | “Open Safari”, “Switch to Notes”, “Open Mail and Calendar”, “Quit Spotify”, by the names people use, such as VS Code or iMessage |
| **Websites and searches** | “Go to YouTube”, “Go to example.com”, “Search for banana bread”, “Look up the Moon on Wikipedia”, “Search Amazon for desk lamps”, “Directions to the airport” |
| **Folders and settings** | “Open Downloads”, “Open the Trash”, “Open Wi-Fi settings” |
| **Sound and music** | “Volume 40%”, “Turn it down a bit”, “Mute”, “Next song”, “Pause the music” |
| **Screen** | “Brighter”, “Turn on Dark Mode”, “Take a screenshot”, “Turn off the display”, “Lock the screen” |
| **Windows and pages** | “Left half”, “Full screen”, “Minimize”, “New tab”, “Go back”, “Scroll down”, “Copy this”, “Show the desktop” |
| **Quick answers** | “What time is it in Tokyo?”, “What’s 15% of 80?”, “5 miles in kilometers”, “How long until Christmas?”, “How much battery do I have left?”, “Flip a coin” |
| **Timers** | “Set a timer for 10 minutes”, “Remind me in 20 minutes to check the oven”, “Cancel the timer” |
| **Wingsuit itself** | “Switch to Opus”, “New conversation”, “Open your settings”, “Switch to Show me how”, “Hide the chat” |

- Join up to five with “and”: “Open Notes and set the volume to 30”. “Open Claude and switch to Opus” goes to Claude, as an app or a website like that may have models of its own.
- A line with a bolt in the chat says what was done. With the chat closed it stays closed, and a small pill at the top of the screen says it instead, then fades.
- Only a request that is simple as a whole is done this way. With anything more in it, or any doubt about what you mean, it goes to Claude as always: “open Preview” is the app, but “show me the preview” is something on your screen, so Claude looks first. Nothing is ever sent, bought, deleted, installed or restarted this way.
- “Undo that”, or just “undo”, right afterwards puts things back the way they were: the volume, the brightness, Dark Mode, a window that was moved, apps that were hidden, or the model you switched from. Say it again to go back one more step. If you’ve changed it yourself since, it stays as you have it. A model that is to take over once Claude is done can be taken back for half a minute, with “undo that” or “cancel that”: Claude works on. If you’ve answered a question of Claude’s in between, “undo that” goes to Claude.
- “Now close it”, right after “Open Safari”, “Go to YouTube” or “Open Downloads”, closes the window or the tab that came with it, never one you had open before, and it doesn’t quit the app.
- When it isn’t plain what “that” or “it” is, Claude takes it: it hears what was done just before.
- Things are only done for you in Do it for me. If you’ve asked Claude to ask first **Before every action**, all of them go to Claude, except what is about Wingsuit itself, such as its model. With **Before changing anything**, those that change something do: saving, cutting, pasting, undoing, Dark Mode, closing a window or a tab, and quitting an app. Answers come in every mode.
- While Claude works, only the sound, music, brightness, timers and switching the model go this way, and what could be about Claude, such as just “pause” or “the next one”, goes to Claude. While it waits for your OK, “volume down” isn’t taken for an answer: it’s just done, and the question stays. While Claude works in the background, you have the screen, so more goes this way too: opening apps, pages, folders and settings, moving windows, Dark Mode and quick answers. “Scroll down” or “close the window” go to Claude even then, and so does anything that would get into the app it’s working in. Off-limits apps are left alone here too.
- If something doesn’t work, the chat says so, with a button that gives it to Claude. With the chat closed, Claude takes it from there by itself.

Settings › Claude has a switch for this, **Do simple things instantly**, and more examples.

## Talking to Wingsuit

**Press once to talk.** Press the shortcut once, from any app, and say what you need. Wingsuit sends it once you’ve been quiet for 3 seconds, or stops listening if you say nothing. Only your words keep it listening, and an “ummm” while you think: a cough, a laugh, a grunt or the clatter of your keyboard doesn’t. A simple thing, such as “volume up”, doesn’t wait that long: it’s done about half a second after you say it, or a little later where more words often follow, as after “open Safari”. A request for Claude that plainly sounds finished, such as “click the blue button”, “summarize this page” or “what does this mean”, goes after about a second and a half. Everything else has the full 3 seconds: a sentence that lacks its end, what people pause in, like something to write, translate, look for or list, a name, a place or a time, closing several things at once, and any answer to something Claude has just asked. That’s for English and French, and you can turn off **Send sooner when I sound finished** in Settings. Press the shortcut again to send right away, or twice quickly to open the chat and type instead. (If it has only just gone by itself, that press does nothing.) Wingsuit picks a shortcut macOS isn’t already using: **⌃Space** (Control-Space), or **⌃⇧Space** (Control-Shift-Space) if your Mac uses that to switch keyboards. The empty chat shows yours, and you can record another in Settings. You can also click the microphone in the chat, or choose **Talk to Wingsuit** from the menu bar icon.

**Or hold to talk.** Turn off **Press once to talk**, and a tap of the shortcut opens the chat, while holding it down talks until you let go. The shortcut works this way too while voice can’t work, for example while Dictation is off, and Wingsuit says what to turn on.

**You can tell when it’s listening.** A soft sound plays when listening starts and another when it stops. A small dot in your accent color shows at the top middle of the screen, just below the notch if your Mac has one, and swells gently with your voice.

**It picks the best microphone.** One you’ve plugged in comes first, then your Mac’s own, then a display’s or a camera’s, and a Bluetooth headset’s only if there’s nothing else: with one, your voice comes through much thinner, and what you listen to sounds worse, too. It looks at what’s connected every time it starts to listen. If a microphone is switched off, or a dock has none plugged into it, another takes over. Some microphones have a name that says nothing, such as “USB Audio”: while a display is connected, Wingsuit takes one like that for the display’s. Under **Microphone** in Settings, you can have it use the one macOS uses, or a certain one, whenever that’s connected.

**It listens twice.** On macOS 26 or later, two of Apple’s speech recognizers hear you. The quick one shows your words as you talk, and catches simple commands. The newer one gets far more words right in a noisy room or with a distant microphone, and its words are the ones that go to Claude. Where the two differ, Claude gets both, and works out what you meant. That takes the newer one’s model for your language, which your Mac may have already; Wingsuit never downloads one.

**It follows the closest voice.** Whoever is closest and loudest is the one Wingsuit listens to: a television, a radio or people further away are left out, before you talk, in your pauses and after you’ve finished, so they don’t keep it listening either. Nor is anything sent when only they talk after an answer. It takes a moment to tell voices apart, so for a second you may see somebody else’s words in the chat before they go away again. You can say “Hey Wingsuit” from across the room, also with a television on, as long as you’re clearly louder than it. What you say after that isn’t left out, even if somebody at the Mac is louder. Somebody about as loud as you can’t be told from you, and what is said at the very same time as your words stays in. This all happens on your Mac. Turn off **Focus on the closest voice** in Settings, and everything the microphone hears counts.

**Keep talking.** After Wingsuit answers something you said, it listens for 3 more seconds, so you can follow up without pressing anything. Say nothing and it stops quietly. Typing, the shortcut or Esc end it too. Saying “never mind” sends nothing, however you started talking.

**“Hey Wingsuit”.** Turn on **Listen for “Hey Wingsuit”** in Settings to talk without pressing anything: say “Hey Wingsuit”, then what you need, in one breath or after a moment. Wingsuit takes it just like a press of the shortcut, also while Claude works: say “Hey Wingsuit, the other one” to change what it’s doing, or “Hey Wingsuit, stop” to stop it. “Cancel” or “never mind” work too, and so does “stop” in French, Spanish, Portuguese, German or Italian.

- While this is on, the microphone stays on and macOS shows its orange dot. Listening for “Hey Wingsuit” happens on your Mac only, and nothing it hears goes to Claude until you say “Hey Wingsuit”.
- It works in languages written in the Latin alphabet, such as English, French or Spanish, and needs your Mac to recognize the voice language on its own. If it can’t yet, turning on Dictation in Keyboard settings usually helps.
- It never listens with a Bluetooth headset’s microphone, so the headset keeps sounding its best. If that’s the only microphone, it waits.
- What you say after “Hey Wingsuit” is heard by the quick recognizer alone.
- It pauses while your Mac is locked or asleep, and while you talk to Wingsuit another way. If it keeps failing, it stops, says why in Settings, and tries again by itself later.

**The chat can stay closed.** Talk with the chat closed and it stays closed while Claude works: the menu bar icon shows how it’s going, and the chat opens only if Claude needs you. In Just answer, it opens with the answer. Turn on **Open the chat while I talk** to see it every time.

## Showing Claude what you mean

**Files and pictures.** Drop them on the chat, or paste with ⌘V, then ask, or just send them. Up to 5 at a time go with your next request, typed or spoken, or with what you add while Claude works:

- pictures, made small enough for Claude
- text files and code, up to 200 KB each (the start of a longer one)
- the text of PDFs, and of RTF, Word and OpenDocument files up to 20 MB (a larger one goes by its name and where it is)
- any other file or folder, by its name and where it is

**Ask About an Area.** Click the viewfinder button beside the microphone, or choose **Ask About an Area…** from the menu bar icon or the ⋯ menu, then drag a box around the area you mean. Esc cancels.

**Selected text.** Select text in any app and press the shortcut for it, usually **⌃⇧X** (Control-Shift-X). Then pick **Explain**, **Summarize**, **Translate** or **Rewrite**, or ask your own question.

- **Translate** puts the text into your Mac’s language, or into English if it’s in that language already (into French, on a Mac set to English).
- **Rewrite** types the new version over the selection, once the app it came from is back in front with the same text still selected.
- Wingsuit reads the selection through Accessibility. Where an app doesn’t say what’s selected, Wingsuit copies it and puts your clipboard back as it was, except when the clipboard holds something private, such as a password: then it doesn’t copy. It never reads from a password field, nor from an app you’ve put off limits, and it leaves unread what an app marks as private when it copies it, as password managers do.
- Files selected in the Finder go as the files, as if you had dropped them on the chat. Words you select in one of Claude’s answers in the chat work too, without **Rewrite**.
- You can change this shortcut, or turn it off, in Settings.

## While Claude works

**You can talk to it while it works.** If it’s about to click the wrong thing, press the shortcut and say “no, the other one”. Or type it: press the shortcut twice, or click the chat’s text field. Claude waits while you talk or type, leaves undone what it was about to do, and goes on with the same task, without starting over. If you say nothing after all, it just carries on. What you add shows in the chat and stays with the request in your history. On its own, “stop”, “cancel” or “never mind” stops Claude, and so does “arrête” or “annule”. After just “wait”, it asks what you’d like instead.

**It asks before acting.** Choose how often Claude stops for your OK:

- **Never**
- **For important things**, the default: before sending something other people will see, deleting for good, paying, installing, or changing security settings
- **Before changing anything**, such as saving, sending, moving files or changing a setting
- **Before every action**, with a few quick steps in a row asked about together

The chat shows what Claude wants to do, with **Allow** and **Don’t Allow**. You can also answer out loud, with the shortcut or “Hey Wingsuit”: only a plain “yes”, “OK” or “go ahead” allows it. Say what you’d like instead, as in “send it to Sam”, and that means no, and Claude goes by it. After something in between, like “sounds good”, Wingsuit asks for just a yes or a no. With no answer for 5 minutes, Claude doesn’t do it. With **Before every action**, the spots Claude would click are circled while you decide; if what’s there changes before you answer, such as a list moving down a row, it isn’t done, and you’re asked again.

**You can stop it any time.** Press **Esc** (in the background, that’s your app’s: see below), choose **Stop Claude** from the menu bar icon, or, with “Hey Wingsuit” on, say “Hey Wingsuit, stop”. That stops Claude’s helpers, too. Claude also stops if your Mac locks or goes to sleep. A drag that is stopped part-way is taken back and let go where it began, so nothing is dropped on the way, and any key or mouse button Claude is holding down is let go. While Claude works, the edge of the screen glows, unless you’ve turned that off in Settings, and your screen stays on.

**Claude has its own cursor.** It looks like your Mac’s, in your accent color, and glows a little. It shows where Claude clicks, drags, scrolls and points, and goes away while it’s not in use. A small label beside it says what Claude is doing, in a few words such as “Opening Settings”, and the chat says the same. You can turn the label off in Settings. Your own pointer stays where you left it: it only blinks out for about a tenth of a second while Claude clicks, and a little longer while Claude drags or scrolls. While you’re holding a mouse button down, Claude waits for you to let go, and if you’ve just clicked in the window it was about to use, it looks at the screen again first.

Pointing at something to see what shows up there, such as a menu, takes your pointer for longer: a second or so, and never more than 5. Move the mouse or scroll, and it’s yours again at once, and Claude looks again before it clicks anything there. If you click without moving the mouse, that click still goes to where Claude is pointing, and then your pointer is back too. **Esc** stops Claude.

**It works in full screen.** Claude’s cursor, the circles, the glow and the chat show over an app in full screen too, and Settings and History open right there instead of taking you back to the desktop. Claude picks from an app’s menus by name, without opening them, so it doesn’t matter that the menu bar is hidden. When it does need the menu bar or the Dock, it moves the pointer to the edge of the screen and waits for them to slide out.

**In games,** Claude can hold down keys and mouse buttons, several keys at once, and turn the view where a game has taken over the mouse. Move the mouse while Claude is holding a button down or dragging for a while, and it lets go. Claude looks at one picture at a time and thinks in between, so it’s better at games that wait for your move than at fast ones. A few games read the keyboard and the mouse straight from the hardware and never notice what Claude does, and some games and protected videos keep their picture out of screenshots. Claude then tells you so.

**It can work in the background.** Say “in the background” or “while I keep working”, or turn on **Work in the background when possible** in Settings, and Claude uses one app’s window while you go on in another. (With that setting, what you ask about the app you’re in, as in “archive this” or “make the title bigger”, is still done right there. Then Claude has your screen for that request, and the glow says so, unless you’ve turned it off. If you’ve gone to another app by then, Claude does it in the background, or asks.) Nothing comes to the front, your pointer and keyboard stay yours, and the screen doesn’t glow: a small pill in the menu bar says that Claude is at work, and where, like “Working in Notes”. (Where it would lie over an app, as below a notch or in full screen, it shows for a moment only, and the menu bar icon says the rest.) If the app comes forward by itself, even a little later, Wingsuit puts yours back in front. You can be in the same app, too: the window you’re in stays yours, and Claude takes another. Esc belongs to the app you’re in then, so stop Claude from the menu bar icon, with “Hey Wingsuit, stop”, or in the chat, which the shortcut opens: there, Esc works. A chat you close stays closed unless Claude has a question.

You can talk to it as always. When you speak, Claude waits, but it goes on while you type in the chat, as your keyboard is your own, and takes in what you add once you’ve sent it. That can change where it works: say “do it here instead”, or, while it has your screen, “in the background, please”, and you get your app back.

Not everything can be done this way. Right-clicks, dragging things, holding keys, and copying and pasting can’t, as they need your pointer, your keyboard or your clipboard. Many menu items and shortcuts, such as Save, Undo or Bold, only work while their app is in front. A pop-up menu blinks up for a moment while Claude picks from it. An app whose windows are all in another Space, or in full screen, can’t be used this way either. Nor can Terminal and other apps made for running commands: you’d want to see what is run there. It also depends on the app: ordinary Mac apps take it best, web browsers such as Chrome and apps built like them can ignore a click or a key while they’re behind other windows, and most games can’t be used at all. Chrome and apps built like it only tell what is on a page once a bit of their window has been in sight. If other windows cover all of it, Claude asks you to let it show; leave a strip of it in view, and Claude can go from page to page. Claude looks after each action whether it worked, and when it can’t go on without your screen, it asks you first. If you never want to be asked, it says that it needs your screen, and waits until you pause in your typing. Once it’s done there, you’re back where you were. What you’ve asked to see, as in “open Sam’s mail, I want to read it”, stays in front.

**It can get helpers.** When a request has parts that don’t depend on each other, such as “put the ten birthdays on this list into Calendar and add the guests to Contacts”, Claude can hand one or two of them to helpers. If you’d rather have one Claude do it all, turn off **Use helpers for big requests** in Settings. A helper is another Claude that works in one app in the background, at the same time as Claude does the rest. Your screen stays yours meanwhile, as Claude works in the background then too, and two never work in the same app. The chat shows what each helper is doing, and the pill and the menu bar icon say where they work. Each has a cursor in a color of its own, and Claude’s is in your accent color. You see one when its window isn’t covered and you aren’t in that app yourself.

A helper never asks you anything, and leaves sending, buying, deleting and installing to Claude, which asks you first if you’ve chosen that. Wingsuit doesn’t let a helper use the buttons and keys for those, as far as it can tell what they do. When the helpers are done, Claude looks over what they did and gives you one answer. What you add while they work goes to Claude, and **Stop Claude** stops them all. For small requests Claude works alone, as that’s quicker, and always in Show me how and Just answer, and if you’ve chosen to be asked before changes or before every action. Helpers use more of your Claude plan, as each looks at its window for itself.

**It’s quick.** When what you ask may be about your screen, a picture of it goes along, so Claude can start right away instead of looking first. Clicks happen at once: they never wait for Claude’s cursor to get there. After each action, Wingsuit looks again as soon as the screen has reacted and stopped changing, instead of waiting a set time. When Claude waits for something, such as a page that loads or the other player’s move, the wait ends once it seems to be there. Claude can also do several actions in one step, such as clicking a field, typing and pressing Return, and then look once.

**Steps in Show me how.** Claude draws circles right on the screen, with a few words beside each. Wingsuit notices when you click, type, drag or scroll, in any app, and once you pause, a quick check with a small Claude model tells whether the step is done. Then the next one follows. Circles nobody clicks fade after a few minutes, and **Hide Circles** clears them sooner.

**It tells you when it’s done.** When a request ends while the chat is closed, a notification says it’s done, stopped, or didn’t finish. One also comes when a step in Show me how is waiting for you, or when Claude needs your OK or your answer. Click it to open the chat. Wingsuit can also play a sound when Claude needs your OK (on at first) and when it’s done (off at first).

## Tell me when… and timers

**Ask to be told.** Say “Tell me when the download finishes”, “Let me know when the render is done” or “Remind me in 20 minutes to check the oven”. Claude sets it up and is done, and Wingsuit waits by itself while you do other things. Once it happens, a notification with a sound tells you, even if you turned off the notifications for requests, and the chat gets a line about it. macOS asks once whether Wingsuit may send notifications. Without them, the chat opens with a sound instead.

**And have the next thing done.** Say “When he answers, open the chat”, and Claude goes on by itself once it has happened: as a request in Do it for me, asking for your OK as usual, once Claude is free and your hands have been off the keyboard and mouse for a few seconds. (With **Work in the background when possible** on, it doesn’t wait for your hands unless you’re typing in Wingsuit, and you can go on with what you’re doing.) You’re told just before. If your hands don’t rest within a minute, or it couldn’t start within 10 minutes, such as while you were away, it’s left to you, with a **Do It Now** button in the chat.

**What it watches.** Wingsuit watches the window it’s about, also while other windows cover it or it’s on another Space, or else the whole screen. It does so for an hour, or as long as you say, up to 12 hours. Every few seconds it takes a small picture and compares it on your Mac. A quick check with a small Claude model looks whether it has happened only when something has changed, and now and then in case. It looks twice before you’re told, and about 60 times at most for one thing, so it takes little of your plan.

- If the window is minimized, its app is hidden, or it’s a tab behind another one, Wingsuit says so, and goes on once it shows again. If the window is closed for good or the app quits, you’re told that it stopped watching.
- Only what shows in the window can be seen. If you go to another tab or conversation in it, Wingsuit notices and tells you, and goes on once you’re back. To do other things meanwhile, use another window.
- Web browsers stop updating a window that is completely covered, so leave a bit of it in sight.
- While your Mac is locked or asleep, or its screen is off, watching pauses, and goes on when you’re back.
- Off-limits apps can’t be watched.

**Timers.** Give a length, up to 7 days, or a time. Within an hour of ringing, a timer keeps your Mac from going to sleep by itself. One that comes due while your Mac is asleep rings when it wakes.

**While it waits.** What Wingsuit waits for shows above the text field, with how long it has been watching or how long is left. Click the × to stop it, or say “Cancel the timer”. The same list is in the menu bar icon’s menu, under **Waiting For**. Up to 5 things can be watched for at once, with 5 timers beside them. All of it goes on when you quit Wingsuit and open it again: while it’s closed, macOS rings the timers, but nothing is watched.

## Claude and its models

**Always ready.** Wingsuit keeps Claude Code running in the background, so a request never waits for it to start. Each request carries on the same conversation. After 15 quiet minutes, the next request starts a fresh one, and the chat shows where. **New Conversation** (⌘N) starts one whenever you like, and so does changing the model or how much Claude thinks in a menu or in Settings.

**Auto picks the model.** Auto, the default, sends quick requests like “click the first link” to the newest Haiku, and everything else to the newest Sonnet. A conversation that has needed Sonnet keeps it. Auto never picks a model that may use paid usage credits. If Claude turns one of the two down, because your plan doesn’t include it, say, Auto uses another in its place for a while, and Settings has a button to try it again.

**Less thinking for quick requests.** In Do it for me, short one-step requests like “click the first link” or “what app is this?” get less thinking, so they’re done sooner. Everything else gets the Thinking level you choose: **Quick**, **Balanced** (the default) or **Thorough**.

**Or choose the model.** Just say or type it: “switch to Opus”, “use Sonnet 5.5”, “change the model to Haiku”, or “switch back to Auto”. Wingsuit does that itself, at once, as long as **Do simple things instantly** is on in Settings, and the conversation goes on with the new model. While Claude works, it takes over once Claude is done. Where the name may be about something else, such as the answer to what Claude has just asked, or a haiku it has just written, your words go to Claude. “Switch Wingsuit to Opus” is always about Wingsuit. You can also choose it in Settings, from **Model** in the menu bar icon, or from the model’s name at the top of the chat. Sonnet, Opus, Haiku and Fable are there in their newest version, such as Opus 5.6, and move on to the next one when it comes out. Pick one of the earlier versions, or type any other model’s name under **Model**, and that’s the one you keep. A model that may be charged to paid usage credits rather than your plan is marked as such, and Wingsuit asks before switching to it.

**New models as they come out.** The list follows what your Claude Code offers, and new models come with a newer Claude Code. If yours updates itself, Wingsuit has it look for a newer version every few hours, and whenever you check for updates. If you installed it with Homebrew or npm, update it there, and Wingsuit notices. The chat then tells you once, and so does a quiet notification if you have them on and the chat is closed: “Claude Opus 5.6 and Sonnet 5.6 are here. Auto now uses Sonnet 5.6.” A conversation under way carries on as it is, and the next one has the new models.

**See how much of your plan is left.** Settings › Claude shows how much of each limit of your Claude plan is used, and when it starts again, with a bar for each: “This week, all models: 23% used, resets Friday at 10 AM”. The short version, like “23% of this week used”, is in the menu of the menu bar icon. When you get close to a limit, the chat says so once, and if Claude turns a request away because you’ve reached one, Wingsuit says when you can go on. Everything you do with Claude on your plan counts, not only Wingsuit. This needs a recent Claude Code: an older one doesn’t say how much is used, so nothing shows.

## Memory

Claude remembers useful things about you as you work together, such as the apps you use, and uses them in every request. When it saves something, a line in the chat says so: click it to see everything Claude remembers. There, in Settings, you can change or delete any of it, add things Claude should always know, like “I use Chrome”, or forget everything.

Wingsuit keeps up to 150 things. When it’s full, what Claude saved longest ago makes room, and what you added stays until you delete it. Turn off **Let Claude remember things about you**, and Claude remembers nothing new, and nothing saved is shared with Claude.

## Off-limits apps

Wingsuit never looks at or touches the apps you put off limits: their windows and menu bar icons are left out of what Claude sees, text you select in them is never read, nothing you do in them is noted while you teach Wingsuit a task, and Claude can’t click, type in or open them. If something Claude does brings one to the front anyway, such as a link or Spotlight, Wingsuit hides it again and tells Claude to leave it alone. Password managers you have installed, such as 1Password, Bitwarden or Apple’s Passwords, are on the list from the start; take one off and it stays off. Add any app in Settings. Wingsuit’s own windows, such as Settings and History, are always left out of what Claude sees too, so Claude can’t click in them either.

## Folders Claude can work in

Choose a folder, such as Downloads, and Claude works in it directly: “Tidy my Downloads”, “Put my screenshots in a folder of their own”, “Which of these invoices is from March?” That takes seconds, instead of lots of clicks in the Finder. Choose folders in Settings, under Privacy: Downloads, Desktop and Documents take one click, and **Choose Folder…** finds any other. There are none at first. When you ask for something in a folder Claude can’t work in yet, its reply has a **Choose Folder…** button, and once you’ve chosen, Claude goes on by itself.

- Claude can look through these folders and read the files in them: text, PDFs, documents and pictures, as when you attach them. In Do it for me, it can also move, rename and copy files, make folders and text files, and put things in the Trash.
- **Nothing is deleted for good, and nothing is overwritten.** What Claude removes goes to the Trash, and where a name is taken, the file gets a number, like “Invoice 2.pdf”.
- **You can undo it.** Each change is one line in the chat, such as “Moved 34 files into 5 folders”, with **Undo** beside the last one. Undo that, and the one before it can be undone too, until you start a new conversation or quit Wingsuit. Or just say “undo that”. Files that were changed or moved since stay as they are. If something is only in the way for now, such as a disk that isn’t connected, or another file with the old name, the chat says what, and you can click Undo again once it’s sorted out.
- **It asks when you want it to.** With **Before changing anything** or **Before every action**, you’re asked once about the whole change, such as “Move 34 files into 5 folders and put 3 in the Trash”, and **Show** lists every file. With **For important things**, you’re asked only about what other people see too: a change in an iCloud Drive folder you share with them, or something you share that would be moved, renamed or thrown away.
- Claude can’t get out of these folders, not even through a link in one. It leaves hidden files alone, takes an app or another package as one file, and downloads nothing that is only in iCloud or another cloud drive.
- To move something to another disk, Claude copies it there, and then puts the original in the Trash. A copy counts only once it’s whole: if a file in it can’t be read, or the disk is full, the original stays where it is, and nothing of the copy is left behind.
- A whole disk, your home folder, Library, system folders and other apps’ data can’t be chosen. If you rename or move a folder you chose, Wingsuit finds it again.

## History and saved requests

**History.** Wingsuit keeps your last 300 requests to Claude on your Mac, with what you added while Claude worked, what it did for each and the start of Claude’s reply. The last 100 things it did instantly are there too, with a bolt, but not the small ones you do all day, such as changing the volume, scrolling, copying, or closing a tab or a window. A helper counts as one thing Claude did, with the app it worked in. Wingsuit never keeps the text Claude typed for you, nor pictures of your screen. Of files Claude worked with in your folders, the list of what it did says only how many there were, but Claude’s reply can name them. Open it with **History…** from the menu bar icon to search it, ask the same thing again with **Do Again**, copy or delete a request, or clear it all. Do Again runs a request in the mode it was asked in, for that request only. Wingsuit never keeps what you attached or selected, so a request that had any of it isn’t sent again without it: its words wait in the chat, which says what to attach or select again. You can turn history off in Settings.

**Saved requests.** Save the things you ask for often, like “Tidy my Downloads folder”: right-click a request in the chat or in History. Then run one with a click, from **Saved Requests** in the menu bar icon or from the empty chat. Each runs in the mode it was saved in, for that request only, and if the chat is closed, it stays closed. A request that had attachments or selected text can’t be saved, as they aren’t kept. You can keep up to 30, and add, change or reorder them in Settings.

## Teaching Wingsuit

Do a task once while Wingsuit watches, and Claude turns it into a saved request that you can run with a click.

Choose **Teach Wingsuit…** from the menu bar icon, in Settings under Saved, or beside the requests in the empty chat. Or just say “watch me do this”. The chat makes way for a small bar, and an eye shows at the top of the screen for as long as Wingsuit watches. Then:

1. **Do the task** as you usually do. Wingsuit notes the steps: what you click, by its name, how you leave a switch or a slider, the menu items you choose, the shortcuts you press, the apps and web pages you go to, and the fields you type in. The bar counts them. Drag it aside if it’s in your way.
2. **Click Done.** If you typed anything, Wingsuit shows you each text, as it was in the end, and asks what to do with it: **Use this text each time**, or **Ask me each time** for what changes, such as a name or a date. Card numbers start out as that, and so does what you type in a field for a PIN or a code. Click the ✕ to leave out one you don’t need.
3. **Look over the request** that Claude writes: what the task is for, its steps, and a name. Change what you like, or click **Try Again** to have it written once more. Then click **Save**.

From then on it’s a saved request like any other, in Do it for me. Claude looks at the screen and finds its way, also when things have moved, and asks for your OK as you’ve set it to. It can be done in the background, too, as far as the apps in it allow that. What it is to ask you for each time, it asks for first: the chat opens with the question, and your answer goes in the mode of that request, whichever one you’ve chosen in the chat. Change the request itself in Settings, under Saved.

**What Wingsuit doesn’t note.** What you type in a password field, also while you have the password shown, if the field’s name says what it’s for. And nothing at all while macOS says that one is active. A password you type anywhere else is a text like any other: you see it before anything goes to Claude, and can leave it out. Anything in off-limits apps, or in Wingsuit’s own windows. The bar says so when it looks away. And if Wingsuit can’t read what you typed, or can’t tell whether it was a password, it doesn’t keep the text: Claude asks you for it each time instead.

**When it ends.** Esc cancels. Once there are steps to lose, press it twice in a row, as the task may need the key too. Wingsuit also stops by itself after 10 minutes, after 100 steps, or when your Mac locks or goes to sleep, and what it noted waits for you. Meanwhile, nothing else starts: requests, your shortcut and “Hey Wingsuit” wait until you’re done. A timer still rings, and what was to come next then waits, too.

Your history says that you taught Wingsuit a request, and its name, never the steps.

## Get started

### What you need

- A Mac with Apple silicon, running macOS 14 Sonoma or later.
- A paid Claude plan, such as Pro or Max.
- [Claude Code](https://code.claude.com/docs/en/setup) 2.1.284 or later, signed in with that plan. Wingsuit’s setup checklist helps with this.
- Apple’s Command Line Tools, to build Wingsuit: `xcode-select --install`. Xcode itself isn’t needed.

### Build

```sh
./Scripts/build.sh            # optimized build, in build/Wingsuit.app
./Scripts/build.sh --debug    # quicker build, for development
```

The build draws the app icon, compiles Wingsuit with `swiftc`, and signs it.

### Install

Quit Wingsuit if it’s running, then:

```sh
ditto build/Wingsuit.app /Applications/Wingsuit.app
open /Applications/Wingsuit.app
```

You only do this once: from then on, Wingsuit updates itself, as long as it is signed with your own identity (see [Keep your permissions when you update](#keep-your-permissions-when-you-update) and [Updates](#updates)).

### Set up

Wingsuit’s icon appears in the menu bar, and a checklist walks you through the rest. You can open it again any time with **Setup Checklist…** from the menu bar icon.

1. **Claude Code.** The checklist looks for it on your Mac. If it’s missing, **Get Claude Code** opens its download page; if it’s too old, **Update** updates it in a Terminal window, unless Wingsuit is updating it already.
2. **Sign in.** A Terminal window opens and sends you to your browser to sign in to Claude. Wingsuit never sees your password.
3. **Screen Recording.** macOS asks first. Then turn on Wingsuit in System Settings › Privacy & Security › Screen Recording (**Screen & System Audio Recording** on macOS 15 and later), and restart Wingsuit with the checklist’s button.
4. **Accessibility.** Turn on Wingsuit in System Settings › Privacy & Security › Accessibility.
5. **Voice**, if you like. Click **Turn On**, or just press the shortcut once later, and allow the **Microphone** and **Speech Recognition**. macOS recognizes speech for apps only while Dictation is on, so if it’s off, Wingsuit asks you to turn it on in Keyboard settings.

Here’s what each permission is for:

| Permission | What Wingsuit uses it for |
| --- | --- |
| Screen Recording | Showing Claude your screen: a picture as you ask for something, the screenshots it takes while it helps you, or pictures of just one window while it works in the background, the pictures that tell when a step in Show me how is done, the part of the screen you mark, the window or screen you ask it to watch, and small pictures of what you click while you teach Wingsuit a task. Wingsuit doesn’t look at your screen otherwise. |
| Accessibility | Clicking, typing, scrolling and pressing keys for Claude, using an app’s menus, reading and using an app’s window while Claude works in the background, pressing keys and moving windows for what Wingsuit does instantly, letting Esc stop Claude from any app, reading the text you’ve selected, and noting what you click and type while you teach Wingsuit a task. |
| Microphone and Speech Recognition (optional) | Turning what you say into a request. |
| Automation of System Events (optional) | Switching Dark Mode instantly, only if your version of macOS doesn’t let Wingsuit do it another way. macOS asks then, and if you say no, Claude does it. |
| Notifications (optional) | Telling you when Claude is done or needs you while the chat is closed, and what you asked to be told about, such as a timer. macOS asks the first time one is needed. |
| Files & Folders (optional) | Working in the [folders you choose](#folders-claude-can-work-in). macOS may ask when you choose Downloads, Desktop or Documents, or a folder on another disk. |

### Keep your permissions when you update

Out of the box, each build is signed for your Mac only (“ad hoc”), and macOS ties Wingsuit’s permissions to that exact build. So after you install a new build, turn Wingsuit off and on again under Screen Recording and Accessibility in System Settings › Privacy & Security.

To skip that from now on, make a signing identity. It’s optional, and you only do it once:

```sh
./Scripts/make-signing-identity.sh
```

It makes a self-signed certificate named “Wingsuit Local Signing” and keeps it in your login keychain, on this Mac only. From then on, `build.sh` signs every build with it, so macOS knows each new build is the same Wingsuit and keeps its permissions. The first build signed with it may show a macOS dialog asking to let `codesign` use the key: enter your Mac password and choose **Always Allow**. Then install that build and give Wingsuit its permissions one last time.

macOS treats anything signed with this identity as Wingsuit, with Wingsuit’s permissions, so keep it to yourself: don’t export it or share it. To remove it, delete “Wingsuit Local Signing” and its key in Keychain Access, or run:

```sh
security delete-identity -c "Wingsuit Local Signing" ~/Library/Keychains/login.keychain-db
```

Builds are then signed for your Mac only again, and Wingsuit can no longer update itself.

## Updates

Wingsuit updates itself, so you don’t have to download and install each new version. Every few hours, and after your Mac wakes, it asks GitHub for the latest release of [TTTcad/wingsuit](https://github.com/TTTcad/wingsuit). The repository is public, so this needs no sign-in. When there’s a newer version, Wingsuit downloads it, checks it, and waits until nothing is going on and you haven’t used Wingsuit for a couple of minutes: no request, no listening, no question waiting for you, no timer about to ring, nothing typed in the chat, Settings closed, and no conversation Claude could still carry on, so an update waits for the 15 quiet minutes after which the next request would start a fresh conversation anyway. It also waits, for a day at most, while the chat still has an **Undo** for something Claude did to your files. Then it quits, the new version takes its place, and it opens again by itself, without coming to the front, with the chat open if it was. Your settings, history, memory, timers and permissions stay as they were, and the chat starts a fresh conversation. The chat says that Wingsuit was updated the first time you open it, with **What’s New** beside it, and so does a notification if you have them on.

The old and the new Wingsuit swap places in a single step, so Wingsuit is never missing from its folder, not even for a moment. The old one is kept until the new one has opened and run for a few seconds: if the new one doesn’t get that far, it is stopped, and the old one is put back and opened. Should Wingsuit ever not open after an update, the old version may still be beside it, hidden as `.Wingsuit-update.app`: in Finder, press ⇧⌘. to show hidden files, then open it.

**If you downloaded Wingsuit,** there’s nothing to set up: keep it in your Applications folder, and updates install by themselves. They’re signed with TTTcad’s key, like the Wingsuit you downloaded. What follows about a signing identity is for those who build Wingsuit themselves.

**Only your own builds are installed.** Before installing an update, Wingsuit checks that the download holds exactly one Wingsuit.app, of the version the release names, and that its code signature is valid and was made with the same “Wingsuit Local Signing” identity as the Wingsuit you’re running. Anyone can read the repository, but only builds signed with the key on your Mac get through. If anything doesn’t check out, nothing is installed, and Settings says why.

So updating needs the signing identity: see [Keep your permissions when you update](#keep-your-permissions-when-you-update). A build signed for your Mac only (“ad hoc”) still checks for updates, but never installs one, and Settings tells you so. Wingsuit also has to be able to replace itself, so keep it in a folder you can change: Applications, or, on an account that isn’t an administrator’s, the Applications folder in your home folder. If macOS ever says that Wingsuit was prevented from modifying apps, turn Wingsuit on under System Settings › Privacy & Security › App Management, then click **Try Again**.

**Building Wingsuit yourself?** The releases here are signed with TTTcad’s key, so a Wingsuit you build won’t install them. Point `WingsuitUpdateRepository` in `Resources/Info.plist` at your own fork, whose releases you sign with your own identity, or turn updates off.

**In Settings.** General › Updates says how it’s going: up to date, downloading, waiting for Wingsuit to be idle, or a problem. When the problem is the network, such as no connection, Wingsuit tries again later. **Check Now** checks right away, and so does **Check for Updates…** in the menu bar icon. Both also have a Claude Code that updates itself look for a newer version, which is how [new Claude models](#claude-and-its-models) arrive, and a line there says which version you have. **Install Now** installs an update as soon as nothing is going on, without waiting for you to leave Wingsuit alone or for the conversation to end. To stop updates, turn off **Update Wingsuit automatically**: Wingsuit then only checks when you click Check Now, and only installs what it finds when you click Install Now. (Claude Code goes on updating itself.) If a download doesn’t check out, or an update doesn’t install, you keep the Wingsuit you have, and Wingsuit doesn’t download that file again by itself, not even when you click Check Now: Settings says what went wrong, and **Try Again** tries once more. A release whose file is uploaded again is tried as usual.

**Publish a new version.** On the Mac with the signing identity, in your clone of the repository, on main, with everything committed:

```sh
./Scripts/release.sh 1.2.0              # notes made from the commits since the last release
./Scripts/release.sh 1.2.0 notes.md     # or notes of your own
```

It needs the [GitHub CLI](https://cli.github.com), signed in with `gh auth login`. It sets the version in `Resources/Info.plist` and counts the build number up, builds Wingsuit signed with your identity and checks the signature, zips it as `build/Wingsuit-1.2.0.zip`, commits “Wingsuit 1.2.0”, tags `v1.2.0`, pushes main and the tag, and publishes a GitHub release with the zip. Every Wingsuit that updates itself picks it up within a few hours. Drafts and pre-releases are left alone, so you can prepare a release on GitHub without it going out.

## Settings

Open Settings from the menu bar icon or the ⋯ menu in the chat, or press ⌘, while the chat is open. It has six tabs:

| Tab | What’s there |
| --- | --- |
| **General** | Accent color: one of six, or any color from the color wheel, for Claude’s cursor too. **Glow while Claude works**, on or off, and how the edge of the screen glows: Soft, Pulse, Rainbow or Line. **Show what Claude is doing beside its cursor**. Chat size: Small, Standard or Large, for that label too. Sounds when Claude needs your OK and when it’s done. Notifications when Claude is done or needs you. Opening Wingsuit when you log in. **Update Wingsuit automatically**, how updating is going, **What’s New** in your version, which Claude Code you have, **Check Now** and **Install Now**. |
| **Voice** | The shortcut, and **Press once to talk**. The shortcut for selected text, or none. Voice language. **Microphone**. **Focus on the closest voice**. **Send sooner when I sound finished**. **Open the chat while I talk**. **Listen for “Hey Wingsuit”**, and how that’s going. **Keep listening after replies**. Sounds when listening starts and stops. |
| **Claude** | How often Claude asks before acting. **Work in the background when possible**. **Use helpers for big requests**. Whether Show me how moves on by itself. **Look things up on the web**. **Do simple things instantly**, with examples of what to say. The model, Auto at first. How much Claude thinks. **Think less on quick requests**. **Plan usage**: how much of your Claude plan is used. |
| **Memory** | Whether Claude remembers things about you, and everything it remembers: search it, change it, delete it, add your own, or **Forget Everything…** |
| **Privacy** | Off-limits apps. **Folders Claude can work in**: add one, or take one off. Whether Wingsuit keeps a history of your requests, and **Open History…** |
| **Saved** | Your saved requests: add, change, reorder or delete them, or **Teach Wingsuit…** a new one. |

## Privacy

**What goes to Claude.** Your requests, with a picture of your screen as you ask when they may be about it, the screenshots Claude takes while it helps you, what’s in an app’s window while it works there in the background and the titles of that app’s other windows, what you attach, what Claude remembers about you, and, in the folders you let it work in, the names of the files it lists and what is in the files it reads go to Anthropic through Claude Code, under your own Claude account, as in any conversation with Claude. With helpers, each gets its part of the request as Claude puts it, what is in the window it works in, and the titles of that app’s other windows. When you ask to be told about something on the screen, so do pictures of that window, or of the whole screen if it isn’t about one window: when it’s set up, when something in it changes, and now and then. A Claude Code that updates itself also asks Anthropic for newer versions, every few hours. What Wingsuit does instantly doesn’t go there by itself, but if you ask Claude for something within 10 minutes, the last few such requests and what came of them go along in one line. What Wingsuit waits for, your timers too, is told to Claude by name with your next request, for as long as it waits. A search you ask for opens in your browser, so its words go to the site you search. Off-limits apps, and Wingsuit’s own windows, are left out of every screenshot. Listening for “Hey Wingsuit”, and taking down the request that follows it, happens on your Mac only. When you talk to Wingsuit in other ways, macOS’s speech recognition turns your words into text, and Apple may do that on its servers, as with Dictation.

When Claude looks something up, the words it searches for go to Anthropic’s web search. Claude is told never to search with private things it sees or knows, such as names or messages, unless they are what you asked it to look up. With **Look things up on the web** off, it has no web search at all. To show how much of your plan is used, Claude Code asks Anthropic, at most about once a minute and never while Claude works. Wingsuit only shows it: it doesn’t send it anywhere, or write it down, not even in its log. It keeps only which limits it has told you about, so that it doesn’t repeat itself.

While you teach Wingsuit a task, nothing goes to Claude until you click Done. If you typed any text, you look it over first. Single keys you pressed are steps, like your clicks. Then Claude gets the steps, to write the request: the names of the apps, windows and controls, the addresses of web pages without what follows a “?”, the texts to use each time, and up to eight small pictures of what you clicked. The texts it is to ask you for each time, and those you leave out, stay on your Mac. Wingsuit takes them out of the names, too, along with what you picked from the suggestions for one, and leaves out pictures of the places where you typed one, or a password.

**What goes to GitHub.** To check for updates, Wingsuit asks GitHub’s public API for the latest release, every few hours, without signing in, and downloads it when it’s new. GitHub sees your IP address and that Wingsuit is asking, with its version number, and nothing else: no account, no cookies, nothing about you or your Mac. Turn off **Update Wingsuit automatically** in Settings and it only asks when you click Check Now.

**What stays on your Mac.**

| Where | What |
| --- | --- |
| `~/Library/Application Support/Wingsuit/history.json` | Your history: your last 300 requests to Claude and the last 100 things done instantly, each with what you added while Claude worked, its mode, model and outcome, whether you said it out loud, how many attachments of each kind it had (never what they were), whether it was done instantly, the start of Claude’s reply or Wingsuit’s own answer, and a line for each action, with the few words Claude gave it unless it typed something in that request |
| `~/Library/Application Support/Wingsuit/memory.json` | What Claude remembers about you |
| `~/Library/Application Support/Wingsuit/history-*.json`, `memory-*.json` | Copies Wingsuit keeps of a history or memory file before it would lose something in it: one it couldn’t read in full, or one a newer version of Wingsuit wrote. Clearing your history, or **Forget Everything**, deletes them too |
| `~/Library/Application Support/Wingsuit/waiting.json` | What Wingsuit waits for: your timers, and what it watches for, with the window’s title but no pictures. It’s deleted once nothing is left to wait for |
| `~/Library/Application Support/Wingsuit/mcp.json` | How Claude Code reaches Wingsuit’s tools, with a key that changes every time Wingsuit starts |
| `~/Library/Application Support/Wingsuit/mcp-helper-*.json` | The same for each helper, with a key of its own. It’s deleted once the helper is done |
| `~/Library/Application Support/Wingsuit/session/` | An empty folder for Claude Code to run in |
| `~/Library/Application Support/Wingsuit/*.command` | The small scripts the setup checklist opens in Terminal, to sign in or update Claude Code |
| `~/Library/Preferences/local.wingsuit.app.plist` | Your settings, saved requests and off-limits apps, where the folders are that Claude can work in, which limits of your plan Wingsuit has told you about, how loud you usually are, a number for each microphone, and what the displays you’ve connected are called |
| `~/Library/Caches/local.wingsuit.app/Updates/` | An update Wingsuit has downloaded, until it is installed, the small script that installs it, and the mark the new version leaves for it once it has started |
| `.Wingsuit-update.app`, hidden beside Wingsuit | While an update is installed: the new version, checked, then the old one, until the new one has started |
| `~/Library/Logs/Wingsuit/wingsuit.log` | A short log for troubleshooting, up to 2 MB, with older lines in `wingsuit.old.log` |

Only your user account can read the history, memory, waiting, tool connection and log files, and the copies of them. A file that another app hands over only once you drop it, such as a picture from a web browser, waits in a temporary folder until Wingsuit has read it, and is deleted then.

**What’s never kept.**

- Pictures of your screen are never saved, by Wingsuit or by Claude Code, which Wingsuit starts so that it doesn’t write conversations to disk. Those it compares while it watches something stay in memory, and only as long as it does.
- Recordings of your voice are never saved: only the words you said go into your request. To tell your voice from others, Wingsuit goes by how loud each one is, and keeps the last seconds of sound in memory while it listens for “Hey Wingsuit”, or everything since it began to listen, for a minute and a half at most. All that stays is how loud you usually are.
- The text Claude types for you is never kept in your history, only how long it was. In a request where Claude types something, its own few words for each action aren’t kept either, as they could give some of it away, nor is a menu item whose name has a word of it. Nor is what Claude searches the web for, only that it searched.
- What Wingsuit notes while you teach it a task, and the small pictures with it, are only ever in memory, and forgotten once you save the request or cancel. What stays is the request, as you saved it.
- The log notes what Wingsuit did and what went wrong, such as which tools ran and how each request ended. It never records pictures of your screen, nor what you typed or said, nor what you wait for, nor the names of your files, nor the messages to and from Claude, unless you turn on debug logging for troubleshooting (`WINGSUIT_DEBUG=1`, or `defaults write local.wingsuit.app debugLogging -bool true`).

**What Claude Code can do.** Only what Wingsuit’s tools allow, and searching the web while that’s on. Wingsuit starts it without any other tools of its own, so it can’t run commands, and it gets at files only through Wingsuit, in the folders you chose. A helper has less: the tools for one app’s window, without your files or the web search. Claude Code also leaves out your own Claude Code settings, hooks, skills, CLAUDE.md files and memories, which are meant for coding. It always uses the account Claude Code is signed in to, never an API key or token set in the environment.

## Tests

```sh
./Scripts/test.sh        # unit tests for the core logic
./Scripts/selftest.sh    # the built app tests itself, in safe mode
```

Build Wingsuit first: the self-test runs `build/Wingsuit.app`. In safe mode, nothing is captured from the screen, no clicks or keys go to other apps, and no app or web page is opened. The test keeps its settings and files in a folder of its own, so it can run while Wingsuit is open. Some parts show the chat and type in its text field, so leave the keyboard alone while it runs.

To run only some groups, name them. Groups joined by commas run one after the other, in one part, and the parts run side by side:

```sh
./Scripts/selftest.sh flows voice,menus
```

A few groups aren’t part of the usual run:

- `EXTRA=--real-cli ./Scripts/selftest.sh real-cli` checks the Claude Code installed on your Mac. If it’s signed in, it asks Claude two short questions, which count toward your plan.
- `EXTRA=--real-cli ./Scripts/selftest.sh whole whole-failures` runs Wingsuit with your real Claude Code, while a small server on your Mac answers in Claude’s place, so nothing goes to Claude and no sign-in is needed.
- `EXTRA=--real-claude ./Scripts/selftest.sh real-claude` asks Claude itself for about ninety things on a made-up Mac, to see whether it uses Wingsuit as it’s meant to. That takes a while, and it all counts toward your plan. `SelfTestRealClaude.swift` says how to run only some of them. With `--real-claude-rehearsal` instead, a stand-in does the right thing in each, which costs nothing. With `WINGSUIT_HELPER_RUNS=5` in front, it does only a few big requests, each five times with helpers and five times without, and says what both took.
- `EXTRA=--with-permissions ./Scripts/selftest.sh screen` uses the real screen, pointer and keyboard, inside a practice window the test opens for itself. The build needs Screen Recording and Accessibility, and you should leave your Mac alone while it runs.

A debug build (`./Scripts/build.sh --debug`) can also try the background for real, between two copies of itself: one opens a few windows behind yours, the other works in them the way Claude does, and prints what worked. It needs Accessibility, and Screen Recording for the pictures.

```sh
build/Wingsuit.app/Contents/MacOS/Wingsuit --try-background --pictures
```

To see how the interface looks, Wingsuit can draw each of its states into pictures, without anything showing on screen:

```sh
build/Wingsuit.app/Contents/MacOS/Wingsuit --snapshot build/snapshots
```

The pictures on the [first page](../README.md) are made the same way, from the interface itself. Draw them again when it has changed, and look at them before you commit them:

```sh
./Scripts/pictures.sh
```

## How it works

Wingsuit is written in Swift, with AppKit and SwiftUI, and has no dependencies. `Sources/Core` holds the logic, which the unit tests in `Tests` cover; `Sources/App` holds the app itself, which the self-test covers.

Wingsuit runs Claude Code (`claude -p`) in the background, and gives it a small set of tools through a built-in MCP server: take a screenshot, click, drag, scroll, type, press keys, choose from an app’s menus, move the pointer, open an app or a web page, work in one app’s window in the background and bring an app to the front again, wait, do several of those in one go, draw circles on the screen and clear them, ask for your OK, remember or forget something, start helpers and wait for them, start watching you do a task, have Wingsuit watch for something, set a timer, or stop waiting, and, once you’ve chosen a folder for it, list, read, change and undo changes to the files in there. Of Claude Code’s own tools, it has only the web search. Claude Code starts a copy of Wingsuit as its tool server, which passes each call on to the running app over a connection that needs the key in `mcp.json`. In Show me how, a short-lived second Claude Code, with the quickest model and no tools at all, compares pictures of the screen to tell when a step is done. One like it tells whether something you wait for has happened. Another one, also without tools, writes up a task you teach Wingsuit. A helper is a Claude Code of its own, too, with the tools for one app’s window alone. It ends with its part.

While you teach it, Wingsuit listens in on clicks and keys with a global event monitor: macOS passes them on to your apps at once, and only tells Wingsuit about them, so watching can’t slow them down. What each was meant for, Wingsuit asks the app through Accessibility, away from the main thread and for half a second at most, and puts the steps in order once the answers are in. As a menu or a dialog can be gone the moment you click in it, Wingsuit also looks at what the pointer comes to rest on, and forgets it again if you don’t click. It believes the keys only if it can read the text back from the field, but for a letter or two still on their way, and takes the field’s word for what macOS corrected or completed: a password typed blind, as in Terminal, never shows, so it isn’t kept.

What you say while Claude works waits in Wingsuit for Claude’s next step. Just before Wingsuit answers that tool call, it hands your words to Claude Code, which gives them to Claude together with the answer, in the same turn; the action isn’t done, and the answer says why. When Claude has no more steps to take, your words start another turn of the same request. Claude Code says which messages each turn answered, so Wingsuit knows when all of them have been read, and puts back in the text field any that weren’t.

Simple things never reach Claude Code. Wingsuit reads the whole request word by word, with a grammar and lists of apps, websites and settings of its own, in well under a millisecond on most requests; a word it doesn’t know sends the request to Claude. Apps, pages and folders open through macOS’s own workspace, the volume changes through Core Audio, windows move through Accessibility, and the rest are the shortcuts you would press yourself, pressed only in apps where they mean that. Where macOS has no public way, Wingsuit uses the functions macOS itself does, from its private DisplayServices (brightness), SkyLight (Dark Mode), login (locking the screen) and Dock (Mission Control, showing the desktop) code. Should one of those be missing, it falls back on System Events, a shortcut or the app, or leaves it to Claude. For “undo that” and “now close it”, Wingsuit remembers for two minutes how things were right before, and which windows the app had. (For a model that waits for Claude to be done, it’s half a minute.) In that time, macOS also tells it when you click or type in another app, as “undo” may be about your own words by then. All it keeps of that is when, never what.

Wingsuit tells microphones apart by how macOS says they’re connected, and a display’s or a camera’s by its name. It remembers what your displays are called, as a display that’s off can still have its microphone connected. macOS’s audio engine always begins with the microphone macOS uses, so Wingsuit gets the sound of any other straight from Core Audio. Apple’s newer recognizer, SpeechTranscriber, works on your Mac only. It hears the same sound as the one that shows your words, and says what it has made out once that ends, as a rule within a quarter of a second. So waiting for it takes hardly any time, and never more than a second: after that, the first one’s words go.

While you talk, the quiet that ends listening counts from the last new words speech recognition finds, or from the end of a held “ummm”: steady sound with the pitch of a voice, lasting half a second or more, which Wingsuit finds on your Mac by comparing the microphone’s sound with itself one period later (a normalized autocorrelation, with Accelerate). Shorter or broken sounds, and sounds without a pitch, such as a cough, a laugh or a click, don’t count. To follow the closest voice, Wingsuit listens to how loud the microphone hears things, forty times a second. The loudest voice is taken for yours, and whatever can be heard while it’s silent for the room. Anything closer to the room than to your voice is somebody else’s. That can’t be known at once, as a louder voice may still come: so it’s worked out anew ten times a second, from the beginning. A door, a cup or a cough is no voice, however loud: it lacks the steady tone of one. And after “Hey Wingsuit”, nothing about as loud as those words is ever left out. Speech recognition can’t take back what it has heard, but it hears a recording some twenty times as fast as people talk. So whenever it turns out that it has heard somebody else, another recognition hears everything once more, with silence in their place, and takes over once it has caught up. The first one’s words stand until then. A very soft voice, such as a whisper, is heard once more, louder, also in a quiet room, and so is one from across the room after “Hey Wingsuit”; once Wingsuit knows that you’re usually that soft, it’s made louder from your first word on, as a rule. With nobody else there and a voice of ordinary loudness, none of this is needed: recognition gets the microphone’s sound as it is, at once. While Wingsuit waits for “Hey Wingsuit” with a television on, whoever is closer than that is heard from their first word on, so that “Hey Wingsuit” begins what they say. After words that are a simple command as a whole, Wingsuit asks speech recognition for its last word once your voice has been quiet for about a third of a second, while the microphone stays on. If that was all, it’s done at once, or a moment later where more words often follow; if you go on talking, listening goes on with all you’ve said. Whether another request sounds finished is told on your Mac by its words alone. It then goes 1.5 seconds after your voice, unless nobody can tell when that went quiet, as when you whisper, or an “ummm” or somebody else can be heard: then it’s 3 seconds, as for everything else. So it is after a reply, too, with **Focus on the closest voice** off, as a television could be talking, and when Claude has just asked you something, as your answer may be the first of several things. When you let go of the shortcut, or press it again, it listens on until your voice is over, half a second at most, so that the last word isn’t cut off. Speech recognition takes a moment to find new words, though, so a voice heard just as listening would stop gets that moment, a second at most, in case it’s the start of more words.

Claude’s clicks go out as real mouse events, so they work in every app, in menus and in the Dock. A real event takes the pointer with it, so Wingsuit borrows yours for each one: it notes where the pointer is, hides it, sends the click, and a moment later puts the pointer back where you had it, plus however far you moved the mouse meanwhile. It goes back without a mouse event, so a menu Claude has just opened stays open. macOS lets an app that isn’t in front hide the pointer only through a setting Apple hasn’t made public, `SetsCursorInBackground`. Wingsuit looks it up as it runs, and has it on only around those moments. On a Mac without it, you’d see your pointer jump to each click and back, and everything else works the same. A hidden pointer always comes back: Wingsuit shows it after every action and when it quits, and should it ever hang, a separate timer shows it within about a second. Claude’s cursor is your Mac’s own arrow, recolored, in the same click-through window as the circles and the glow.

So that Claude never takes the pointer in the middle of a click or a drag of yours, and never types where you’ve just clicked, macOS tells Wingsuit when you click or scroll during a request that Claude carries out for you. All Wingsuit keeps of that is when you last clicked and in which window, by its number, and it forgets that when the request ends.

Menus are read, and items chosen, through Accessibility. Asked for what is in a menu, an app fills it in and works out which items can be chosen, just as when the menu opens. It does that about once a second at most, so Wingsuit gives an item that is missing or dimmed that long before it says so. Accessibility knows an item only by its place in the menu, and a menu can change at any moment: Wingsuit looks at what is there once more right before it chooses it, and starts over if that is something else by then. An app in full screen has a Space of its own, and the screen slides over to it: Wingsuit waits for that to end before it takes a picture. Whether a display is still sliding, only a call Apple hasn’t made public tells (`CGSManagedDisplayIsAnimating`), which Wingsuit looks up as it runs. In any case, for about a second after macOS says that the Space has changed, it goes on looking until the screen stands still. Games that have taken over the mouse go by how far it moves, not by where the pointer is, so each of Claude’s mouse events says that as well. A click that isn’t to move the mouse says it hasn’t moved, and goes to the game’s own window, wherever your pointer is. Such a game hides the pointer, which another call tells that is no longer in Apple’s headers (`CGCursorIsVisible`): Wingsuit then leaves the pointer to the game, and doesn’t tell macOS that the mouse moves it again. So that Claude lets go of a button it’s holding down the moment you take the mouse, macOS tells Wingsuit how you move it during a request that Claude carries out for you. None of that is kept.

In the background, Claude gets a picture of one window alone, a numbered list of its buttons, fields and rows, with what they hold, but never what’s in a password field, and the titles of the app’s other windows, but for the one you’re in. Both come from macOS: ScreenCaptureKit takes the picture, also while other windows cover it, and Accessibility, which VoiceOver uses too, says what’s in the window. Claude then presses a button, fills in a field or moves a scroll bar the way VoiceOver would, without the pointer. Shortcuts go to the menu item they stand for, and any other key goes to that app alone. An app hands both to whichever of its windows is in use there, so Wingsuit first makes Claude’s window that one, and yours again afterwards. While you’re in that app yourself, Claude only uses the controls of its own window. Chrome, Firefox and apps built on Electron only say what’s in their windows once they’re told to, so Wingsuit switches that on, and off again a few minutes after your last request. They and Safari also stop drawing a window that is completely covered: its picture can be an old one then, so Claude goes by the list. Which picture belongs to which window is something Accessibility doesn’t say: Wingsuit asks a function Apple hasn’t made public, `_AXUIElementGetWindow`, which it looks up as it runs. On a Mac without it, the window is found by its place and size.

A folder you let Claude work in is kept by its number on its disk, so it can be renamed. Wingsuit reaches everything in it one name at a time from the folder itself, and opens each folder on the way without following links (`openat` with `O_NOFOLLOW`), so neither “..” nor a link, nor a folder swapped for another at the last moment, leads anywhere else. A list of changes is worked out as a whole before the first one is made, and worked out again after you’ve been asked: should it no longer come to the same, nothing is done. Files move with `renameatx_np` and `RENAME_EXCL`, which refuses to replace anything (a disk without that, such as a memory card, is looked at just before), and go to the Trash as in the Finder. A copy is made under a hidden name, compared with the original, and only then given its own name; on your Mac’s own disk, its files are clones, which take hardly any time or room. While Wingsuit works with files, macOS is told not to download any that are only in iCloud.

Updates come from the repository’s GitHub releases, through `URLSession` alone. Before ditto unpacks a download, Wingsuit reads the whole zip archive itself and unpacks every entry in memory, to check that it holds exactly what it lists, no bigger and under no other name; afterwards, it checks that what ditto unpacked is what was listed. macOS’s code-signing checks compare the app with the running Wingsuit’s designated requirement. Once Wingsuit has quit, a small shell script has the old Wingsuit swap itself with the new one (`renamex_np` with `RENAME_SWAP`), opens the new one, and swaps the old one back if the new one doesn’t say it has started.

## License

Wingsuit is open source under the [Apache License 2.0](../LICENSE), created by [TTTcad](https://github.com/TTTcad).

You’re free to use it, change it and share it, even commercially. If you share Wingsuit or anything built on it, keep the [LICENSE](../LICENSE) and [NOTICE](../NOTICE) files with it, which credit TTTcad as its creator, and say what you changed. The license doesn’t let you use the Wingsuit name or TTTcad’s name to promote your own version.
