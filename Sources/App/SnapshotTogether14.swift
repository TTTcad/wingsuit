import AppKit
import SwiftUI

// Pictures of what shows two or more of the pieces of 1.4.0 at once: the chat while Claude works in the background, with
// things waited for, something added and a question about files; and the menu then. All of it is made up.

extension Snapshots {
    static func renderTogether14(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)
        func shoot(_ name: String, _ size: ChatSize = .standard, _ prepare: () -> Void) {
            state.setChatSize(size)
            ready(state)
            state.typesWhileWorking = false
            state.claudeWaitsForUser = false
            state.setBackgroundForPreview("Notes")
            state.waiting.setForPreview([sampleWatch(minutesAgo: 3), sampleTimer("Oven", in: 272)])
            prepare()
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }

        let request = "In the background, make a packing list in Notes and put my tickets into the trip folder"
        let working: [TranscriptItem.Kind] = [
            .user(request),
            .fileChange(FileChangeLine(id: UUID(), text: "Moved 3 files into “Trip to Lisbon”", state: .made)),
            .action(title: "Working in Notes", symbol: "macwindow.on.rectangle", state: .done),
            .user("And my swimsuit"),
            .action(title: "Typing “Passport, tickets…”", symbol: "keyboard", state: .running),
        ]
        let model = "claude-sonnet-5-5"
        shoot("85-together-in-the-background") {
            state.setStateForPreview(items: working, phase: .working, statusLine: "Typing…", resolvedModel: model)
            state.markAdditionsForPreview([3])
        }
        shoot("85a-together-typing-in-the-chat") {
            state.setStateForPreview(items: working, draft: "And the charger", phase: .working, statusLine: "Typing…", resolvedModel: model)
            state.markAdditionsForPreview([3])
            state.setBackgroundForPreview("Notes", chatHasKeyboard: true)
            state.typesWhileWorking = true
        }
        shoot("85b-together-talking") {
            state.setVoiceSourceForPreview(.pressOnce)
            state.setStateForPreview(items: working, draft: "And the", phase: .working, statusLine: "Typing…", voice: .listening, voiceLevel: 0.5, resolvedModel: model)
            state.markAdditionsForPreview([3])
            state.claudeWaitsForUser = true
        }
        for (name, size) in [("85c-together-question-about-files", ChatSize.standard), ("85d-together-question-about-files-small", .small), ("85e-together-question-about-files-large", .large)] {
            shoot(name, size) {
                FilePreviewList.startsOpen = size == .standard
                state.setStateForPreview(items: Array(working.prefix(1)) + [.action(title: "Looking through “Downloads”", symbol: "folder", state: .done)], phase: .working,
                                         statusLine: "Waiting for your OK…", approval: "Move 3 files into “Trip to Lisbon”", resolvedModel: model,
                                         files: FilePreview(summary: "Tickets for the trip", groups: [.init(symbol: "arrow.right", title: "Into “Trip to Lisbon”",
                                                                                                            lines: ["Boarding pass.pdf", "Hotel.pdf", "Tram tickets.pdf"])]))
            }
        }
        FilePreviewList.startsOpen = false
        // Claude is done, with a folder to choose for the rest, and what was done instantly meanwhile.
        shoot("85f-together-afterwards") {
            state.setBackgroundForPreview(nil, isOn: false)
            state.setStateForPreview(items: [
                .user(request), .fileChange(FileChangeLine(id: UUID(), text: "Moved 3 files into “Trip to Lisbon”", state: .canUndo)),
                .action(title: "Working in Notes", symbol: "macwindow.on.rectangle", state: .done),
                .assistant("Your packing list is in Notes, and three tickets are in the trip folder. The hotel’s PDF is on your desktop, where I can’t work yet."),
                .chooseFolder(FolderWish(path: "~/Desktop", mode: .act)),
            ], resolvedModel: model)
        }

        state.setChatSize(.standard)
        // The menu bar menu: with nothing going on, while Claude works in the background, and while it needs the screen.
        ready(state)
        state.waiting.setForPreview([])
        state.setBackgroundForPreview(nil, isOn: false)
        state.setStateForPreview(items: [])
        let atRest = MenuPicture.rows(of: state)
        state.setStateForPreview(items: working, phase: .working, statusLine: "Typing…", resolvedModel: model)
        state.setBackgroundForPreview("Notes")
        state.waiting.setForPreview([sampleWatch(minutesAgo: 3), sampleTimer("Oven", in: 272)])
        let atWork = MenuPicture.rows(of: state)
        state.waiting.setForPreview([])
        state.setBackgroundForPreview(nil, isOn: false)
        renderMenus([atRest, atWork], names: (light: "86-together-menu", dark: "86a-together-menu-dark"), into: folder)
        state.setStateForPreview(items: [])
        panel.hide()
    }
}
