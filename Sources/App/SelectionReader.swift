import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the text selected in the app in front: through Accessibility first, and if that gives
/// nothing, by copying it and putting the user's clipboard back exactly as it was. Password
/// fields, and what a copy marks as private, are never read. Text selected in Wingsuit's own
/// window with the keyboard, such as an answer in the chat, is read there. Before Claude types
/// over a selection, it brings that app back to the front and checks that the text is still
/// what is selected there.
@MainActor
final class SelectionReader {
    enum Outcome: Equatable {
        case text(String, SelectionSource)
        /// Nothing is selected, or the app doesn't say what is.
        case nothing(SelectionSource)
        /// The keyboard is in a password field.
        case passwordField
        /// What the copy put on the clipboard is marked private, as password managers mark a
        /// password: it was not read, and the clipboard is as it was.
        case privateCopy(SelectionSource)
        /// Files are selected, as in the Finder: these, from what the copy put on the clipboard.
        case files([URL], SelectionSource)
        /// Only copying could have read it, and the clipboard could not have been put back as it
        /// was, or holds something private: nothing was copied.
        case clipboardInTheWay(ClipboardProblem, SelectionSource)
        /// The app in front, or the one with the keyboard, is one the user has put off limits,
        /// named here: nothing was read from it, nor copied.
        case offLimits(String)
        /// Another read is under way.
        case busy
    }

    /// Whether a selection attached earlier can be typed over now.
    enum TypingOver: Equatable {
        case ready
        /// The app it was selected in has quit.
        case appClosed
        /// That app could not be brought to the front.
        case notInFront
        /// Something else is selected there now, or nothing.
        case selectionChanged
        /// The user has put that app off limits since: it isn't brought forward, nor typed in.
        case offLimits
    }

    private let input: InputController

    /// Bundle identifiers of the apps the user has put off limits. Supplied by the app.
    var offLimitsApps: () -> [String] = { [] }

    /// For the self-test, which never reads a real selection: stands in for Accessibility.
    var accessibilityForTesting: (@MainActor () -> AccessibilityReading)?
    /// For the self-test: the length of the selection Accessibility gives with that, if any.
    var selectionLengthForTesting: Int?
    /// For the self-test: the app said to be in front.
    var frontAppForTesting: SelectionSource?
    /// Where copying puts the text. In the self-test a private pasteboard; nil there means none.
    var pasteboardForTesting: NSPasteboard?
    /// Sends ⌘C. The self-test can make it fail.
    var sendCopyForTesting: (@MainActor () async throws -> Void)?
    /// Runs just before ⌘C is sent: the chat must not have the keyboard then, or the copy would be its own.
    var prepareToCopy: (@MainActor () async -> Void)?
    /// How long the app gets to put the copied text on the clipboard.
    var copyTimeLimit = 1.0
    /// How long a copy that has not arrived in time is still watched for, to put the clipboard back once it lands.
    var lateCopyLimit = 3.0
    /// How long what is on the clipboard may take to be kept, before anything is copied over it.
    var keepingTimeLimit = 1.0
    /// For the self-test: a pause before each kind of data on the clipboard is kept, as an app slow to hand it over makes.
    var keepingDelayForTesting = 0.0
    /// For the self-test: whether the user may have copied something themselves, with ⌘C, ⌘X or a click.
    var userMayBeCopyingForTesting: (@MainActor () -> Bool)?
    /// For the self-test: whether an app is still open. Nil there: every app the test names is.
    var isOpenForTesting: ((pid_t) -> Bool)?
    /// For the self-test: brings an app to the front, or fails to. Nil there: nothing comes to the front.
    var bringToFrontForTesting: (@MainActor (pid_t) -> Void)?
    /// How long an app gets to come to the front.
    var activationTimeLimit = 0.6

    /// A read is under way. Another one waits until it is over: two copies at once would each
    /// take the other's text for the user's clipboard.
    private(set) var isReading = false
    /// After a copy that has not arrived in time: the clipboard to put back once it does.
    private var lateCopy: LateCopy?

    init(input: InputController) {
        self.input = input
    }

