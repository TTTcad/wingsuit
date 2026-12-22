import AppKit
import SwiftUI

// Pictures of talking to Claude while it works: the text field that stays, something being added, what was added in
// the conversation, and Claude's question, which can be answered by voice.

extension Snapshots {
    private static let working: [TranscriptItem.Kind] = [
        .user("Reply to Sam that I'll be ten minutes late"),
        .action(title: "Looking at your screen", symbol: "eye", state: .done),
        .action(title: "Opening Mail", symbol: "macwindow", state: .done),
    ]

    /// Claude has read what was added, and goes on.
    private static let adjusted: [TranscriptItem.Kind] = working + [
        .action(title: "Clicking", symbol: "cursorarrow.click", state: .stopped),
        .user("No, the other Sam"),
        .assistant("Got it, Sam Rivera from the design team."),
        .action(title: "Clicking", symbol: "cursorarrow.click", state: .running),
    ]

    private static let question = "Send this email to Sam Rivera: “Running ten minutes late, see you soon.”"

    static func renderTalking(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        state.setAccent(.standard)
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)

        let model = "claude-sonnet-5-5"
        let scenes: [(name: String, prepare: @MainActor (AppState) -> Void)] = [
            ("working", { $0.setStateForPreview(items: working, phase: .working, statusLine: "Clicking…", resolvedModel: model) }),
            ("typing", { app in
                app.setStateForPreview(items: working, draft: "No, the other Sam", phase: .working, statusLine: "Clicking…",
                                       resolvedModel: model)
                app.typesWhileWorking = true
                app.claudeWaitsForUser = true
            }),
            ("talking", { app in
                app.setVoiceSourceForPreview(.pressOnce)
                app.setStateForPreview(items: working, draft: "No, the other", phase: .working, statusLine: "Clicking…",
                                       voice: .listening, voiceLevel: 0.6, resolvedModel: model)
                app.claudeWaitsForUser = true
            }),
            ("talking-while-holding", { app in
                app.setVoiceSourceForPreview(.holdingShortcut)
                app.setStateForPreview(items: working, phase: .working, statusLine: "Thinking…", voice: .listening, voiceLevel: 0.3,
                                       resolvedModel: model, pushToTalk: true)
            }),
            ("added", { app in
                app.setStateForPreview(items: Array(adjusted.prefix(5)), phase: .working, statusLine: AppState.takingInLine,
                                       resolvedModel: model)
                app.markAdditionsForPreview([4])
            }),
            ("adjusted", { app in
                app.setStateForPreview(items: adjusted, phase: .working, statusLine: "Clicking…", resolvedModel: model)
                app.markAdditionsForPreview([4])
            }),
            ("added-with-attachments", { app in
                app.setStateForPreview(items: Array(working.prefix(2)) + [.user("Use this one"), .user("And make it short")], draft: "Or this",
                                       phase: .working, statusLine: "Thinking…", resolvedModel: model)
                app.setAttachmentsForPreview(onRow: 2, [AttachmentLabel(symbol: "doc.text", title: "Reply draft.txt")])
                app.markAdditionsForPreview([2, 3])
                app.typesWhileWorking = true
                app.tray.setForPreview([sampleDocument])
            }),
            ("question", { app in
                app.setStateForPreview(items: working, phase: .working, statusLine: "Waiting for your OK…", approval: question, resolvedModel: model)
            }),
            ("question-hold", { app in
                app.setPressOnceToTalk(false)
                app.setStateForPreview(items: working, phase: .working, statusLine: "Waiting for your OK…", approval: question, resolvedModel: model)
            }),
            ("question-hey-wingsuit", { app in
                app.setPressOnceToTalk(true)
                app.setWakeForPreview(on: true, status: .listening)
                app.setStateForPreview(items: working, phase: .working, statusLine: "Waiting for your OK…", approval: question, resolvedModel: model)
            }),
            ("question-answering", { app in
                app.setWakeForPreview(on: false, status: .off)
                app.setVoiceSourceForPreview(.pressOnce)
                app.setStateForPreview(items: working, draft: "Yes", phase: .working, statusLine: "Waiting for your OK…", approval: question,
                                       voice: .listening, voiceLevel: 0.4, resolvedModel: model)
            }),
            ("question-once-more", { app in
                app.setStateForPreview(items: working, phase: .working, statusLine: "Waiting for your OK…", approval: question,
                                       hint: Hint(text: AppState.sayItAgainHint), resolvedModel: model)
            }),
            ("answered-by-voice", { app in
                app.setStateForPreview(items: working + [.approval(action: question, answer: .denied), .user("Send it to Alex instead")],
                                       phase: .working, statusLine: AppState.takingInLine, resolvedModel: model)
                app.markAdditionsForPreview([4])
            }),
            ("put-back", { app in
                app.setStateForPreview(items: working + [.assistant("Sent. Sam knows you'll be ten minutes late.")], draft: "And tell Alex too",
                                       hint: Hint(text: AppState.notReadHint), resolvedModel: model)
            }),
            ("question-nearly-yes", { app in
                app.setStateForPreview(items: working, phase: .working, statusLine: "Waiting for your OK…", approval: question,
                                       hint: Hint(text: AppState.plainAnswerHint), resolvedModel: model)
            }),
            // Stopped while something waited for the user.
            ("stopping", { app in
                app.setStateForPreview(items: working, phase: .stopping, statusLine: "Stopping…", resolvedModel: model)
                app.claudeWaitsForUser = true
            }),
        ]
        func shoot(_ name: String) {
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        func prepare(_ scene: (AppState) -> Void) {
            ready(state)
            state.typesWhileWorking = false
            state.claudeWaitsForUser = false
            scene(state)
        }
        for (index, scene) in scenes.enumerated() {
            prepare(scene.prepare)
            shoot("60\(String(UnicodeScalar(UInt8(ascii: "a") + UInt8(index))))-talk-\(scene.name)")
        }
        // In the other sizes, and another colour.
        state.setAccent(.orange)
        for size in [ChatSize.small, .large] {
            state.setChatSize(size)
            for scene in scenes where ["talking", "adjusted", "question"].contains(scene.name) {
                prepare(scene.prepare)
                shoot("61-talk-\(size.rawValue)-\(scene.name)")
            }
        }
        state.setChatSize(.standard)
        state.setAccent(.standard)
        panel.hide()
    }

    private static var sampleDocument: Attachment {
        var attachment = Attachment(kind: .textFile, name: "Shorter draft.txt")
        attachment.text = "…"
        attachment.path = "/Users/sam/Documents/Shorter draft.txt"
        return attachment
    }
}
