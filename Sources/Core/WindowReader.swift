import CoreGraphics
import Foundation

// What is in a window: the controls somebody could use, each with its kind, its name and what it holds. Claude
// gets them as a numbered list beside the picture (ControlBook.swift), and works them by number.

/// The kinds of controls Claude is told about.
enum ControlKind: String, Sendable {
    case button, menuButton, popUp, checkbox, toggle, radio, tab, option
    case textField, textArea, search, password, comboBox
    case slider, stepper, link, row, item, disclosure, color, date, menuItem

    /// What it is called, for Claude.
    var words: String {
        switch self {
        case .button: return "button"
        case .menuButton: return "menu button"
        case .popUp: return "pop-up menu"
        case .checkbox: return "checkbox"
        case .toggle: return "switch"
        case .radio: return "radio button"
        case .tab: return "tab"
        case .option: return "option"
        case .textField: return "text field"
        case .textArea: return "text area"
        case .search: return "search field"
        case .password: return "password field"
        case .comboBox: return "combo box"
        case .slider: return "slider"
        case .stepper: return "stepper"
        case .link: return "link"
        case .row: return "row"
        case .item: return "item"
        case .disclosure: return "disclosure triangle"
        case .color: return "color well"
        case .date: return "date field"
        case .menuItem: return "menu item"
        }
    }

    /// Text can be typed into it. Not into a password field: that is always the user's part.
    var takesText: Bool { [.textField, .textArea, .search, .comboBox].contains(self) }
    /// It takes one line, and Return says that it is complete.
    var isOneLine: Bool { [.textField, .search, .comboBox].contains(self) }
    /// It is on or off.
    var isSwitched: Bool { self == .checkbox || self == .toggle }
    /// One of several of which one is chosen.
    var isChoice: Bool { self == .radio || self == .tab || self == .option }
    /// Clicking it opens a menu.
    var opensMenu: Bool { self == .popUp || self == .menuButton }

    /// Words beside it, or above it, are its name: a field's, say. Not for a button: “Shopping list” is what is on the line
    /// that the trash at its end belongs to, and no name for what that does.
    fileprivate var isNamedByWordsNearby: Bool {
        switch self {
        case .button, .menuButton, .tab, .option, .link, .row, .item, .menuItem: return false
        default: return true
        }
    }

    /// Which go first when there are too many to list: the ones that do something, then links, then rows.
    fileprivate var rank: Int {
        switch self {
        case .row, .item: return 2
        case .link: return 1
        default: return 0
        }
    }

    /// The kind of an element, by what Accessibility calls it. Nil for one that isn't worked by itself, such as a
    /// group or some words.
    /// - Parameters:
    ///   - isSelectable: it says whether it is selected, as a photo in a grid does.
    ///   - isInTabs: it is one of the tabs of a tab view.
    static func of(role: String, subrole: String, isSelectable: Bool = false, isInTabs: Bool = false) -> ControlKind? {
        switch subrole {
        case "AXSecureTextField": return .password
        case "AXSearchField": return .search
        case "AXSwitch", "AXToggle": return .toggle
        case "AXTabButton": return .tab
        case "AXSegment": return .option
        default: break
        }
        switch role {
        case "AXButton": return .button
        case "AXMenuButton": return .menuButton
        case "AXPopUpButton": return .popUp
        case "AXCheckBox": return .checkbox
        case "AXRadioButton": return isInTabs ? .tab : .radio
        case "AXTextField", "AXDateField", "AXTimeField": return .textField
        case "AXSecureTextField": return .password
        case "AXTextArea": return .textArea
        case "AXComboBox": return .comboBox
        case "AXSlider": return .slider
        case "AXIncrementor": return .stepper
        case "AXLink": return .link
        case "AXRow": return .row
        case "AXDisclosureTriangle": return .disclosure
        case "AXColorWell": return .color
        case "AXDateTimeArea": return .date
        case "AXMenuItem": return .menuItem
        case "AXGroup", "AXImage", "AXCell", "AXStaticText", "AXListItem": return isSelectable ? .item : nil
        default: return nil
        }
    }
}