    /// Reads the selection. `whenLate`: should the copy come too late to be read in time, and
    /// land within a few seconds with nothing else going on, what it brings, read then.
    func read(whenLate: (@MainActor (Outcome) -> Void)? = nil) async -> Outcome {
        // Text selected in Wingsuit's own window with the keyboard, such as words of an answer in
        // the chat: it is read there, not in the app behind it.
        if let own = ownSelectedText() { return .text(own, Self.ownSource) }
        let source = frontApp()
        if source.processID == getpid() { return .nothing(source) }
        // Nothing is read from an app the user keeps to themselves, not even by copying.
        if OffLimits.contains(offLimitsApps(), source.bundleID) { return .offLimits(Self.name(of: source)) }
        guard !isReading else { return .busy }
        isReading = true
        defer { isReading = false }

        let answer = await readThroughAccessibility(processID: source.processID)
        switch answer.reading {
        case .text(let text) where SelectionRules.hasWords(text):
            return .text(text, source)
        case .passwordField:
            return .passwordField
        case .noSelection:
            // Nothing to copy: ⌘C would only beep, or in some editors copy the whole line.
            return .nothing(source)
        case .text, .nothing:
            break
        }
        guard let pasteboard = SafeMode.isOn ? pasteboardForTesting : NSPasteboard.general else { return .nothing(source) }
        // Without a way to tell what has the keyboard, a password field may: macOS says so.
        let secureInput = !SafeMode.isOn && IsSecureEventInputEnabled()
        if secureInput, !answer.foundFocus { return .passwordField }
        // ⌘C goes to whatever has the keyboard, which can be a window of an app that isn't in
        // front, such as a password manager's quick-access panel.
        if let keys = offLimitsKeyboardApp(besides: source) { return .offLimits(keys) }
        let length = answer.selectionLength
        let late: (@MainActor (Copied) -> Void)? = whenLate.map { report in
            { copied in report(Self.outcome(of: copied, selectionLength: length, source: source)) }
        }
        switch await copySelection(using: pasteboard, from: source, secureInputWasOn: secureInput, whenLate: late) {
        case .copied(let copied):
            return copied.map { Self.outcome(of: $0, selectionLength: length, source: source) } ?? .nothing(source)
        case .refused(let problem):
            return .clipboardInTheWay(problem, source)
        case .abandoned(let outcome):
            return outcome
        }
    }

    /// What a copy put on the clipboard comes to.
    private static func outcome(of copied: Copied, selectionLength: Int?, source: SelectionSource) -> Outcome {
        if copied.isPrivate { return .privateCopy(source) }
        if !copied.files.isEmpty { return .files(copied.files, source) }
        let copiesLine = SelectionRules.copiesLineWhenNothingIsSelected(bundleID: source.bundleID)
        guard let text = SelectionRules.copiedSelection(copied.text, selectionLength: selectionLength,
                                                        copiesLineWithoutSelection: copiesLine,
                                                        saysEmptySelection: copied.saysEmptySelection) else {
            return .nothing(source)
        }
        return .text(text, source)
    }

    private func frontApp() -> SelectionSource {
        if let frontAppForTesting { return frontAppForTesting }
        if SafeMode.isOn { return SelectionSource() }
        let app = NSWorkspace.shared.frontmostApplication
        return SelectionSource(appName: app?.localizedName, processID: app?.processIdentifier, bundleID: app?.bundleIdentifier)
    }

    private static func name(of app: SelectionSource) -> String {
        app.appName ?? OffLimits.knownName(app.bundleID ?? "") ?? "That app"
    }

    /// The app with the keyboard, by name, when it is not `source` and is off limits.
    private func offLimitsKeyboardApp(besides source: SelectionSource) -> String? {
        guard let keys = AppLookup.current.keyboardApp(), keys.bundleID != source.bundleID,
              OffLimits.contains(offLimitsApps(), keys.bundleID) else { return nil }
        return keys.name
    }

    /// Right before ⌘C, which goes to whatever has the keyboard then: why it must not be sent,
    /// if something changed since the selection was asked for. Another app has come to the front,
    /// one off limits has the keyboard, or a password field has.
    private func reasonNotToCopy(from source: SelectionSource, secureInputWasOn: Bool) -> Outcome? {
        let front = frontApp()
        if front.processID != source.processID {
            return OffLimits.contains(offLimitsApps(), front.bundleID) ? .offLimits(Self.name(of: front)) : .nothing(source)
        }
        if let keys = offLimitsKeyboardApp(besides: source) { return .offLimits(keys) }
        if !SafeMode.isOn, !secureInputWasOn, IsSecureEventInputEnabled() { return .passwordField }
        return nil
    }

