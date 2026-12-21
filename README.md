# Wingsuit

A macOS assistant powered by Claude that operates your Mac for you, or shows you how, by voice or text.

Wingsuit lives in the menu bar. Ask it something and Claude looks at your screen, then either does the task itself or circles where to click and walks you through it, one step at a time. It uses your own Claude account through [Claude Code](https://code.claude.com/docs/en/overview), so there is no API key to set up.

> Wingsuit is an independent project. It is not made by or affiliated with Anthropic.

## What it does

- **Do it for me.** Claude looks at the screen, then clicks, types, scrolls, drags, presses keys and opens apps and web pages until the task is done.
- **Show me how.** Claude circles where to click and explains each step. Wingsuit watches the screen and moves on by itself once you've done the step: clicking, typing, dragging, a keyboard shortcut, a right-click, or opening a menu or the Dock. Next Step works too.
- **Voice or typing.** Hold the shortcut and talk, or tap it to open the chat and type.
- **Asks before acting.** You choose how often Claude stops for your OK, from never to before every action. By default it asks before important things: sending something other people will see, deleting for good, paying, installing, or changing security settings.
- **You stay in control.** Press Esc to stop Claude at any time. A glow around the screen shows while Claude is in control.

## Features

- A floating chat that stays out of the way, and a menu bar icon that shows what Wingsuit is doing: working, listening, waiting for your OK, or done.
- Circles and numbered steps drawn right on the screen.
- Settings, from the menu bar icon or the ⋯ menu in the chat (⌘,):
  - the shortcut
  - the voice language
  - whether the chat opens while you talk
  - how often Claude asks before acting
  - whether Show me how moves on by itself
  - the Claude model, and how much it thinks
  - the accent color: one of six, or any color from the color wheel
  - sounds when Claude needs your OK and when it's done
  - opening Wingsuit when you log in
- New Claude models show up in the list as they come out, and you can enter any model by name.

## Requirements

- A Mac with Apple silicon, running macOS 14 Sonoma or later.
- [Claude Code](https://code.claude.com/docs/en/setup), installed and signed in with your Claude account.
- Apple's Command Line Tools, to build Wingsuit (`xcode-select --install`). Xcode itself is not needed.

## Build

```sh
./Scripts/build.sh            # optimized build, in build/Wingsuit.app
./Scripts/build.sh --debug    # quicker build, for development
```

The build draws the app icon, compiles the app with `swiftc` and signs it ad hoc.

## Test

```sh
./Scripts/test.sh        # unit tests
./Scripts/selftest.sh    # the built app tests itself in a safe mode
```

In the self-test, Wingsuit captures nothing from the screen and sends no clicks or keys to other apps. Leave the keyboard alone while it runs, since some parts use the chat's text field.

## Install

Quit Wingsuit first if it's running, then:

```sh
ditto build/Wingsuit.app /Applications/Wingsuit.app
open /Applications/Wingsuit.app
```

## Set up

1. Open Wingsuit. Its icon appears in the menu bar, and a checklist walks you through the rest.
2. The checklist finds Claude Code on your Mac and checks that you're signed in.
3. In System Settings › Privacy & Security, turn on Wingsuit under **Screen Recording** (called **Screen & System Audio Recording** on newer macOS), so Claude can see the screen, and under **Accessibility**, so it can click and type. Then restart Wingsuit; the checklist has a button for it.
4. For voice, allow the **Microphone** and **Speech Recognition** when macOS asks.

Because the app is signed ad hoc, macOS treats each new build as a different app. After installing a new build, turn Wingsuit off and on again under Screen Recording and Accessibility.

## Use

- Tap **⌃⇧Space** (Control-Shift-Space) to open the chat, or hold it to talk. You can choose another shortcut in Settings.
- Pick **Do it for me** or **Show me how**, then ask.
- Press **Esc** to stop Claude.

## How it works

Wingsuit runs Claude Code (`claude -p`) in the background and gives it a small set of tools through a built-in MCP server: take a screenshot, click, drag, scroll, type, press keys, move the pointer, open an app or a web page, wait, draw circles on the screen, and ask for your OK. Screenshots go to Claude through Claude Code, only while a task needs them. In Show me how, a quick second check with a small Claude model compares the screen before and after, to tell when a step is done.

Wingsuit keeps a short log for troubleshooting in `~/Library/Logs/Wingsuit`.

## License

MIT. See [LICENSE](LICENSE).
