import CoreGraphics
import Foundation

// Another app's interface, the way macOS's Accessibility gives it: its windows, and the buttons, fields and rows
// in them. Working in an app in the background goes through this alone: the pointer and the keyboard stay the
// user's, and nothing has to come to the front. The app puts in the real thing (BackgroundInterface.swift), and
// the tests put in windows of their own.

/// One element of an app's interface: a window, a button, a row. Opaque: only the interface it came from knows it.
struct AppElement: Hashable, @unchecked Sendable {
    let reference: AnyObject

    init(_ reference: AnyObject) {
        self.reference = reference
    }

    static func == (one: AppElement, other: AppElement) -> Bool {
        one.reference === other.reference || CFEqual(one.reference, other.reference)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(reference))
    }
}

/// What an element can say about itself, by the names Accessibility has for it.
enum ElementAttribute: String, Sendable {
    case role = "AXRole"
    case subrole = "AXSubrole"
    case title = "AXTitle"
    /// What it is called where nothing says so on the screen, such as a button with a picture.
    case label = "AXDescription"
    case help = "AXHelp"
    case placeholder = "AXPlaceholderValue"
    /// The element that has its title, such as the words beside a field.
    case titleElement = "AXTitleUIElement"
    case identifier = "AXIdentifier"
    case value = "AXValue"
    case minimum = "AXMinValue"
    case maximum = "AXMaxValue"
    case isEnabled = "AXEnabled"
    case isFocused = "AXFocused"
    case isSelected = "AXSelected"
    case position = "AXPosition"
    case size = "AXSize"
    case orientation = "AXOrientation"

    case parent = "AXParent"
    case children = "AXChildren"
    case rows = "AXRows"
    case visibleRows = "AXVisibleRows"
    case visibleChildren = "AXVisibleChildren"
    case selectedRows = "AXSelectedRows"
    case verticalBar = "AXVerticalScrollBar"
    case horizontalBar = "AXHorizontalScrollBar"

    case selectedText = "AXSelectedText"
    /// The same on Safari's pages, which take the one above without a word and do nothing with it. A text set for this goes where the
    /// caret of the page is, or over what is selected there, as if it had been typed.
    case textOperation = "AXTextOperation"
    case selectedRange = "AXSelectedTextRange"
    case characterCount = "AXNumberOfCharacters"
    /// These two take a parameter: a point of the screen, and a range of the text.
    case rangeAtPoint = "AXRangeForPosition"
    case boundsOfRange = "AXBoundsForRange"
    case textOfRange = "AXStringForRange"

    // Of an app.
    /// Whether it is in front.
    case isInFront = "AXFrontmost"
    case windows = "AXWindows"
    case focusedWindow = "AXFocusedWindow"
    case mainWindow = "AXMainWindow"
    case focusedElement = "AXFocusedUIElement"
    /// Switches Accessibility on in Electron apps, and in web browsers.
    case manualAccessibility = "AXManualAccessibility"
    case enhancedInterface = "AXEnhancedUserInterface"
    /// Whatever Chrome's engine draws has it, in any app: in Chrome and Edge, and in apps that are made with it, such as Slack.
    case chromeNode = "ChromeAXNodeId"

    // Of a window.
    /// The one of the app's windows that is in use: its keys and menus go there, also while another app is in front.
    case isMain = "AXMain"
    case isMinimized = "AXMinimized"
    case isModal = "AXModal"
    case isFullScreen = "AXFullScreen"
    case closeButton = "AXCloseButton"
    case defaultButton = "AXDefaultButton"
    case cancelButton = "AXCancelButton"
}

/// What can be done with an element.
enum ElementAction: String, Sendable {
    case press = "AXPress"
    /// Return in a text field.
    case confirm = "AXConfirm"
    case cancel = "AXCancel"
    /// What a double-click does, where an app says so.
    case open = "AXOpen"
    case pick = "AXPick"
    case increment = "AXIncrement"
    case decrement = "AXDecrement"
    case scrollToVisible = "AXScrollToVisible"
    /// Puts a window before the others: only once the user has said that Claude may have the screen.
    case raise = "AXRaise"
}

/// A value an element gives or takes.
enum ElementValue: Equatable, Sendable {
    case text(String)
    case number(Double)
    case flag(Bool)
    case point(CGPoint)
    case size(CGSize)
    case rect(CGRect)
    /// In UTF-16 units, as macOS counts text.
    case range(NSRange)
    case element(AppElement)
    case elements([AppElement])

    /// A number of things. Nil for what can't be one: an app may answer with anything.
    var count: Int? {
        guard case .number(let number) = self, number >= 0, number < 1e12 else { return nil }
        return Int(number)
    }
    var text: String? { if case .text(let text) = self { return text } else { return nil } }
    var point: CGPoint? { if case .point(let point) = self { return point } else { return nil } }
    var size: CGSize? { if case .size(let size) = self { return size } else { return nil } }
    var rect: CGRect? { if case .rect(let rect) = self { return rect } else { return nil } }
    var range: NSRange? { if case .range(let range) = self { return range } else { return nil } }
    var element: AppElement? { if case .element(let element) = self { return element } else { return nil } }
    var elements: [AppElement]? { if case .elements(let elements) = self { return elements } else { return nil } }
    var number: Double? {
        switch self {
        case .number(let number): return number
        case .flag(let flag): return flag ? 1 : 0
        default: return nil
        }
    }
    var flag: Bool? { number.map { $0 != 0 } }
}

