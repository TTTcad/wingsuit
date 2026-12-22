<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Wingsuit’s icon: a blue wingsuit flyer on a night sky">
</p>

<h1 align="center">Wingsuit</h1>

<p align="center">
  <b>Ask your Mac, out loud or by typing, and Claude does it for you, shows you how, or just answers.</b>
</p>

<p align="center">
  <a href="https://github.com/TTTcad/wingsuit/releases/latest">Download the latest version</a> · macOS 14 or later on Apple silicon · <a href="LICENSE">Apache License 2.0</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="A Mac’s screen with a soft blue glow around its edge. In Wingsuit’s chat, someone has asked: “Tell Sam I’d love to come, and ask what I can bring.” Claude’s blue cursor is in the reply to Sam’s message, where it has just typed: “I’d love to! What can I bring?”">
</picture>

## See it work

<p align="center">
  <img src="docs/images/demo.gif" width="660" alt="Wingsuit listens and writes down: “Move the dentist to Thursday and remind me an hour before.” Claude’s cursor drags the appointment from Tuesday to Thursday, then turns on its reminder. Claude answers: “Done. The dentist is on Thursday at 9:30 now, with a reminder an hour before.” Wingsuit then listens for a few more seconds."><br>
  <sub>An illustration, drawn with Wingsuit’s own interface. It isn’t a recording.</sub>
</p>

## What you can say

**Do it for me.** Claude clicks, types and opens things until it’s done.

> “Move the dentist to Thursday and remind me an hour before.”<br>
> “Put the screenshots on my desktop into one folder.”<br>
> “Find a banana bread recipe and open the best one.”

**Show me how.** Claude circles where to click, one step at a time, and you do it yourself.

> “Show me how to turn on Dark Mode.”<br>
> “How do I share my screen in this call?”

**Just answer.** Claude looks at your screen if it needs to, and answers in words. It doesn’t touch anything.

> “What does this error mean?”<br>
> “Which of these two flights is cheaper?”

## What it does

<table align="left"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/voice.png" alt="Wingsuit listening: a small blue dot glows at the top middle of the screen, and the words “Open my photos from the lake” appear in the chat as they are said."><br>
  <b>Just talk.</b> Press Control-Space in any app and say what you need. Or turn on “Hey Wingsuit”, and press nothing at all.
</td></tr></table>

<table align="right"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/steps.png" alt="Show me how: a blue circle around the Share button of a photo album, labelled “Click Share”. Below it, the chat says “Step 1 of 3”, with a Next Step button."><br>
  <b>Learn by doing.</b> Claude circles where to click, and you do it. Once you’ve done a step, the next one follows by itself.
</td></tr></table>
<br clear="both">

<table align="left"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/asks.png" alt="A question in the chat: “Claude needs your OK to continue. Send this reply to Sam: “I’d love to! What can I bring?””, with the buttons Don’t Allow and Allow."><br>
  <b>It asks first.</b> Before it sends, pays, installs or deletes something for good, Claude asks for your OK. Esc stops it at any time.
</td></tr></table>

<table align="right"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/cursor.png" alt="Claude’s cursor, blue and softly glowing, ticks an item in a packing list, while the Mac’s own black pointer rests somewhere else."><br>
  <b>Your pointer stays yours.</b> Claude has a cursor of its own, in the color you pick. Yours stays where you left it.
</td></tr></table>
<br clear="both">

<table align="left"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/area.png" alt="A box dragged around the tallest bars of a chart. The rest of the screen is dimmed."><br>
  <b>Show it what you mean.</b> Drag a box around part of the screen, drop files on the chat, or select some text, and ask about just that.
</td></tr></table>

<table align="right"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/memory.png" alt="A chat: “I like short answers, by the way.” A line says “Saved to memory”, and Claude answers: “Noted. I’ll keep it short from now on.”"><br>
  <b>It remembers.</b> Tell Claude something once, and it keeps it in mind. You can see, change or delete all of it in Settings.
</td></tr></table>
<br clear="both">

<table align="left"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/saved.png" alt="The empty chat asks “What should Claude do?” and offers four saved requests, such as “Tidy my Downloads”."><br>
  <b>Ask again with a click.</b> Save what you ask for often, and run it from the menu bar or the chat.
</td></tr></table>

<table align="right"><tr><td width="370" height="306" valign="top">
  <img src="docs/images/yours.png" alt="Four small screens with Wingsuit in pink, blue, orange and green, with different glows around the edge and the chat in three sizes."><br>
  <b>Make it yours.</b> Pick any color, one of three chat sizes, and how the edge of the screen glows while Claude works.