    // MARK: Wingsuit's own windows

    /// Where text selected in Wingsuit itself comes from.
    static var ownSource: SelectionSource {
        SelectionSource(appName: "Wingsuit", processID: getpid(), bundleID: Bundle.main.bundleIdentifier)
    }

    /// Whether a selection was read in Wingsuit itself, where nothing can be typed over.
    static func isOwn(_ source: SelectionSource?) -> Bool {
        source?.processID == getpid()
    }

    /// The text selected in the Wingsuit window that has the keyboard, such as words of an answer
    /// in the chat. Not text in a field being typed in, such as the next question: when the chat
    /// takes the keyboard, its text field selects what is in it.
    private func ownSelectedText() -> String? {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isKeyWindow),
              let responder = window.firstResponder as? NSView else { return nil }
        if let field = responder as? NSTextView, field.isFieldEditor { return nil }
        guard let text = responder.accessibilitySelectedText(), SelectionRules.hasWords(text) else { return nil }
        return text
    }

    // MARK: Accessibility

    /// What Accessibility said: what it means, whether it said what has the keyboard, and how
    /// long the selection is, if it said.
    private struct AccessibilityAnswer {
        var reading: AccessibilityReading
        var foundFocus = false
        var selectionLength: Int?
    }

    private func readThroughAccessibility(processID: pid_t?) async -> AccessibilityAnswer {
        if let accessibilityForTesting {
            return AccessibilityAnswer(reading: accessibilityForTesting(), foundFocus: true, selectionLength: selectionLengthForTesting)
        }
        // The self-test never reads what is selected on the Mac.
        guard !SafeMode.isOn, let processID else { return AccessibilityAnswer(reading: .nothing) }
        let probe = await Task.detached(priority: .userInitiated) { Self.probe(processID: processID) }.value
        return AccessibilityAnswer(reading: SelectionRules.reading(of: probe), foundFocus: probe.foundFocus,
                                   selectionLength: probe.selectionLength)
    }

    /// Asks the app what has the keyboard and what is selected in it. An app that hangs gets half a second.
    private nonisolated static func probe(processID: pid_t) -> AccessibilityProbe {
        var probe = AccessibilityProbe()
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) != .success {
            let systemWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(systemWide, 0.5)
            // Whose window has the keyboard, macOS knows by itself. It may be Wingsuit's own, such as the chat's: asked what in it
            // has the keyboard, Wingsuit would answer right here, away from the main thread, and AppKit ends an app that does that.
            var keyboardApp: CFTypeRef?
            var keyboardOwner: pid_t = 0
            guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &keyboardApp) == .success,
                  let keyboardApp, CFGetTypeID(keyboardApp) == AXUIElementGetTypeID(),
                  AXUIElementGetPid(keyboardApp as! AXUIElement, &keyboardOwner) == .success, keyboardOwner == processID,    // checked just above
                  AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success else {
                return probe
            }
        }
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return probe }
        let element = focused as! AXUIElement    // checked just above
        // Only the app in front counts. What has the keyboard may be one of Wingsuit's own, such as the chat.
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == processID else { return probe }
        AXUIElementSetMessagingTimeout(element, 0.5)
        probe.foundFocus = true
        let role = string(of: element, kAXRoleAttribute)
        let secure = kAXSecureTextFieldSubrole as String
        if role == secure || string(of: element, kAXSubroleAttribute) == secure {
            probe.isPasswordField = true
            return probe
        }
        // A text that can be typed in keeps its selection in step with what is shown.
        var settable = DarwinBoolean(false)
        let isEditable = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
        probe.isTextElement = isEditable && role.map { SelectionRules.textRoles.contains($0) } ?? false
        probe.selectedText = string(of: element, kAXSelectedTextAttribute)
        var range: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
           let range, CFGetTypeID(range) == AXValueGetTypeID() {
            var value = CFRange()
            if AXValueGetValue(range as! AXValue, .cfRange, &value) { probe.selectionLength = value.length }    // checked just above
        }
        return probe
    }

    private nonisolated static func string(of element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: Typing over the selection later

    /// Brings the app the text was selected in back to the front, and checks, where Accessibility
    /// can tell, that the text is still what is selected there. Nothing is to be typed unless it is ready.
    func prepareToTypeOver(_ selection: Attachment) async -> TypingOver {
        guard let processID = selection.source?.processID, processID != getpid(), isOpen(processID) else { return .appClosed }
        // Put off limits since the text was read: it isn't brought forward.
        if OffLimits.contains(offLimitsApps(), selection.source?.bundleID) { return .offLimits }
        if frontApp().processID != processID {
            bringToFront(processID)
            let deadline = Date().addingTimeInterval(activationTimeLimit)
            while frontApp().processID != processID, Date() < deadline { await snooze(0.03) }
            guard frontApp().processID == processID else { return .notInFront }
        }
        let now = await readThroughAccessibility(processID: processID)
        let isStill = SelectionRules.isStillSelected(now.reading, attached: selection.text ?? "", isComplete: selection.isComplete)
        return isStill == false ? .selectionChanged : .ready
    }

    private func isOpen(_ processID: pid_t) -> Bool {
        if SafeMode.isOn { return isOpenForTesting?(processID) ?? true }
        guard let app = NSRunningApplication(processIdentifier: processID) else { return false }
        return !app.isTerminated
    }

    /// Asks macOS to bring an app to the front. It may decline: whether it did is looked at afterwards.
    private func bringToFront(_ processID: pid_t) {
        if SafeMode.isOn {
            bringToFrontForTesting?(processID)
            return
        }
        guard let app = NSRunningApplication(processIdentifier: processID), !app.isTerminated else { return }
        if NSRunningApplication.current.isActive { NSApp.yieldActivation(to: app) }
        if !app.activate(from: .current, options: []) { app.activate() }
    }

    // MARK: Copying

    /// Everything on a pasteboard: each item with each of its kinds of data.
    struct Contents: Equatable {
        var items: [[NSPasteboard.PasteboardType: Data]]
        var typeOrder: [[NSPasteboard.PasteboardType]]

        init(items: [[(type: String, data: Data)]]) {
            self.items = items.map { item in
                Dictionary(item.map { (NSPasteboard.PasteboardType($0.type), $0.data) }, uniquingKeysWith: { first, _ in first })
            }
            typeOrder = items.map { item in item.map { NSPasteboard.PasteboardType($0.type) } }
        }

        /// Reads it all at once, here. For the self-test, which compares what is on a pasteboard.
        @MainActor
        init(of pasteboard: NSPasteboard) {
            self.init(items: (pasteboard.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type: type.rawValue, data: $0) } }
            })
        }

        /// Puts these contents on the pasteboard in place of what is there.
        @MainActor
        func restore(to pasteboard: NSPasteboard) {
            pasteboard.clearContents()
            let restored: [NSPasteboardItem] = zip(items, typeOrder).map { data, order in
                let item = NSPasteboardItem()
                for type in order {
                    if let value = data[type] { item.setData(value, forType: type) }
                }
                return item
            }
            if !restored.isEmpty { pasteboard.writeObjects(restored) }
        }
    }

    private enum CopyResult {
        /// What ⌘C put on the clipboard, if anything arrived in time.
        case copied(Copied?)
        /// Nothing was copied: the clipboard could not have been put back.
        case refused(ClipboardProblem)
        /// Nothing was copied: something changed before ⌘C could be sent, which this says.
        case abandoned(Outcome)
    }

    /// What a copy put on the clipboard, read before the clipboard is put back.
    struct Copied: Equatable {
        var text: String?
        /// Marked private, as password managers mark a password: nothing of it was read.
        var isPrivate = false
        /// Files, as the Finder copies them.
        var files: [URL] = []
        /// The app said it copied with nothing selected, as some code editors copy the line the caret is on.
        var saysEmptySelection = false
    }

    /// Copies the selection with ⌘C, reads what arrived on the clipboard, and puts back what was
    /// there before, whatever happens: also when the copy arrives too late to be read.
    /// `source`: the app the selection is asked of; nothing is copied if another has come forward.
    private func copySelection(using pasteboard: NSPasteboard, from source: SelectionSource, secureInputWasOn: Bool,
                               whenLate: (@MainActor (Copied) -> Void)?) async -> CopyResult {
        // A copy asked for earlier may still be on its way: what goes back is the clipboard from before it.
        var saved: Contents?
        /// The clipboard's change count when it held what `saved` holds, or Wingsuit last put it back.
        var kept = 0
        var outstanding = 0
        if let late = takeOverLateCopy(on: pasteboard) {
            if pasteboard.changeCount == late.expected {
                (saved, kept, outstanding) = (late.saved, late.expected, late.outstanding)
            } else if !late.input.userMayHaveCopied {
                late.saved.restore(to: pasteboard)
                Log.write("A copy that came late was put back")
                (saved, kept, outstanding) = (late.saved, pasteboard.changeCount, max(late.outstanding - 1, 0))
            } else {
                // The change may be the user's own copy: it is what is kept now.
                Log.write("The clipboard changed while the user may have been copying; it was left as it is")
            }
        }
        if saved == nil {
            switch await keep(pasteboard) {
            case .kept(let contents, let changeCount):
                (saved, kept) = (contents, changeCount)
            case .refused(let problem):
                Self.logRefusal(problem)
                return .refused(problem)
            }
        }

        await waitForModifiersToBeReleased()
        await prepareToCopy?()
        guard var saved else { return .refused(.tooMuch) }    // kept just above

        // Kept a moment ago, the clipboard may have changed since: a copy asked for earlier has
        // landed, or something else was copied, which is then what goes back.
        if pasteboard.changeCount != kept {
            if outstanding > 0 {
                saved.restore(to: pasteboard)
                Log.write("A copy that came late was put back")
                outstanding -= 1
            } else {
                switch await keep(pasteboard) {
                case .kept(let contents, let changeCount):
                    (saved, kept) = (contents, changeCount)
                case .refused(let problem):
                    Self.logRefusal(problem)
                    return .refused(problem)
                }
            }
        }
        // ⌘C goes to whatever has the keyboard now, which may not be what it was when the shortcut was pressed.
        if let reason = reasonNotToCopy(from: source, secureInputWasOn: secureInputWasOn) {
            Log.write("What has the keyboard changed before the selection was copied; nothing was copied")
            if outstanding > 0 {
                watchForLateCopy(on: pasteboard, saved: saved, outstanding: outstanding, arrival: nil, secureInputWasOn: secureInputWasOn)
            }
            return .abandoned(reason)
        }

        // Only a change from now on is the copy's.
        let before = pasteboard.changeCount
        let earlier = outstanding
        var copyFailed = false
        do {
            if let sendCopyForTesting {
                try await sendCopyForTesting()
            } else {
                _ = try await input.press(KeyCombo(modifiers: [.command], key: .character("c")), repeatCount: 1, rhythm: .brief)
                input.restoreInputSource()
            }
            outstanding += 1
        } catch {
            Log.write("Could not copy the selection: \(error)")
            copyFailed = true
        }
        let deadline = Date().addingTimeInterval(copyFailed ? 0 : copyTimeLimit)
        while pasteboard.changeCount == before, Date() < deadline { await snooze(0.02) }
        var copied: Copied?
        if pasteboard.changeCount != before {
            if !copyFailed { copied = Self.readCopied(from: pasteboard, secureInputWasOn: secureInputWasOn) }
            saved.restore(to: pasteboard)
            outstanding = max(outstanding - 1, 0)
        }
        // A copy that has not arrived may still come. The clipboard is put back once it does, and
        // when it is this one's, with none asked for earlier on its way too, what it brings is read then.
        if outstanding > 0 {
            let isThisOnes = earlier == 0 && copied == nil && !copyFailed
            watchForLateCopy(on: pasteboard, saved: saved, outstanding: outstanding, arrival: isThisOnes ? whenLate : nil,
                             secureInputWasOn: secureInputWasOn)
        }
        return .copied(copied)
    }

    private static func logRefusal(_ problem: ClipboardProblem) {
        Log.write(problem == .privateContent
            ? "The clipboard holds something private; the selection was not copied over it"
            : "The clipboard could not be kept quickly enough; the selection was not copied over it")
    }

    /// What a copy put on the clipboard, before the clipboard is put back. Nothing at all is read
    /// of what is marked private, nor of a copy made while a password field has the keyboard
    /// (macOS says so) when none had it as the selection was asked for. Files, as the Finder
    /// copies them, are taken as files, not as the text of their names.
    private static func readCopied(from pasteboard: NSPasteboard, secureInputWasOn: Bool) -> Copied {
        if !SafeMode.isOn, !secureInputWasOn, IsSecureEventInputEnabled() { return Copied(isPrivate: true) }
        let types = (pasteboard.pasteboardItems ?? []).map { $0.types.map(\.rawValue) }
        if ClipboardRules.holdsSomethingPrivate(types) { return Copied(isPrivate: true) }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let files = urls.filter(\.isFileURL).map { ($0 as NSURL).filePathURL ?? $0 }
        if !files.isEmpty { return Copied(files: files) }
        let custom = NSPasteboard.PasteboardType(SelectionRules.webCustomDataType)
        let saysEmpty = types.contains { $0.contains(custom.rawValue) }
            && pasteboard.data(forType: custom).map(SelectionRules.saysEmptySelection(webCustomData:)) == true
        return Copied(text: pasteboard.string(forType: .string), saysEmptySelection: saysEmpty)
    }

    private enum Keeping {
        /// With the clipboard's change count when it held them.
        case kept(Contents, changeCount: Int)
        case refused(ClipboardProblem)
    }

    /// Keeps what is on the clipboard, to put it back after copying. Reading it makes the app that
    /// put it there hand over every kind of data it offers, which for a large picture or spreadsheet
    /// can take a while and a lot of memory. So it is read away from the main thread, and given up
    /// past a size or a time: then nothing is copied. Something private, such as a password, is not
    /// read at all.
    private func keep(_ pasteboard: NSPasteboard) async -> Keeping {
        // Should it change while it is read, what was read may be some of each: it is read again.
        for _ in 0..<2 {
            let changeCount = pasteboard.changeCount
            let types = (pasteboard.pasteboardItems ?? []).map { $0.types.map(\.rawValue) }
            if ClipboardRules.holdsSomethingPrivate(types) { return .refused(.privateContent) }
            let delay = SafeMode.isOn ? keepingDelayForTesting : 0
            switch await Self.readInBackground(pasteboardNamed: pasteboard.name.rawValue, types: types,
                                               timeLimit: keepingTimeLimit, delayPerKind: delay) {
            case .read(let items) where pasteboard.changeCount == changeCount:
                return .kept(Contents(items: items), changeCount: changeCount)
            case .read, .changed:
                continue
            case .tooMuch:
                return .refused(.tooMuch)
            }
        }
        return .refused(.tooMuch)
    }

    fileprivate typealias KeptItems = [[(type: String, data: Data)]]

    /// What reading the clipboard in the background came to.
    fileprivate enum BackgroundResult {
        case read(KeptItems)
        /// Past the limits of size or time.
        case tooMuch
        /// It is not what was listed: it changed meanwhile.
        case changed
    }

    /// Reads every kind of data of every item on a thread of its own, through a pasteboard
    /// reference of its own. Past `timeLimit`, the reading stops as soon as it can, and nothing waits for it.
    private nonisolated static func readInBackground(pasteboardNamed name: String, types: [[String]], timeLimit: Double,
                                                     delayPerKind: Double) async -> BackgroundResult {
        let reading = BackgroundReading()
        return await withCheckedContinuation { continuation in
            reading.start(continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                reading.finish(read(pasteboardNamed: name, types: types, delayPerKind: delayPerKind, shouldStop: { reading.isOver }))
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeLimit) { reading.finish(.tooMuch) }
        }
    }

    /// `types`: the kinds of data of each item, as the clipboard listed them. Only what it lists is
    /// read, not the kinds macOS can make from them.
    private nonisolated static func read(pasteboardNamed name: String, types: [[String]], delayPerKind: Double,
                                         shouldStop: () -> Bool) -> BackgroundResult {
        var reference: Pasteboard?
        guard PasteboardCreate(name as CFString, &reference) == OSStatus(noErr), let board = reference else { return .tooMuch }
        PasteboardSynchronize(board)
        var count = 0
        guard PasteboardGetItemCount(board, &count) == OSStatus(noErr), count == types.count else { return .changed }
        var items: KeptItems = []
        var total = 0
        for (offset, itemTypes) in types.enumerated() {
            var identifier: PasteboardItemID?
            guard PasteboardGetItemIdentifier(board, offset + 1, &identifier) == OSStatus(noErr), let identifier else { return .changed }
            // Each kind listed is there: this is the clipboard that was listed.
            var flavors: CFArray?
            guard PasteboardCopyItemFlavors(board, identifier, &flavors) == OSStatus(noErr),
                  let listed = flavors as? [String], Set(itemTypes).isSubset(of: listed) else { return .changed }
            var item: [(type: String, data: Data)] = []
            for type in itemTypes {
                if delayPerKind > 0 { Thread.sleep(forTimeInterval: delayPerKind) }
                if shouldStop() { return .tooMuch }
                var value: CFData?
                guard PasteboardCopyItemFlavorData(board, identifier, type as CFString, &value) == OSStatus(noErr),
                      let value else { continue }
                let data = value as Data
                total += data.count
                guard ClipboardRules.fits(kind: data.count, total: total) else { return .tooMuch }
                item.append((type: type, data: data))
            }
            items.append(item)
        }
        return .read(items)
    }

    /// After a copy that has not arrived in time: the clipboard as it was before, to put back once it does.
    private struct LateCopy {
        let pasteboard: NSPasteboard
        let saved: Contents
        /// The clipboard's change count as Wingsuit last left it.
        var expected: Int
        /// Copies asked for that have not arrived.
        var outstanding: Int
        /// What the user does meanwhile.
        let input: CopyingWatch
        /// Gets what the copy brings, read once it lands: only for a copy that is the one read's own.
        let arrival: (@MainActor (Copied) -> Void)?
        /// Whether a password field had the keyboard, as macOS said, when the selection was asked for.
        let secureInputWasOn: Bool
        var watch: Task<Void, Never>?
    }

    /// The next read carries on with a copy still on its way, and puts back the clipboard from before it.
    private func takeOverLateCopy(on pasteboard: NSPasteboard) -> LateCopy? {
        guard let late = lateCopy, late.pasteboard === pasteboard else { return nil }
        late.input.look()
        endLateCopy()
        return late
    }

    private func endLateCopy() {
        lateCopy?.watch?.cancel()
        lateCopy?.input.stop()
        lateCopy = nil
    }

    /// Watches for a copy that has not arrived yet, for a few seconds, and puts the clipboard back
    /// once it lands. Unless the user may have copied something themselves meanwhile, with ⌘C,
    /// ⌘X or a click on a Copy button or menu item: then the change may be theirs, and stays.
    private func watchForLateCopy(on pasteboard: NSPasteboard, saved: Contents, outstanding: Int,
                                  arrival: (@MainActor (Copied) -> Void)?, secureInputWasOn: Bool) {
        endLateCopy()
        lateCopy = LateCopy(pasteboard: pasteboard, saved: saved, expected: pasteboard.changeCount, outstanding: outstanding,
                            input: CopyingWatch(standIn: userMayBeCopyingForTesting), arrival: arrival,
                            secureInputWasOn: secureInputWasOn)
        let deadline = Date().addingTimeInterval(lateCopyLimit)
        let watch = Task { [weak self] in
            while !Task.isCancelled, Date() < deadline {
                await snooze(0.02)
                guard !Task.isCancelled, let self, var late = self.lateCopy else { return }
                late.input.look()
                guard late.pasteboard.changeCount != late.expected else { continue }
                guard !late.input.userMayHaveCopied else {
                    Log.write("The clipboard changed while the user may have been copying; it was left as it is")
                    self.endLateCopy()
                    return
                }
                // The last copy on its way, the read's own: what it brings is read before the clipboard goes back.
                let arrival = late.outstanding == 1 ? late.arrival : nil
                let copied = arrival == nil ? nil : Self.readCopied(from: late.pasteboard, secureInputWasOn: late.secureInputWasOn)
                late.saved.restore(to: late.pasteboard)
                Log.write("A copy that came late was put back")
                late.expected = late.pasteboard.changeCount
                late.outstanding -= 1
                if late.outstanding > 0 {
                    self.lateCopy = late
                    continue
                }
                self.endLateCopy()
                if let arrival, let copied { arrival(copied) }
                return
            }
            if !Task.isCancelled { self?.endLateCopy() }
        }
        lateCopy?.watch = watch
    }

    /// Whether a copy may still arrive and be put back. For the self-test.
    var isWatchingForLateCopy: Bool { lateCopy != nil }

    /// The keys of the shortcut that asked for the selection may still be down; with them, ⌘C would be another shortcut.
    private func waitForModifiersToBeReleased() async {
        guard !SafeMode.isOn else { return }
        let deadline = Date().addingTimeInterval(1.5)
        let modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        while !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty, Date() < deadline {
            await snooze(0.02)
        }
    }
}