/// Why an app didn't say, or do, what was asked of it.
enum ElementTrouble: Error, Equatable, Sendable {
    /// The element isn't there any more.
    case gone
    /// The app didn't answer in time. What it was told to do may well be under way.
    case noAnswer
    /// It has no such thing, or can't do it.
    case notPossible
    /// macOS doesn't let Wingsuit ask.
    case notAllowed
}

/// One app's interface. Each question can take the app a moment to answer, so none is asked on the main thread,
/// except about Wingsuit's own windows, which only answer there.
struct AppInterface: Sendable {
    typealias Values = [ElementAttribute: ElementValue]

    /// The app itself.
    var app: AppElement
    /// Several things about an element at once. What it doesn't have is left out.
    var values: @Sendable (AppElement, [ElementAttribute]) -> Result<Values, ElementTrouble>
    var isSettable: @Sendable (AppElement, ElementAttribute) -> Bool
    /// Nil once it is done.
    var set: @Sendable (AppElement, ElementAttribute, ElementValue) -> ElementTrouble?
    var actions: @Sendable (AppElement) -> [ElementAction]
    /// Called when there was more to ask than there was time for, so that the answer isn't the whole one.
    var ranOutOfTime: @Sendable () -> Void = {}
    var perform: @Sendable (AppElement, ElementAction) -> ElementTrouble?
    /// Asks about a part of an element, such as which character is at a point.
    var ask: @Sendable (AppElement, ElementAttribute, ElementValue) -> ElementValue?
    /// The element at a point of the screen, as the app itself has it. Its windows may cover one another there.
    var element: @Sendable (CGPoint) -> AppElement?
    /// Only answers on the main thread: the windows are in this very process.
    var isOwnProcess = false
    /// The user has pressed Stop, so nothing is waited for any more.
    var isStopped: @Sendable () -> Bool = { false }

    func value(_ element: AppElement, _ attribute: ElementAttribute) -> ElementValue? {
        (try? values(element, [attribute]).get())?[attribute]
    }

    /// Whether an element is still there.
    func isThere(_ element: AppElement) -> Bool {
        if case .failure(.gone) = values(element, [.role]) { return false }
        return true
    }

    func frame(_ element: AppElement) -> CGRect? {
        (try? values(element, [.position, .size]).get()).flatMap(Self.frame)
    }

    static func frame(_ values: Values) -> CGRect? {
        guard let origin = values[.position]?.point, let size = values[.size]?.size else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// The same, but once the brake is pulled, nothing in the app is changed any more. A menu can still be closed.
    func stopping(with brake: Brake) -> AppInterface {
        var stopping = self
        let (set, perform) = (self.set, self.perform)
        stopping.set = { element, attribute, value in brake.isPulled ? .gone : set(element, attribute, value) }
        stopping.perform = { element, action in brake.isPulled && action != .cancel ? .gone : perform(element, action) }
        stopping.isStopped = { brake.isPulled }
        return stopping
    }

    /// Looks again and again until something is so, for so many seconds at most. False if it never is, or on Stop.
    /// Controls of this very process change at once, and only once nobody waits for them on the main thread.
    func waits(_ seconds: Double, until isSo: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + (isOwnProcess ? 0 : seconds)
        while true {
            if isSo() { return true }
            guard ProcessInfo.processInfo.systemUptime < deadline, !isStopped() else { return false }
            Thread.sleep(forTimeInterval: 0.03)
        }
    }

    /// The answer to something that isn't to be guessed at: nil if the app left a question without one on the way there.
    func surely<Answer>(_ question: (AppInterface) -> Answer) -> Answer? {
        let silence = Silence(), (values, actions) = (self.values, self.actions)
        var asked = self
        asked.values = { element, attributes in
            let answer = values(element, attributes)
            if case .failure(.noAnswer) = answer { silence.isThere = true }
            return answer
        }
        // One that can do nothing may only not have said what it can.
        asked.actions = { element in
            let found = actions(element)
            if found.isEmpty, case .failure(.noAnswer) = values(element, [.role]) { silence.isThere = true }
            return found
        }
        asked.ranOutOfTime = { silence.isThere = true }
        let answer = question(asked)
        return silence.isThere ? nil : answer
    }
    /// Only ever used by one thread at a time.
    private final class Silence: @unchecked Sendable { var isThere = false }

    /// Whether Chrome's engine draws an element, whatever the app is called.
    func isChromes(_ element: AppElement) -> Bool { value(element, .chromeNode) != nil }

    /// Has a window that Chrome's engine draws say what is new in it. While nobody can see it, as behind the user's own, it does what it is
    /// told and says nothing of that, until it is asked something it has to look at the page for. What is at a point is such a question,
    /// and changes nothing. The app answers for the first of its windows there, so it takes a point where that is this one.
    func catchUp(_ window: AppElement) {
        guard let frame = frame(window) else { return }
        for (x, y) in [(0.5, 0.6), (0.3, 0.8), (0.7, 0.8), (0.1, 0.5), (0.9, 0.5), (0.5, 0.95)] {
            guard let found = element(CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)), self.window(of: found) == window else { continue }
            // It takes about a hundredth of a second.
            if isChromes(found) { Thread.sleep(forTimeInterval: 0.03) }
            return
        }
    }

