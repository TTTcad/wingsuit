#if DEBUG
import AppKit
import SwiftUI

// Three more of the README's small pictures: Claude at work beside the user, in a folder of theirs, and Wingsuit while it
// watches a task it is taught.

extension Pictures {
    // What is said in them, for the README and the self-test as well.
    static let listsApp = "Lists"
    static let tidyRequest = "Tidy my Downloads folder"
    private static let tidied = ["Invoices", "Pictures", "Installers", "Reading", "Music"]

    /// What the chat says once the files have been moved.
    static var tidiedLine: String {
        var counts = FileCounts()
        counts.moved.files = 34
        (counts.into, counts.intoNew) = (tidied.count, tidied.count)
        return FileWording.sentence(counts, .done)
    }

    /// The steps Wingsuit has noted by the time of the picture.
    static var taught: TeachNotes {
        let inbox = TaughtPlace(app: "Inbox")
        func button(_ name: String) -> TaughtControl { TaughtControl(kind: .button, name: name) }
        func field(_ name: String) -> TaughtControl { TaughtControl(kind: .textField, name: name) }
        var notes = TeachNotes()
        let events: [TaughtEvent] = [
            .appeared(inbox, opened: true), .pressed(1, on: button("New Message"), button: .left, times: 1, held: [], in: inbox),
            .typed("Team", field: field("To"), in: inbox), .typed("Weekly report", field: field("Subject"), in: inbox),
            .pressed(2, on: button("Attach"), button: .left, times: 1, held: [], in: inbox),
        ]
        for event in events { notes.note(event) }
        return notes
    }

    /// The user writes a letter. Behind it, Claude adds something to a list, and the pill in the menu bar says so.
    static func drawBeside(_ studio: Studio) {
        let stage = smallStage(.day)
        stage.draw(studio.scenery(ExampleMenuBar(app: "Letters", menus: ["File"], time: "9:41 AM", activity: .working, isDark: false).frame(width: small.width), isDark: false),
                   at: .zero)
        let model = BackgroundPillModel()
        model.isOn = true
        // As large as it gets in a menu bar of this height.
        let scale = BackgroundPillPlacement.scale(chosen: ChatSize.large.scale, menuBarHeight: ExampleMenuBar.height, notchHeight: 0)
        let pill = studio.picture(BackgroundPillView(words: BackgroundWording.working(in: listsApp), model: model, scale: scale))
        let size = CGSize(width: CGFloat(pill?.width ?? 0) / 2, height: CGFloat(pill?.height ?? 0) / 2)
        let place = BackgroundPillPlacement.frame(size: size, screen: CGRect(origin: .zero, size: small), menuBarHeight: ExampleMenuBar.height, notchHeight: 0)
        stage.draw(pill, at: CGPoint(x: place.minX, y: small.height - place.maxY))
        stage.window(studio.scenery(ShoppingWindow(), isDark: false), at: CGPoint(x: 18, y: 42))
        let corner = CGPoint(x: 142, y: 96)
        stage.window(studio.scenery(DraftWindow(), isDark: false), at: corner)
        stage.arrow(at: CGPoint(x: corner.x + 202, y: corner.y + 101), size: 1.6)
        finish(stage, studio, "beside")
    }

