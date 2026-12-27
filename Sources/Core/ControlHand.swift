import CoreGraphics
import Foundation

// Working the controls of a window without the pointer or the keyboard: what a click, some text or a turn of the
// wheel comes to for each kind of control, by the ways Accessibility has for it. What can't be done this way is
// said, never guessed at.

/// An element, or something it is in, on the way up to the window.
struct ElementLink {
    var element: AppElement
    var role = ""
    var subrole = ""
    var isEnabled = true
    var isSelectable = false
    var isInTabs = false
    var kind: ControlKind? { ControlKind.of(role: role, subrole: subrole, isSelectable: isSelectable, isInTabs: isInTabs) }

    /// From an element up to the window it is in. Nil if that isn't `window`, but another one.
    static func chain(from element: AppElement, upTo window: AppElement, _ ui: AppInterface) -> [ElementLink]? {
        var links: [ElementLink] = []
        var next: AppElement? = element
        while let current = next, links.count < 90 {
            guard let facts = try? ui.values(current, [.role, .subrole, .isEnabled, .isSelected, .parent]).get() else { return nil }
            let role = facts[.role]?.text ?? ""
            if role == "AXTabGroup", !links.isEmpty { links[links.count - 1].isInTabs = true }
            links.append(ElementLink(element: current, role: role, subrole: facts[.subrole]?.text ?? "",
                                     isEnabled: facts[.isEnabled]?.flag ?? true, isSelectable: facts[.isSelected] != nil))
            if current == window {
                // The cells of a row say whether they are selected too, but it is the row that is picked.
                if let row = links.firstIndex(where: { $0.role == "AXRow" }) { for index in 0..<row { links[index].isSelectable = false } }
                return links
            }
            next = facts[.parent]?.element
        }
        return nil
    }
}

enum ControlHand {
    /// What came of working a control.
    enum Outcome: Equatable, Sendable {
        /// Done, and what exactly, for Claude. `typingInto`: text goes there from now on.
        case done(String, typingInto: AppElement? = nil)
        /// Not all of what was asked, and what instead: whatever was to follow may not be right any more.
        case partly(String, typingInto: AppElement? = nil)
        /// Not done, and why, for Claude.
        case cannot(String)
        /// Clicking it would open a menu over whatever the user is doing. An item is chosen from it another way.
        case opensMenu(AppElement, String)
        case gone
        case noAnswer
    }

    /// How a control is clicked.
    struct Click: Equatable, Sendable {
        /// Where, on the screen. Nil when Claude gave the control's number.
        var point: CGPoint?
        var times = 1
        var holding: Set<KeyModifier> = []
        /// The dialog that is open over the window, if there is one: nothing else in the window can be used then.
        var sheet: AppElement?
    }

    /// What is at a point of the picture, and the window it is in: the one Claude works in, or a small one of the app's
    /// that lies over it.
    struct Hit: Equatable, Sendable {
        var element: AppElement
        var window: AppElement
    }

    /// Whether an element is in a window, or in a sheet or a pop-over of it.
    static func isIn(_ element: AppElement, _ window: AppElement, _ ui: AppInterface) -> Bool {
        ElementLink.chain(from: element, upTo: window, ui) != nil
    }

    /// What is at a point of a window: what the app says, unless that is in another of its windows, which lies over
    /// this one; then what is there by where its parts are.
    static func element(at point: CGPoint, in window: AppElement, _ ui: AppInterface) -> AppElement? {
        if let hit = ui.element(point), isIn(hit, window, ui) { return hit }
        return WindowReader.element(at: point, in: window, of: ui)
    }

    /// The same for a click. What lies over the window counts if the picture shows it there: a palette, or the bubble in
    /// which a browser asks something. The app's other windows for work, which it leaves out, are looked through.
    /// - Parameters:
    ///   - others: those.
    ///   - palettes: the only ones over the window that belong to it, while the user is in another one of the app.
    static func hit(at point: CGPoint, in window: AppElement, others: Set<AppElement>, palettes: Set<AppElement>? = nil, _ ui: AppInterface) -> Hit? {
        if let found = ui.element(point), let around = ui.window(of: found) {
            let isOver = !others.contains(around) && palettes?.contains(around) != false && BackgroundWindow.one(around, of: ui)?.isUsual == false
            if around == window || isOver { return Hit(element: found, window: around) }
        }
        return WindowReader.element(at: point, in: window, of: ui).map { Hit(element: $0, window: window) }
    }