/// Whether the user may have copied something themselves while Wingsuit waits for a copy of its
/// own: they pressed ⌘C or ⌘X, or clicked, as on a Copy button or menu item. Holding ⌘ alone, as
/// for ⌘Tab or ⌘W, copies nothing. A copy from another device, or one an app makes by itself,
/// can't be told from Wingsuit's own.
@MainActor
final class CopyingWatch {
    private(set) var userMayHaveCopied = false
    private var monitors: [Any] = []
    private let standIn: (@MainActor () -> Bool)?

    /// `standIn`: for the self-test, which never watches the user's keyboard and mouse.
    init(standIn: (@MainActor () -> Bool)?) {
        self.standIn = standIn
        guard standIn == nil, !SafeMode.isOn else { return }
        // Keys pressed in other apps reach only an app allowed to control the Mac. Without
        // that, macOS must not be made to ask; clicks are seen all the same.
        var kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if AXIsProcessTrusted() { kinds.insert(.keyDown) }
        let saw: (NSEvent) -> Void = { [weak self] event in MainActor.assumeIsolated { self?.saw(event) } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: saw) { monitors.append(global) }
        // Wingsuit's own windows, such as Copy in History. A plain click in the chat copies nothing:
        // its text is copied with ⌘C, or from the menu a right-click or a Control-click opens.
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown],
                                                        handler: { event in
                                                            if !Self.isPlainClickInTheChat(event) { saw(event) }
                                                            return event
                                                        }) {
            monitors.append(local)
        }
    }

    private nonisolated static func isPlainClickInTheChat(_ event: NSEvent) -> Bool {
        guard event.window is FloatingPanel else { return false }
        switch event.type {
        case .leftMouseDown: return !event.modifierFlags.contains(.control)
        case .otherMouseDown: return true
        default: return false
        }
    }

    private func saw(_ event: NSEvent) {
        // Wingsuit's own ⌘C is not the user's.
        guard !InputController.isSynthetic(event) else { return }
        if event.type == .keyDown {
            noticeKey(characters: event.charactersIgnoringModifiers, keyCode: Int(event.keyCode),
                      command: event.modifierFlags.contains(.command))
        } else {
            noticeClick()
        }
    }

    /// A key the user pressed. (The self-test hands these in: events it makes itself count as Wingsuit's own.)
    func noticeKey(characters: String?, keyCode: Int, command: Bool) {
        if SelectionRules.isCopyKey(characters: characters, keyCode: keyCode, command: command) { userMayHaveCopied = true }
    }

    /// A click, which may be on a Copy button or menu item.
    func noticeClick() {
        userMayHaveCopied = true
    }

    /// Asks the self-test's stand-in.
    func look() {
        if standIn?() == true { userMayHaveCopied = true }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }
}

/// The end of reading the clipboard in the background: the data, or the time limit, whichever comes first.
private final class BackgroundReading: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SelectionReader.BackgroundResult, Never>?
    private var over = false

    func start(_ continuation: CheckedContinuation<SelectionReader.BackgroundResult, Never>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    var isOver: Bool {
        lock.lock()
        defer { lock.unlock() }
        return over
    }

    func finish(_ result: SelectionReader.BackgroundResult) {
        lock.lock()
        let waiting = over ? nil : continuation
        over = true
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: result)
    }
}