</td></tr></table>
<br clear="both">

## Get started

<a name="what-you-need"></a>You need a Mac with Apple silicon, macOS 14 or later, and a paid Claude plan, such as Pro or Max. Wingsuit uses your plan through [Claude Code](https://code.claude.com/docs/en/overview), so there’s no API key to set up.

1. <a name="install"></a>**Download** the [latest version](https://github.com/TTTcad/wingsuit/releases/latest): the file whose name starts with “Wingsuit”. If it’s still a zip file, double-click it to unpack it. Then move Wingsuit to your Applications folder, before you open it.
2. **Open Wingsuit.** The first time, macOS stops it, because Apple hasn’t checked it: it isn’t notarized. Close that message, but don’t move Wingsuit to the Trash. Then go to System Settings › Privacy & Security, scroll down, click **Open Anyway**, and enter your Mac’s password.
3. <a name="set-up"></a>**Follow the checklist.** It helps you get Claude Code and sign in, and asks macOS to let Wingsuit see your screen, click and type, and listen if you like. [What each permission is for](docs/guide.md#set-up)
4. **Press Control-Space** and say what you need, or press it twice and type. If your Mac uses those keys to switch keyboards, it’s Control-Shift-Space: the empty chat shows yours. Talking may need Dictation turned on first, and Wingsuit tells you if it does.

<a name="updates"></a>Wingsuit updates itself from then on, with new versions signed like the one you downloaded. [How that works](docs/guide.md#updates)

<a name="build"></a><a name="keep-your-permissions-when-you-update"></a>Rather build it yourself? The [guide](docs/guide.md#build) says how.

## Good to know

<a name="privacy"></a>**What goes to Claude.** Your requests, pictures of your screen while Claude helps you, what you attach, and what Claude remembers about you. They go to Anthropic under your own Claude account, as in any conversation with Claude. When you talk, macOS turns your words into text, and Apple may do that on its servers. Wingsuit itself only goes online for its updates, which come from GitHub. [More about privacy](docs/guide.md#privacy)

**When it listens.** After you press the shortcut or the microphone button, and for 3 seconds after Claude has answered something you said, so you can just go on. A small dot at the top of the screen shows it. With “Hey Wingsuit” on, the microphone stays on, but nothing goes to Claude until you say those words. [More about talking](docs/guide.md#talking-to-wingsuit)

**What it asks before doing.** Unless you change it, Claude asks before sending something other people will see, deleting for good, paying, installing, or changing security settings. You can have it ask more often, or never. [More about asking](docs/guide.md#while-claude-works)

**What it can’t do.** Claude works the way you do: it looks at your screen, clicks, types, and opens apps and web pages. It has no hidden way to your files, and can’t run commands behind your back. It never looks at or touches [apps you put off limits](docs/guide.md#off-limits-apps), and password managers are off limits from the start. It stops when your Mac locks or goes to sleep. And it can make mistakes, so keep an eye on anything that matters.

**Who makes it.** Wingsuit is an independent project. It isn’t made by, or connected with, Anthropic or OpenAI.

## The guide

Everything else is in the [guide](docs/guide.md):

- <a name="talking-to-wingsuit"></a>[Talking to Wingsuit](docs/guide.md#talking-to-wingsuit), and “Hey Wingsuit”
- <a name="showing-claude-what-you-mean"></a>[Showing Claude what you mean](docs/guide.md#showing-claude-what-you-mean): files, areas of the screen, selected text
- <a name="while-claude-works"></a>[While Claude works](docs/guide.md#while-claude-works): when it asks, how to stop it, what you see
- <a name="claude-and-its-models"></a>[Claude and its models](docs/guide.md#claude-and-its-models)
- <a name="memory"></a><a name="off-limits-apps"></a><a name="history-and-saved-requests"></a>[Memory](docs/guide.md#memory), [off-limits apps](docs/guide.md#off-limits-apps), and [history and saved requests](docs/guide.md#history-and-saved-requests)
- <a name="settings"></a>[Settings](docs/guide.md#settings), tab by tab
- <a name="tests"></a><a name="how-it-works"></a>[Tests](docs/guide.md#tests), and [how it works](docs/guide.md#how-it-works) inside

## License

Wingsuit is open source under the [Apache License 2.0](LICENSE), created by [TTTcad](https://github.com/TTTcad).

You’re free to use it, change it and share it, even commercially. If you share Wingsuit or anything built on it, keep the [LICENSE](LICENSE) and [NOTICE](NOTICE) files with it, which credit TTTcad as its creator, and say what you changed. The license doesn’t let you use the Wingsuit name or TTTcad’s name to promote your own version.
