import AppKit
import CoreText
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// The "attachments" group: files and pictures dropped on the chat or pasted into it, a part of
// the screen, selected text and the buttons for it, the second shortcut, and what Claude gets.
// Nothing here reads the real selection, the user's clipboard or the screen: everything goes
// through private pasteboards, a practice picture and stand-ins for Accessibility.

private struct CopyFailed: Error {}

/// Files made for the test, in its own folder.
private struct AttachmentFixtures {
    let folder: URL
    let notes: URL
    let photo: URL
    let big: URL
    let archive: URL
    let report: URL
    let moving: URL
    let project: URL
    /// A picture that is partly see-through, as pasted.
    let clearPNG: Data
    /// An ordinary picture, as pasted.
    let plainPNG: Data

    static let notesText = "Remember the milk.\n"
    static let photoSize = (width: 2400, height: 1200)

    init?(folder: URL) {
        self.folder = folder
        notes = folder.appendingPathComponent("notes.txt")
        photo = folder.appendingPathComponent("photo.png")
        big = folder.appendingPathComponent("big.log")
        archive = folder.appendingPathComponent("archive.zip")
        report = folder.appendingPathComponent("report.pdf")
        moving = folder.appendingPathComponent("moving.gif")
        project = folder.appendingPathComponent("Project", isDirectory: true)
        guard let photoImage = Self.picture(width: Self.photoSize.width, height: Self.photoSize.height, opaque: true),
              let photoData = Self.data([photoImage], type: .png),
              let frame1 = Self.picture(width: 64, height: 48, opaque: true),
              let frame2 = Self.picture(width: 64, height: 48, opaque: false),
              let gif = Self.data([frame1, frame2], type: .gif),
              let clear = Self.picture(width: 120, height: 80, opaque: false).flatMap({ Self.data([$0], type: .png) }),
              let plain = Self.picture(width: 90, height: 60, opaque: true).flatMap({ Self.data([$0], type: .png) }) else { return nil }
        clearPNG = clear
        plainPNG = plain
        do {
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try Data(Self.notesText.utf8).write(to: notes)
            try photoData.write(to: photo)
            var lines = ""
            var number = 0
            while lines.utf8.count < 250_000 {
                number += 1
                lines += "Line \(number) of a long log\n"
            }
            try Data(lines.utf8).write(to: big)
            try Data([0x50, 0x4B, 0x03, 0x04] + [UInt8](repeating: 0, count: 60)).write(to: archive)
            try gif.write(to: moving)
        } catch {
            return nil
        }
        guard Self.writePDF(to: report, pages: ["Page 1 says hello", "Page 2 says goodbye"]) else { return nil }
    }

    static func picture(width: Int, height: Int, opaque: Bool) -> CGImage? {
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: alpha.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if !opaque { context.clear(CGRect(x: 0, y: 0, width: width / 3, height: height)) }
        context.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        return context.makeImage()
    }

    static func data(_ images: [CGImage], type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, images.count, nil) else { return nil }
        for image in images { CGImageDestinationAddImage(destination, image, nil) }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func writePDF(to url: URL, pages: [String]) -> Bool {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        for text in pages {
            context.beginPDFPage(nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18)]))
            context.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return true
    }
}