    /// The window an element is in, on the way up from it. Of a dialog on a window, that window.
    func window(of element: AppElement) -> AppElement? {
        var next: AppElement? = element
        for _ in 0..<90 {
            guard let current = next, let facts = try? values(current, [.role, .parent]).get() else { return nil }
            if facts[.role]?.text == "AXWindow" { return current }
            next = facts[.parent]?.element
        }
        return nil
    }

    /// Asks away from the main thread, where an app that takes its time to answer would hold up all of Wingsuit.
    func asking<Answer: Sendable>(_ question: @escaping @Sendable (AppInterface) -> Answer) async -> Answer {
        if isOwnProcess { return await MainActor.run { question(self) } }
        return await Task.detached(priority: .userInitiated) { question(self) }.value
    }
}

/// The user has pressed Stop, or the request is over: what is under way on other threads does nothing more.
final class Brake: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isPulled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func pull() {
        lock.lock()
        value = true
        lock.unlock()
    }
}

/// Which of an app's windows its keys, shortcuts and menus go to. An app remembers the one that was in use while it isn't in
/// front, and whatever is sent to the app goes there, wherever Claude is at work.
enum WindowInUse {
    /// The window in use, or nil if the app doesn't say. A dialog on a window counts as that window.
    static func now(_ ui: AppInterface) -> AppElement? {
        guard let facts = try? ui.values(ui.app, [.focusedWindow, .mainWindow]).get(),
              let window = facts[.focusedWindow]?.element ?? facts[.mainWindow]?.element else { return nil }
        return ui.window(of: window) ?? window
    }

    /// Makes a window the one in use in its app. That puts it before the app's other windows, and before no other app's.
    /// Whether it is, then. Only for an app the user isn't in: it would take their keyboard.
    static func make(_ window: AppElement, _ ui: AppInterface) -> Bool {
        if now(ui) == window { return true }
        guard ui.set(window, .isMain, .flag(true)) == nil else { return false }
        return ui.waits(0.4) { now(ui) == window }
    }

    /// What the app says has its keyboard, if that is in a window.
    static func focus(in window: AppElement, _ ui: AppInterface) -> AppElement? {
        guard let focused = ui.value(ui.app, .focusedElement)?.element, focused != window, ui.window(of: focused) == window else { return nil }
        return focused
    }

    /// Whether the app's keyboard is in a field, by what the app says itself, or the field.
    static func isIn(_ field: AppElement, _ ui: AppInterface) -> Bool {
        if let focused = ui.value(ui.app, .focusedElement)?.element, focused == field || ElementLink.chain(from: focused, upTo: field, ui) != nil { return true }
        return ui.value(field, .isFocused)?.flag == true
    }

    /// Puts the app's keyboard into a field of the window in use, with its caret where it was. False if the app doesn't say
    /// that it is there then.
    static func put(in field: AppElement, _ ui: AppInterface) -> Bool {
        // Once more in a field that has it, a Mac's text fields select all they hold.
        if isIn(field, ui) { return true }
        let selection = ui.value(field, .selectedRange)?.range
        guard ui.set(field, .isFocused, .flag(true)) == nil, ui.waits(0.4, until: { isIn(field, ui) }) else { return false }
        if let selection { _ = ui.set(field, .selectedRange, .range(selection)) }
        return true
    }
}

/// What shows right away that an app has taken a key: where its keyboard is, and what is written or selected there.
struct KeyTrace: Equatable, Sendable {
    var focus: AppElement?
    private var text: TextState?
    private var facts: AppInterface.Values?

    init(in window: AppElement, _ ui: AppInterface) {
        focus = WindowInUse.focus(in: window, ui)
        guard let focus, let kind = try? ui.values(focus, [.role, .subrole]).get() else { return }
        // A password isn't asked for, not even to compare it.
        guard kind[.subrole]?.text != "AXSecureTextField", kind[.role]?.text != "AXSecureTextField" else { return }
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(kind[.role]?.text) {
            text = TextState(of: focus, ui)
        } else {
            facts = try? ui.values(focus, [.value, .selectedRows, .isSelected]).get()
        }
    }

    /// Whether anything is different by now, or within a moment. `isChromes`: Chrome's engine draws the window.
    func changes(_ seconds: Double, in window: AppElement, isChromes: Bool = false, _ ui: AppInterface) -> Bool {
        ui.waits(seconds) {
            if isChromes { ui.catchUp(window) }
            return KeyTrace(in: window, ui) != self
        }
    }
}
