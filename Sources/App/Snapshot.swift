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
        // So are files, such as the history, what Claude remembers and the log; and the apps shown are made up.
        AppPaths.testRoot = scratch
        AppLookup.override = sampleApps
        let suiteName = scratch.appendingPathComponent("settings").path
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: scratch)
        }

        #if DEBUG
        // The screens Claude is given in the self-test group "real-claude", and nothing else.
        if CommandLine.arguments.contains("--made-up-macs") { return renderMadeUpMacs(into: folder) }
        #endif

        renderBar(into: folder, defaults: defaults)
        renderTalking(into: folder, defaults: defaults)
        renderChatSizes(into: folder, defaults: defaults)
        renderWaiting(into: folder, defaults: defaults)
        renderOverlay(into: folder)
        renderOverlay(into: folder, accent: .orange, name: "25-circles-in-orange")
        renderGlowStyles(into: folder)
        renderCursor(into: folder)
        renderLabel(into: folder)
        renderAreaPicker(into: folder)
        renderMenuBarIcon(into: folder)
        renderListeningDot(into: folder)
        renderSettings(into: folder, defaults: defaults)
        renderHistory(into: folder, defaults: defaults)
        renderUsage(into: folder, defaults: defaults)
        renderInstantCommands(into: folder, defaults: defaults)
        renderBackground(into: folder, defaults: defaults)
        renderFolders(into: folder, defaults: defaults)
        renderTogether14(into: folder, defaults: defaults)
        renderTeaching(into: folder, defaults: defaults)
        renderHelpers(into: folder, defaults: defaults)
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

    /// The newest models as this was written, and the Claude Code that brought them.
    private static let sampleModel = "claude-sonnet-5-6"
    private static let sampleVersion = "2.1.354"
    private static let sampleModels = [
        ("opus", "claude-opus-5-6", "Opus 5.6"), ("claude-opus-5-5", "claude-opus-5-5", "Opus 5.5"), ("fable", "claude-fable-5-2", "Fable 5.2"),
        ("sonnet", sampleModel, "Sonnet 5.6"), ("claude-sonnet-5-5", "claude-sonnet-5-5", "Sonnet 5.5"), ("haiku", "claude-haiku-5-5", "Haiku 5.5"),
    ].map { ListedModel(value: $0.0, resolvedModel: $0.1, displayName: $0.2, description: "") }

    static func ready(_ app: AppState, voice: VoicePermission = .allowed) {
        app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: sampleVersion,
                                     signedIn: true, canSeeScreen: true, canControl: true, voice: voice)
        app.setVoiceSourceForPreview(.microphoneButton)
    }

    private static let sampleConversation: [TranscriptItem.Kind] = [
        .user("Find a banana bread recipe and open the best one"),
        .action(title: "Looking at your screen", symbol: "eye", state: .done),
        .action(title: "Opening Safari", symbol: "macwindow", state: .done),
        .action(title: "Typing “banana bread recipe”", symbol: "keyboard", state: .done),
        .action(title: "Opening the top result", symbol: "cursorarrow.click", state: .done),
        .assistant("I opened the top-rated recipe from King Arthur Baking. It takes about an hour and uses three ripe bananas."),
    ]

    private static let stepConversation: [TranscriptItem.Kind] = [
        .user("How do I turn on Dark Mode?"),
        .action(title: "Looking at your screen", symbol: "eye", state: .done),
        .action(title: "Circling “Apple menu”", symbol: "scope", state: .done),
        .assistant("Click the Apple menu in the top-left corner."),
        .note("You clicked it. Looking for the next step…"),
        .action(title: "Circling “System Settings…”", symbol: "scope", state: .done),
        .assistant("Now choose System Settings…"),
    ]

    private static let answerConversation: [TranscriptItem.Kind] = [
        .user("What does the yellow triangle next to my Wi-Fi network mean?"),
        .action(title: "Looking at your screen", symbol: "eye", state: .done),
        .assistant("It means the network is connected but has no internet right now. Your Mac reaches the router, but the router can't reach the internet. Restarting the router usually fixes it."),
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
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: sampleVersion, signedIn: false,
                                             canSeeScreen: false, canControl: false, voice: .notAsked, terminalTask: .signIn)
                app.setStateForPreview()
            },
            Scenario(name: "02c-setup-sign-in-expired") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: sampleVersion, signedIn: true,
                                             canSeeScreen: true, canControl: true, voice: .allowed, signInRejected: true)
                app.setStateForPreview()
            },
            Scenario(name: "02d-setup-no-plan") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: sampleVersion, signedIn: true,
                                             canSeeScreen: true, canControl: true, voice: .allowed, signInRejected: true,
                                             accountLacksPlan: true)
                app.setStateForPreview()
            },
            Scenario(name: "02e-setup-claude-code-updating-itself") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: "2.1.273", signedIn: false,
                                             canSeeScreen: false, canControl: false, voice: .notAsked, isUpdatingCLI: true)
                app.setStateForPreview()
            },
            Scenario(name: "03-setup-permissions") { app in
                app.setup.setStateForPreview(cliPath: NSHomeDirectory() + "/.local/bin/claude", version: sampleVersion,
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
                app.setStateForPreview(resolvedModel: sampleModel)
            },
            Scenario(name: "06-welcome-show-me-how-typing") { app in
                ready(app)
                app.setStateForPreview(draft: "How do I turn on Dark Mode?", mode: .guide,
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "07-working") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Find a banana bread recipe and open the best one"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .done),
                    .action(title: "Opening Safari", symbol: "macwindow", state: .done),
                    .action(title: "Typing “banana bread recipe”", symbol: "keyboard", state: .running),
                ], phase: .working, statusLine: "Typing the recipe’s name…", resolvedModel: sampleModel)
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
                   resolvedModel: sampleModel)
            },
            Scenario(name: "09-finished") { app in
                ready(app)
                app.setStateForPreview(items: sampleConversation, resolvedModel: sampleModel)
            },
            Scenario(name: "09b-quick-request-on-haiku") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Open Safari"),
                    .action(title: "Opening Safari", symbol: "macwindow", state: .done),
                    .assistant("Safari is open."),
                ], resolvedModel: "claude-haiku-5-5")
            },
            Scenario(name: "09c-saved-to-memory") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("I always want replies in French, by the way"),
                    .memory("Saved to memory"),
                    .assistant("Noted. I'll reply in French from now on, and I've saved that to memory."),
                ], resolvedModel: sampleModel)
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
                    .user("What’s on my screen?"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .stopped),
                    .note("Stopped."),
                    .user("Open my Downloads folder"),
                    .problem(ClaudeFailure.classify("You've hit your session limit · resets 3:45pm").message),
                ], resolvedModel: sampleModel)
            },
            Scenario(name: "11-show-me-how-with-circles") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I turn on Dark Mode?"),
                    .action(title: "Looking at your screen", symbol: "eye", state: .done),
                    .action(title: "Circling “Apple menu”", symbol: "scope", state: .done),
                    .assistant("Click the Apple menu in the top-left corner. I've circled it for you."),
                ], mode: .guide, hasHighlights: true, stepIsWaiting: true, resolvedModel: sampleModel)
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
                   resolvedModel: sampleModel)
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
                   resolvedModel: sampleModel, watchingStep: true)
            },
            Scenario(name: "11d-show-me-how-checking") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I open Spotlight?"),
                    .assistant("Press Command-Space."),
                ], mode: .guide, stepIsWaiting: true, clickFinishesStep: false,
                   resolvedModel: sampleModel, watchingStep: true, checkingStep: true)
            },
            Scenario(name: "11f-show-me-how-step-2-of-5") { app in
                ready(app)
                app.setStateForPreview(items: stepConversation, mode: .guide, hasHighlights: true, stepIsWaiting: true,
                                       resolvedModel: sampleModel, watchingStep: true)
                app.setStepProgressForPreview(StepProgress(number: 2, total: 5))
            },
            Scenario(name: "11g-show-me-how-step-without-total") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("How do I take a screenshot of one window?"),
                    .assistant("Press Shift-Command-4, then press the Space bar."),
                    .note("That looks done. Looking for the next step…"),
                    .assistant("Now click the window you want."),
                ], mode: .guide, stepIsWaiting: true, clickFinishesStep: false, resolvedModel: sampleModel)
                app.setStepProgressForPreview(StepProgress(number: 3, total: nil))
            },
            Scenario(name: "11h-show-me-how-first-step") { app in
                ready(app)
                app.setStateForPreview(items: Array(stepConversation.prefix(4)), mode: .guide, hasHighlights: true,
                                       stepIsWaiting: true, resolvedModel: sampleModel)
                app.setStepProgressForPreview(StepProgress(number: 1, total: 4))
            },
            Scenario(name: "11e-every-action-question") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Reply to Sam that I'm running late"),
                    .action(title: "Opening Messages", symbol: "macwindow", state: .done),
                    .approval(action: "Open Messages", answer: .allowed),
                ], phase: .working, statusLine: "Waiting for your OK…", approval: "Click the circled spot",
                   resolvedModel: sampleModel)
            },
            Scenario(name: "11f-every-action-list-question") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("Search my mail for the hotel booking"),
                    .action(title: "Opening Mail", symbol: "macwindow", state: .done),
                    .approval(action: "Open Mail", answer: .allowed),
                ], phase: .working, statusLine: "Waiting for your OK…",
                   approval: "Do these 3 things, one after another:\n1. Click the circled spot\n2. Type “hotel booking”\n3. Press Return",
                   resolvedModel: sampleModel)
            },
            Scenario(name: "18-just-answer") { app in
                ready(app)
                app.setStateForPreview(items: answerConversation, mode: .answer, resolvedModel: sampleModel)
            },
            Scenario(name: "18b-just-answer-welcome") { app in
                ready(app)
                app.setStateForPreview(mode: .answer, resolvedModel: sampleModel)
            },
            Scenario(name: "12-listening") { app in
                ready(app)
                app.setStateForPreview(draft: "Open my downloads folder and", voice: .listening, voiceLevel: 0.6,
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "12b-listening-while-holding-keys") { app in
                ready(app)
                app.setStateForPreview(voice: .listening, voiceLevel: 1, resolvedModel: sampleModel, pushToTalk: true)
            },
            Scenario(name: "12c-listening-after-a-single-press") { app in
                ready(app)
                app.setVoiceSourceForPreview(.pressOnce)
                app.setStateForPreview(draft: "Open my downloads folder", voice: .listening, voiceLevel: 0.5,
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "12d-listening-after-hey-wingsuit") { app in
                ready(app)
                app.setVoiceSourceForPreview(.wakeWord)
                app.setStateForPreview(draft: "Open my downloads folder", voice: .listening, voiceLevel: 0.5,
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "12e-listening-on-after-a-reply") { app in
                ready(app)
                app.setVoiceSourceForPreview(.followUp)
                app.setStateForPreview(items: [.user("Open my downloads folder"),
                                               .assistant("I opened your Downloads folder in Finder.")],
                                       voice: .listening, voiceLevel: 0.2, resolvedModel: sampleModel)
            },
            Scenario(name: "13-did-not-catch-that") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: "Claude didn’t catch that. Try again, or type instead."),
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "13a-updated") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: Updater.updatedNote(AppVersion("1.2.0")!), action: .whatsNew, isNews: true),
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "13a2-new-models") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: ModelNews.text(["Opus 5.6", "Sonnet 5.6"], chosen: ModelCatalog.autoID,
                                                                      auto: AutoModels.pick(from: sampleModels), listed: sampleModels), isNews: true),
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "13b-voice-not-allowed") { app in
                ready(app, voice: .denied)
                app.setStateForPreview(hint: Hint(text: "The microphone is turned off for Wingsuit.", action: .openVoiceSettings),
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "13c-voice-turned-off-press-opens") { app in
                ready(app, voice: .denied)
                app.setStateForPreview(resolvedModel: sampleModel)
            },
            Scenario(name: "14-shortcut-taken") { app in
                ready(app)
                app.setStateForPreview(resolvedModel: sampleModel, hotKeyWorks: false)
            },
            Scenario(name: "15-long-request-being-typed") { app in
                ready(app)
                app.setStateForPreview(draft: "Go through the photos in my Downloads folder, pick out the ones from the ski trip last weekend, and put them into a new folder on the Desktop called Ski Trip, then tell me how many there are",
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "16-pink-accent") { app in
                ready(app)
                app.setAccent(.pink)
                app.setStateForPreview(items: sampleConversation, draft: "Now print it", resolvedModel: sampleModel)
            },
            Scenario(name: "16b-own-color-from-the-wheel") { app in
                ready(app)
                app.setAccent(.custom(0xF2C94C))
                app.setStateForPreview(items: sampleConversation, draft: "Now print it", resolvedModel: sampleModel)
            },
            Scenario(name: "17-green-accent-listening") { app in
                ready(app)
                app.setAccent(.green)
                app.setStateForPreview(draft: "Open my calendar", voice: .listening, voiceLevel: 0.5,
                                       resolvedModel: sampleModel, pushToTalk: true)
            },
            Scenario(name: "40-attachments") { app in
                ready(app)
                app.setAccent(.standard)
                app.setStateForPreview(draft: "Which of these is the latest version?", resolvedModel: sampleModel)
                app.tray.setForPreview([samplePicture, sampleFile(.pdf, "Lease agreement.pdf"), sampleFile(.textFile, "notes.txt")],
                                       loading: ["Budget 2027.numbers"])
            },
            Scenario(name: "41-selected-text") { app in
                ready(app)
                app.setStateForPreview(resolvedModel: sampleModel)
                app.tray.setForPreview([sampleSelection])
            },
            Scenario(name: "41b-nothing-selected") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: "Select some text first, then press ⌃⇧X."), resolvedModel: sampleModel)
            },
            Scenario(name: "41c-selection-in-an-off-limits-app") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: AppState.offLimitsSelectionHint(app: "1Password")),
                                       resolvedModel: sampleModel)
            },
            Scenario(name: "41d-selected-in-the-chat") { app in
                ready(app)
                app.setStateForPreview(items: answerConversation, mode: .answer, resolvedModel: sampleModel)
                var attachment = Attachment(kind: .selection)
                attachment.text = "the router can't reach the internet"
                attachment.source = SelectionReader.ownSource
                app.tray.setForPreview([attachment])
            },
            Scenario(name: "41e-copy-marked-private") { app in
                ready(app)
                app.setStateForPreview(hint: Hint(text: AppState.privateCopyHint), resolvedModel: sampleModel)
            },
            Scenario(name: "42-drop-highlight") { app in
                ready(app)
                app.setStateForPreview(items: answerConversation, mode: .answer, resolvedModel: sampleModel)
                app.tray.setDropTargeted(true)
            },
            Scenario(name: "42b-drop-refused") { app in
                ready(app)
                app.setStateForPreview(resolvedModel: sampleModel)
                app.tray.setForPreview([samplePicture, sampleArea, sampleSelection, sampleFile(.pdf, "Lease agreement.pdf"),
                                        sampleFile(.textFile, "notes.txt")])
                app.tray.setDropTargeted(true, refused: true)
            },
            Scenario(name: "43-area-attached") { app in
                ready(app)
                app.setStateForPreview(draft: "What is this chart showing?", resolvedModel: sampleModel)
                app.tray.setForPreview([sampleArea])
            },
            Scenario(name: "44-sent-with-attachments") { app in
                ready(app)
                app.setStateForPreview(items: [
                    .user("What is this chart showing?"),
                    .assistant("It shows monthly sales for 2026. They climb steadily from January to a peak in August, then dip in the fall."),
                    .user("Explain the selected text."),
                    .assistant("It says the warranty covers parts for two years, but labour only for the first ninety days."),
                ], mode: .answer, resolvedModel: sampleModel)
                app.setAttachmentsForPreview(onRow: 0, [sampleArea.label])
                app.setAttachmentsForPreview(onRow: 2, [sampleSelection.label, sampleFile(.pdf, "Warranty terms.pdf").label])
            },
        ]
    }

    // MARK: Things to attach

    /// A small chart, as a picture.
    private static func sampleImage(width: Int, height: Int, dark: Bool) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(dark ? CGColor(srgbRed: 0.13, green: 0.15, blue: 0.2, alpha: 1) : CGColor(srgbRed: 0.97, green: 0.97, blue: 0.99, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let heights: [Double] = [0.35, 0.5, 0.45, 0.7, 0.85, 0.6]
        let barWidth = Double(width) / Double(heights.count * 2 + 1)
        for (index, share) in heights.enumerated() {
            context.setFillColor(CGColor(srgbRed: 0.22 + 0.08 * Double(index), green: 0.5, blue: 0.95 - 0.06 * Double(index), alpha: 1))
            context.fill(CGRect(x: barWidth * Double(index * 2 + 1), y: Double(height) * 0.1, width: barWidth,
                                height: Double(height) * 0.8 * share))
        }
        return context.makeImage()
    }

    private static var samplePicture: Attachment {
        var attachment = Attachment(kind: .picture, name: "Sales by month.png")
        attachment.picture = sampleImage(width: 320, height: 200, dark: false).flatMap { AttachmentLoader.encode($0) }
        return attachment
    }

    private static var sampleArea: Attachment {
        var attachment = Attachment(kind: .area)
        attachment.picture = sampleImage(width: 840, height: 520, dark: true).flatMap { AttachmentLoader.encode($0) }
        let mapping = ScreenMapping(imageWidth: 1456, imageHeight: 910, displayX: 0, displayY: 0, displayWidth: 1440, displayHeight: 900)
        attachment.area = ScreenArea(rect: CGRect(x: 520, y: 300, width: 420, height: 260), displayID: 1, displayNumber: 1,
                                     displayCount: 1, mapping: mapping)
        return attachment
    }

    private static var sampleSelection: Attachment {
        var attachment = Attachment(kind: .selection)
        attachment.text = "The limited warranty covers parts for two years from the date of purchase and labour for ninety days."
        attachment.source = SelectionSource(appName: "Mail", processID: nil, bundleID: nil)
        return attachment
    }

    private static func sampleFile(_ kind: Attachment.Kind, _ name: String) -> Attachment {
        var attachment = Attachment(kind: kind, name: name)
        attachment.text = "…"
        attachment.path = "/Users/sam/Documents/" + name
        return attachment
    }

    // MARK: Small and large chat

    /// The bar at the other sizes from Settings, in a few of its states.
    private static func renderChatSizes(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        state.setAccent(.standard)
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)

        let states: [(name: String, prepare: @MainActor (AppState) -> Void)] = [
            ("welcome", { app in
                ready(app)
                app.setStateForPreview(resolvedModel: sampleModel)
            }),
            ("conversation", { app in
                ready(app)
                app.setStateForPreview(items: sampleConversation, draft: "Now print it", resolvedModel: sampleModel)
            }),
            ("steps", { app in
                ready(app)
                app.setStateForPreview(items: stepConversation, mode: .guide, hasHighlights: true, stepIsWaiting: true,
                                       resolvedModel: sampleModel, watchingStep: true)
                app.setStepProgressForPreview(StepProgress(number: 2, total: 5))
            }),
            ("just-answer", { app in
                ready(app)
                app.setStateForPreview(items: answerConversation, mode: .answer, resolvedModel: sampleModel)
            }),
            ("working", { app in
                ready(app)
                app.setStateForPreview(items: Array(sampleConversation.prefix(4)), phase: .working,
                                       statusLine: "Typing the recipe’s name…", resolvedModel: sampleModel)
            }),
            ("approval", { app in
                ready(app)
                app.setStateForPreview(items: [.user("Email Sam that I'll be ten minutes late")], phase: .working,
                                       statusLine: "Waiting for your OK…",
                                       approval: "Send this email to Sam Rivera: “Running ten minutes late, see you soon.”",
                                       resolvedModel: sampleModel)
            }),
            ("listening", { app in
                ready(app)
                app.setStateForPreview(draft: "Open my downloads folder and", voice: .listening, voiceLevel: 0.6,
                                       resolvedModel: sampleModel)
            }),
            ("setup", { app in
                app.setup.setStateForPreview(cliPath: "/opt/homebrew/bin/claude", version: "2.1.273", signedIn: false,
                                             canSeeScreen: false, canControl: false, voice: .notAsked)
                app.setStateForPreview()
            }),
        ]
        for (prefix, size) in [("30", ChatSize.small), ("31", .large)] {
            state.setChatSize(size)
            for (index, scene) in states.enumerated() {
                scene.prepare(state)
                settle(0.45)
                let letter = index == 0 ? "" : String(UnicodeScalar(UInt8(ascii: "a") + UInt8(index - 1)))
                write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                      to: folder.appendingPathComponent("\(prefix)\(letter)-chat-\(size.rawValue)-\(scene.name).png"))
            }
        }
        state.setChatSize(.standard)
        panel.hide()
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

    /// Each glow style on its own, as it looks while Claude works.
    private static func renderGlowStyles(into folder: URL) {
        let size = NSSize(width: 1440, height: 900)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false

        let model = OverlayModel()
        let hosting = NSHostingView(rootView: OverlayView(model: model))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        model.showsControlGlow = true

        for (index, style) in GlowStyle.allCases.enumerated() {
            for accent in [AccentColor.standard, .orange] where style != .rainbow || accent == .standard {
                model.glowStyle = style
                model.accent = accent
                settle(0.5)
                let letter = index == 0 ? "" : String(UnicodeScalar(UInt8(ascii: "a") + UInt8(index - 1)))
                let colour = accent == .standard ? "" : "-in-\(accent.rawValue)"
                write(compose(view: hosting, cornerRadius: 0, margin: 0, backdrop: .desktop),
                      to: folder.appendingPathComponent("26\(letter)-glow-\(style.rawValue)\(colour).png"))
            }
        }
        window.orderOut(nil)
    }

    // MARK: Asking about an area

    /// The layer that dims the screen while a box is dragged out on it, before and during the drag.
    private static func renderAreaPicker(into folder: URL) {
        let size = NSSize(width: 1440, height: 900)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let view = AreaPickerView(frame: NSRect(origin: .zero, size: size))
        view.accent = NSColor(AccentColor.standard.start)
        window.contentView = view
        window.orderFrontRegardless()

        settle(0.2)
        write(compose(view: view, cornerRadius: 0, margin: 0, backdrop: .desktop),
              to: folder.appendingPathComponent("45-area-picker.png"))
        view.showForPreview(CGRect(x: 520, y: 300, width: 420, height: 260))
        settle(0.2)
        write(compose(view: view, cornerRadius: 0, margin: 0, backdrop: .desktop),
              to: folder.appendingPathComponent("45b-area-picker-dragging.png"))
        // Near the bottom of the screen the size goes above the box.
        view.showForPreview(CGRect(x: 1100, y: 700, width: 330, height: 194))
        settle(0.2)
        write(compose(view: view, cornerRadius: 0, margin: 0, backdrop: .desktop),
              to: folder.appendingPathComponent("45c-area-picker-at-the-bottom.png"))
        window.orderOut(nil)
    }

    // MARK: The Settings window

    /// Every tab, light and dark, and the states worth a look. The saved requests are drawn
    /// with the history, which has some (SnapshotHistory.swift).
    private static func renderSettings(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        state.setAccent(.standard)
        // Whatever this Mac says about voice for the build that draws these, and whichever Claude Code it has.
        ready(state)
        state.setModelsForPreview(sampleModels)
        let recorder = ShortcutRecorder(app: state)
        let selectionRecorder = ShortcutRecorder(app: state, target: .selection)
        let window = settingsWindow(state, recorder: recorder, selectionRecorder: selectionRecorder)

        // Things to show in Memory and Privacy.
        let remembered: [(String, MemoryItem.Source, Double)] = [
            ("Uses Safari for browsing and Notes for lists", .claude, 9),
            ("Keeps work documents in the Projects folder in iCloud Drive", .claude, 6),
            ("I like short, friendly replies", .user, 4),
            ("Their dog is called Biscuit", .claude, 2),
            ("Calls the blue folder on the desktop “Taxes”", .claude, 1),
        ]
        for (text, source, daysAgo) in remembered {
            state.memory.now = { Date(timeIntervalSinceReferenceDate: 820_000_000 - daysAgo * 86_400) }
            if source == .user { state.memory.add(text) } else { _ = try? state.memory.remember(text, replacing: nil) }
        }
        state.memory.now = { Date() }
        for bundleID in state.offLimits.bundleIDs { state.offLimits.remove(bundleID) }
        state.offLimits.add(AppIdentity(bundleID: "com.1password.1password", name: "1Password"))
        state.offLimits.add(AppIdentity(bundleID: "com.apple.keychainaccess", name: "Keychain Access"))

        let tabs: [(String, SettingsTab)] = [("a", .general), ("b", .voice), ("c", .claude), ("d", .memory), ("e", .privacy)]
        for (letter, tab) in tabs {
            state.settingsTabs.show(tab)
            let name = tab.rawValue
            shootSettings(window, "22\(letter)-settings-\(name)", .aqua, into: folder)
            shootSettings(window, "23\(letter)-settings-\(name)-dark", .darkAqua, into: folder)
        }

        // A colour of one's own, picked on the wheel.
        state.settingsTabs.show(.general)
        state.setAccent(.custom(0x2BB673))
        shootSettings(window, "24a-settings-own-color", .aqua, into: folder)
        state.setAccent(.standard)

        // Updates: one waiting for Wingsuit to be idle; checking, in the dark; one found by Check Now with
        // updating by itself off; a build that can't install updates, in the dark; up to date; no release
        // on GitHub yet; one refused, offered again, in the dark.
        let newer = AppVersion("1.2.0")!
        state.updater.setStatusForPreview(.waitingToInstall(newer), canInstallNow: true)
        shootSettings(window, "24o-settings-update-waiting", .aqua, into: folder)
        state.updater.setStatusForPreview(.checking)
        shootSettings(window, "24p-settings-update-checking-dark", .darkAqua, into: folder)
        state.updater.setStatusForPreview(.available(newer), automatic: false, canInstallNow: true)
        shootSettings(window, "24q-settings-update-available-off", .aqua, into: folder)
        state.updater.setStatusForPreview(.problem(.needsSigningIdentity(newer)))
        shootSettings(window, "24r-settings-update-problem-dark", .darkAqua, into: folder)
        state.updater.setStatusForPreview(.upToDate)
        shootSettings(window, "24s-settings-up-to-date", .aqua, into: folder)
        state.updater.setStatusForPreview(.problem(.noReleases))
        shootSettings(window, "24t-settings-update-no-release", .aqua, into: folder)
        state.updater.setStatusForPreview(.problem(.wrongSignature(newer)), canInstallNow: true)
        shootSettings(window, "24u-settings-update-try-again-dark", .darkAqua, into: folder)
        // Claude Code, looking for a newer version of itself; then one that Homebrew updates, in the dark.
        func claudeCode(_ install: ClaudeCodeInstall, looking: Bool = false) {
            state.setup.setStateForPreview(cliPath: "claude", version: sampleVersion, signedIn: true, canSeeScreen: true, canControl: true,
                                           voice: .allowed, install: install, isUpdatingCLI: looking)
        }
        state.updater.setStatusForPreview(.upToDate)
        claudeCode(.updatesItself, looking: true)
        shootSettings(window, "24v-settings-claude-code-looking", .aqua, into: folder)
        claudeCode(.homebrew)
        shootSettings(window, "24w-settings-claude-code-from-homebrew-dark", .darkAqua, into: folder)
        ready(state)
        state.updater.setStatusForPreview(.notChecked)

        // An earlier version of a model chosen.
        state.settingsTabs.show(.claude)
        state.setModel("claude-opus-5-5")
        shootSettings(window, "24x-settings-earlier-model", .aqua, into: folder)
        state.setModel(ModelCatalog.autoID)
        // Both of Auto's models turned down.
        let refused = AutoRefusals.adding("claude-haiku-5-5", to: AutoRefusals.adding(sampleModel, to: nil, now: Date()), now: Date())
        defaults.set(refused, forKey: ClaudeSettingsKeys.autoRefused)
        state.setModelsForPreview(sampleModels)
        shootSettings(window, "24y-settings-auto-skips-models-dark", .darkAqua, into: folder)
        state.retryAutoModels()

        // On a small screen: shorter, and it scrolls.
        state.settingsTabs.show(.voice)
        window.heightLimit = 520
        window.fitHeight(animated: false)
        shootSettings(window, "24b-settings-small-screen", .aqua, into: folder)
        window.heightLimit = nil
        window.fitHeight(animated: false)

        // Recording a new shortcut, after one that apps use for their own commands.
        recorder.start()
        press(40, [.command], characters: "k", to: recorder)
        shootSettings(window, "24c-settings-recording", .aqua, into: folder)
        recorder.cancel()

        // Recording the shortcut for selected text.
        selectionRecorder.start()
        shootSettings(window, "24d-settings-recording-selection-shortcut", .aqua, into: folder)
        // The keys of the main shortcut can't ask about selected text too; nor the other way round.
        press(Int(state.hotKey.keyCode), state.hotKey.modifiers, to: selectionRecorder)
        shootSettings(window, "24e-settings-same-keys-refused", .aqua, into: folder)
        selectionRecorder.cancel()
        if let selectionKeys = state.selectionHotKey {
            recorder.start()
            press(Int(selectionKeys.keyCode), selectionKeys.modifiers, to: recorder)
            shootSettings(window, "24f-settings-same-keys-refused-dark", .darkAqua, into: folder)
            recorder.cancel()
        }

        // The shortcut for selected text switched off, in dark mode.
        let selectionShortcut = state.selectionHotKey
        state.setSelectionHotKeyForPreview(nil)
        shootSettings(window, "24g-settings-selection-shortcut-off-dark", .darkAqua, into: folder)
        state.setSelectionHotKeyForPreview(selectionShortcut)

        // Voice turned off for Wingsuit: the shortcut opens Wingsuit for now, and the footnote says why.
        state.setup.setVoiceForPreview(.denied)
        shootSettings(window, "24h-settings-voice-turned-off", .aqua, into: folder)
        state.setup.setVoiceForPreview(.allowed)

        // “Hey Wingsuit” on and listening; then with something to put right, in the dark.
        state.setWakeForPreview(on: true, status: .listening)
        shootSettings(window, "24i-settings-hey-wingsuit", .aqua, into: folder)
        state.setWakeForPreview(on: true, status: .problem(.noOnDeviceRecognition(.french)))
        shootSettings(window, "24j-settings-hey-wingsuit-problem-dark", .darkAqua, into: folder)
        state.setWakeForPreview(on: false, status: .off)

        // Memory, opened from the chat while Settings showed another tab; then switched off.
        state.settingsTabs.show(.claude)
        settle(0.3)
        state.memory.wantsToBeShown = true
        shootSettings(window, "24k-settings-memory-from-the-chat", .aqua, into: folder, settling: 0.8)
        state.memory.setOn(false)
        shootSettings(window, "24l-settings-memory-off-dark", .darkAqua, into: folder)
        state.memory.setOn(true)
        // A copy kept of an earlier memory file; then memory.json can't be opened.
        state.memory.setFileStateForPreview(unavailable: false, copies: [.unreadable])
        shootSettings(window, "24m-settings-memory-copy-kept", .aqua, into: folder)
        state.memory.setFileStateForPreview(unavailable: true, copies: [])
        shootSettings(window, "24n-settings-memory-unavailable-dark", .darkAqua, into: folder)
        state.memory.setFileStateForPreview(unavailable: false, copies: [])

        // The question before one memory is deleted.
        let alert = MemoryDialogs.deleteAlert("Keeps work documents in the Projects folder in iCloud Drive")
        alert.window.appearance = NSAppearance(named: .aqua)
        alert.layout()
        alert.window.alphaValue = 0
        alert.window.ignoresMouseEvents = true
        alert.window.orderFrontRegardless()
        settle(0.4)
        write(compose(view: alert.window.contentView, cornerRadius: 0, margin: 0, backdrop: .window(.aqua)),
              to: folder.appendingPathComponent("24m-delete-memory-dialog.png"))
        alert.window.orderOut(nil)

        window.orderOut(nil)
    }

    /// A Settings window as the app makes it, nobody sees, as tall as its tab would like.
    static func settingsWindow(_ state: AppState, recorder: ShortcutRecorder,
                               selectionRecorder: ShortcutRecorder? = nil) -> SettingsWindow {
        let view = SettingsView(app: state, recorder: recorder, actions: SettingsActions(opensAtLogin: { true }),
                                selectionRecorder: selectionRecorder)
        let window = SettingsWindowController.makeWindow(app: state, view: view)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        return window
    }

    /// The whole window, title bar and all.
    static func shootSettings(_ window: NSWindow, _ name: String, _ appearance: NSAppearance.Name, into folder: URL,
                              settling: TimeInterval = 0.6) {
        window.appearance = NSAppearance(named: appearance)
        settle(settling)
        write(compose(view: window.contentView?.superview, cornerRadius: 0, margin: 0, backdrop: .window(appearance)),
              to: folder.appendingPathComponent("\(name).png"))
    }

    /// Keys pressed while a shortcut is recorded.
    private static func press(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, characters: String = "", to recorder: ShortcutRecorder) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: 0, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false,
                                           keyCode: UInt16(keyCode)) else { return }
        recorder.handle(event)
    }

    /// Made-up apps, so no picture shows what is on this Mac.
    private static let sampleApps = AppLookup(
        appAtPoint: { _ in nil }, frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil },
        isInstalled: { _ in false }, name: { OffLimits.knownName($0) }, icon: { _ in nil },
        runningApps: { [AppIdentity(bundleID: "com.apple.Notes", name: "Notes"), AppIdentity(bundleID: "com.apple.Safari", name: "Safari")] },
        anyRunning: { _ in false }, chooseApp: { done in done(nil) }
    )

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

    /// The dot that shows while Wingsuit listens, at rest and swollen with the voice, in several colours,
    /// on a light, a dark and a colourful menu bar, and below a notch.
    private static func renderListeningDot(into folder: URL) {
        let size = ListeningDotController.windowSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let model = ListeningDotModel()
        let hosting = NSHostingView(rootView: ListeningDotView(model: model))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        settle(0.1)

        let looks: [(AccentColor, Float)] = [(.blue, 0), (.blue, 0.4), (.blue, 1), (.orange, 0), (.green, 0), (.graphite, 0), (.custom(0xFFD60A), 0)]
        var pictures: [NSBitmapImageRep] = []
        model.isOn = true
        for (accent, level) in looks {
            model.accent = accent
            model.level = level
            settle(0.4)
            hosting.layoutSubtreeIfNeeded()
            guard let picture = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: picture)
            pictures.append(picture)
        }
        window.orderOut(nil)

        let cell = CGSize(width: 56, height: 40)
        let backdrops: [(NSRect) -> Void] = [
            { rect in NSColor(calibratedWhite: 0.93, alpha: 1).setFill(); rect.fill() },
            { rect in NSColor(calibratedWhite: 0.13, alpha: 1).setFill(); rect.fill() },
            { rect in
                NSGradient(colors: [NSColor(calibratedRed: 0.98, green: 0.62, blue: 0.36, alpha: 1),
                                    NSColor(calibratedRed: 0.86, green: 0.36, blue: 0.62, alpha: 1),
                                    NSColor(calibratedRed: 0.30, green: 0.52, blue: 0.95, alpha: 1)])?.draw(in: rect, angle: 0)
            },
            { rect in
                // Below a notch: the dot sits on what is under the menu bar, here a light window.
                NSColor(calibratedWhite: 0.97, alpha: 1).setFill()
                rect.fill()
                NSColor.black.setFill()
                let notchBottom = rect.midY + ListeningDotController.diameter / 2 + ListeningDotPlacement.gapBelowNotch
                NSBezierPath(roundedRect: NSRect(x: rect.minX - 8, y: notchBottom, width: rect.width + 16, height: rect.maxY - notchBottom + 8),
                             xRadius: 8, yRadius: 8).fill()
            },
        ]
        let canvasSize = NSSize(width: cell.width * CGFloat(pictures.count), height: cell.height * CGFloat(backdrops.count))
        guard let canvas = makeCanvas(size: canvasSize, scale: 4) else { return }
        draw(into: canvas) {
            for (row, backdrop) in backdrops.enumerated() {
                let y = canvasSize.height - CGFloat(row + 1) * cell.height
                NSGraphicsContext.saveGraphicsState()
                NSRect(x: 0, y: y, width: canvasSize.width, height: cell.height).clip()
                backdrop(NSRect(x: 0, y: y, width: canvasSize.width, height: cell.height))
                for (column, picture) in pictures.enumerated() {
                    let place = NSRect(x: CGFloat(column) * cell.width + (cell.width - size.width) / 2,
                                       y: y + (cell.height - size.height) / 2, width: size.width, height: size.height)
                    picture.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        write(canvas, to: folder.appendingPathComponent("26-listening-dot.png"))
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

    enum Backdrop {
        /// A colourful stand-in for whatever is behind the bar, with a dark
        /// rounded panel where the blurred background would be.
        case bar
        /// The plain background of a window in light or dark mode.
        case window(NSAppearance.Name)
        /// Half light, half dark, to judge the circles on both.
        case desktop
    }

    /// Lets SwiftUI lay out and draw.
    static func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    static func makeCanvas(size: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
        let canvas = NSBitmapImageRep(bitmapDataPlanes: nil,
                                      pixelsWide: Int((size.width * scale).rounded()),
                                      pixelsHigh: Int((size.height * scale).rounded()),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        canvas?.size = size
        return canvas
    }

    static func draw(into canvas: NSBitmapImageRep, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        body()
        NSGraphicsContext.current?.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func compose(view: NSView?, cornerRadius: CGFloat, margin: CGFloat, backdrop: Backdrop) -> NSBitmapImageRep? {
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

    static func write(_ image: NSBitmapImageRep?, to url: URL) {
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