/// A control in a window.
struct WindowControl: Equatable, Sendable {
    var element: AppElement
    var kind: ControlKind
    /// What it is called. Empty if nothing says so.
    var name: String
    /// What it holds, or how it is set. Never what is in a password field.
    var value: String?
    /// On the screen, in global points.
    var frame: CGRect
    var isSelected = false
    /// The name isn't its own, but the words beside it.
    var nameIsNearby = false
    /// For one without a name that the words beside it don't name, such as a button with a picture: those words.
    var beside: String?
    var isInWebPage = false
    /// What could be seen where it is, in global points: a row's name leaves out what is beyond that.
    var clip = CGRect.infinite
    /// The small window over the one Claude works in that it is in, such as a palette, by its title. Nil: in that one itself.
    var palette: String?
}

/// What a look at a window found.
struct WindowContents: Equatable, Sendable {
    var controls: [WindowControl] = []
    /// How many more there are than are listed.
    var leftOut = 0
    /// Only what is in the sheet over the window: the rest can't be used until that has gone.
    var hasSheet = false
    /// That sheet.
    var sheet: AppElement?
    /// The time for it ran out before the end.
    var ranOut = false
    /// The app no longer answered.
    var stoppedAnswering = false
}

enum WindowReader {
    struct Limits: Sendable {
        /// How long it may take, in seconds.
        var seconds = 1.2
        /// As many elements as are looked at. Some web pages have many thousands.
        var elements = 5000
        var depth = 80
        /// As many controls as are told to Claude.
        var controls = 150
    }

    /// Reads what is in a window, or in one of its parts. Only what can be seen and used now.
    /// - Parameter palettes: the app's small windows that lie over it, whose controls are listed as well.
    static func read(_ window: AppElement, palettes: [BackgroundWindow] = [], of ui: AppInterface, limits: Limits = Limits(),
                     now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) -> WindowContents {
        var reading = Reading(ui: ui, limits: limits, now: now)
        return reading.window(window, palettes)
    }

    /// One control as it is now, to tell whether it is still what Claude was told of.
    /// - Parameter clip: what can be seen where it is, as when it was listed. Nil: all of it counts.
    static func look(at element: AppElement, clip: CGRect? = nil, of ui: AppInterface) -> WindowControl? {
        func look(_ clip: CGRect) -> WindowControl? {
            var reading = Reading(ui: ui, limits: Limits(seconds: 0.6, elements: 200), now: { ProcessInfo.processInfo.systemUptime })
            return reading.single(element, clip: clip)
        }
        // Scrolled out of sight since, it is looked at as a whole.
        return clip.flatMap(look) ?? look(.infinite)
    }

    /// The first few words in an element, whether it is a control or not: what it says that it does, if nothing else does.
    static func words(in element: AppElement, of ui: AppInterface) -> String {
        var reading = Reading(ui: ui, limits: Limits(seconds: 0.6, elements: 200), now: { ProcessInfo.processInfo.systemUptime })
        return reading.words(in: element)
    }

    /// The sheet over a window, if it has one: the last one, should there be several.
    static func sheet(on window: AppElement, of ui: AppInterface) -> AppElement? {
        let parts = ui.value(window, .children)?.elements ?? []
        return parts.count < 100 ? parts.last { ui.value($0, .role)?.text == "AXSheet" } : nil
    }

