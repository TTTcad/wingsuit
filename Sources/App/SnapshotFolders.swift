import AppKit
import SwiftUI

// Pictures of the folders Claude can work in: the lines and buttons in the chat, the question with its list, and
// the section of Settings. The folders and files in them are made up.

extension Snapshots {
    static func renderFolders(into folder: URL, defaults: UserDefaults) {
        renderFolderChat(into: folder, defaults: defaults)
        renderFolderSettings(into: folder, defaults: defaults)
    }

    // MARK: The chat

    private static let tidyRequest = "Tidy my Downloads folder"

    private static func renderFolderChat(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        let panel = PanelController(defaults: defaults)
        state.panel = panel
        state.setAccent(.standard)
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
        panel.window.alphaValue = 0
        panel.window.ignoresMouseEvents = true
        panel.window.contentView?.subviews.first { $0 is NSVisualEffectView }?.isHidden = true
        panel.show(focus: false)
        func shoot(_ name: String) {
            settle(0.5)
            write(compose(view: panel.window.contentView, cornerRadius: PanelMetrics.cornerRadius, margin: 34, backdrop: .bar),
                  to: folder.appendingPathComponent("\(name).png"))
        }
        ready(state)

        let looked = TranscriptItem.Kind.action(title: "Looking through “Downloads”", symbol: "folder", state: .done)
        let moved = "Moved 34 files into 5 folders (3 new) and put 3 in the Trash"
        let reply = "Your Downloads folder is tidy. Invoices, pictures and installers each have a folder now, and I left four files alone because I wasn’t sure about them."

        // While it works; the question, with its list closed and open; done; undone.
        state.setStateForPreview(items: [.user(tidyRequest), looked,
                                         .action(title: "Moving 34 files into 5 folders and putting 3 in the Trash", symbol: "folder.badge.gearshape", state: .running)],
                                 phase: .working, statusLine: "Moving 34 files into 5 folders and putting 3 in the Trash…")
        shoot("50-files-working")
        for (name, isOpen) in [("50b-files-question", false), ("50c-files-question-list", true)] {
            FilePreviewList.startsOpen = isOpen
            state.setStateForPreview(items: [.user(tidyRequest), looked], phase: .working, statusLine: "Waiting for your OK…",
                                     approval: "Move 34 files into 5 folders (3 new) and put 3 in the Trash", files: samplePreview)
            shoot(name)
        }
        FilePreviewList.startsOpen = true
        state.setStateForPreview(items: [.user("Make a list of what I need for the trip")], phase: .working, statusLine: "Waiting for your OK…",
                                 approval: "Make the text file “Packing list.txt” in “Documents”",
                                 files: FilePreview(groups: [.init(symbol: "doc.text", title: "What it says", lines: ["Passport", "Tickets", "", "Swimsuit"], areFiles: false)]))
        shoot("50d-files-question-new-file")
        FilePreviewList.startsOpen = false
        state.setStateForPreview(items: [.user(tidyRequest), looked, .fileChange(FileChangeLine(id: UUID(), text: moved, state: .canUndo)), .assistant(reply)])
        shoot("50e-files-done-with-undo")
        state.setStateForPreview(items: [.user(tidyRequest), looked, .fileChange(FileChangeLine(id: UUID(), text: moved, state: .undone)), .assistant(reply),
                                         .note("One change couldn’t be undone, as that file was changed or moved since."),
                                         .user("Then only move the installers"), .fileChange(FileChangeLine(id: UUID(), text: "Moved 6 files into the new folder “Installers”", state: .canUndo)),
                                         .assistant("The six installers are in their own folder now.")])
        shoot("50f-files-undone")
        // Only part of it could go back: for now, and for good.
        state.setStateForPreview(items: [.user(tidyRequest), looked, .fileChange(FileChangeLine(id: UUID(), text: moved, state: .partlyUndone(canGoOn: true))), .assistant(reply),
                                         .note("3 files couldn’t go back, as other files have their old names now. Move those, or give them other names. Then click Undo again.")])
        shoot("50k-files-partly-undone")
        state.setStateForPreview(items: [.user(tidyRequest), .fileChange(FileChangeLine(id: UUID(), text: moved, state: .partlyUndone(canGoOn: false))),
                                         .note("3 files couldn’t be brought back, as they’re no longer in the Trash."),
                                         .user("Copy my lake photos to the stick, then throw them away"),
                                         .fileChange(FileChangeLine(id: UUID(), text: "Copied “Lake weekend” into “Stick” and put “Lake weekend” in the Trash", state: .made)),
                                         .note("One file couldn’t be brought back, as it’s no longer in the Trash. One copy was kept, as what it was made from isn’t there any more, or was changed since.")])
        shoot("50l-files-partly-undone-for-good")
        // Names that take two lines, and a list with more than fits. How far a large copy is.
        FilePreviewList.startsOpen = true
        for (name, count) in [("50m-files-question-long-names", 2), ("50n-files-question-long-names-more", 5)] {
            state.setStateForPreview(items: [.user("Give my screenshots better names")], phase: .working, statusLine: "Waiting for your OK…",
                                     approval: "Rename \(count) files", files: FilePreview(summary: "Names that say what is in them", groups: [
                                         .init(symbol: "pencil", title: "Renamed", lines: Array(longNames.prefix(count)))]))
            shoot(name)
        }
        FilePreviewList.startsOpen = false
        state.setStateForPreview(items: [.user("Copy the film to my stick"), .action(title: "Copying “Lake weekend.mov” into “Stick”", symbol: "folder.badge.gearshape", state: .running)],
                                 phase: .working, statusLine: FileWording.progress(copying: "Lake weekend.mov", 12_400_000_000, of: 60_000_000_000))
        shoot("50o-files-copying")
        // Claude asks for a folder.
        state.setStateForPreview(items: [.user(tidyRequest), .assistant("I can tidy it in seconds once you let me work in it. Choose your Downloads folder, and I’ll get going."),
                                         .chooseFolder(FolderWish(path: "~/Downloads", mode: .act))])
        shoot("50g-files-choose-folder")
        state.setStateForPreview(items: [.user(tidyRequest), .assistant("I can tidy it in seconds once you let me work in it. Choose your Downloads folder, and I’ll get going."),
                                         .chooseFolder(FolderWish(path: "~/Downloads", mode: .act, chosen: "Downloads"))])
        shoot("50p-files-folder-chosen-in-settings")

        // As tall as it gets: a long conversation, the Large chat size, and the list open.
        state.setChatSize(.large)
        FilePreviewList.startsOpen = true
        state.setStateForPreview(items: (1...8).flatMap { [.user("Question \($0)"), .assistant("An answer to it that takes up a line or two in the chat, as answers do.")] } + [.user(tidyRequest), looked],
                                 phase: .working, statusLine: "Waiting for your OK…", approval: "Move 34 files into 5 folders (3 new) and put 3 in the Trash", files: samplePreview)
        shoot("50j-files-question-tallest")

        // At the other sizes, in another colour.
        for (name, size) in [("50h-files-small", ChatSize.small), ("50i-files-large", .large)] {
            state.setChatSize(size)
            state.setAccent(size == .large ? .orange : .green)
            FilePreviewList.startsOpen = size == .large
            state.setStateForPreview(items: [.user(tidyRequest), looked, .fileChange(FileChangeLine(id: UUID(), text: moved, state: .canUndo)), .assistant(reply),
                                             .chooseFolder(FolderWish(path: nil, mode: .act))])
            shoot(name)
            state.setStateForPreview(items: [.user(tidyRequest)], phase: .working, statusLine: "Waiting for your OK…",
                                     approval: "Move 34 files into 5 folders (3 new) and put 3 in the Trash", files: samplePreview)
            shoot(name + "-question")
        }
        FilePreviewList.startsOpen = false
        state.setChatSize(.standard)
        state.setAccent(.standard)
        state.setStateForPreview()
        panel.hide()
        state.panel = nil
    }