    /// “the button “Save””, for Claude.
    static func words(_ kind: ControlKind, _ name: String) -> String {
        name.isEmpty ? "the \(kind.words)" : "the \(kind.words) “\(name)”"
    }

    private static func words(_ element: AppElement, _ kind: ControlKind, _ ui: AppInterface) -> String {
        words(kind, name(of: element, ui))
    }

    /// What it is called: also if it is dimmed, or no control by itself.
    private static func name(of element: AppElement, _ ui: AppInterface) -> String {
        if let name = WindowReader.look(at: element, of: ui)?.name, !name.isEmpty { return name }
        let facts = (try? ui.values(element, [.title, .label]).get()) ?? [:]
        return WindowReader.cleaned(facts[.title]?.text) ?? WindowReader.cleaned(facts[.label]?.text) ?? ""
    }

    // MARK: Clicking

    static let noModifiers = "Keys can't be held during a click this way, except to add rows to a selection."
    static let behindDialog = "That is behind a dialog, and can't be used until the dialog is closed."

    /// Clicks an element: whatever it is, or is in, decides what that comes to.
    static func click(_ element: AppElement, _ click: Click, in window: AppElement, _ ui: AppInterface) -> Outcome {
        guard let links = ElementLink.chain(from: element, upTo: window, ui) else {
            if case .failure(.noAnswer) = ui.values(element, [.role]) { return .noAnswer }
            return .gone
        }
        if let sheet = click.sheet, !links.contains(where: { $0.element == sheet }), ui.isThere(sheet) { return .cannot(behindDialog) }
        let isOnPage = links.contains { $0.role == "AXWebArea" }
        if let kept = links.first(where: { ["AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains($0.subrole) }) {
            return .cannot(kept.subrole == "AXMinimizeButton" ? "Minimized, the window couldn't be seen any more."
                           : "That would change what is on the user's screen.")
        }
        if click.times >= 2, let outcome = doubleClick(links, click, ui) { return outcome }

        for (index, link) in links.enumerated() where link.element != window {
            let above = links[(index + 1)...]
            guard let kind = link.kind else {
                // Its handle comes first, then the bar itself. A slider has a handle too.
                if link.role == "AXScrollBar", let point = click.point { return setBar(link.element, to: point, ui) }
                if pressableParts.contains(link.role), click.holding.isEmpty, ui.actions(link.element).contains(.press) { return press(link, "it", ui) }
                continue
            }
            if kind.takesText, !isOnPage, isNameOfRow(link, above, ui) { continue }
            guard link.isEnabled else { return .cannot("\(words(link.element, kind, ui).capitalizedFirst) is dimmed right now, so it can't be used.") }
            switch kind {
            case .password:
                return .cannot("That is a password field. What goes into it is for the user to type: ask them to do that part themselves.")
            case .textField, .textArea, .search, .comboBox:
                return focus(link.element, kind, click, ui)
            case .date:
                guard ui.set(link.element, .isFocused, .flag(true)) == nil else { return .cannot("The date field doesn't take the keyboard this way.") }
                return .done("Put the keyboard in \(words(link.element, kind, ui)). Type the date part by part.", typingInto: link.element)
            case .popUp, .menuButton:
                // On a web page, such a button mostly opens something on the page itself. One with a menu of the Mac's has
                // that in it, open or not.
                if isOnPage, click.holding.isEmpty, !hasMenu(link.element, ui), ui.actions(link.element).contains(.press) {
                    return press(link, words(link.element, kind, ui), ui)
                }
                return .opensMenu(link.element, words(link.element, kind, ui))
            case .slider:
                return setSlider(link.element, to: click.point, ui)
            case .stepper:
                return step(link.element, at: click.point, ui)
            case .row:
                // On a web page, a click on a row is a press: that is what opens a mail, say.
                if isOnPage, click.holding.isEmpty, let pressed = pressRow(link, ui) { return pressed }
                let outcome = select(link.element, kind, among: Array(above), click, ui)
                if case .cannot = outcome, !isOnPage, click.holding.isEmpty, let pressed = pressRow(link, ui) { return pressed }
                return outcome
            case .item:
                if ui.isSettable(link.element, .isSelected) { return select(link.element, kind, among: Array(above), click, ui) }
                guard ui.actions(link.element).contains(.press) else { continue }
                guard click.holding.isEmpty else { return .cannot(noModifiers) }
                return press(link, words(link.element, kind, ui), ui)
            case .button, .checkbox, .toggle, .radio, .tab, .option, .link, .disclosure, .color, .menuItem:
                guard click.holding.isEmpty else { return .cannot(noModifiers) }
                return press(link, words(link.element, kind, ui), ui)
            }
        }
        return .cannot("There is nothing at that spot that can be clicked without the pointer.")
    }

    /// How long something that is on or off gets to say what it is set to after a press, in seconds. Browsers, whose pages
    /// are in another process, say what it was for a moment.
    static let switchShows = 0.4

    /// Part of a web page can take a click without being called anything.
    private static let pressableParts: Set<String> = ["AXGroup", "AXImage", "AXCell", "AXHeading", "AXListItem", "AXStaticText"]

    /// The name in a row of a list is there to pick the row by, until it is being changed. On a web page, a field is one to write in.
    private static func isNameOfRow(_ field: ElementLink, _ above: ArraySlice<ElementLink>, _ ui: AppInterface) -> Bool {
        above.contains { $0.role == "AXRow" } && ui.value(field.element, .isFocused)?.flag != true
    }

    /// What a click on an element would press, by all that it is called: the part of a page that takes it, and the link or the button that this is in,
    /// which hears of it too. Such a part has no kind that says what a press does, so it counts as a link. Nothing is pressed to find out.
    static func pressed(by element: AppElement, in window: AppElement, _ ui: AppInterface) -> [WindowControl] {
        guard let links = ElementLink.chain(from: element, upTo: window, ui) else { return WindowReader.look(at: element, of: ui).map { [$0] } ?? [] }
        let isOnPage = links.contains { $0.role == "AXWebArea" }
        var pressed: [WindowControl] = [], hasPart = false
        func add(_ link: ElementLink, _ kind: ControlKind, _ name: String) {
            if !name.isEmpty { pressed.append(WindowControl(element: link.element, kind: kind, name: name, frame: .zero)) }
        }
        for (index, link) in links.enumerated() where link.element != window {
            switch link.kind {
            case .button?, .menuButton?, .menuItem?, .link?:
                hasPart = true
                guard link.isEnabled, let kind = link.kind else { continue }
                let name = name(of: link.element, ui)
                add(link, kind, name.isEmpty ? WindowReader.words(in: link.element, of: ui) : name)
            case nil, .item?:
                if link.kind == .item, ui.isSettable(link.element, .isSelected) { return pressed }
                guard !hasPart, pressableParts.contains(link.role), ui.actions(link.element).contains(.press) else { continue }
                hasPart = true
                let name = name(of: link.element, ui), words = WindowReader.words(in: link.element, of: ui)
                add(link, .link, name)
                if words != name { add(link, .link, words) }
            case .textField?, .textArea?, .search?, .comboBox?:
                if isOnPage || !isNameOfRow(link, links[(index + 1)...], ui) { return pressed }
            default: return pressed
            }
        }
        return pressed
    }

    private static func press(_ link: ElementLink, _ words: String, _ ui: AppInterface) -> Outcome {
        func setting() -> Double? { ui.value(link.element, .value)?.number }
        let isSwitched = link.kind?.isSwitched == true
        let before = isSwitched ? setting() : nil
        var trouble = ui.perform(link.element, .press)
        if trouble == .notPossible, link.role == "AXMenuItem" { trouble = ui.perform(link.element, .pick) }
        switch trouble {
        case nil:
            // What it is set to now says whether it took it. As it was, that says nothing: the list will tell.
            if isSwitched, ui.waits(switchShows, until: { setting() != before }), let on = setting() {
                return .done("Pressed \(words): it is \(on == 0 ? "off" : on == 1 ? "on" : "partly on") now.")
            }
            return .done("Pressed \(words).")
        // It took the press, and is busy with what comes of it, such as a dialog.
        case .noAnswer: return .done("Pressed \(words). The app is still busy with it.")
        case .gone: return .gone
        case .notPossible, .notAllowed: return .cannot("\(words.capitalizedFirst) doesn't take a press this way.")
        }
    }

    /// Presses a row, or the first of its cells that takes a press. Nil if none does.
    private static func pressRow(_ row: ElementLink, _ ui: AppInterface) -> Outcome? {
        let cells = (ui.value(row.element, .children)?.elements ?? []).prefix(8)
        guard let place = ([row.element] + cells).first(where: { ui.actions($0).contains(.press) }) else { return nil }
        return press(ElementLink(element: place), words(row.element, .row, ui), ui)
    }

    /// Whether a button has a menu of the Mac's in it.
    private static func hasMenu(_ button: AppElement, _ ui: AppInterface) -> Bool {
        (ui.value(button, .children)?.elements ?? []).prefix(8).contains { ui.value($0, .role)?.text == "AXMenu" }
    }

    // MARK: Double-clicks

    /// What a double-click or a triple-click comes to. Nil where one click does the same.
    private static func doubleClick(_ links: [ElementLink], _ click: Click, _ ui: AppInterface) -> Outcome? {
        let row = links.first { $0.kind == .row || $0.kind == .item }
        if let text = links.first(where: { $0.kind?.takesText == true }), row == nil || ui.value(text.element, .isFocused)?.flag == true {
            return nil    // selects words: see `focus`
        }
        guard click.holding.isEmpty else { return .cannot(noModifiers) }
        // What says that it can be opened: the thing itself, what it is in, or, for a row, something in it.
        var places = links.prefix { !["AXWindow", "AXSheet", "AXScrollArea", "AXWebArea", "AXTable", "AXOutline"].contains($0.role) }.map(\.element)
        if let row { places += parts(of: row.element, ui) }
        if let place = places.first(where: { ui.actions($0).contains(.open) }) {
            let name = name(of: row?.element ?? place, ui)
            switch ui.perform(place, .open) {
            case nil: return .done(name.isEmpty ? "Opened it." : "Opened “\(name)”.")
            case .noAnswer: return .done((name.isEmpty ? "Opened it." : "Opened “\(name)”.") + " The app is still busy with it.")
            case .gone: return .gone
            case .notPossible, .notAllowed: break
            }
        }
        guard let row, let kind = row.kind, let index = links.firstIndex(where: { $0.element == row.element }),
              case .done = select(row.element, kind, among: Array(links[(index + 1)...]), Click(), ui) else { return nil }
        return .cannot("Only selected \(words(row.element, kind, ui)): a double-click isn't possible without the pointer. To open it, try the app's menu, often File › Open, or press_key return.")
    }

    /// The first few things in a row.
    private static func parts(of row: AppElement, _ ui: AppInterface) -> [AppElement] {
        let cells = (ui.value(row, .children)?.elements ?? []).prefix(3)
        return cells + cells.flatMap { (ui.value($0, .children)?.elements ?? []).prefix(3) }
    }

    // MARK: Rows and items

    private static func select(_ row: AppElement, _ kind: ControlKind, among above: [ElementLink], _ click: Click, _ ui: AppInterface) -> Outcome {
        let words = words(row, kind, ui)
        let table = above.first { ["AXTable", "AXOutline", "AXList", "AXGrid", "AXBrowser"].contains($0.role) }?.element
        let takesRows = table.map { ui.isSettable($0, .selectedRows) } ?? false
        var wanted = true
        let trouble: ElementTrouble?
        if !click.holding.isEmpty {
            guard click.holding.isSubset(of: [.command, .shift]), let table, takesRows,
                  var selected = ui.value(table, .selectedRows)?.elements else {
                return .cannot("Only one \(kind.words) at a time can be selected this way in this list.")
            }
            if click.holding.contains(.shift), let rows = ui.value(table, .rows)?.elements, let to = rows.firstIndex(of: row),
               let from = selected.compactMap(rows.firstIndex(of:)).min() {
                selected = Array(rows[min(from, to)...max(from, to)])
            } else if let index = selected.firstIndex(of: row) {
                selected.remove(at: index)
                wanted = false
            } else {
                selected.append(row)
            }
            trouble = ui.set(table, .selectedRows, .elements(selected))
        } else if let table, takesRows {
            trouble = ui.set(table, .selectedRows, .elements([row]))
        } else {
            trouble = ui.set(row, .isSelected, .flag(true))
        }
        switch trouble {
        case .gone: return .gone
        case .noAnswer: return .noAnswer
        case .notPossible, .notAllowed: return .cannot("\(words.capitalizedFirst) can't be selected this way.")
        case nil: break
        }
        // The keys that follow, such as Return, are meant for the list then.
        if let table { _ = ui.set(table, .isFocused, .flag(true)) }
        guard ui.value(row, .isSelected)?.flag != !wanted else { return .cannot("\(words.capitalizedFirst) didn't take the selection.") }
        return .done(wanted ? "Selected \(words)." : "Took \(words) out of the selection.")
    }

    // MARK: Sliders, steppers and bars

    /// How far along something a point is, from 0 to 1.
    private static func share(_ point: CGPoint, along frame: CGRect, isVertical: Bool, fromTop: Bool) -> Double {
        guard frame.width > 0, frame.height > 0 else { return 0 }
        let share = isVertical ? (point.y - frame.minY) / frame.height : (point.x - frame.minX) / frame.width
        let kept = min(max(Double(share), 0), 1)
        return isVertical && !fromTop ? 1 - kept : kept
    }

    private static func isVertical(_ element: AppElement, _ frame: CGRect, _ ui: AppInterface) -> Bool {
        ui.value(element, .orientation)?.text.map { $0 == "AXVerticalOrientation" } ?? (frame.height > frame.width)
    }

    private static func setSlider(_ slider: AppElement, to point: CGPoint?, _ ui: AppInterface) -> Outcome {
        let words = words(slider, .slider, ui)
        guard let point else { return .cannot("To set \(words), click it by x and y, at the place on it that you want.") }
        guard let facts = try? ui.values(slider, [.position, .size, .minimum, .maximum]).get(), let frame = AppInterface.frame(facts),
              ui.isSettable(slider, .value) else { return .cannot("\(words.capitalizedFirst) can't be set this way.") }
        let low = facts[.minimum]?.number ?? 0, high = facts[.maximum]?.number ?? 1
        let value = low + (high - low) * share(point, along: frame, isVertical: isVertical(slider, frame, ui), fromTop: false)
        switch ui.set(slider, .value, .number(value)) {
        case nil: break
        case .gone: return .gone
        case .noAnswer: return .noAnswer
        case .notPossible, .notAllowed: return .cannot("\(words.capitalizedFirst) can't be set this way.")
        }
        let now = WindowReader.look(at: slider, of: ui)?.value
        return .done("Set \(words)" + (now.map { " to \($0)." } ?? "."))
    }

    private static func step(_ stepper: AppElement, at point: CGPoint?, _ ui: AppInterface) -> Outcome {
        guard let point, let frame = ui.frame(stepper) else {
            return .cannot("To use the stepper, click it by x and y, on its upper or its lower arrow.")
        }
        let up = point.y < frame.midY
        switch ui.perform(stepper, up ? .increment : .decrement) {
        case nil: return .done("Stepped it \(up ? "up" : "down")" + (WindowReader.look(at: stepper, of: ui)?.value.map { ": it is \($0) now." } ?? "."))
        case .gone: return .gone
        case .noAnswer: return .noAnswer
        case .notPossible, .notAllowed: return .cannot("The stepper can't be used this way.")
        }
    }

    private static func setBar(_ bar: AppElement, to point: CGPoint, _ ui: AppInterface) -> Outcome {
        guard let frame = ui.frame(bar), ui.isSettable(bar, .value) else { return .cannot("That scroll bar can't be moved this way. Use scroll.") }
        let share = share(point, along: frame, isVertical: isVertical(bar, frame, ui), fromTop: true)
        switch ui.set(bar, .value, .number(share)) {
        case nil: return .done("Scrolled there.")
        case .gone: return .gone
        case .noAnswer: return .noAnswer
        case .notPossible, .notAllowed: return .cannot("That scroll bar can't be moved this way. Use scroll.")
        }
    }

    // MARK: Text

    /// Puts the caret into a text, or selects a part of it: a word for two clicks, a line for three.
    private static func focus(_ element: AppElement, _ kind: ControlKind, _ click: Click, _ ui: AppInterface) -> Outcome {
        let words = words(element, kind, ui)
        let trouble = ui.set(element, .isFocused, .flag(true))
        if trouble == .gone { return .gone }
        if trouble == .noAnswer { return .noAnswer }
        let takesCaret = ui.isSettable(element, .selectedRange)
        guard trouble == nil || takesCaret || ui.isSettable(element, .value) else {
            return .cannot("\(words.capitalizedFirst) doesn't take the keyboard this way.")
        }
        guard takesCaret else { return .done("Put the keyboard in \(words).", typingInto: element) }
        let text = ui.value(element, .value)?.text ?? ""
        let length = ui.value(element, .characterCount)?.count ?? text.utf16.count
        guard length > 0 else { return .done("Put the caret in \(words), which is empty.", typingInto: element) }

        let clicked = click.point.flatMap { place(of: $0, in: element, length: length, ui) }
        var selection = NSRange(location: clicked ?? length, length: 0)
        var said = "Put the caret in \(words), " + (clicked == nil || clicked == length ? "at the end of its text." : "where you clicked.")
        var isAll = true
        if click.times >= 2 {
            let isWord = click.times == 2
            // Without a place, there is only one word it can be about if the text has only one.
            let part = isWord ? clicked.map { TextPlace.word(in: text, at: $0) } ?? TextPlace.onlyWord(of: text)
                : kind == .textArea ? clicked.flatMap { TextPlace.line(in: text, at: $0) } : NSRange(location: 0, length: length)
            if let part, part.length > 0 {
                selection = part
                said = "Selected \(isWord ? "the word there" : kind == .textArea ? "the line there" : "all the text") in \(words). Typing replaces it."
            } else {
                // Never all of it instead: what is typed next would take the place of a whole letter.
                isAll = part != nil
                said += isAll ? " That line is empty." : " There is no \(isWord ? "word" : "line") there that can be told, so nothing is selected: press cmd+a if you mean all of the text."
            }
        }
        guard ui.set(element, .selectedRange, .range(selection)) == nil else {
            let said = "Put the keyboard in \(words). Where its caret is can't be told."
            return click.times < 2 ? .done(said, typingInto: element) : .partly(said, typingInto: element)
        }
        return isAll ? .done(said, typingInto: element) : .partly(said, typingInto: element)
    }

    /// Which place in a text a point of the screen is at, if the app can tell.
    private static func place(of point: CGPoint, in element: AppElement, length: Int, _ ui: AppInterface) -> Int? {
        guard let range = ui.ask(element, .rangeAtPoint, .point(point))?.range, range.location >= 0, range.location <= length else { return nil }
        // Some apps answer with the beginning whatever they are asked: so where that character is is asked as well.
        let checked = NSRange(location: min(range.location, max(length - 1, 0)), length: 1)
        if let bounds = ui.ask(element, .boundsOfRange, .range(checked))?.rect, bounds.height > 0,
           point.y < bounds.minY - bounds.height || point.y > bounds.maxY + bounds.height { return nil }
        return range.location
    }

    /// Selects from one point of a text to another, as dragging over it does.
    static func selectText(from start: CGPoint, to end: CGPoint, in window: AppElement, _ ui: AppInterface) -> Outcome {
        func text(at point: CGPoint) -> (AppElement, ControlKind)? {
            element(at: point, in: window, ui).flatMap { ElementLink.chain(from: $0, upTo: window, ui) }?
                .lazy.compactMap { link in link.kind.flatMap { $0.takesText ? (link.element, $0) : nil } }.first
        }
        if let from = element(at: start, in: window, ui).flatMap({ ElementLink.chain(from: $0, upTo: window, ui) })?.first(where: { $0.kind == .slider }) {
            return setSlider(from.element, to: end, ui)
        }
        guard let (field, kind) = text(at: start), let other = text(at: end), other.0 == field else {
            return .cannot("Dragging needs the pointer, which is the user's. This way, only a slider can be moved and text in one field selected.")
        }
        // Many a field only takes a selection once it has the keyboard.
        _ = ui.set(field, .isFocused, .flag(true))
        guard ui.isSettable(field, .selectedRange) else { return .cannot("The text there can't be selected this way.") }
        let length = ui.value(field, .characterCount)?.count ?? (ui.value(field, .value)?.text ?? "").utf16.count
        guard let from = place(of: start, in: field, length: length, ui), let to = place(of: end, in: field, length: length, ui) else {
            return .cannot("The app doesn't say which part of its text is there, so it can't be selected this way.")
        }
        guard ui.set(field, .selectedRange, .range(NSRange(location: min(from, to), length: abs(to - from)))) == nil else {
            return .cannot("The text there can't be selected this way.")
        }
        return .done("Selected \(abs(to - from)) characters in \(words(field, kind, ui)). Typing replaces them.", typingInto: field)
    }
}

extension String {
    /// With a capital first letter, for the beginning of a sentence.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