extension SelfTest {
    func testAttachments() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        // Whatever the group before left going comes to an end first.
        await snooze(0.5)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty && state.phase == .idle }
        let formerMode = state.mode
        state.mode = .act
        state.draft = ""
        state.tray.clear()
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }

        let folder = root.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let files = AttachmentFixtures(folder: folder) else {
            check("the files to attach can be made", false)
            return
        }
        let pasteboards = (drop: NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-drop")),
                           paste: NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-paste")),
                           clipboard: NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-clipboard")))
        let formerPicture = state.router.capturer.pictureForTesting
        let formerFrontApp = state.router.frontAppProcessID
        defer {
            state.tray.clear()
            state.draft = ""
            state.pasteboardForTesting = nil
            state.areaForTesting = nil
            state.areaPicker.cancel()
            let reader = state.selectionReader
            reader.accessibilityForTesting = nil
            reader.selectionLengthForTesting = nil
            reader.frontAppForTesting = nil
            reader.pasteboardForTesting = nil
            reader.sendCopyForTesting = nil
            reader.userMayBeCopyingForTesting = nil
            reader.isOpenForTesting = nil
            reader.bringToFrontForTesting = nil
            reader.copyTimeLimit = 1
            reader.lateCopyLimit = 3
            reader.keepingTimeLimit = 1
            reader.keepingDelayForTesting = 0
            reader.activationTimeLimit = 0.6
            state.router.frontAppProcessID = formerFrontApp
            state.router.capturer.pictureForTesting = formerPicture
            state.mode = formerMode
            for pasteboard in [pasteboards.drop, pasteboards.paste, pasteboards.clipboard] { pasteboard.releaseGlobally() }
            try? FileManager.default.removeItem(at: folder)
        }

        await testDropAndPaste(harness, files, drop: pasteboards.drop, paste: pasteboards.paste)
        await testSendingAttachments(harness, files, drop: pasteboards.drop, paste: pasteboards.paste)
        await testFileAndPictureLimits(harness, files, drop: pasteboards.drop)
        await testAreaOfTheScreen(harness)
        await testSelectedText(harness, clipboard: pasteboards.clipboard)
        await testKeepingTheClipboard(harness, clipboard: pasteboards.clipboard)
        await testQuickActions(harness)
        await testRewrite(harness)
        await testWhoseWords(harness)
        testSecondShortcut(harness)
        testAttachmentControls(harness)
        testLogsLeaveContentOut(harness)
    }

    /// Puts files on a pasteboard the way Finder does when they are dragged.
    private func put(_ urls: [URL], on pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    private func chip(_ state: AppState, named name: String) -> Attachment? {
        state.tray.attachments.first { $0.name == name }
    }

    // MARK: - Dropping and pasting

    private func testDropAndPaste(_ harness: TestHarness, _ files: AttachmentFixtures, drop: NSPasteboard, paste: NSPasteboard) async {
        let state = harness.state
        let panel = harness.panel

        check("the chat takes drops of files and pictures, and its text field's editor is Wingsuit's own",
              panel.attachmentReceiver === state
                  && panel.composerField.map { panel.window.fieldEditor(true, for: $0) === panel.window.composerEditor } == true,
              otherwise: "receiver \(panel.attachmentReceiver == nil ? "missing" : "set"), field \(panel.composerField == nil ? "missing" : "there")")

        put([files.notes, files.photo], on: drop)
        check("files dragged over the chat can be dropped", state.acceptsDrop(from: drop) == true)
        let dropped = state.attachDropped(from: drop)
        _ = await waitUntil(10) { state.tray.chips.count == 2 && !state.tray.isLoading }
        let notes = chip(state, named: "notes.txt")
        let photo = chip(state, named: "photo.png")
        check("dropped files become chips, read in the background", dropped && notes != nil && photo != nil,
              otherwise: state.tray.chips.map(\.label.title).joined(separator: ", "))
        check("a text file is attached as its text", notes?.kind == .textFile && notes?.text == AttachmentFixtures.notesText
              && notes?.isComplete == true && notes?.byteCount == AttachmentFixtures.notesText.utf8.count)
        let wanted = ImageSizing.modelSize(width: AttachmentFixtures.photoSize.width, height: AttachmentFixtures.photoSize.height)
        check("a large picture is made small enough for Claude, as a JPEG",
              photo?.kind == .picture && photo?.picture?.width == wanted.width && photo?.picture?.height == wanted.height
                  && photo?.picture?.mediaType == "image/jpeg" && max(wanted.width, wanted.height) <= 1568
                  && photo?.picture.map { [UInt8]($0.data.prefix(3)) == [0xFF, 0xD8, 0xFF] } == true,
              otherwise: "\(photo?.picture?.width ?? 0)×\(photo?.picture?.height ?? 0) \(photo?.picture?.mediaType ?? "none")")
        check("pictures have a thumbnail on their chip", state.tray.chips.first { $0.attachment?.name == "photo.png" }?.thumbnail != nil)
        check("the chat opens, ready for the question", panel.isVisible)

        put([files.notes], on: drop)
        _ = state.attachDropped(from: drop)
        await snooze(0.3)
        check("a file already attached is not attached twice", state.tray.chips.count == 2)

        put([files.big, files.archive, files.report], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(10) { state.tray.chips.count == 5 && !state.tray.isLoading }
        let big = chip(state, named: "big.log")
        let archive = chip(state, named: "archive.zip")
        let report = chip(state, named: "report.pdf")
        check("of a long text file, the start is attached, at most 200 KB",
              big?.kind == .textFile && big?.isComplete == false && (big?.text?.utf8.count ?? 0) <= AttachmentLimits.textFileBytes
                  && (big?.text?.utf8.count ?? 0) > AttachmentLimits.textFileBytes - 2_000 && big?.text?.hasSuffix("long log") == true,
              otherwise: "\(big?.text?.utf8.count ?? -1) bytes, complete \(String(describing: big?.isComplete))")
        check("a file Wingsuit can't read is attached by its name and place",
              archive?.kind == .otherFile && archive?.text == nil
                  && archive?.path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() } == files.archive.resolvingSymlinksInPath(),
              otherwise: archive?.kind.rawValue ?? "nothing")
        check("a PDF is attached as its text",
              report?.kind == .pdf && report?.pageCount == 2 && report?.text?.contains("Page 1 says hello") == true
                  && report?.text?.contains("Page 2 says goodbye") == true,
              otherwise: "\(report?.kind.rawValue ?? "none"): \(report?.text?.prefix(80) ?? "no text")")

        // Five is the most.
        put([files.moving], on: drop)
        check("with 5 attached, a sixth can't be dropped", state.tray.isFull && state.acceptsDrop(from: drop) == false
              && !state.attachDropped(from: drop) && state.tray.chips.count == 5)
        state.dropHighlight(true, refused: true)
        check("the chat says why while it is dragged over", state.tray.isDropTargeted && state.tray.dropIsRefused
              && state.dropRefusal == AttachmentTray.fullHint)
        state.dropHighlight(false, refused: false)
        check("and the highlight goes once the drag leaves", !state.tray.isDropTargeted && !state.tray.dropIsRefused)

        for name in ["big.log", "archive.zip", "report.pdf"] {
            if let id = state.tray.chips.first(where: { $0.attachment?.name == name })?.id { state.tray.remove(id) }
        }
        check("a chip's × takes it away", state.tray.chips.count == 2 && chip(state, named: "big.log") == nil)

        // ⌘V: a picture is attached, text is pasted as text.
        state.pasteboardForTesting = paste
        paste.clearContents()
        paste.setData(files.clearPNG, forType: .png)
        let editor = panel.window.composerEditor
        editor.paste(nil)
        _ = await waitUntil(5) { state.tray.chips.count == 3 && !state.tray.isLoading }
        let pasted = state.tray.attachments.last
        check("⌘V of a picture attaches it, see-through parts and all as a PNG",
              pasted?.kind == .picture && pasted?.name == "" && pasted?.picture?.mediaType == "image/png"
                  && pasted?.picture?.width == 120 && pasted?.picture?.height == 80,
              otherwise: "\(pasted?.kind.rawValue ?? "nothing") \(pasted?.picture?.mediaType ?? "")")

        paste.clearContents()
        paste.setString("plain words", forType: .string)
        check("text on the clipboard is not taken for an attachment", !state.attachPasted(from: paste))
        let textBefore = editor.string
        editor.paste(nil)
        check("⌘V of text pastes the text", editor.string.contains("plain words") && state.tray.chips.count == 3,
              otherwise: "the text field holds “\(editor.string)”, before “\(textBefore)”")
        editor.string = ""
        state.draft = ""

        // A browser copies a picture with its address: the picture is pasted.
        paste.clearContents()
        let item = NSPasteboardItem()
        item.setData(files.plainPNG, forType: .png)
        item.setString("https://example.com/images/sunset.png", forType: .string)
        item.setString("https://example.com/images/sunset.png", forType: .URL)
        paste.writeObjects([item])
        editor.paste(nil)
        _ = await waitUntil(5) { state.tray.chips.count == 4 && !state.tray.isLoading }
        check("a picture copied in a web browser is pasted as the picture, named after its address",
              state.tray.attachments.last?.name == "sunset.png" && state.tray.attachments.last?.kind == .picture && editor.string.isEmpty,
              otherwise: state.tray.chips.map(\.label.title).joined(separator: ", "))

        // A moving picture: its first frame.
        put([files.moving], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(5) { state.tray.chips.count == 5 && !state.tray.isLoading }
        let moving = chip(state, named: "moving.gif")
        check("of a moving picture, the first frame is attached, and Claude is told",
              moving?.kind == .picture && moving?.remark?.contains("first frame") == true && moving?.picture?.width == 64)

        // A folder: by its name.
        if let id = state.tray.chips.first(where: { $0.attachment?.name == "moving.gif" })?.id { state.tray.remove(id) }
        put([files.project], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(5) { state.tray.chips.count == 5 && !state.tray.isLoading }
        let project = chip(state, named: "Project")
        check("a folder is attached by its name and place", project?.kind == .otherFile && project?.isFolder == true
              && project?.label.symbol == "folder")

        // While Claude works, something can be attached for what the user adds to that; not while it is stopping.
        state.tray.clear()
        let sent = state.send(TestHarness.request("Wait a moment", [["sleep": 1.5], ["say": "Done waiting"]]), mode: .act)
        _ = await waitUntil(3) { state.phase == .working }
        put([files.notes], on: drop)
        let whileBusy = state.acceptsDrop(from: drop)
        let droppedWhileBusy = state.attachDropped(from: drop)
        _ = await waitUntil(1) { state.tray.chips.count == 1 && !state.tray.isLoading }
        check("while Claude works, a file can be dropped for what is added next",
              sent && whileBusy == true && droppedWhileBusy && state.tray.chips.count == 1 && state.phase == .working,
              otherwise: "\(String(describing: whileBusy)), \(state.tray.chips.count) chips, \(state.phase)")
        state.stop()
        check("while Claude is stopping, nothing can be, and the chat says why", state.phase != .stopping
              || (state.acceptsDrop(from: drop) == false && state.dropRefusal == "Claude is just stopping. Drop it again in a moment."))
        _ = await waitUntil(10) { state.phase == .idle }
        state.draft = ""
        state.tray.clear()
        drop.clearContents()
        drop.setString("just words", forType: .string)
        check("words dragged over the chat are not offered as attachments", state.acceptsDrop(from: drop) == nil)
        state.pasteboardForTesting = nil
    }

    // MARK: - What Claude gets

    private func testSendingAttachments(_ harness: TestHarness, _ files: AttachmentFixtures, drop: NSPasteboard,
                                        paste: NSPasteboard) async {
        let state = harness.state
        state.tray.clear()
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }

        put([files.notes, files.photo], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(10) { state.tray.chips.count == 2 && !state.tray.isLoading }
        let photo = chip(state, named: "photo.png")?.picture
        let received = harness.received.count
        state.draft = TestHarness.request("Describe what I attached", [["say": "Got them"]])
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > received }
        let lastUser = state.items.last { if case .user = $0.kind { return true } else { return false } }
        check("attachments go with the request, and the chips are cleared afterwards",
              state.tray.isEmpty && state.draft.isEmpty && lastUser?.attachments.map(\.title) == ["notes.txt", "photo.png"],
              otherwise: "\(state.tray.chips.count) chips left, row shows \(lastUser?.attachments.map(\.title) ?? [])")

        let blocks = harness.receivedBlocks.last ?? []
        let types = blocks.map { $0["type"]?.stringValue ?? "?" }
        check("Claude gets each attachment with a line about it, the picture as a picture, and the request last",
              types == ["text", "text", "image", "text"], otherwise: types.joined(separator: ", "))
        if blocks.count == 4 {
            let fileText = blocks[0]["text"]?.stringValue ?? ""
            check("a text file goes as its text, with its name",
                  fileText == "Attachment 1: the text file “notes.txt” (19 bytes):\n\n" + AttachmentFixtures.notesText, otherwise: fileText)
            let pictureLine = blocks[1]["text"]?.stringValue ?? ""
            check("a picture is introduced by its name and size",
                  pictureLine == "Attachment 2: a picture, “photo.png” (\(photo?.width ?? 0)×\(photo?.height ?? 0) pixels).", otherwise: pictureLine)
            let image = blocks[2]
            check("the picture arrives as a base64 JPEG no larger than Claude takes",
                  image["source_type"]?.stringValue == "base64" && image["media_type"]?.stringValue == "image/jpeg"
                      && image["magic"]?.stringValue == "jpeg" && image["width"]?.intValue == photo?.width
                      && image["height"]?.intValue == photo?.height && (image["bytes"]?.intValue ?? 0) > 1_000
                      && max(image["width"]?.intValue ?? 9999, image["height"]?.intValue ?? 9999) <= 1568,
                  otherwise: image.serializedString())
            let request = blocks[3]["text"]?.stringValue ?? ""
            check("the request itself is the last block, with its tags",
                  request.hasPrefix("[mode: do]") && request.contains("Describe what I attached"), otherwise: String(request.prefix(80)))
        }
        check("the picture counts towards what the conversation holds", state.router.imagesReturned >= 1)

        // Attachments on their own, without words.
        state.pasteboardForTesting = paste
        paste.clearContents()
        paste.setData(files.plainPNG, forType: .png)
        harness.panel.window.composerEditor.paste(nil)
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
        state.draft = ""
        let beforeAlone = harness.received.count
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > beforeAlone }
        let alone = harness.receivedBlocks.last ?? []
        check("attachments can be sent without words",
              alone.map { $0["type"]?.stringValue ?? "?" } == ["text", "image", "text"]
                  && alone.last?["text"]?.stringValue?.hasSuffix("\nHave a look at what I attached.") == true && state.tray.isEmpty,
              otherwise: alone.last?.serializedString() ?? "nothing arrived")
        state.pasteboardForTesting = nil

        // Not while one is still being read.
        _ = state.tray.startLoading(title: "slow.txt", path: nil)
        state.draft = "What is in it?"
        let beforeLoading = harness.received.count
        state.submitDraft()
        check("a request waits while an attachment is still being added, and the chat says so",
              state.phase == .idle && state.draft == "What is in it?" && state.hint?.text == AttachmentTray.stillLoadingHint
                  && harness.received.count == beforeLoading)
        state.setHint(nil)
        let spokenWhileLoading = state.send("Spoken while it is added", mode: .act)
        check("so does one that is spoken, or picked from the suggestions",
              !spokenWhileLoading && state.phase == .idle && state.hint?.text == AttachmentTray.stillLoadingHint
                  && harness.received.count == beforeLoading && state.tray.chips.count == 1)
        state.tray.clear()
        state.draft = ""

        // With the chat closed, what is attached is not shown, so it waits for later.
        put([files.notes], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
        harness.panel.hide()
        let beforeHidden = harness.received.count
        _ = await turn(harness, "Asked with the chat closed", [["say": "Fine"]])
        _ = await waitUntil(5) { harness.received.count > beforeHidden }
        check("a request made with the chat closed leaves the attachments for later",
              harness.receivedBlocks.last?.count == 1 && state.tray.chips.count == 1)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }

        // A request that comes to nothing gives its attachments back, with the words.
        let beforeFailing = harness.received.count
        state.draft = TestHarness.request("This one fails", [["error": "Something nobody has seen before"]])
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > beforeFailing }
        check("a request that came to nothing gives back its attachments and its words",
              chip(state, named: "notes.txt") != nil && state.tray.chips.count == 1 && state.draft.hasPrefix("This one fails"),
              otherwise: "\(state.tray.chips.count) chips, draft “\(state.draft.prefix(30))”")
        state.draft = ""

        // Words Wingsuit made up are not put back. (The next request without a script of its own fails.)
        state.tray.clear()
        _ = await turn(harness, "Get ready", [["say": "Ready"], ["then": [[["error": "Something nobody has seen before"]]]]])
        put([files.notes], on: drop)
        _ = state.attachDropped(from: drop)
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
        let beforeGenerated = harness.received.count
        state.draft = ""
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > beforeGenerated }
        check("after attachments sent without words come to nothing, they are back, and the text field stays empty",
              state.tray.chips.count == 1 && state.draft.isEmpty, otherwise: "\(state.tray.chips.count) chips, draft “\(state.draft)”")
        state.tray.clear()
    }

    // MARK: - A part of the screen

    private func testAreaOfTheScreen(_ harness: TestHarness) async {
        let state = harness.state
        state.tray.clear()
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        guard let picture = practicePicture() else {
            check("a practice picture can be drawn", false)
            return
        }
        state.router.capturer.pictureForTesting = picture

        // The picker itself, which the test hands mouse events to. In safe mode it is never on screen.
        state.areaForTesting = nil
        state.askAboutArea()
        _ = await waitUntil(3) { state.areaPicker.isShowing }
        let pickerNumber = state.areaPicker.windowNumber ?? -1
        check("asking about an area puts the chat away and shows the picker, which is left out of screenshots",
              state.areaPicker.isShowing && !harness.panel.isVisible
                  && state.router.capturer.excludedWindowNumbers().contains(pickerNumber))
        guard let view = state.areaPicker.viewForTesting else {
            check("the picker can be dragged on", false)
            return
        }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        if let down = mouse(.leftMouseDown, CGPoint(x: 200, y: 150)) { view.mouseDown(with: down) }
        if let dragged = mouse(.leftMouseDragged, CGPoint(x: 350, y: 260)) { view.mouseDragged(with: dragged) }
        check("the box follows the drag", view.drag?.rect == CGRect(x: 200, y: 150, width: 150, height: 110),
              otherwise: "\(String(describing: view.drag?.rect))")
        if let up = mouse(.leftMouseUp, CGPoint(x: 500, y: 350)) { view.mouseUp(with: up) }
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.areaPicker.isShowing }
        let displayID = state.tray.attachments.first?.area?.displayID ?? CGMainDisplayID()
        let bounds = Displays.bounds(displayID)
        let expected = CGRect(x: bounds.minX + 200, y: bounds.minY + 150, width: 300, height: 200)
        let attached = state.tray.attachments.first
        let mapping = state.router.capturer.screenshotMapping(of: displayID)
        let box = AreaGeometry.pixelRect(for: expected, in: mapping)
        check("the part dragged over is attached, in the coordinates of Claude's screenshots",
              attached?.kind == .area && attached?.area?.rect == expected && attached?.area?.box == box
                  && attached?.area?.screenshotWidth == picture.width && attached?.area?.displayCount == Displays.all().count,
              otherwise: "\(String(describing: attached?.area))")
        check("its picture is that part of the screen", attached?.picture?.width == Int(box.width)
              && attached?.picture?.height == Int(box.height) && attached?.picture?.mediaType == "image/jpeg",
              otherwise: "\(attached?.picture?.width ?? 0)×\(attached?.picture?.height ?? 0), box \(box)")
        check("then the chat opens, ready for the question", harness.panel.isVisible && state.tray.chips.first?.thumbnail != nil)

        // What Claude is told.
        let before = harness.received.count
        _ = await turn(harness, "Circle the button in it", [["say": "I see it"]])
        _ = await waitUntil(5) { harness.received.count > before }
        let blocks = harness.receivedBlocks.last ?? []
        let line = blocks.first?["text"]?.stringValue ?? ""
        check("Claude is told where the part is in its screenshots",
              line.hasPrefix("Attached: a part of the screen the user marked")
                  && line.contains("it is the box from (\(Int(box.minX)), \(Int(box.minY))) to (\(Int(box.maxX)), \(Int(box.maxY)))")
                  && blocks.count == 3 && blocks[1]["type"]?.stringValue == "image" && blocks[1]["width"]?.intValue == Int(box.width),
              otherwise: String(line.prefix(300)))
        check("and Claude works on that display", state.router.displayID == displayID)

        // Esc, a click without dragging, and a right-click cancel.
        state.areaForTesting = nil
        for way in ["Esc", "a click without dragging", "a right-click"] {
            state.askAboutArea()
            _ = await waitUntil(3) { state.areaPicker.isShowing }
            guard let view = state.areaPicker.viewForTesting else { continue }
            switch way {
            case "Esc":
                if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                 isARepeat: false, keyCode: 53) {
                    view.keyDown(with: escape)
                }
            case "a click without dragging":
                let point = view.convert(CGPoint(x: 300, y: 300), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                      windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                                      eventNumber: 0, clickCount: 1, pressure: 1) {
                        if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
                    }
                }
            default:
                if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: 1) {
                    view.rightMouseDown(with: event)
                }
            }
            _ = await waitUntil(3) { !state.areaPicker.isShowing && harness.panel.isVisible }
            check("\(way) cancels, and the chat comes back as it was", !state.areaPicker.isShowing && state.tray.isEmpty
                  && harness.panel.isVisible)
        }

        // An injected box, as the integration of other displays and apps can use.
        state.areaForTesting = { displayID in
            let bounds = Displays.bounds(displayID)
            return CGRect(x: bounds.minX + 40, y: bounds.minY + 30, width: 120, height: 90)
        }
        state.askAboutArea()
        _ = await waitUntil(5) { state.tray.chips.count == 1 }
        check("the box can be handed in by the test", state.tray.attachments.first?.area?.rect.size == CGSize(width: 120, height: 90))
        state.tray.clear()
        state.areaForTesting = { _ in nil }
        state.askAboutArea()
        await snooze(0.3)
        check("no box: nothing is attached", state.tray.isEmpty && harness.panel.isVisible)

        // Without Screen Recording, the chat says what is missing.
        state.setup.override?.canSeeScreen = false
        state.askAboutArea()
        await snooze(0.2)
        check("without Screen Recording there is no picker; the checklist explains",
              !state.areaPicker.isShowing && state.showsChecklist && harness.panel.isVisible && state.tray.isEmpty)
        state.setup.override?.canSeeScreen = true
        state.setup.refreshPermissions()
        state.finishSetup()
        _ = await waitUntil(2) { !state.showsChecklist }

        // A picture that can't be taken.
        state.router.capturer.pictureForTesting = nil
        state.areaForTesting = { displayID in
            let bounds = Displays.bounds(displayID)
            return CGRect(x: bounds.minX + 40, y: bounds.minY + 30, width: 120, height: 90)
        }
        state.askAboutArea()
        _ = await waitUntil(3) { state.hint != nil || state.showsChecklist }
        check("when no picture can be taken, nothing is attached and the chat says so",
              state.tray.isEmpty && (state.hint != nil || state.showsChecklist), otherwise: state.hint?.text ?? "no remark")
        if state.showsChecklist {
            state.setup.refreshPermissions()
            state.finishSetup()
        }
        state.router.capturer.pictureForTesting = picture
        state.areaForTesting = nil
    }

    // MARK: - Selected text

    private func testSelectedText(_ harness: TestHarness, clipboard: NSPasteboard) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        reader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        reader.copyTimeLimit = 0.4

        // The user's clipboard, as it is before: two items, with kinds of data of their own.
        clipboard.clearContents()
        let first = NSPasteboardItem()
        first.setString("What the user had copied", forType: .string)
        first.setData(Data("<b>rich</b>".utf8), forType: .html)
        first.setData(Data([1, 2, 3, 4]), forType: NSPasteboard.PasteboardType("local.wingsuit.self-test"))
        let second = NSPasteboardItem()
        if let picture = AttachmentFixtures.picture(width: 20, height: 10, opaque: true).flatMap({ AttachmentFixtures.data([$0], type: .png) }) {
            second.setData(picture, forType: .png)
        }
        clipboard.writeObjects([first, second])
        let saved = SelectionReader.Contents(of: clipboard)
        var copies = 0
        reader.pasteboardForTesting = clipboard

        // 1. Accessibility gives the selected text: the clipboard is not touched.
        reader.accessibilityForTesting = { .text("The quick brown fox jumps over the lazy dog") }
        reader.sendCopyForTesting = { copies += 1 }
        let changeCount = clipboard.changeCount
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        let selection = state.tray.selection
        check("the selected text is read through Accessibility and becomes a chip",
              selection?.text == "The quick brown fox jumps over the lazy dog" && selection?.source?.appName == "TextEdit"
                  && selection?.label.title == "“The quick brown fox jumps…”" && harness.panel.isVisible,
              otherwise: selection?.label.title ?? "no chip")
        check("then the clipboard is left alone", copies == 0 && clipboard.changeCount == changeCount)
        state.tray.clear()

        // 2. Accessibility gives nothing: it is copied, and the clipboard put back exactly.
        // While the chat has the keyboard, ⌘C would copy from the chat: it lets go first.
        state.showPanel(focus: true)
        let hadKeyboard = await waitUntil(2) { harness.panel.isKey }
        var chatHadKeyboardWhileCopying = false
        reader.accessibilityForTesting = { .nothing }
        reader.sendCopyForTesting = {
            copies += 1
            chatHadKeyboardWhileCopying = harness.panel.isKey
            clipboard.clearContents()
            clipboard.setString("Copied words", forType: .string)
        }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        check("otherwise it is copied", copies == 1 && state.tray.selection?.text == "Copied words",
              otherwise: "\(copies) copies, \(state.tray.selection?.text ?? "nothing")")
        if hadKeyboard {
            _ = await waitUntil(2) { harness.panel.isKey }
            check("the chat lets go of the keyboard while copying, and takes it back afterwards",
                  !chatHadKeyboardWhileCopying && harness.panel.isKey)
        } else {
            skip("the chat lets go of the keyboard while copying", "this part of the self-test leaves the keyboard alone")
        }
        check("and the clipboard is put back exactly as it was, every item and kind",
              SelectionReader.Contents(of: clipboard) == saved && clipboard.pasteboardItems?.count == 2
                  && clipboard.string(forType: .string) == "What the user had copied")
        state.tray.clear()

        // 3. Copying fails half-way: the clipboard is put back all the same.
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            clipboard.setString("Half", forType: .string)
            throw CopyFailed()
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        let shortcut = state.selectionHotKey?.title ?? "the shortcut"
        let selectFirst = "Select some text first, then press \(shortcut)."
        check("when copying fails, the clipboard is put back too", SelectionReader.Contents(of: clipboard) == saved && copies == 2)
        check("and with nothing read, the chat says to select some text first",
              state.tray.isEmpty && state.hint?.text == selectFirst, otherwise: state.hint?.text ?? "no remark")

        // 4. Nothing is selected: copying changes nothing.
        reader.sendCopyForTesting = { copies += 1 }
        let quietCount = clipboard.changeCount
        state.setHint(nil)
        harness.panel.hide()
        state.askAboutSelection()
        _ = await waitUntil(4) { state.hint != nil }
        check("with nothing selected, the chat opens with a hint", copies == 3 && state.tray.isEmpty && harness.panel.isVisible
              && state.hint?.text == selectFirst && clipboard.changeCount == quietCount,
              otherwise: state.hint?.text ?? "no remark")

        // 5. A password field is never read.
        reader.accessibilityForTesting = { .passwordField }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("a password field is neither read nor copied", copies == 3 && state.tray.isEmpty
              && state.hint?.text == "Wingsuit doesn’t read password fields. Select some other text, then press \(shortcut).",
              otherwise: state.hint?.text ?? "no remark")

        // 6. Wingsuit itself in front: nothing to read.
        var asked = false
        reader.accessibilityForTesting = {
            asked = true
            return .text("Wingsuit's own words")
        }
        reader.frontAppForTesting = SelectionSource(appName: "Wingsuit", processID: getpid(), bundleID: nil)
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("text selected in Wingsuit itself is not taken", !asked && state.tray.isEmpty && copies == 3
              && state.hint?.text == selectFirst, otherwise: state.hint?.text ?? "no remark")

        // 7. Without stand-ins, the self-test reads nothing at all: no app, no Accessibility, no clipboard.
        reader.accessibilityForTesting = nil
        reader.frontAppForTesting = nil
        reader.pasteboardForTesting = nil
        reader.sendCopyForTesting = nil
        let outcome = await reader.read()
        check("in the self-test the real selection and clipboard are never read",
              outcome == .nothing(SelectionSource()) && copies == 3, otherwise: "\(outcome)")

        // 8. With 5 attachments there is no room: nothing is read.
        reader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        reader.pasteboardForTesting = clipboard
        reader.sendCopyForTesting = { copies += 1 }
        asked = false
        reader.accessibilityForTesting = {
            asked = true
            return .text("More words")
        }
        for number in 1...AttachmentLimits.maximumCount {
            var filler = Attachment(kind: .selection)
            filler.text = "Filler \(number)"
            _ = state.tray.add(filler)
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("with 5 attached, the selection is not even read, and the chat says why",
              !asked && copies == 3 && state.tray.chips.count == AttachmentLimits.maximumCount
                  && state.hint?.text == AttachmentTray.fullHint, otherwise: state.hint?.text ?? "no remark")
        state.tray.clear()

        // A selection too long is cut.
        reader.accessibilityForTesting = { .text(String(repeating: "long words ", count: 20_000)) }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        check("of a very long selection, the start is attached",
              state.tray.selection?.isComplete == false && (state.tray.selection?.text?.utf8.count ?? .max) <= AttachmentLimits.selectionBytes)
        state.tray.clear()

        // The same selection twice is one chip.
        reader.accessibilityForTesting = { .text("The quick brown fox jumps over the lazy dog") }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        state.askAboutSelection()
        await snooze(0.3)
        check("the same selection twice is attached once", state.tray.chips.count == 1)
        state.tray.clear()
        state.setHint(nil)
    }

    // MARK: - The buttons for selected text

    private func testQuickActions(_ harness: TestHarness) async {
        let state = harness.state
        state.tray.clear()
        state.mode = .act
        state.selectionReader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.selectionReader.accessibilityForTesting = { .text("The quick brown fox") }

        for action in QuickAction.allCases {
            state.askAboutSelection()
            _ = await waitUntil(3) { state.tray.hasSelection }
            let before = harness.received.count
            state.runQuickAction(action)
            _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
            let text = harness.received.last ?? ""
            let blocks = harness.receivedBlocks.last ?? []
            let expected = action.request(sourceApp: "TextEdit", userLanguage: AppState.userLanguage)
            let tag = action.mode == .answer ? "[mode: answer]" : "[mode: do]"
            check("\(action.title) sends at once, \(action.mode == .answer ? "in “Just answer”" : "in “Do it for me”")",
                  blocks.count == 2 && blocks.last?["text"]?.stringValue?.hasPrefix(tag) == true
                      && text.hasSuffix("\n" + expected) && state.tray.isEmpty,
                  otherwise: String(text.suffix(160)))
            check("with the selected text in front of it (\(action.title))",
                  blocks.first?["text"]?.stringValue == "Attached: the text the user selected in “TextEdit”:\n\nThe quick brown fox")
            // Explain and Summarize are a few words already.
            let shown = lastRequestRow(state)
            check("the chat shows a few words for it (\(action.title)), while Claude gets the whole request",
                  shown == action.shownRequest(sourceApp: "TextEdit") && (shown == expected) == [.explain, .summarize].contains(action),
                  otherwise: shown ?? "no row")
        }
        check("the mode chosen in the chat stays as it was", state.mode == .act)
        check("translating goes between English and French for someone who writes English",
              QuickAction.translate.request(sourceApp: nil, userLanguage: "en-CA").contains("into French if it’s in English"))

        // Or the user's own question about it, typed or spoken.
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        let before = harness.received.count
        _ = await turn(harness, "Is this grammatical?", [["say": "Yes"]])
        _ = await waitUntil(5) { harness.received.count > before }
        check("the user can ask their own question about it", harness.receivedBlocks.last?.count == 2
              && harness.received.last?.contains("Is this grammatical?") == true && state.tray.isEmpty)
        state.selectionReader.accessibilityForTesting = nil
        state.selectionReader.frontAppForTesting = nil
    }

    /// What the chat shows of the last request.
    private func lastRequestRow(_ state: AppState) -> String? {
        for item in state.items.reversed() {
            if case .user(let text) = item.kind { return text }
        }
        return nil
    }

    // MARK: - Keeping the user's clipboard

    private func testKeepingTheClipboard(_ harness: TestHarness, clipboard: NSPasteboard) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        reader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        reader.pasteboardForTesting = clipboard
        reader.copyTimeLimit = 0.3
        reader.lateCopyLimit = 2
        // A copy still awaited from before has its end first.
        _ = await waitUntil(5) { !reader.isWatchingForLateCopy }

        func fillClipboard() -> SelectionReader.Contents {
            clipboard.clearContents()
            let item = NSPasteboardItem()
            item.setString("What the user had copied", forType: .string)
            item.setData(Data([9, 8, 7]), forType: NSPasteboard.PasteboardType("local.wingsuit.self-test"))
            clipboard.writeObjects([item])
            return SelectionReader.Contents(of: clipboard)
        }
        func holds() -> String { clipboard.string(forType: .string) ?? "nothing" }
        var saved = fillClipboard()
        let shortcut = state.selectionHotKey?.title ?? "the shortcut"
        let selectFirst = "Select some text first, then press \(shortcut)."
        var copies = 0

        // 1. Accessibility says nothing is selected: no ⌘C at all, so no beep, and no line copied by an editor.
        reader.accessibilityForTesting = { .noSelection }
        reader.sendCopyForTesting = { copies += 1 }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("with nothing selected, as Accessibility says, nothing is copied",
              copies == 0 && state.tray.isEmpty && state.hint?.text == selectFirst && !reader.isWatchingForLateCopy,
              otherwise: "\(copies) copies, \(state.hint?.text ?? "no remark")")

        // 2. Some editors copy the whole line when nothing is selected. Accessibility gave the selection as empty.
        reader.accessibilityForTesting = { .nothing }
        reader.selectionLengthForTesting = 0
        reader.sendCopyForTesting = {
            copies += 1
            clipboard.clearContents()
            clipboard.setString("    let total = price * count\n", forType: .string)
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("the line an editor copies without a selection is not taken for one",
              copies == 1 && state.tray.isEmpty && state.hint?.text == selectFirst && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"), \(state.hint?.text ?? "no remark")")
        reader.selectionLengthForTesting = nil

        // 3. The copy arrives after Wingsuit stopped waiting for it: the clipboard is put back all the same, once it
        // lands, and what was copied, the selection after all, is attached then.
        reader.sendCopyForTesting = {
            copies += 1
            Task { @MainActor in
                await snooze(0.6)
                clipboard.clearContents()
                clipboard.setString("Late words", forType: .string)
            }
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        let watching = reader.isWatchingForLateCopy
        // By now the copy has landed.
        await snooze(0.6)
        _ = await waitUntil(3) { !reader.isWatchingForLateCopy }
        check("a copy that comes too late is put back as soon as it lands, and attached then",
              watching && SelectionReader.Contents(of: clipboard) == saved && state.tray.selection?.text == "Late words"
                  && state.tray.chips.count == 1,
              otherwise: "watching: \(watching); the clipboard holds “\(holds())”; \(state.tray.chips.count) chips")
        state.tray.clear()

        // 4. Unless the user may be copying something themselves meanwhile: then the change may be theirs, and stays.
        reader.userMayBeCopyingForTesting = { true }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        _ = await waitUntil(3) { !reader.isWatchingForLateCopy }
        check("a change that comes while the user may be copying is left as it is", holds() == "Late words" && state.tray.isEmpty,
              otherwise: holds())
        reader.userMayBeCopyingForTesting = nil
        saved = fillClipboard()

        // 5. Pressed again before the first copy lands: what goes back is the clipboard from before both.
        var presses = 0
        reader.sendCopyForTesting = {
            copies += 1
            presses += 1
            if presses == 1 {
                Task { @MainActor in
                    await snooze(0.7)
                    clipboard.clearContents()
                    clipboard.setString("First, and late", forType: .string)
                }
            } else {
                clipboard.clearContents()
                clipboard.setString("Second words", forType: .string)
            }
        }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        _ = await waitUntil(3) { !reader.isWatchingForLateCopy }
        check("pressed again while a copy is on its way, the clipboard ends up as it was before both",
              state.tray.selection?.text == "Second words" && SelectionReader.Contents(of: clipboard) == saved,
              otherwise: "\(state.tray.selection?.text ?? "nothing attached"); the clipboard holds “\(holds())”")
        state.tray.clear()

        // 6. One read at a time: a second press while the first is under way is let go.
        reader.sendCopyForTesting = {
            copies += 1
            await snooze(0.3)
            clipboard.clearContents()
            clipboard.setString("Only once", forType: .string)
        }
        let copiesBefore = copies
        state.askAboutSelection()
        _ = await waitUntil(1) { reader.isReading }
        let wasReading = reader.isReading
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        await snooze(0.4)
        check("a second press while the selection is being read is let go: one copy, one chip, the clipboard intact",
              wasReading && copies == copiesBefore + 1 && state.tray.chips.count == 1 && state.tray.selection?.text == "Only once"
                  && SelectionReader.Contents(of: clipboard) == saved && !reader.isReading,
              otherwise: "\(copies - copiesBefore) copies, \(state.tray.chips.count) chips; the clipboard holds “\(holds())”")
        state.tray.clear()

        // 7. Something private on the clipboard, such as a password: Wingsuit neither reads it nor copies over it.
        reader.sendCopyForTesting = { copies += 1 }
        clipboard.clearContents()
        let secret = NSPasteboardItem()
        secret.setString("A password in the self-test", forType: .string)
        secret.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        clipboard.writeObjects([secret])
        let privateCount = clipboard.changeCount
        let copiesBeforePrivate = copies
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("with something private on the clipboard, nothing is copied over it, and the chat says what to do instead",
              copies == copiesBeforePrivate && clipboard.changeCount == privateCount && state.tray.isEmpty
                  && state.hint?.text == AppState.clipboardHint(.privateContent),
              otherwise: state.hint?.text ?? "no remark")
        saved = fillClipboard()

        // 8. A clipboard slow to hand over what it holds, as some apps are with a large picture: not copied over either.
        reader.keepingDelayForTesting = 0.4
        reader.keepingTimeLimit = 0.3
        let slowCount = clipboard.changeCount
        state.setHint(nil)
        let started = Date()
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("a clipboard that can't be kept quickly is left alone, and the chat says what to do instead",
              copies == copiesBeforePrivate && clipboard.changeCount == slowCount && SelectionReader.Contents(of: clipboard) == saved
                  && state.hint?.text == AppState.clipboardHint(.tooMuch) && Date().timeIntervalSince(started) < 1.5,
              otherwise: state.hint?.text ?? "no remark")
        reader.keepingDelayForTesting = 0
        reader.keepingTimeLimit = 1

        reader.accessibilityForTesting = nil
        reader.sendCopyForTesting = nil
        reader.copyTimeLimit = 1
        reader.lateCopyLimit = 3
        state.setHint(nil)
    }

    // MARK: - Rewrite: typing over the selection

    private func testRewrite(_ harness: TestHarness) async {
        let state = harness.state
        let reader = state.selectionReader
        state.tray.clear()
        state.setHint(nil)
        state.mode = .act
        let textEdit = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        let safari = SelectionSource(appName: "Safari", processID: 5151, bundleID: "com.apple.Safari")
        // The app whose window gets Claude's keys, as the router sees it.
        var front: pid_t? = 4242
        state.router.frontAppProcessID = { front }
        // Keys are recorded, as if Wingsuit could control the Mac.
        var keys = 0
        let formerRecorder = state.router.input.recorder
        state.router.input.recorder = { event in if event.type == .keyDown { keys += 1 } }
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = practicePicture()
        defer {
            state.router.input.recorder = formerRecorder
            state.router.capturer.pictureForTesting = formerPicture
            reader.isOpenForTesting = nil
            reader.bringToFrontForTesting = nil
            reader.activationTimeLimit = 0.6
            reader.accessibilityForTesting = nil
            reader.frontAppForTesting = nil
            state.tray.clear()
            state.setHint(nil)
        }
        func attachSelection() async -> Bool {
            state.tray.clear()
            reader.frontAppForTesting = textEdit
            reader.accessibilityForTesting = { .text("The quick brown fox") }
            state.askAboutSelection()
            return await waitUntil(3) { state.tray.hasSelection }
        }
        /// What Claude does with the next request that has no script of its own. Asked with the chat closed, so
        /// nothing attached goes with it.
        func prepare(_ steps: JSONValue) async {
            harness.panel.hide()
            _ = await turn(harness, "Get ready", [["say": "Ready"], ["then": .array([steps])]])
            state.showPanel(focus: false)
            _ = await waitUntil(2) { harness.panel.isVisible }
        }
        func said(since row: Int) -> [String] {
            state.items.dropFirst(row).compactMap { item in
                if case .assistant(let text) = item.kind { return text } else { return nil }
            }
        }
        let expected = QuickAction.rewrite.request(sourceApp: "TextEdit", userLanguage: AppState.userLanguage)

        // 1. Its app is in front, with the same text selected: Claude's typing goes there.
        await prepare([["tool": "type_text", "args": ["text": "The fast brown fox"], "echo": true]])
        guard await attachSelection() else {
            check("a selection to rewrite is attached", false)
            return
        }
        var before = harness.received.count
        var row = state.items.count
        keys = 0
        state.runQuickAction(.rewrite)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        let request = harness.receivedBlocks.last?.last?["text"]?.stringValue ?? ""
        check("Rewrite sends once its app is in front with the text still selected, in “Do it for me”",
              harness.received.count > before && request.hasPrefix("[mode: do]") && request.hasSuffix("\n" + expected),
              otherwise: String(request.suffix(160)))
        let typed = said(since: row)
        check("Claude’s typing goes to that app", keys > 0 && typed.contains { $0.hasPrefix("RESULT ") }
              && !typed.contains { $0.contains("Not done") }, otherwise: "\(keys) keys; \(typed)")
        check("the chat shows “Rewrite the selected text in TextEdit.”, not all Claude is told",
              lastRequestRow(state) == "Rewrite the selected text in TextEdit.", otherwise: lastRequestRow(state) ?? "no row")
        check("after it, keys may go anywhere again", state.router.keysOnlyFor == nil)

        // 2. Another app comes to the front while Claude works: no key reaches it, and Claude is told why.
        await prepare([["sleep": 0.2], ["tool": "type_text", "args": ["text": "The fast brown fox"], "echo": true],
                       ["tool": "press_key", "args": ["keys": "return"], "echo": true]])
        guard await attachSelection() else { return }
        front = 5151
        keys = 0
        before = harness.received.count
        row = state.items.count
        state.runQuickAction(.rewrite)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        let refused = said(since: row).filter { $0.hasPrefix("RESULT ") }
        check("if its app is no longer in front when Claude types, no key is pressed anywhere, and Claude is told why",
              keys == 0 && refused.count == 2 && refused.allSatisfy {
                  $0.hasPrefix("RESULT Not done: “TextEdit”, where the text to rewrite is selected, is no longer in front")
              }, otherwise: "\(keys) keys; \(refused)")
        // The user's own request afterwards types wherever the user is.
        keys = 0
        row = state.items.count
        _ = await turn(harness, "Type hello", [["tool": "type_text", "args": ["text": "Hello"], "echo": true]])
        let ownTyping = said(since: row)
        check("a request of the user’s own afterwards types in whatever app is in front",
              keys > 0 && ownTyping.contains { $0.hasPrefix("RESULT ") } && !ownTyping.contains { $0.contains("Not done") },
              otherwise: "\(keys) keys; \(ownTyping)")
        front = 4242

        // 3. Its app can't be brought to the front: nothing is sent, and the chat says what to do.
        guard await attachSelection() else { return }
        reader.frontAppForTesting = safari
        reader.activationTimeLimit = 0.3
        var broughtToFront: [pid_t] = []
        reader.bringToFrontForTesting = { broughtToFront.append($0) }
        before = harness.received.count
        state.setHint(nil)
        state.runQuickAction(.rewrite)
        _ = await waitUntil(3) { state.hint != nil }
        check("if its app can't be brought to the front, nothing is sent, and the chat says what to do",
              broughtToFront == [4242] && harness.received.count == before && state.phase == .idle && state.tray.hasSelection
                  && state.hint?.text == "Wingsuit couldn’t bring TextEdit to the front. Switch to it, select the text again, then press Rewrite.",
              otherwise: state.hint?.text ?? "no remark")

        // 4. It comes to the front when asked: then Rewrite goes ahead.
        reader.bringToFrontForTesting = { processID in
            broughtToFront.append(processID)
            if processID == 4242 { reader.frontAppForTesting = textEdit }
        }
        before = harness.received.count
        state.setHint(nil)
        state.runQuickAction(.rewrite)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        check("once its app comes to the front, Rewrite goes ahead", broughtToFront == [4242, 4242] && harness.received.count > before,
              otherwise: "\(broughtToFront), \(state.hint?.text ?? "no remark")")

        // 5. Other text is selected there now, or none: nothing is sent.
        let selectAgain = "The text you attached isn’t selected in TextEdit any more. Select it again, then press Rewrite."
        for (what, reading) in [("other text", AccessibilityReading.text("A different paragraph")), ("nothing", .noSelection)] {
            guard await attachSelection() else { return }
            reader.accessibilityForTesting = { reading }
            before = harness.received.count
            state.setHint(nil)
            state.runQuickAction(.rewrite)
            _ = await waitUntil(3) { state.hint != nil }
            check("if \(what) is selected there now, nothing is sent, and the chat says to select it again",
                  harness.received.count == before && state.tray.hasSelection && state.hint?.text == selectAgain,
                  otherwise: state.hint?.text ?? "no remark")
        }

        // 6. Its app has quit.
        guard await attachSelection() else { return }
        reader.isOpenForTesting = { _ in false }
        before = harness.received.count
        state.setHint(nil)
        state.runQuickAction(.rewrite)
        _ = await waitUntil(3) { state.hint != nil }
        check("if its app has quit, nothing is sent, and the chat says why", harness.received.count == before
              && state.hint?.text == "TextEdit isn’t open any more, so there is nothing to type over.", otherwise: state.hint?.text ?? "no remark")
        reader.isOpenForTesting = nil

        // 7. Accessibility can't tell what is selected, as in many web pages: it goes ahead, and Claude looks first.
        reader.accessibilityForTesting = { .nothing }
        before = harness.received.count
        state.setHint(nil)
        state.runQuickAction(.rewrite)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        check("where Accessibility can't tell what is selected, Rewrite goes ahead, and Claude is asked to look first",
              harness.received.count > before && expected.contains("First take a screenshot to check that the text is still selected"))
    }

    // MARK: - Whose words a request is

    private func testWhoseWords(_ harness: TestHarness) async {
        let state = harness.state
        state.tray.clear()
        state.setHint(nil)
        let failing: JSONValue = [["error": "Something nobody has seen before"]]

        // Typed words that start like a button's request are the user's: put back when nothing comes of them.
        var before = harness.received.count
        state.draft = TestHarness.request("Rewrite the selected text so it sounds friendlier", failing)
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        check("the user's words are put back when nothing comes of them, also when they start like a button's request",
              state.draft.hasPrefix("Rewrite the selected text so it sounds friendlier"), otherwise: "the text field holds “\(state.draft.prefix(40))”")
        state.draft = ""

        // Even “What is this?”, which is word for word what Wingsuit sends for a part of the screen on its own.
        _ = await turn(harness, "Get ready", [["say": "Ready"], ["then": .array([failing])]])
        before = harness.received.count
        state.draft = "What is this?"
        state.submitDraft()
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        check("so is “What is this?”, typed word for word", state.draft == "What is this?", otherwise: "the text field holds “\(state.draft)”")
        state.draft = ""

        // A button's request that comes to nothing leaves the text field empty, and gives the selection back.
        _ = await turn(harness, "Get ready", [["say": "Ready"], ["then": .array([failing])]])
        state.selectionReader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.selectionReader.accessibilityForTesting = { .text("The quick brown fox") }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        before = harness.received.count
        state.runQuickAction(.explain)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        check("a button's request that comes to nothing leaves the text field empty, and the selection attached",
              harness.received.count > before && state.draft.isEmpty && state.tray.hasSelection,
              otherwise: "the text field holds “\(state.draft.prefix(40))”, \(state.tray.chips.count) chips")
        state.selectionReader.accessibilityForTesting = nil
        state.selectionReader.frontAppForTesting = nil
        state.tray.clear()
    }

    // MARK: - Files that can't be opened, and large pictures

    private func testFileAndPictureLimits(_ harness: TestHarness, _ files: AttachmentFixtures, drop: NSPasteboard) async {
        let state = harness.state
        state.tray.clear()
        state.setHint(nil)
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }

        // A named pipe would keep whatever opens it waiting for ever: it is attached by its name, unopened.
        let pipe = files.folder.appendingPathComponent("pipe")
        if mkfifo(pipe.path, 0o600) == 0 {
            put([pipe], on: drop)
            _ = state.attachDropped(from: drop)
            let finished = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
            let attached = state.tray.attachments.first
            check("a named pipe is attached by its name, without being opened",
                  finished && attached?.kind == .otherFile && attached?.name == "pipe" && attached?.text == nil,
                  otherwise: finished ? attached?.kind.rawValue ?? "nothing" : "still loading")
            try? FileManager.default.removeItem(at: pipe)
        } else {
            skip("a named pipe is attached by its name, without being opened", "no pipe could be made")
        }
        state.tray.clear()

        // Files an app promised that never came: their chips go, and the chat says so.
        let promised = [state.tray.startLoading(title: "From Mail.pdf", path: nil), state.tray.startLoading(title: "Photo.heic", path: nil)]
            .compactMap { $0 }
        state.giveUpOnPromisedFiles(promised)
        check("files an app promised but never wrote out leave no chips spinning, and the chat says what happened",
              promised.count == 2 && state.tray.chips.isEmpty
                  && state.hint?.text == "Wingsuit didn’t get 2 of the files from the app they came from. Try saving them as files first, then drop the files.",
              otherwise: state.hint?.text ?? "no remark")
        state.giveUpOnPromisedFiles([])
        check("and one that came in time is not mentioned", AppState.promisedFilesHint(missing: 1)
              == "Wingsuit didn’t get the file from the app it came from. Try saving it as a file first, then drop the file.")
        state.setHint(nil)

        // A large picture with see-through parts is kept small: as a JPEG, on a background it stands out from.
        guard let noisy = Self.noisyPicture(width: 1500, height: 1000) else {
            check("a large see-through picture can be drawn", false)
            return
        }
        let encoded = AttachmentLoader.encode(noisy)
        check("a large see-through picture is saved again within \(PictureBudget.largestPicture / 1_000_000) MB, as a JPEG",
              encoded?.mediaType == "image/jpeg" && (encoded?.data.count ?? .max) <= PictureBudget.largestPicture,
              otherwise: "\(encoded?.mediaType ?? "nothing"), \(encoded?.data.count ?? -1) bytes")
        let background = encoded.flatMap { Self.brightness(of: $0.data, inLeftPart: 0.25) }
        check("light content on a see-through picture is set on dark grey, where it can still be seen",
              (background ?? 255) < 90, otherwise: "brightness \(background ?? -1)")
        let small = AttachmentFixtures.picture(width: 120, height: 80, opaque: false).flatMap { AttachmentLoader.encode($0) }
        check("a small see-through picture stays a PNG", small?.mediaType == "image/png")

        // What a large picture weighs counts towards what one conversation can hold.
        guard let encoded else { return }
        var big = Attachment(kind: .picture, name: "noise.png")
        big.picture = encoded
        _ = state.tray.add(big)
        let worth = PictureBudget.screenshotsWorth(bytes: encoded.data.count, screenshotBytes: Screenshot.comfortableSize)
        let imagesBefore = state.router.imagesReturned
        let beforeSending = harness.received.count
        _ = await turn(harness, "What is it?", [["say": "Noise"]])
        _ = await waitUntil(5) { harness.received.count > beforeSending }
        check("a large picture counts as the screenshots it is worth",
              worth > 1 && state.router.imagesReturned - imagesBefore == worth && state.tray.isEmpty,
              otherwise: "counted \(state.router.imagesReturned - imagesBefore), worth \(worth)")
        state.tray.clear()
    }

    /// Light noise on the right, nothing on the left: no way to save it small as a PNG.
    private static func noisyPicture(width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        let bytes = pixels.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
        var seed: UInt32 = 12345
        for row in 0..<height {
            let start = bytes + row * context.bytesPerRow
            for column in 0..<width {
                let pixel = start + column * 4
                guard column >= width / 3 else {
                    pixel[0] = 0; pixel[1] = 0; pixel[2] = 0; pixel[3] = 0
                    continue
                }
                for channel in 0..<3 {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    pixel[channel] = 180 + UInt8(truncatingIfNeeded: seed >> 24) % 76
                }
                pixel[3] = 255
            }
        }
        return context.makeImage()
    }

    /// How bright a picture is, 0 to 255, on average over the left part of it.
    private static func brightness(of data: Data, inLeftPart part: Double) -> Double? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data else { return nil }
        let bytes = pixels.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * image.height)
        var total = 0.0
        var count = 0.0
        for row in stride(from: 0, to: image.height, by: 7) {
            for column in stride(from: 0, to: max(Int(Double(image.width) * part), 1), by: 7) {
                let pixel = bytes + row * context.bytesPerRow + column * 4
                total += (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / 3
                count += 1
            }
        }
        return count > 0 ? total / count : nil
    }

    // MARK: - The second shortcut

    private func testSecondShortcut(_ harness: TestHarness) {
        let state = harness.state
        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let main = HotKeyChoice(keyCode: UInt32(NamedKey.f9.keyCode), modifiers: all)
        let second = HotKeyChoice(keyCode: UInt32(NamedKey.f10.keyCode), modifiers: all)
        let center = HotKeyCenter()
        let other = HotKeyCenter()
        defer {
            center.invalidate()
            other.invalidate()
        }
        var events: [String] = []
        center.onPressed = { events.append("down") }
        center.onReleased = { events.append("up") }
        center.onSelectionPressed = { events.append("selection") }
        let registered = center.register(main) && center.register(second, for: .selection)
        check("the shortcut for selected text is registered alongside the main one",
              registered && center.registered == main && center.registeredChoices[.selection] == second)
        let numbers = center.numbers
        check("each has a number of its own, which no other part of the app uses",
              Set(numbers.values).count == 2 && Set(numbers.values).isDisjoint(with: Set(other.numbers.values)))
        if let selection = numbers[.selection], let mainNumber = numbers[.main] {
            center.dispatch(number: selection, pressed: true)
            center.dispatch(number: selection, pressed: false)
            center.dispatch(number: mainNumber, pressed: true)
            center.dispatch(number: mainNumber, pressed: false)
        }
        check("pressing each reaches what it is for, and only that", events == ["selection", "down", "up"], otherwise: "\(events)")
        check("a press meant for another part of the app is passed on", other.numbers[.main].map { !center.dispatch(number: $0, pressed: true) } == true
              && events.count == 3)
        check("the same keys can't be both", !center.register(main, for: .selection) && center.registered == main
              && center.registeredChoices[.selection] == nil)
        center.unregister(.selection)
        check("switching it off leaves the main one", center.registered == main)

        // The defaults: a free combination, never the main shortcut.
        let controlShiftX = HotKeyChoice.selectionChoices[0]
        check("the shortcut for selected text is ⌃⇧X unless that is taken", controlShiftX.keyCode == 7
              && controlShiftX.modifiers == [.control, .shift]
              && HotKeyChoice.standardForSelection(besides: HotKeyChoice.all[0], systemShortcuts: []) == controlShiftX)
        check("if the main shortcut is ⌃⇧X, it is another",
              HotKeyChoice.standardForSelection(besides: controlShiftX, systemShortcuts: []) == HotKeyChoice.selectionChoices[1])
        let taken = [SystemShortcut(keyCode: 7, modifiers: [.control, .shift])]
        check("and so it is if macOS uses ⌃⇧X",
              HotKeyChoice.standardForSelection(besides: HotKeyChoice.all[0], systemShortcuts: taken) == HotKeyChoice.selectionChoices[1])
        check("every offered one can be used", HotKeyChoice.selectionChoices.allSatisfy { $0.problem(systemShortcuts: []) == nil })
        check("the app starts with one, different from the main shortcut",
              state.selectionHotKey != nil && state.selectionHotKey != state.hotKey)
        check("one saved that is now the main shortcut gives way",
              AppState.savedSelectionHotKey(state.hotKey.id, besides: state.hotKey, systemShortcuts: []) != state.hotKey
                  && AppState.savedSelectionHotKey("off", besides: state.hotKey) == nil
                  && AppState.savedSelectionHotKey(nil, besides: state.hotKey, systemShortcuts: []) != nil)
    }

    // MARK: - Settings and the menu

    private func testAttachmentControls(_ harness: TestHarness) {
        let state = harness.state
        let original = state.selectionHotKey
        let mainRecorder = ShortcutRecorder(app: state, systemShortcuts: { [] })
        let recorder = ShortcutRecorder(app: state, target: .selection, systemShortcuts: { [] })
        func press(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, to recorder: ShortcutRecorder) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                               isARepeat: false, keyCode: UInt16(keyCode)) else { return }
            recorder.handle(event)
        }

        recorder.start()
        check("recording the shortcut for selected text sets both shortcuts aside meanwhile",
              recorder.isRecording && state.hotKeyIsSetAside)
        press(Int(state.hotKey.keyCode), state.hotKey.modifiers, to: recorder)
        check("the main shortcut can't also ask about selected text",
              recorder.problem?.hasSuffix("is already Wingsuit’s shortcut. Pick another.") == true && recorder.isRecording,
              otherwise: recorder.problem ?? "taken")
        let letterY = 16
        press(letterY, [.control, .option], to: recorder)
        let recorded = HotKeyChoice(keyCode: UInt32(letterY), modifiers: [.control, .option])
        check("a good one is taken at once, and kept",
              !recorder.isRecording && !state.hotKeyIsSetAside && state.selectionHotKey == recorded
                  && harness.defaults.string(forKey: "selectionHotKey") == recorded.id
                  && AppState(defaults: harness.defaults).selectionHotKey == recorded,
              otherwise: state.selectionHotKey?.title ?? "off")

        mainRecorder.start()
        press(letterY, [.control, .option], to: mainRecorder)
        check("the main shortcut can't take the keys of the one for selected text",
              mainRecorder.problem?.hasSuffix("already asks about selected text. Pick another.") == true,
              otherwise: mainRecorder.problem ?? "taken")
        recorder.start()
        check("only one shortcut is recorded at a time", recorder.isRecording && !mainRecorder.isRecording)
        recorder.cancel()
        check("cancelling switches both back on", !state.hotKeyIsSetAside && state.selectionHotKey == recorded)

        state.setSelectionHotKeyOn(false)
        check("it can be switched off, and stays off", state.selectionHotKey == nil
              && harness.defaults.string(forKey: "selectionHotKey") == "off" && AppState(defaults: harness.defaults).selectionHotKey == nil
              && SelectionShortcutField.footnote(nil).isEmpty)
        state.setSelectionHotKeyOn(true)
        check("and on again, with the standard keys", state.selectionHotKey == HotKeyChoice.standardForSelection(besides: state.hotKey)
              && SelectionShortcutField.footnote(state.selectionHotKey).contains("press \(state.selectionHotKey?.title ?? "?") to ask Claude"))
        recorder.start()
        press(letterY, [.control, .option], to: recorder)
        recorder.reset()
        check("Reset goes back to the standard keys", state.selectionHotKey == recorder.standard && !state.hotKeyIsSetAside)
        // As it was before.
        if let original {
            _ = state.useRecordedSelectionHotKey(original, systemShortcuts: [])
        } else {
            state.setSelectionHotKeyOn(false)
        }

        // On the tab where the shortcuts are.
        let tabBefore = state.settingsTabs.current
        state.settingsTabs.show(.voice)
        defer { state.settingsTabs.show(tabBefore) }
        let settings = NSHostingView(rootView: SettingsView(app: state, recorder: mainRecorder, actions: SettingsActions(),
                                                            selectionRecorder: recorder))
        settings.frame = NSRect(origin: .zero, size: SettingsWindowController.size)
        settings.layoutSubtreeIfNeeded()
        check("Settings shows the shortcut for selected text", settings.fittingSize.width > 0)

        let menus = MenuController(app: state)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menus.fillMainMenu(menu)
        let item = menu.items.first { $0.title == "Ask About an Area…" }
        check("the menu offers “Ask About an Area…”", item?.isEnabled == true, otherwise: menu.items.map(\.title).joined(separator: " | "))
    }

    // MARK: - Privacy

    private func testLogsLeaveContentOut(_ harness: TestHarness) {
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let private_ = ["Remember the milk", "The quick brown fox", "Copied words", "What the user had copied", "notes.txt",
                        "photo.png", "report.pdf", "Page 1 says hello", "sunset.png", "A password in the self-test", "Late words",
                        "Second words", "let total = price", "The fast brown fox", "A different paragraph", "noise.png",
                        "sounds friendlier"]
        let found = private_.filter { log.contains($0) }
        check("the log holds nothing of what was attached: no names, no words", !log.isEmpty && found.isEmpty,
              otherwise: found.isEmpty ? "no log" : found.joined(separator: ", "))
    }
}