    /// The element at a point of a window, found by where its parts are. For when the app itself answers with
    /// something in another of its windows, which lies over this one. The one furthest in, in front of the others.
    static func element(at point: CGPoint, in window: AppElement, of ui: AppInterface, limits: Limits = Limits()) -> AppElement? {
        let deadline = ProcessInfo.processInfo.systemUptime + limits.seconds
        var looked = 0
        /// The element furthest in there, and whether it is a control rather than just some part of the window.
        func search(_ element: AppElement, _ depth: Int) -> (AppElement, isControl: Bool)? {
            looked += 1
            guard depth < limits.depth, looked < limits.elements, ProcessInfo.processInfo.systemUptime < deadline,
                  let facts = try? ui.values(element, [.role, .subrole, .position, .size, .isSelected]).get() else { return nil }
            let role = facts[.role]?.text ?? ""
            let frame = AppInterface.frame(facts) ?? .zero
            let hasNoSize = frame.width < 1 || frame.height < 1
            guard hasNoSize || frame.contains(point) else { return nil }
            var behind: AppElement?
            for child in Reading.children(of: element, role: role, ui).reversed() {
                guard let found = search(child, depth + 1) else { continue }
                if found.isControl { return found }
                if behind == nil { behind = found.0 }
            }
            let isControl = ControlKind.of(role: role, subrole: facts[.subrole]?.text ?? "", isSelectable: facts[.isSelected] != nil) != nil
            if isControl { return (behind ?? element, true) }
            return behind.map { ($0, false) } ?? (hasNoSize ? nil : (element, false))
        }
        return search(window, 0)?.0
    }

    // MARK: Words

    static let longestName = 60
    static let longestValue = 80

    /// `text` on one line and not too long, or nil if there is nothing in it.
    static func cleaned(_ text: String?, limit: Int = longestName) -> String? {
        guard let text else { return nil }
        // What stands for a picture in a text, and characters nobody sees.
        let shown = text.unicodeScalars.filter { $0 != "\u{FFFC}" && ($0.properties.generalCategory != .format || $0 == "\u{200D}") }
        var words = ""
        // No more than is needed: a text area can hold a whole book.
        for word in String(String.UnicodeScalarView(shown.prefix(limit * 8))).split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            if !words.isEmpty { words += " " }
            words += word
            if words.count > limit { break }
        }
        guard !words.isEmpty else { return nil }
        return words.count > limit ? words.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : words
    }
}

/// One look at a window.
private struct Reading {
    let ui: AppInterface
    let limits: WindowReader.Limits
    let now: () -> Double
    private let deadline: Double

    private var controls: [WindowControl] = []
    /// The words in the window, to name what has no name of its own.
    private var texts: [(words: String, frame: CGRect)] = []
    private var looked = 0
    private var silences = 0
    private var ranOut = false
    /// How many parts of web pages, and how many plain words, were asked whether they take a click.
    private var askedParts = 0, askedWords = 0

    init(ui: AppInterface, limits: WindowReader.Limits, now: @escaping () -> Double) {
        self.ui = ui
        self.limits = limits
        self.now = now
        deadline = now() + limits.seconds
    }

    /// Where in the window something is.
    private struct Place {
        /// What of it can be seen.
        var clip: CGRect
        var isInWebPage = false
        /// On a page that says of everything whether it is selected, as Safari's do.
        var isAllSaidSelectable = false
        var isInList = false
        var isInTabs = false
        var isInRow = false
        /// Only the words count, for the name of the control they are in.
        var wordsOnly = false
        /// See `WindowControl.palette`.
        var palette: String?
    }

    /// What was found in a part of the window.
    private struct Found {
        var words: [String] = []
        var controls = 0
    }

    private static let asked: [ElementAttribute] = [.role, .subrole, .title, .label, .isEnabled, .position, .size, .isSelected]
    /// Nothing to work with: bars and handles, which scrolling and clicking at a point take care of.
    private static let leftOut: Set<String> = ["AXScrollBar", "AXValueIndicator", "AXGrowArea", "AXSplitter", "AXMenuBar", "AXRuler",
                                               "AXRulerMarker", "AXColumn", "AXHandle", "AXMatte"]
    /// The buttons every window has at its corner.
    static let windowButtons: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXToolbarButton"]

    private var isOver: Bool { ranOut || silences > 1 }

