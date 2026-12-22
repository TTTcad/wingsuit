import AppKit

// Attachments: files and pictures dropped on the chat or pasted into it, a part of the
// screen the user marks, and text selected in another app.

/// A picture handed to a task that encodes it. Pictures are never changed once made.
private struct SharedPicture: @unchecked Sendable {
    let image: CGImage
}

/// Hands out the chips made for a promise's files, one per file, in the order they arrive.
@MainActor
private final class PromisedChips {
    private var ids: [UUID]

    init(_ ids: [UUID]) {
        self.ids = ids
    }

    func next() -> UUID? {
        ids.isEmpty ? nil : ids.removeFirst()
    }

    /// The chips of files that never came.
    func rest() -> [UUID] {
        defer { ids = [] }
        return ids
    }
}

extension AppState: AttachmentReceiving {
    /// Where ⌘V reads from. The self-test never reads the user's clipboard.
    var pasteboardForPasting: NSPasteboard? {
        SafeMode.isOn ? pasteboardForTesting : NSPasteboard.general
    }

    /// Attachments can be added for the next request, or, while Claude works, for what the user adds
    /// to that. While the checklist shows, there is nowhere to show them.
    var canAttach: Bool { phase != .stopping && !showsChecklist }

    func acceptsDrop(from pasteboard: NSPasteboard) -> Bool? {
        guard AttachableContent.hasAny(on: pasteboard) else { return nil }
        return canAttach && !tray.isFull
    }

    func attachDropped(from pasteboard: NSPasteboard) -> Bool {
        guard canAttach, !tray.isFull else { return false }
        let content = AttachableContent.read(from: pasteboard, forPasting: false)
        guard !content.isEmpty else { return false }
        attach(content)
        // Ready for the question.
        showPanel(focus: true)
        typeWhileWorking()
        return true
    }

    func attachPasted(from pasteboard: NSPasteboard) -> Bool {
        let content = AttachableContent.read(from: pasteboard, forPasting: true)
        guard !content.isEmpty else { return false }
        if canAttach { attach(content) }
        return true
    }

    func dropHighlight(_ on: Bool, refused: Bool) {
        tray.setDropTargeted(on, refused: refused)
    }

    /// What the drop highlight says when what is dragged over the chat can't be attached.
    var dropRefusal: String {
        if phase == .stopping { return "Claude is just stopping. Drop it again in a moment." }
        if showsChecklist { return "Finish setting up Wingsuit first." }
        return AttachmentTray.fullHint
    }

    // MARK: Files and pictures

    /// Starts reading files and pictures into chips. They are read in the background.
    func attach(_ content: AttachableContent) {
        var isFull = false
        for url in content.files {
            let path = url.standardizedFileURL.path
            guard !tray.containsFile(atPath: path) else { continue }
            guard let id = tray.startLoading(title: url.lastPathComponent, path: path) else {
                isFull = true
                break
            }
            load(id) { AttachmentLoader.load(fileAt: url) }
        }
        // Only as many pictures are read as there is room for.
        for picture in content.pictures where !isFull {
            guard let id = tray.startLoading(title: picture.name.isEmpty ? "Picture" : picture.name, path: nil) else {
                isFull = true
                break
            }
            loadPicture(picture, into: id)
        }
        if !content.promises.isEmpty, !isFull {
            isFull = receive(content.promises)
        }
        if isFull { setHint(Hint(text: AttachmentTray.fullHint)) }
        Log.write("Adding \(content.count) attachment(s)")
    }

