import AppKit
import SwiftUI

/// Draws the interface in each of its states into image files, so its looks
/// can be checked without clicking through the app.
///
///     Wingsuit --snapshot <folder>
///
/// Nothing appears on screen while this runs: the windows involved are fully
/// transparent, and their contents are drawn straight into the images.
@MainActor
enum Snapshots {
    private struct Scenario {
        let name: String
        let prepare: @MainActor (AppState) -> Void
    }

    static func render(into directory: String) {
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // Settings are kept apart from the real app's, in a folder that is removed afterwards.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("wingsuit-snapshots-\(getpid())", isDirectory: true)
        let suiteName = scratch.appendingPathComponent("settings").path
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: scratch)
        }

        renderBar(into: folder, defaults: defaults)
        renderOverlay(into: folder)
        renderOverlay(into: folder, accent: .orange, name: "25-circles-in-orange")
        renderMenuBarIcon(into: folder)
        renderSettings(into: folder, defaults: defaults)
    }

    // MARK: The floating bar

    private static func renderBar(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))

        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        // The blurred background cannot be drawn into an image; a flat stand-in is used instead.
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)

        for scenario in scenarios {
            scenario.prepare(state)
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34,
                          backdrop: .bar),
                  to: folder.appendingPathComponent("\(scenario.name).png"))
        }
        panel.hide()
    }

    private static func ready(_ app: AppState, voice: VoicePermission = .allowed) {
        app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.353",
                                     signedIn: true, canSeeScreen: true, canControl: true, voice: voice)
    }

    private static let sampleConversation: [TranscriptItem.Kind] = [
        .user("Find a banana bread recipe and open the best one"),
        .action(title: "Looking at your screen", symbol: "eye", state: .done),
        .action(title: "Opening Safari", symbol: "macwindow", state: .done),
        .action(title: "Typing “banana bread recipe”", symbol: "keyboard", state: .done),
        .action(title: "Clicking", symbol: "cursorarrow.click", state: .done),
        .assistant("I opened the top-rated recipe from King Arthur Baking. It takes about an hour and uses three ripe bananas."),
    ]

    private static var scenarios: [Scenario] {
        [
            Scenario(name: "01-setup-nothing-yet") { app in
                app.setup.setStateForPreview(cliPath: nil, version: nil, signedIn: nil,
                                             canSeeScreen: false, canControl: false, voice: .notAsked)
                app.setStateForPreview()
            },
            Scenario(name: "02-setup-on-this-mac") { app in
                app.setup.setStateForPreview(cliPath: "/opt/homebrew/bin/claude", version: "2.1.273", signedIn: false,
                                             canSeeScreen: false, canControl: false, voice: .notAsked)
                app.setStateForPreview()
            },
            Scenario(name: "02b-setup-signing-in") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.353", signedIn: false,
                                             canSeeScreen: false, canControl: false, voice: .notAsked, terminalTask: .signIn)
                app.setStateForPreview()
            },
            Scenario(name: "02c-setup-sign-in-expired") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.353", signedIn: true,
                                             canSeeScreen: true, canControl: true, voice: .allowed, signInRejected: true)
                app.setStateForPreview()
            },
            Scenario(name: "02d-setup-no-plan") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.353", signedIn: true,
                                             canSeeScreen: true, canControl: true, voice: .allowed, signInRejected: true,
                                             accountLacksPlan: true)
                app.setStateForPreview()
            },
            Scenario(name: "03-setup-permissions") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.353",
                                             signedIn: true, canSeeScreen: false, canControl: false, voice: .notAsked,
                                             askedForScreen: true)
                app.setStateForPreview()
            },
            Scenario(name: "04-setup-all-done") { app in
                ready(app)
                app.setStateForPreview(showsSetup: true)
            },
            Scenario(name: "05-welcome") { app in
                ready(app)
                app.setStateForPreview(resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "06-welcome-show-me-how-typing") { app in
                ready(app)
                app.setStateForPreview(draft: "How do I turn on Dark Mode?", mode: .guide,
                                       resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "07-working") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Find a banana bread recipe and open the best one"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .done),
                    .action(title: "Opening Safari", symbol: "macwindow", state: .done),
                    .action(title: "Typing “banana bread recipe”", symbol: "keyboard", state: .running),
                ], phase: .working, statusLine: "Typing “banana bread recipe”…", resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "08-approval") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Email Sam that I'll be ten minutes late"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .done),
                    .action(title: "Opening Mail", symbol: "macwindow", state: .done),
                    .action(title: "Typing “Running ten minutes late…”", symbol: "keyboard", state: .done),
                ], phase: .working, statusLine: "Waiting for your OK…",
                   approval: "Send this email to Sam Rivera: “Running ten minutes late, see you soon.”",
                   resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "09-finished") { app in
                ready(app)
                app.setStateForPreview(items: sampleConversation, resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "10-long-conversation") { app in
                ready(app)
                app.setStateForPreview(items: sampleConversation + [
                    .user("Now save it to my reading list"),
                    .action(title: "Clicking", symbol: "cursorarrow.click", state: .failed),
                    .action(title: "Pressing Shift-Command-D", symbol: "command", state: .done),
                    .approval(action: "Add “Banana Bread” to your Reading List", answer: .allowed),
                    .assistant("Done. The recipe is in your Safari Reading List."),
                    .divider("New conversation"),
                    .user("What's on my screen?"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .stopped),
                    .note("Stopped."),
                    .user("Open my Downloads folder"),
                    .problem(ClaudeFailure.classify("You've hit your session limit · resets 3:45pm").message),
                ], resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "11-show-me-how-with-circles") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I turn on Dark Mode?"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .done),
                    .action(title: "Circling “Apple menu”", symbol: "scope", state: .done),
                    .assistant("Click the Apple menu in the top-left corner. I've circled it for you."),
                ], mode: .guide, hasHighlights: true, stepIsWaiting: true, resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "11b-show-me-how-typing-step") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I find my Mac's serial number?"),
                    .action(title: "Circling “Search field”", symbol: "scope", state: .done),
                    .assistant("Type “serial number” in the search field I circled, then press Next Step."),
                    .note("Step done. Looking for the next one…"),
                    .approval(action: "Open System Information", answer: .denied),
                    .approval(action: "Restart the Mac", answer: .noAnswer),
                ], mode: .guide, hasHighlights: true, stepIsWaiting: true, clickFinishesStep: false,
                   resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "11c-show-me-how-watching") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I rename a file?"),
                    .action(title: "Circling “report.pdf”", symbol: "scope", state: .done),
                    .assistant("Right-click report.pdf and choose Rename."),
                    .note("That looks done. Looking for the next step…"),
                    .action(title: "Circling “Name”", symbol: "scope", state: .done),
                    .assistant("Type the new name, then press Return."),
                ], mode: .guide, hasHighlights: true, stepIsWaiting: true, clickFinishesStep: false,
                   resolvedModel: "claude-sonnet-5-5", watchingStep: true)
            },
            Scenario(name: "11d-show-me-how-checking") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I open Spotlight?"),
                    .assistant("Press Command-Space."),
                ], mode: .guide, stepIsWaiting: true, clickFinishesStep: false,
                   resolvedModel: "claude-sonnet-5-5", watchingStep: true, checkingStep: true)
            },
            Scenario(name: "11e-every-action-question") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Reply to Sam that I'm running late"),
                    .action(title: "Opening Messages", symbol: "macwindow", state: .done),
                    .approval(action: "Open Messages", answer: .allowed),
                ], phase: .working, statusLine: "Waiting for your OK…", approval: "Click the circled spot",
                   resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "12-listening") { app in
                ready(app)
                app.setStateForPreview(draft: "Open my downloads folder and", voice: .listening, voiceLevel: 0.6,
                                       resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "12b-listening-while-holding-keys") { app in
                ready(app)
                app.setStateForPreview(voice: .listening, voiceLevel: 1, resolvedModel: "claude-sonnet-5-5", pushToTalk: true)
            },
            Scenario(name: "13-did-not-catch-that") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: "Claude didn't catch that. Try again, or type instead."),
                                       resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "13b-voice-not-allowed") { app in
                ready(app, voice: .denied)
                app.setStateForPreview(hint: Hint(text: "The microphone is turned off for Wingsuit.", action: .openVoiceSettings),
                                       resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "14-shortcut-taken") { app in
                ready(app)
                app.setStateForPreview(resolvedModel: "claude-sonnet-5-5", hotKeyWorks: false)
            },
            Scenario(name: "15-long-request-being-typed") { app in
                ready(app)
                app.setStateForPreview(draft: "Go through the photos in my Downloads folder, pick out the ones from the ski trip last weekend, and put them into a new folder on the Desktop called Ski Trip, then tell me how many there are",
                                       resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "16-pink-accent") { app in
                ready(app)
                app.setAccent(.pink)
                app.setStateForPreview(items: sampleConversation, draft: "Now print it", resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "16b-own-color-from-the-wheel") { app in
                ready(app)
                app.setAccent(.custom(0xF2C94C))
                app.setStateForPreview(items: sampleConversation, draft: "Now print it", resolvedModel: "claude-sonnet-5-5")
            },
            Scenario(name: "17-green-accent-listening") { app in
                ready(app)
                app.setAccent(.green)
                app.setStateForPreview(draft: "Open my calendar", voice: .listening, voiceLevel: 0.5,
                                       resolvedModel: "claude-sonnet-5-5", pushToTalk: true)
            },
        ]
    }

    // MARK: Circles and the glow

    private static func renderOverlay(into folder: URL, accent: AccentColor = .standard, name: String = "20-circles-and-glow") {
        let size = NSSize(width: 1440, height: 900)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false

        let model = OverlayModel()
        model.accent = accent
        let hosting = NSHostingView(rootView: OverlayView(model: model))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()

        model.showsControlGlow = true
        model.highlights = [
            HighlightItem(point: CGPoint(x: 24, y: 12), label: "Click the Apple menu", number: 1),
            HighlightItem(point: CGPoint(x: 520, y: 330), label: "Then choose System Settings…", number: 2),
            HighlightItem(point: CGPoint(x: 1050, y: 420), label: "A circle with no number beside it", number: nil),
            HighlightItem(point: CGPoint(x: 1400, y: 860), label: "A circle in the corner keeps its label on screen", number: 3),
            HighlightItem(point: CGPoint(x: 1424, y: 11), label: "Near the edge the ring is smaller", number: nil),
        ]
        model.ripples = [ClickRipple(point: CGPoint(x: 300, y: 620))]
        settle(0.7)
        write(compose(view: hosting, cornerRadius: 0, margin: 0, backdrop: .desktop),
              to: folder.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }

    // MARK: The Settings window

    private static func renderSettings(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        state.setAccent(.standard)
        let actions = SettingsActions(opensAtLogin: { true })
        let recorder = ShortcutRecorder(app: state)
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: SettingsWindowController.size),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = SettingsWindowController.hostingView(SettingsView(app: state, recorder: recorder, actions: actions))
        window.setContentSize(SettingsWindowController.size)
        window.orderFrontRegardless()

        for (name, appearance) in [("22-settings-light", NSAppearance.Name.aqua), ("23-settings-dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            settle(0.6)
            write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(appearance)),
                  to: folder.appendingPathComponent("\(name).png"))
        }

        // A colour of one's own, picked on the wheel.
        window.appearance = NSAppearance(named: .aqua)
        state.setAccent(.custom(0x2BB673))
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("22b-settings-own-color.png"))
        state.setAccent(.standard)

        // Recording a new shortcut, after one that apps use for their own commands.
        recorder.start()
        if let commandK = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                           windowNumber: 0, context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                           isARepeat: false, keyCode: 40) {
            recorder.handle(commandK)
        }
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("24-settings-recording.png"))
        recorder.cancel()

        // On a small screen: shorter, and it scrolls.
        window.setContentSize(NSSize(width: SettingsWindowController.size.width, height: 520))
        settle(0.6)
        write(compose(view: window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("24b-settings-small-screen.png"))
        window.orderOut(nil)
    }

    private static func renderMenuBarIcon(into folder: URL) {
        let icons = MenuController.Activity.allCases.map(MenuController.statusImage)
        let size = NSSize(width: 44 * icons.count, height: 88)
        guard let canvas = makeCanvas(size: size, scale: 4) else { return }
        draw(into: canvas) {
            // A template image is tinted by the menu bar: dark on light, light on dark.
            for (row, colors) in [(NSColor(calibratedWhite: 0.93, alpha: 1), NSColor.black),
                                  (NSColor(calibratedWhite: 0.12, alpha: 1), NSColor.white)].enumerated() {
                colors.0.setFill()
                NSRect(x: 0, y: CGFloat(row) * 44, width: size.width, height: 44).fill()
                for (column, icon) in icons.enumerated() {
                    let place = NSRect(x: CGFloat(column) * 44 + (44 - icon.size.width) / 2,
                                       y: CGFloat(row) * 44 + (44 - icon.size.height) / 2,
                                       width: icon.size.width, height: icon.size.height)
                    tinted(icon, with: colors.1).draw(in: place)
                }
            }
        }
        write(canvas, to: folder.appendingPathComponent("21-menu-bar-icon.png"))
    }

    private static func tinted(_ image: NSImage, with color: NSColor) -> NSImage {
        let result = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        return result
    }

    // MARK: Drawing into files

    private enum Backdrop {
        /// A colourful stand-in for whatever is behind the bar, with a dark
        /// rounded panel where the blurred background would be.
        case bar
        /// The plain background of a window in light or dark mode.
        case window(NSAppearance.Name)
        /// Half light, half dark, to judge the circles on both.
        case desktop
    }

    /// Lets SwiftUI lay out and draw.
    private static func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private static func makeCanvas(size: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
        let canvas = NSBitmapImageRep(bitmapDataPlanes: nil,
                                      pixelsWide: Int((size.width * scale).rounded()),
                                      pixelsHigh: Int((size.height * scale).rounded()),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        canvas?.size = size
        return canvas
    }

    private static func draw(into canvas: NSBitmapImageRep, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        body()
        NSGraphicsContext.current?.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func compose(view: NSView?, cornerRadius: CGFloat, margin: CGFloat, backdrop: Backdrop) -> NSBitmapImageRep? {
        guard let view else { return nil }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let content = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: content)

        let size = NSSize(width: bounds.width + margin * 2, height: bounds.height + margin * 2)
        guard let canvas = makeCanvas(size: size, scale: 2) else { return nil }
        let frame = NSRect(x: margin, y: margin, width: bounds.width, height: bounds.height)

        draw(into: canvas) {
            let whole = NSRect(origin: .zero, size: size)
            switch backdrop {
            case .bar:
                NSGradient(colors: [
                    NSColor(calibratedRed: 0.93, green: 0.74, blue: 0.56, alpha: 1),
                    NSColor(calibratedRed: 0.56, green: 0.66, blue: 0.86, alpha: 1),
                    NSColor(calibratedRed: 0.30, green: 0.36, blue: 0.58, alpha: 1),
                ])?.draw(in: whole, angle: -50)
                // The blurred material as it was measured in the real window with
                // something bright behind it; the bar's own dark tint goes on top.
                NSColor(calibratedWhite: 0.353, alpha: 1).setFill()
                NSBezierPath(roundedRect: frame, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            case .window(let name):
                var color = NSColor.windowBackgroundColor
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    color = NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB) ?? color
                }
                color.setFill()
                whole.fill()
            case .desktop:
                NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: size.width / 2, height: size.height).fill()
                NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1).setFill()
                NSRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height).fill()
            }
            content.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        return canvas
    }

    private static func write(_ image: NSBitmapImageRep?, to url: URL) {
        guard let data = image?.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("Could not draw \(url.lastPathComponent)\n".utf8))
            return
        }
        do {
            try data.write(to: url)
        } catch {
            FileHandle.standardError.write(Data("Could not write \(url.lastPathComponent): \(error.localizedDescription)\n".utf8))
        }
    }
}