    mutating func window(_ window: AppElement, _ palettes: [BackgroundWindow]) -> WindowContents {
        guard let facts = try? ui.values(window, [.role, .position, .size]).get() else {
            return WindowContents(stoppedAnswering: true)
        }
        var place = Place(clip: AppInterface.frame(facts) ?? .infinite)
        var parts = Self.children(of: window, role: facts[.role]?.text ?? "", ui)
        // Under a sheet, nothing else in the window can be used.
        var sheet: AppElement?
        if parts.count < 100, let found = parts.last(where: { ui.value($0, .role)?.text == "AXSheet" }) {
            sheet = found
            parts = [found]
            place.clip = .infinite
        }
        for part in parts { _ = visit(part, in: place, depth: 1) }
        nameByWordsNearby(from: 0)
        for palette in sheet == nil ? palettes.prefix(4) : [] where !isOver {
            let first = (controls.count, texts.count)
            let place = Place(clip: palette.frame, palette: palette.title)
            for part in Self.children(of: palette.element, role: "AXWindow", ui) { _ = visit(part, in: place, depth: 1) }
            nameByWordsNearby(from: first.0, texts: first.1)
        }
        let (kept, leftOut) = Self.trimmed(controls, to: limits.controls)
        return WindowContents(controls: kept, leftOut: leftOut, hasSheet: sheet != nil, sheet: sheet, ranOut: ranOut, stoppedAnswering: silences > 1)
    }

    mutating func single(_ element: AppElement, clip: CGRect) -> WindowControl? {
        var place = Place(clip: clip)
        // Only what it is in says that it is a tab.
        if ui.value(element, .role)?.text == "AXRadioButton", let around = ui.value(element, .parent)?.element {
            place.isInTabs = ui.value(around, .role)?.text == "AXTabGroup"
        }
        _ = visit(element, in: place, depth: 1)
        return controls.first { $0.element == element }
    }

    mutating func words(in element: AppElement) -> String {
        var place = Place(clip: .infinite)
        place.wordsOnly = true
        return Self.joined(visit(element, in: place, depth: 1).words)
    }

    // MARK: Going through it

    private mutating func visit(_ element: AppElement, in place: Place, depth: Int) -> Found {
        guard depth < limits.depth, !isOver else { return Found() }
        looked += 1
        if looked > limits.elements || now() > deadline {
            ranOut = true
            // With so many parts, what the first ones say is known.
            if looked <= limits.elements { ui.ranOutOfTime() }
            return Found()
        }
        let facts: AppInterface.Values
        switch ui.values(element, Self.asked) {
        case .success(let values): facts = values
        case .failure(.noAnswer):
            silences += 1
            return Found()
        case .failure: return Found()    // gone since, or nothing to say
        }
        let role = facts[.role]?.text ?? "", subrole = facts[.subrole]?.text ?? ""
        guard !Self.leftOut.contains(role), !Self.windowButtons.contains(subrole) else { return Found() }

        let frame = AppInterface.frame(facts) ?? .zero
        // Things without a size of their own can still hold others.
        let hasNoSize = frame.width < 1 || frame.height < 1
        // These lie over the window, wherever they have room.
        let isOnTop = ["AXSheet", "AXPopover", "AXMenu"].contains(role)
        let clip = isOnTop && !hasNoSize ? frame : place.clip
        if !hasNoSize {
            let seen = frame.intersection(clip)
            guard !seen.isNull, seen.width >= 2, seen.height >= 2 else { return Found() }    // scrolled out of sight
        }

        var inner = place
        inner.clip = clip
        inner.isInTabs = role == "AXTabGroup"
        inner.isInList = role == "AXList"
        if role == "AXScrollArea", !hasNoSize { inner.clip = frame.intersection(clip) }
        if role == "AXWebArea" { (inner.isInWebPage, inner.isAllSaidSelectable) = (true, facts[.isSelected] != nil) }

        // The cells of a row say whether they are selected too, but it is the row that is picked.
        let isSelectable = facts[.isSelected] != nil && !place.isInRow && (!place.isAllSaidSelectable || isReallySelectable(element, role, facts, in: place))
        if !hasNoSize, let kind = ControlKind.of(role: role, subrole: subrole, isSelectable: isSelectable, isInTabs: place.isInTabs) {
            // What a row says is told as the row's name, rather than as a field in it. On a web page, a field is one to write in.
            if place.isInRow, !place.isInWebPage, kind.takesText {
                let words = WindowReader.cleaned(text(of: element)) ?? WindowReader.cleaned(facts[.title]?.text)
                return Found(words: words.map { [$0] } ?? [])
            }
            return control(kind, element, facts, role: role, frame: frame, in: inner, depth: depth)
        }

        if role == "AXStaticText" || role == "AXImage" {
            let said = role == "AXStaticText" ? ui.value(element, .value)?.text : nil
            guard let words = WindowReader.cleaned(said) ?? WindowReader.cleaned(facts[.title]?.text) ?? WindowReader.cleaned(facts[.label]?.text) else {
                return Found()
            }
            if role == "AXStaticText", !hasNoSize { texts.append((words, frame)) }
            // Such as “Show more”, without being called a link.
            return Found(words: [words], controls: takesClickAsPart(element, words, frame, in: place, isWords: true) ? 1 : 0)
        }

        var found = visitChildren(of: element, role: role, in: inner, depth: depth)
        if found.words.isEmpty, let words = WindowReader.cleaned(facts[.title]?.text) ?? WindowReader.cleaned(facts[.label]?.text) { found.words = [words] }
        if role == "AXGroup", found.controls == 0, !found.words.isEmpty, takesClickAsPart(element, Self.joined(found.words), frame, in: place) { found.controls = 1 }
        return found
    }