    private func load(_ id: UUID, _ work: @escaping @Sendable () -> LoadedAttachment?) {
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { work() }.value
            self.finishLoading(id, loaded)
        }
    }

    /// How long the app a pasted or dropped picture came from gets to hand it over.
    static let pictureTimeLimit = 60.0

    /// Reads a pasted or dropped picture into its chip, away from the main thread: the app it came
    /// from may take a while to hand it over. One past the size of the largest picture file attached is not.
    private func loadPicture(_ picture: AttachableContent.Picture, into id: UUID) {
        let name = picture.pasteboard.name.rawValue
        let item = picture.item
        let type = picture.type.rawValue
        let pictureName = picture.name
        Task {
            let data = await Task.detached(priority: .userInitiated) {
                AttachableContent.data(onPasteboardNamed: name, item: item, type: type)
            }.value
            // Copied over, or dragged again, meanwhile: what was read may be something else.
            guard picture.pasteboard.changeCount == picture.changeCount, let data else {
                self.finishLoading(id, nil)
                return
            }
            guard AttachmentLimits.attachesPicture(bytes: data.count) else {
                guard self.tray.chips.contains(where: { $0.id == id }) else { return }
                self.tray.finishLoading(id, with: nil, thumbnail: nil)
                self.setHint(Hint(text: Self.pictureTooLargeHint), seconds: 8)
                Log.write("A pasted or dropped picture was too large to attach")
                return
            }
            let loaded = await Task.detached(priority: .userInitiated) { AttachmentLoader.picture(from: data, name: pictureName) }.value
            self.finishLoading(id, loaded)
        }
        // An app that never hands it over must not leave the chip spinning.
        Task {
            await snooze(Self.pictureTimeLimit)
            guard self.tray.chips.first(where: { $0.id == id })?.isLoading == true else { return }
            self.tray.finishLoading(id, with: nil, thumbnail: nil)
            self.setHint(Hint(text: Self.pictureNeverCameHint), seconds: 8)
            Log.write("A pasted or dropped picture never came")
        }
    }

    static let pictureTooLargeHint = "That picture is too large for Wingsuit to attach."
    static let pictureNeverCameHint = "Wingsuit didn’t get the picture from the app it came from. Try saving it as a file first, then add the file."

    /// A file has been read, or could not be.
    private func finishLoading(_ id: UUID, _ loaded: LoadedAttachment?, fromPromise: Bool = false) {
        guard tray.chips.contains(where: { $0.id == id }) else { return }
        guard var attachment = loaded?.attachment else {
            tray.finishLoading(id, with: nil, thumbnail: nil)
            setHint(Hint(text: "Wingsuit couldn’t read that. Try another file or picture."))
            Log.write("An attachment could not be read")
            return
        }
        // A file an app wrote out only for the drop is gone again: Claude can't be pointed at it.
        if fromPromise { attachment.path = nil }
        let thumbnail = loaded?.thumbnail.flatMap { NSImage(data: $0) } ?? AttachmentTray.thumbnail(for: attachment)
        tray.finishLoading(id, with: attachment, thumbnail: thumbnail)
        // Such as a file in iCloud Drive that is not on this Mac: what the user can do about it.
        if let hint = loaded?.hint { setHint(Hint(text: hint), seconds: 8) }
        Log.write("Attachment ready: \(attachment.kind.rawValue)")
    }

    /// Where files that apps write out only once they are dropped go, such as pictures from a web browser.
    var droppedFilesFolder: URL {
        (AppPaths.testRoot ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Wingsuit Dropped Files", isDirectory: true)
    }

    /// Files dropped earlier are read already; they are not kept.
    func clearDroppedFiles() {
        try? FileManager.default.removeItem(at: droppedFilesFolder)
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.name = "Wingsuit dropped files"
        return queue
    }()

    /// Asks the apps that promised files to write them out, and reads them. Returns true if
    /// there was no room for all of them.
    private func receive(_ promises: [NSFilePromiseReceiver]) -> Bool {
        let folder = droppedFilesFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            setHint(Hint(text: "Wingsuit couldn’t take that. Try saving it as a file first, then drop the file."))
            return false
        }
        var isFull = false
        for promise in promises where !isFull {
            let names = promise.fileNames.isEmpty ? ["File"] : promise.fileNames
            var ids: [UUID] = []
            for name in names {
                guard let id = tray.startLoading(title: name, path: nil) else {
                    isFull = true
                    break
                }
                ids.append(id)
            }
            guard !ids.isEmpty else { break }
            let chips = PromisedChips(ids)
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.promiseQueue) { [weak self] url, error in
                let loaded = error == nil ? AttachmentLoader.load(fileAt: url) : nil
                // Read now, so not needed any more.
                if error == nil { try? FileManager.default.removeItem(at: url) }
                Task { @MainActor in
                    guard let self, let id = chips.next() else { return }
                    self.finishLoading(id, loaded, fromPromise: true)
                }
            }
            // An app that never writes its files out must not leave chips spinning.
            Task {
                await snooze(60)
                self.giveUpOnPromisedFiles(chips.rest())
            }
        }
        return isFull
    }

    /// The chips of promised files that never came go, and the chat says what became of them.
    func giveUpOnPromisedFiles(_ ids: [UUID]) {
        let missing = ids.filter { id in tray.chips.first(where: { $0.id == id })?.isLoading == true }
        for id in missing { tray.finishLoading(id, with: nil, thumbnail: nil) }
        guard !missing.isEmpty else { return }
        Log.write("\(missing.count) promised file(s) never came")
        setHint(Hint(text: Self.promisedFilesHint(missing: missing.count)), seconds: 8)
    }

    /// What the chat says when files promised by an app never came.
    static func promisedFilesHint(missing: Int) -> String {
        missing == 1
            ? "Wingsuit didn’t get the file from the app it came from. Try saving it as a file first, then drop the file."
            : "Wingsuit didn’t get \(missing) of the files from the app they came from. Try saving them as files first, then drop the files."
    }

    // MARK: A part of the screen

    /// Lets the user drag a box around part of the screen, and attaches a picture of it.
    /// The chat then opens, ready for the question.
    func askAboutArea() {
        guard !areaPicker.isShowing, !teachingIsInTheWay() else { return }
        // While Claude works, the chat shows what it is doing, and says why there is no picker.
        guard phase == .idle else {
            showPanel(focus: false)
            noteInChatOnce(Self.busyAreaNote)
            Log.write("No part of the screen was picked: Claude is busy")
            return
        }
        setup.refreshPermissions()
        guard setup.isReady else {
            // The checklist says what is missing, such as Screen Recording.
            showPanel(focus: false)
            return
        }
        guard !tray.isFull else {
            showPanel(focus: true)
            setHint(Hint(text: AttachmentTray.fullHint))
            return
        }
        cancelVoice()
        attachmentSerial += 1
        let serial = attachmentSerial
        // The chat would cover part of the screen.
        let chatWasOpen = panel?.isVisible == true
        if chatWasOpen { panel?.hide() }
        let screen = Self.screenUnderPointer()
        Log.write("Picking a part of the screen")
        Task {
            let pick: AreaPicker.Pick?
            if let areaForTesting {
                let displayID = screen?.displayID ?? CGMainDisplayID()
                pick = await areaForTesting(displayID).map { AreaPicker.Pick(rect: $0, displayID: displayID) }
            } else if let screen {
                pick = await self.areaPicker.pick(on: screen, accent: self.accent)
            } else {
                pick = nil
            }
            guard serial == self.attachmentSerial else { return }
            guard let pick, self.phase == .idle else {
                Log.write("No part of the screen was picked")
                if chatWasOpen { self.showPanel(focus: true) }
                return
            }
            await self.attachArea(pick, serial: serial)
        }
    }

    private static func screenUnderPointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    static let areaFailedHint = "Wingsuit couldn’t take a picture of that area. Try again."

    private func attachArea(_ pick: AreaPicker.Pick, serial: Int) async {
        let capturer = router.capturer
        let image: CGImage
        let hiddenApps: [String]
        do {
            let taken = try await capturer.captureArea(pick.rect, of: pick.displayID)
            image = taken.image
            hiddenApps = taken.hiddenApps
        } catch {
            guard serial == attachmentSerial else { return }
            Log.write("The part of the screen could not be captured: \(error)")
            setup.refreshPermissions()
            showPanel(focus: setup.isReady)
            if setup.isReady {
                setHint(Hint(text: Self.areaFailedHint))
            }
            return
        }
        let shared = SharedPicture(image: image)
        let encoded = await Task.detached(priority: .userInitiated) {
            (AttachmentLoader.encode(shared.image, jpegQuality: 0.9), AttachmentLoader.thumbnail(of: shared.image))
        }.value
        guard serial == attachmentSerial, phase == .idle else { return }
        guard let picture = encoded.0 else {
            showPanel(focus: true)
            setHint(Hint(text: Self.areaFailedHint))
            return
        }
        let displays = Displays.all()
        let number = (displays.firstIndex(of: pick.displayID) ?? 0) + 1
        var attachment = Attachment(kind: .area)
        attachment.picture = picture
        attachment.area = ScreenArea(rect: pick.rect, displayID: pick.displayID, displayNumber: number,
                                     displayCount: displays.count, mapping: capturer.screenshotMapping(of: pick.displayID))
        // Claude is told, as with a screenshot, that windows the user marked may be missing from it.
        attachment.remark = OffLimits.caption(hiddenApps: hiddenApps)
        let thumbnail = encoded.1.flatMap { NSImage(data: $0) }
        if !tray.add(attachment, thumbnail: thumbnail) { setHint(Hint(text: AttachmentTray.fullHint)) }
        Log.write("Attached a part of the screen")
        showPanel(focus: true)
    }

    // MARK: Selected text

    /// The shortcut for selected text: reads what is selected in the app in front, attaches it,
    /// and opens the chat with what Claude can do with it.
    func askAboutSelection() {
        guard !areaPicker.isShowing, !teachingIsInTheWay() else { return }
        let shortcut = selectionHotKey?.title ?? "the shortcut"
        guard phase == .idle else {
            // Nothing is read meanwhile: a copy could get in the way of what Claude is doing.
            // The chat shows what Claude is doing, and says why.
            showPanel(focus: false)
            noteInChatOnce(Self.busySelectionNote(shortcut: shortcut))
            Log.write("The selected text was not read: Claude is busy")
            return
        }
        setup.refreshPermissions()
        guard setup.isReady else {
            // The checklist says what is missing, such as Accessibility.
            showPanel(focus: false)
            return
        }
        // No room for it: the selection is not even read.
        guard !tray.isFull else {
            showPanel(focus: true)
            setHint(Hint(text: AttachmentTray.fullHint))
            return
        }
        // One read at a time: a second ⌘C while the first is under way would take the first one's
        // text for the user's clipboard. The press is let go; the read under way attaches the text.
        guard !selectionReader.isReading else {
            Log.write("The selected text is being read already")
            return
        }
        cancelVoice()
        attachmentSerial += 1
        let serial = attachmentSerial
        Task {
            let outcome = await self.selectionReader.read(whenLate: { late in
                // An app slow to copy: what it copied once it did, unless the user has moved on meanwhile,
                // by sending something, asking about something else, or closing the chat.
                // (Held only until that copy lands, a few seconds at most.)
                guard serial == self.attachmentSerial, self.phase == .idle, self.panel?.isVisible == true else { return }
                self.selectionWasRead(late, shortcut: shortcut, cameLate: true)
            })
            guard serial == self.attachmentSerial, self.phase == .idle else { return }
            self.selectionWasRead(outcome, shortcut: shortcut, cameLate: false)
        }
    }

    /// Attaches what was read, or says why nothing was. `cameLate`: read only once a copy that
    /// had not arrived in time did, after the chat said to select some text.
    private func selectionWasRead(_ outcome: SelectionReader.Outcome, shortcut: String, cameLate: Bool) {
        if cameLate {
            // The chat said there was nothing selected; there was, after all.
            if case .nothing = outcome { return }
            if hint?.text == Self.selectFirstHint(shortcut: shortcut) { setHint(nil) }
        }
        // The chat opens, ready for the question. What came late finds it open already, and the
        // keyboard stays where the user has it now.
        func openChat() {
            if !cameLate { showPanel(focus: true) }
        }
        switch outcome {
        case .text(let text, let source):
            var attachment = Attachment(kind: .selection)
            let clipped = TextClipping.prefix(text, maxBytes: AttachmentLimits.selectionBytes)
            attachment.text = clipped.text
            attachment.isComplete = clipped.isComplete
            attachment.source = source
            Log.write("Read the selected text (\(text.count) characters)\(cameLate ? ", once the app had copied it" : "")")
            // The same text read again takes the place of the older chip: where it was selected
            // last is where Rewrite types.
            if !tray.addSelection(attachment) {
                openChat()
                setHint(Hint(text: AttachmentTray.fullHint))
                return
            }
            openChat()
        case .files(let urls, _):
            // Files selected in the Finder: the files themselves, as if they had been dropped.
            Log.write("Selected files are attached (\(urls.count))")
            attach(AttachableContent(files: urls))
            openChat()
        case .nothing:
            Log.write("Nothing was selected")
            openChat()
            setHint(Hint(text: Self.selectFirstHint(shortcut: shortcut)), seconds: 8)
        case .passwordField:
            Log.write("The selection is in a password field; it was not read")
            openChat()
            setHint(Hint(text: "Wingsuit doesn’t read password fields. Select some other text, then press \(shortcut)."),
                    seconds: 8)
        case .privateCopy:
            Log.write("What the app copied is marked private; it was not read")
            openChat()
            setHint(Hint(text: Self.privateCopyHint), seconds: 8)
        case .clipboardInTheWay(let problem, _):
            openChat()
            setHint(Hint(text: Self.clipboardHint(problem)), seconds: 10)
        case .offLimits(let app):
            Log.write("The selection is in an off-limits app; it was not read")
            openChat()
            setHint(Hint(text: Self.offLimitsSelectionHint(app: app)), seconds: 8)
        case .busy:
            break
        }
    }

    static func selectFirstHint(shortcut: String) -> String {
        "Select some text first, then press \(shortcut)."
    }

    /// What the chat says when what the app copied is marked private, as password managers mark a password.
    static let privateCopyHint = "That looks like a password, so Wingsuit didn’t read it."

    /// What the chat says when the shortcut for selected text is pressed while Claude works.
    static func busySelectionNote(shortcut: String) -> String {
        "Claude is busy, so Wingsuit didn’t read the selected text. Press \(shortcut) again once it’s done."
    }

    /// What the chat says when Ask About an Area is chosen while Claude works.
    static let busyAreaNote = "Claude is busy. Ask about an area again once it’s done."

    /// A line from Wingsuit in the chat, unless it is the last line there already: pressed again, it says nothing new.
    func noteInChatOnce(_ text: String) {
        if items.last?.kind == .note(text) { return }
        noteInChat(text)
    }

    /// What the chat says when the selected text is in an app the user has put off limits.
    static func offLimitsSelectionHint(app: String) -> String {
        "\(app) is off limits, so Wingsuit doesn’t read text selected there."
    }

    /// What the chat says when the selection could only have been read by copying it, and the
    /// clipboard could not have been put back as it was.
    static func clipboardHint(_ problem: ClipboardProblem) -> String {
        switch problem {
        case .privateContent:
            return "Wingsuit couldn’t read that selection without replacing something private on your clipboard, such as a "
                + "password. Copy the text yourself and paste it here, or use \(Wording.askAboutArea)."
        case .tooMuch:
            return "Wingsuit couldn’t read that selection without risking what’s on your clipboard. Copy the text yourself "
                + "and paste it here, or use \(Wording.askAboutArea)."
        }
    }

    /// One of the buttons offered for selected text: it sends at once. The chat shows a few words;
    /// Claude is told more.
    func runQuickAction(_ action: QuickAction) {
        guard phase == .idle, let selection = tray.selection else { return }
        if tray.isLoading {
            setHint(Hint(text: AttachmentTray.stillLoadingHint), seconds: 3)
            return
        }
        let app = selection.source?.appName
        let isOneOfSeveral = tray.attachments.filter { $0.kind == .selection }.count > 1
        let request = action.request(sourceApp: app, userLanguage: Self.userLanguage, isOneOfSeveral: isOneOfSeveral)
        let shown = action.shownRequest(sourceApp: app)
        guard action == .rewrite else {
            Log.write("Quick action: \(action.rawValue)")
            send(.madeUp(request, shown: shown, quickAction: action), mode: action.mode)
            return
        }
        // Text selected in Wingsuit's own chat can't be typed over; the button isn't offered for it.
        guard tray.selectionCanBeTypedOver else { return }
        // A selection being read now may be the one to rewrite: once it is attached, the button is pressed again.
        guard !selectionReader.isReading else { return }
        // Typing over the selection: only once its app is in front again, with the same text still selected.
        attachmentSerial += 1
        let serial = attachmentSerial
        Log.write("Quick action: rewrite")
        Task {
            let typingOver = await self.selectionReader.prepareToTypeOver(selection)
            guard serial == self.attachmentSerial, self.phase == .idle, self.tray.selection?.id == selection.id else { return }
            switch typingOver {
            case .ready:
                self.send(.madeUp(request, shown: shown, keysOnlyFor: selection.source, quickAction: action), mode: action.mode)
            case .appClosed, .notInFront, .selectionChanged, .offLimits:
                Log.write("Rewrite was not sent: the selection can't be typed over now")
                self.setHint(Hint(text: Self.rewriteHint(typingOver, app: app)), seconds: 10)
            }
        }
    }

    /// What the chat says when Rewrite can't type over the selection.
    static func rewriteHint(_ typingOver: SelectionReader.TypingOver, app: String?) -> String {
        switch typingOver {
        case .ready:
            return ""
        case .appClosed:
            return "\(app ?? "The app the text was selected in") isn’t open any more, so there is nothing to type over."
        case .notInFront:
            return "Wingsuit couldn’t bring \(app ?? "that app") to the front. Switch to it, select the text again, then press Rewrite."
        case .selectionChanged:
            let place = app.map { " in \($0)" } ?? ""
            return "The text you attached isn’t selected\(place) any more. Select it again, then press Rewrite."
        case .offLimits:
            return "\(app ?? "That app") is off limits now, so Wingsuit won’t type there."
        }
    }

    /// ⌘C must reach the app the text is selected in. While the chat has the keyboard, it would go to the chat.
    func letGoOfKeyboardForCopying() async {
        guard let panel, panel.isKey else { return }
        panel.releaseKeyboard()
        panel.allowKeyboard()
        // macOS gives the keyboard back to the app in front.
        await snooze(0.1)
    }

    /// The language the user's Mac is in, e.g. "en-CA".
    static var userLanguage: String { Locale.preferredLanguages.first ?? "en" }
}