    /// A folder is tidy again. What was done can be taken back with a click.
    static func drawFolders(_ studio: Studio) {
        let stage = smallStage(.dusk)
        stage.window(studio.scenery(DownloadsWindow(folders: tidied), isDark: false), at: CGPoint(x: 24, y: 17))
        let rows: [TranscriptItem.Kind] = [.user(tidyRequest), .fileChange(FileChangeLine(id: UUID(), text: tidiedLine, state: .canUndo))]
        place(piece(studio, VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(rows.enumerated()), id: \.offset) { TranscriptRow(item: TranscriptItem(kind: $0.element, toolUseID: nil)) }
        }.padding(17).environment(\.fileRowActions, FileRowActions(undo: { _ in }, chooseFolder: { _ in }))), on: stage, bottom: 17)
        finish(stage, studio, "folders")
    }

    /// The user does a task, and Wingsuit watches: an eye at the top of the screen says so, and a bar what it has noted.
    static func drawTeaching(_ studio: Studio) {
        let stage = smallStage(.night)
        stage.draw(studio.scenery(ExampleMenuBar(app: "Inbox", menus: ["File", "Edit"], activity: .watching, isDark: true).frame(width: small.width), isDark: true),
                   at: .zero)
        let eye = ListeningDotModel()
        eye.isOn = true
        let window = ListeningDotController.windowSize
        stage.draw(studio.picture(WatchingEyeView(model: eye), size: window),
                   at: CGPoint(x: (small.width - window.width) / 2, y: (ExampleMenuBar.height - window.height) / 2))
        let corner = CGPoint(x: 24, y: 40)
        stage.window(studio.scenery(MessageWindow(), isDark: false), at: corner)
        let app = AppState(defaults: studio.defaults)
        Snapshots.ready(app)
        app.teaching.setStateForPreview(.watching, notes: taught)
        place(piece(studio, scale: 0.81, TeachWatchingBar(teaching: app.teaching)), on: stage, bottom: 17)
        stage.arrow(at: CGPoint(x: corner.x + MessageWindow.attach.x, y: corner.y + MessageWindow.attach.y), size: 1.6)
        finish(stage, studio, "teach")
    }
}

// MARK: - The windows in them

/// A shopping list, with something just added.
private struct ShoppingWindow: View {
    static let size = CGSize(width: 220, height: 170)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: Pictures.listsApp, colors: colors, isInFront: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Shopping").font(.system(size: 14, weight: .semibold)).foregroundStyle(colors.text).padding(.bottom, 6)
                ForEach(["Bread", "Eggs", "Milk"], id: \.self) { item in
                    HStack(spacing: 9) {
                        Circle().strokeBorder(colors.faint, lineWidth: 1.4).frame(width: 14, height: 14)
                        Text(item).font(.system(size: 13)).foregroundStyle(colors.text)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 26)
                    .padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item == "Milk" ? colors.picked : .clear))
                    .padding(.horizontal, -6)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// A letter, being written.
private struct DraftWindow: View {
    static let size = CGSize(width: 240, height: 138)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "Letters", colors: colors) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Dear neighbors,").padding(.bottom, 2)
                Text("Our street party is on June 20.")
                // The caret is where the user goes on.
                HStack(spacing: 1.5) {
                    Text("Please bring a chair and")
                    Rectangle().fill(WindowColors.button).frame(width: 1.5, height: 17)
                }
            }
            .font(.system(size: 14, design: .serif))
            .foregroundStyle(colors.text)
            .padding(.horizontal, 18)
            .padding(.top, 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// A folder with nothing but folders in it.
private struct DownloadsWindow: View {
    static let size = CGSize(width: 352, height: 110)
    let folders: [String]
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "Downloads", colors: colors) {
            HStack(spacing: 0) {
                ForEach(folders, id: \.self) { name in
                    VStack(spacing: 3) {
                        Image(systemName: "folder.fill").font(.system(size: 34))
                            .foregroundStyle(LinearGradient(colors: [Color(red: 0.47, green: 0.75, blue: 0.98), Color(red: 0.27, green: 0.56, blue: 0.93)],
                                                            startPoint: .top, endPoint: .bottom))
                        Text(name).font(.system(size: 11.5)).foregroundStyle(colors.text)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// An email the user sends every week.
private struct MessageWindow: View {
    static let size = CGSize(width: 352, height: 122)
    /// On the button the user has just clicked, from the window's top left.
    static let attach = CGPoint(x: 87, y: 103)
    private let colors = WindowColors.light

    var body: some View {
        ExampleWindow(title: "New message", colors: colors) {
            VStack(spacing: 0) {
                line("To", "Team")
                line("Subject", "Weekly report")
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "paperclip").font(.system(size: 11, weight: .medium))
                        Text("Attach").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(colors.text)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(colors.picked))
                    Spacer()
                    Text("Send").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 24)
                        .background(Capsule().fill(WindowColors.button))
                }
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func line(_ name: String, _ text: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(name).foregroundStyle(colors.faint).frame(width: 52, alignment: .leading)
                Text(text).foregroundStyle(colors.text)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .frame(height: 25)
            Rectangle().fill(colors.line).frame(height: 1)
        }
    }
}
#endif