    /// A web page can have parts, and on pages as Safari has them plain words too, that take a click without being called a button. If this
    /// is one, it is listed. Words have a count of their own: with those of a long table, no question would be left for the parts after it.
    private mutating func takesClickAsPart(_ element: AppElement, _ name: String, _ frame: CGRect, in place: Place, isWords: Bool = false) -> Bool {
        guard place.isInWebPage, !place.wordsOnly, frame.width >= 1, frame.height >= 1, isWords ? place.isAllSaidSelectable && askedWords < 200 : askedParts < 200 else { return false }
        if isWords { askedWords += 1 } else { askedParts += 1 }
        guard ui.actions(element).contains(.press) else { return false }
        controls.append(WindowControl(element: element, kind: .item, name: name, frame: frame, isInWebPage: true, clip: place.clip))
        return true
    }

    /// Safari says of everything on a page whether it is selected, of the page itself and of each paragraph too. Only this can be picked there:
    /// what is selected already, the choices of a list, and a cell that can be told to be.
    private func isReallySelectable(_ element: AppElement, _ role: String, _ facts: AppInterface.Values, in place: Place) -> Bool {
        facts[.isSelected]?.flag == true || (role == "AXStaticText" && place.isInList) || (role == "AXCell" && ui.isSettable(element, .isSelected))
    }

    private mutating func visitChildren(of element: AppElement, role: String, in place: Place, depth: Int) -> Found {
        var found = Found()
        for child in Self.children(of: element, role: role, ui).prefix(1500) {
            if isOver { break }
            let part = visit(child, in: place, depth: depth + 1)
            found.controls += part.controls
            if found.words.count < 6 { found.words += part.words }
        }
        return found
    }

    /// What is in an element. Of a long table, only the rows in sight.
    static func children(of element: AppElement, role: String, _ ui: AppInterface) -> [AppElement] {
        let insight: ElementAttribute?
        switch role {
        case "AXTable", "AXOutline", "AXBrowser": insight = .visibleRows
        case "AXList", "AXGrid": insight = .visibleChildren
        default: insight = nil
        }
        if let insight, let seen = ui.value(element, insight)?.elements, !seen.isEmpty { return seen }
        return ui.value(element, .children)?.elements ?? []
    }