    private static let longNames = [
        "Screenshot 2026-11-03 at 9.22.31\u{202F}PM.png → Receipt for the washing machine 2026-11-03.png",
        "Screenshot 2026-11-05 at 10.02.12\u{202F}AM.png → Train times to the coast in December.png",
        "Screenshot 2026-11-09 at 4.45.50\u{202F}PM.png → Recipe for lentil soup with lemon.png",
        "Screenshot 2026-11-18 at 8.15.07\u{202F}AM.png → Seat plan for the birthday dinner.png",
        "Screenshot 2026-12-01 at 1.30.44\u{202F}PM.png → Power bill, comparison of the last two years.png",
    ]

    private static let samplePreview = FilePreview(summary: "Sort Downloads by kind", groups: [
        .init(symbol: "arrow.right", title: "Into “Invoices” (new)", lines: ["Internet November.pdf", "Internet December.pdf", "scan0042.pdf → Rent December.pdf",
                                                                             "Power bill.pdf"]),
        .init(symbol: "arrow.right", title: "Into “Pictures/Lake weekend” (new)", lines: (1...18).map { "IMG_\(1200 + $0).HEIC" }),
        .init(symbol: "arrow.right", title: "Into “Reading”", lines: ["A short history of tea.epub", "Garden plan.pdf → Garden plan 2.pdf"]),
        .init(symbol: "trash", title: "Into the Trash", lines: ["Installer.dmg", "Installer 2.dmg", "old archive.zip"]),
    ])

    // MARK: Settings

    private static func renderFolderSettings(into folder: URL, defaults: UserDefaults) {
        let state = AppState(defaults: defaults)
        ready(state)
        state.setAccent(.standard)
        for bundleID in state.offLimits.bundleIDs { state.offLimits.remove(bundleID) }
        state.offLimits.add(AppIdentity(bundleID: "com.1password.1password", name: "1Password"))
        let folders = state.files.folders
        let home = folders.hooks.home
        let window = settingsWindow(state, recorder: ShortcutRecorder(app: state))
        state.settingsTabs.show(.privacy)

        folders.setForPreview([], suggestions: FolderRules.suggestions)
        shootSettings(window, "51a-settings-folders-none", .aqua, into: folder)
        folders.setForPreview([(home + "/Downloads", .ready), (home + "/Documents/Invoices", .ready),
                               (home + "/Library/Mobile Documents/com~apple~CloudDocs/Recipes", .ready)], suggestions: ["Desktop"])
        shootSettings(window, "51b-settings-folders", .aqua, into: folder)
        shootSettings(window, "51c-settings-folders-dark", .darkAqua, into: folder)
        folders.setForPreview([(home + "/Downloads", .denied), ("/Volumes/Backup/Photos", .missing), (home + "/Work/Invoices", .ready), (home + "/Family/Invoices", .ready)],
                              suggestions: ["Desktop", "Documents"], problem: FolderRefusal.library.text(for: "Library"))
        shootSettings(window, "51d-settings-folders-problems", .aqua, into: folder)
        shootSettings(window, "51e-settings-folders-problems-dark", .darkAqua, into: folder)
        folders.setForPreview([])
        window.orderOut(nil)
    }
}
