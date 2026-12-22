import AppKit
import SwiftUI

// Pictures of “tell me when…” and timers: the chips above the text field, also while Claude works, paused, with
// attachments and at the other chat sizes; and what the chat says once something has happened.

extension Snapshots {
    static func renderWaiting(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)

        func shoot(_ name: String, accent: AccentColor = .standard, size: ChatSize = .standard, _ prepare: () -> Void) {
            state.setAccent(accent)
            state.setChatSize(size)
            ready(state)
            prepare()
            settle(0.45)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }

        let asked: [TranscriptItem.Kind] = [
            .user("Tell me when the download finishes, then open it"),
            .action(title: "Looking at your screen", symbol: "eye", state: .done),
            .action(title: "Watching for “Download in Safari”", symbol: "eye", state: .done),
            .assistant("I’ll tell you when it has finished, then open it. Leave a bit of the Safari window in sight until then."),
        ]
        shoot("50-waiting-one") {
            state.setStateForPreview(items: asked, resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([sampleWatch(minutesAgo: 0.2)])
        }
        shoot("50b-waiting-several", accent: .green) {
            state.setStateForPreview(items: asked, resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([sampleWatch(minutesAgo: 12), sampleTimer("Oven", in: 272), sampleTimer("Call the dentist", in: 17 * 3600, atATime: true),
                                         sampleWatch("w4", "Anna’s answer in Messages", app: "Messages", minutesAgo: 71)])
        }
        shoot("50c-waiting-in-an-empty-chat") {
            state.setStateForPreview(resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([sampleTimer("20-minute timer", in: 1195)])
        }
        shoot("50d-waiting-while-claude-works", accent: .orange) {
            state.setStateForPreview(items: Array(asked.prefix(1)) + [.action(title: "Opening Notes", symbol: "macwindow", state: .running)],
                                     phase: .working, statusLine: "Opening Notes…", resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([sampleWatch(minutesAgo: 3), sampleTimer("Oven", in: 59)])
        }
        shoot("50e-waiting-paused") {
            state.setStateForPreview(items: Array(asked.prefix(1)) + [
                .told("Wingsuit can’t watch for “Download in Safari” right now: the Safari window is minimized.",
                      detail: "It goes on once the window is open again.", symbol: "eye.slash.fill"),
            ], resolvedModel: "claude-sonnet-5-5")
            var next = sampleWatch("w3", "Export in Keynote", app: "Keynote", minutesAgo: 9)
            next.then = "Open the video"
            next.happenedAt = Date()
            state.waiting.setForPreview([sampleWatch(minutesAgo: 12), sampleTimer("Oven", in: 272), next], troubles: ["w1": .minimized])
        }
        shoot("50f-waiting-with-attachments") {
            state.setStateForPreview(draft: "What does this say?", resolvedModel: "claude-sonnet-5-5")
            var file = Attachment(kind: .pdf, name: "Lease agreement.pdf")
            file.text = "…"
            state.tray.setForPreview([file])
            state.waiting.setForPreview([sampleWatch(minutesAgo: 12), sampleTimer("Oven", in: 272)])
        }
        let told: [TranscriptItem.Kind] = [
            .told("Check the oven.", detail: "4:50 PM, after 20 minutes", symbol: WaitWording.bell),
            .told("The download has finished.", detail: "Seen at 4:52 PM, after 12 minutes", symbol: WaitWording.eye),
            .user("Open report.pdf in my Downloads folder"),
            .action(title: "Opening Finder", symbol: "macwindow", state: .done),
            .action(title: "Double-clicking", symbol: "cursorarrow.click", state: .done),
            .assistant("report.pdf is open in Preview."),
        ]
        shoot("51-told") {
            state.setStateForPreview(items: told, resolvedModel: "claude-haiku-5-5")
            state.waiting.setForPreview([])
        }
        shoot("51b-told-that-it-stopped", accent: .pink) {
            state.setStateForPreview(items: [
                .told("Still nothing on “Anna’s answer in Messages” after 1 hour, so Wingsuit stopped watching.", detail: "Ask again to keep watching.",
                      symbol: "eye.slash.fill"),
                .told("“Export in Keynote” may need you: something looks to be in its way, such as an error or a question.",
                      detail: "Seen at 4:52 PM. Wingsuit is still watching.", symbol: "exclamationmark.bubble.fill"),
                .told("Wingsuit can’t check on “Export in Keynote” for now: you’ve reached your Claude usage limit.",
                      detail: "It goes on by itself once it can.", symbol: "pause.circle.fill"),
            ], resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([sampleWatch("w3", "Export in Keynote", app: "Keynote", minutesAgo: 9)], hold: .usageLimit)
        }
        shoot("51c-told-late-with-a-button") {
            var late = sampleTimer("Backup", in: -9000)
            late.say = "Plug in the backup drive."
            late.then = "Start a backup in Time Machine"
            var missed = sampleWatch("w3", "Export in Keynote", app: "Keynote", minutesAgo: 55)
            missed.then = "Open the video"
            let news: [WaitNews] = [.happened(late, late: .macAsleep, goesOn: false), .didNotGoOn(missed, .tooLate), .ended(sampleWatch(minutesAgo: 60), .outOfSight)]
            state.setStateForPreview(items: news.map { news in
                let telling = WaitWording.telling(news, now: Date())
                return .told(telling.line, detail: telling.detail, symbol: telling.symbol, offer: telling.offer)
            }, resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([])
        }
        shoot("51d-told-that-it-is-out-of-sight", accent: .green) {
            let build = sampleWatch("w4", "Build in Terminal", app: "Terminal", minutesAgo: 24)
            let render = sampleWatch(minutesAgo: 6)
            var answer = sampleWatch("w5", "Anna’s answer in Messages", app: "Messages", minutesAgo: 31)
            answer.say = "Anna has answered."
            answer.then = "Open the chat with Anna"
            let news: [WaitNews] = [.cannotSee(build, .notShowing), .cannotSee(render, .showsSomethingElse), .didNotGoOn(answer, .handsBusy)]
            state.setStateForPreview(items: news.map { news in
                let telling = WaitWording.telling(news, now: Date())
                return .told(telling.line, detail: telling.detail, symbol: telling.symbol, offer: telling.offer)
            }, resolvedModel: "claude-sonnet-5-5")
            state.waiting.setForPreview([build, render], troubles: ["w4": .notShowing, "w1": .showsSomethingElse])
        }
        for size in [ChatSize.small, .large] {
            shoot("52-waiting-chat-\(size.rawValue)", size: size) {
                state.setStateForPreview(items: Array(told.prefix(2)), resolvedModel: "claude-sonnet-5-5")
                state.waiting.setForPreview([sampleWatch(minutesAgo: 12), sampleTimer("Oven", in: 272),
                                             sampleTimer("Call the dentist about the appointment on Thursday", in: 4000)])
            }
        }
        state.waiting.setForPreview([])
        state.setChatSize(.standard)
        state.setAccent(.standard)
        panel.hide()
    }

    // MARK: Things to wait for

    private static func sampleWatch(_ id: String = "w1", _ name: String = "Download in Safari", app: String = "Safari", minutesAgo: Double) -> Wait {
        let since = Date().addingTimeInterval(-minutesAgo * 60)
        let window = WatchedWindow(windowID: 1, processID: 1, bundleID: "com.example", appName: app, title: "")
        return Wait(id: id, name: name, say: "It’s done.", since: since,
                    kind: .watch(Watch(condition: "It is done", place: .window(window), until: since.addingTimeInterval(7200), minutes: 120)))
    }

    private static func sampleTimer(_ name: String, in seconds: Double, atATime: Bool = false) -> Wait {
        Wait(id: "timer \(name)", name: name, say: "\(name).", since: Date(),
             kind: .timer(Countdown(due: Date().addingTimeInterval(seconds), seconds: atATime ? nil : seconds)))
    }
}