    // MARK: One control

    private mutating func control(_ kind: ControlKind, _ element: AppElement, _ facts: AppInterface.Values, role: String, frame: CGRect,
                                  in place: Place, depth: Int) -> Found {
        var name = WindowReader.cleaned(facts[.title]?.text) ?? WindowReader.cleaned(facts[.label]?.text)
        // Such as the choices of a list on a web page.
        if name == nil, role == "AXStaticText" { name = WindowReader.cleaned(ui.value(element, .value)?.text) }
        if place.wordsOnly { return Found(words: name.map { [$0] } ?? visitChildren(of: element, role: role, in: place, depth: depth).words) }
        // What is dimmed can't be used. Its words still are what a row says, for one.
        guard facts[.isEnabled]?.flag != false else { return Found(words: name.map { [$0] } ?? []) }

        let index = controls.count
        controls.append(WindowControl(element: element, kind: kind, name: "", frame: frame, isInWebPage: place.isInWebPage, clip: place.clip, palette: place.palette))
        var inside = Found()
        var inner = place
        if kind == .row || kind == .item {
            // What can be used in it is listed after it.
            inner.isInRow = true
            inside = visitChildren(of: element, role: role, in: inner, depth: depth)
            if name == nil { name = inside.words.isEmpty ? nil : Self.joined(inside.words) }
        } else if name == nil, !kind.takesText, kind != .password, kind != .slider, kind != .stepper, kind != .date, !kind.opensMenu {
            inner.wordsOnly = true
            let words = visitChildren(of: element, role: role, in: inner, depth: depth).words
            name = words.isEmpty ? nil : Self.joined(words)
        }
        if name == nil, kind != .row, kind != .item {
            let more = (try? ui.values(element, [.placeholder, .help, .titleElement]).get()) ?? [:]
            if let title = more[.titleElement]?.element, let said = try? ui.values(title, [.value, .title]).get() {
                name = WindowReader.cleaned(said[.value]?.text) ?? WindowReader.cleaned(said[.title]?.text)
            }
            name = name ?? WindowReader.cleaned(more[.placeholder]?.text) ?? WindowReader.cleaned(more[.help]?.text)
        }
        // “Title:” beside a field is its title.
        while let last = name?.last, last == ":" || last == " " { name?.removeLast() }
        controls[index].name = name ?? ""
        controls[index].isSelected = facts[.isSelected]?.flag ?? false
        describe(&controls[index])
        return Found(words: name.map { [$0] } ?? [], controls: 1 + inside.controls)
    }

    /// Fills in what a control holds or how it is set. A password field isn't even asked.
    private func describe(_ control: inout WindowControl) {
        switch control.kind {
        case .checkbox, .toggle:
            control.value = ui.value(control.element, .value)?.number.map { $0 == 0 ? "off" : $0 == 1 ? "on" : "partly on" }
        case .radio, .tab, .option:
            if ui.value(control.element, .value)?.number == 1 { control.isSelected = true }
        case .popUp, .menuButton, .color:
            let value = WindowReader.cleaned(ui.value(control.element, .value)?.text)
            if value != control.name { control.value = value }
        case .slider, .stepper:
            guard let facts = try? ui.values(control.element, [.value, .minimum, .maximum]).get(), let value = facts[.value]?.number else { return }
            control.value = Self.shown(value)
            if let low = facts[.minimum]?.number, let high = facts[.maximum]?.number, high > low {
                control.value = "\(Self.shown(value)), from \(Self.shown(low)) to \(Self.shown(high))"
            }
        case .textField, .textArea, .search, .comboBox:
            let words = text(of: control.element)
            control.value = words == nil ? nil : WindowReader.cleaned(words, limit: WindowReader.longestValue).map { "“\($0)”" } ?? "empty"
        case .password, .button, .link, .row, .item, .disclosure, .date, .menuItem:
            break
        }
    }

    /// The beginning of a text, without asking for all of a long one.
    private func text(of element: AppElement) -> String? {
        if let count = ui.value(element, .characterCount)?.number, count > 4000,
           let start = ui.ask(element, .textOfRange, .range(NSRange(location: 0, length: 800)))?.text { return start }
        return ui.value(element, .value)?.text
    }

    private static func shown(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e9 ? String(Int(number)) : String(format: "%.2f", number)
    }

    /// The words in a row, the first few of them.
    private static func joined(_ words: [String]) -> String {
        var seen = Set<String>()
        return WindowReader.cleaned(words.filter { seen.insert($0).inserted }.prefix(4).joined(separator: ", ")) ?? ""
    }

    // MARK: Afterwards

    /// Many a field has its name beside it, as plain words that belong to nothing: to its left, above it, or, for
    /// what is ticked, to its right. Each word names only what it is nearest to. A button without a name isn't called what is
    /// beside it, but it says where it is.
    /// - Parameters:
    ///   - first: only the controls from this one on, and the words from `texts` on: those of one window.
    private mutating func nameByWordsNearby(from first: Int, texts firstText: Int = 0) {
        let named = Set(controls.map(\.name).filter { !$0.isEmpty })
        var pairs: [(control: Int, text: Int, distance: CGFloat)] = []
        for (index, control) in controls.enumerated().dropFirst(first) where control.name.isEmpty && ![.row, .item, .link].contains(control.kind) {
            for (number, text) in texts.enumerated().dropFirst(firstText) where !named.contains(text.words) || control.kind.takesText || !control.kind.isNamedByWordsNearby {
                if let distance = Self.distance(of: text.frame, from: control) { pairs.append((index, number, distance)) }
            }
        }
        var used = Set<Int>()
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) where controls[pair.control].name.isEmpty {
            var words = texts[pair.text].words
            while let last = words.last, last == ":" || last == " " { words.removeLast() }
            guard !words.isEmpty else { continue }
            guard controls[pair.control].kind.isNamedByWordsNearby else {
                if controls[pair.control].beside == nil { controls[pair.control].beside = words }
                continue
            }
            guard !used.contains(pair.text) else { continue }
            controls[pair.control].name = words
            controls[pair.control].nameIsNearby = true
            used.insert(pair.text)
        }
    }

    /// How far some words are from a control they may name. Nil if they can't.
    private static func distance(of place: CGRect, from control: WindowControl) -> CGFloat? {
        let frame = control.frame
        let sharedHeight = min(place.maxY, frame.maxY) - max(place.minY, frame.minY)
        let sharedWidth = min(place.maxX, frame.maxX) - max(place.minX, frame.minX)
        if sharedHeight >= min(place.height, frame.height) * 0.5 {
            // Right beside it, as the words of a checkbox are.
            if control.kind.isSwitched || control.kind == .radio || control.kind == .disclosure, place.minX >= frame.maxX - 4,
               place.minX - frame.maxX < 16 { return max(place.minX - frame.maxX, 0) }
            return place.maxX <= frame.minX + 4 && frame.minX - place.maxX < 260 ? max(frame.minX - place.maxX, 0) : nil
        }
        // Words on the same line come first.
        let isAbove = place.maxY <= frame.minY + 2 && frame.minY - place.maxY < 22 && sharedWidth > 0 && abs(place.minX - frame.minX) < 40
        return isAbove ? max(frame.minY - place.maxY, 0) + 60 : nil
    }

    /// At most so many, in the same order: rows go first, then links.
    private static func trimmed(_ controls: [WindowControl], to most: Int) -> (kept: [WindowControl], leftOut: Int) {
        guard controls.count > most else { return (controls, 0) }
        var room = most
        var kept = Set<Int>()
        for rank in 0...2 {
            for (index, control) in controls.enumerated() where control.kind.rank == rank && room > 0 {
                kept.insert(index)
                room -= 1
            }
        }
        return (controls.indices.filter(kept.contains).map { controls[$0] }, controls.count - most)
    }
}
