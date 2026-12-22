import Foundation

// “Teach Wingsuit…”: the user does a task once while Wingsuit watches, and Claude writes it up as a
// saved request. This is what Wingsuit notes meanwhile: steps, such as a click on a button, by the
// button's name. All of it is kept in memory only, and forgotten once the request is saved or the
// user cancels. None of it ever goes into the log.

enum TeachLimits {
    /// Watching ends by itself after this long, in seconds.
    static let seconds = 600.0
    /// It ends after this many steps too: more would hardly make one clear request.
    static let steps = 100
    /// The most small pictures that go to Claude with the notes.
    static let pictures = 8
    /// The longest name of a control or a window that is kept, in characters.
    static let name = 60
    /// The most of one text the user typed that is kept, in characters.
    static let text = 4000
}

// MARK: - What was clicked

/// What Accessibility says about one element on the screen.
struct ElementFacts: Equatable, Sendable {
    var role = ""
    var subrole = ""
    var title = ""
    /// What it is called for people who can't see it.
    var label = ""
    /// The text beside it that is its title, such as “Subject:” before a text field.
    var titleText = ""
    var placeholder = ""
    var help = ""
    /// What macOS calls this kind of element, in the app's language, such as “button”.
    var roleDescription = ""
    /// The words it shows, of a text that can't be typed in, or of a name in a list. Never what is in a text field otherwise.
    var words = ""
    /// Words found inside it, such as those of a row in a list.
    var inside: [String] = []
    /// The file it stands for, as in the Finder.
    var filename = ""
    /// It has the keyboard.
    var isFocused = false
    /// It is part of a web page.
    var isWeb = false
    /// A web page that can be written in as a whole, such as the body of a message.
    var isEditablePage = false
    /// A text field that is only the name of something in a list; see `TaughtControl.nameInList`.
    var isNameInList = false
}

/// How a control stands once it has been used: that is what counts the next time, and not the click.
enum ControlState: Equatable, Sendable {
    case on, off, mixed
    /// Of a disclosure triangle.
    case open, closed
    /// What a slider, a stepper or a pop-up menu is set to, such as “40%” or “Large”.
    case value(String)
}

/// A button, a menu item, a text field: what the user clicked or typed in, by its name.
struct TaughtControl: Equatable, Sendable {
    enum Kind: String, Sendable {
        case button, closeButton, minimizeButton, fullScreenButton, checkbox, toggle, option, tab, popUpMenu, menuButton
        case menuBarItem, menuItem, menuBarIcon, dockIcon, link, textField, searchField, slider, stepper, disclosure
        case item, picture, text

        /// As the notes for Claude say it.
        var words: String {
            switch self {
            case .button: return "button"
            case .closeButton: return "window’s close button"
            case .minimizeButton: return "window’s minimize button"
            case .fullScreenButton: return "window’s full screen button"
            case .checkbox: return "checkbox"
            case .toggle: return "switch"
            case .option: return "option"
            case .tab: return "tab"
            case .popUpMenu: return "pop-up menu"
            case .menuButton: return "menu button"
            case .menuBarItem: return "menu"
            case .menuItem: return "menu item"
            case .menuBarIcon: return "menu bar icon"
            case .dockIcon: return "Dock icon"
            case .link: return "link"
            case .textField: return "text field"
            case .searchField: return "search field"
            case .slider: return "slider"
            case .stepper: return "stepper"
            case .disclosure: return "disclosure triangle"
            case .item: return "item"
            case .picture: return "picture"
            case .text: return "text"
            }
        }

        /// A click on it opens a menu, and what is chosen there is what counts.
        var opensMenu: Bool { [.menuBarItem, .popUpMenu, .menuButton].contains(self) }
        /// One of the three buttons in a window's corner, which need no name.
        var isWindowButton: Bool { [.closeButton, .minimizeButton, .fullScreenButton].contains(self) }
        /// Only shown, not made for clicking: something around it that is counts for more.
        var isPassive: Bool { [.item, .picture, .text].contains(self) }
        var isTextField: Bool { self == .textField || self == .searchField }
        /// A click can change how it stands.
        var hasState: Bool { [.checkbox, .toggle, .option, .slider, .stepper, .popUpMenu, .disclosure].contains(self) }
        /// What is offered while a text is typed is one of these, as a rule.
        var canBeOffered: Bool { [.item, .text, .picture, .link, .menuItem, .option].contains(self) }
    }

    var kind: Kind
    /// On one line, not too long. Empty if it has none.
    var name = ""
    /// For a menu item: the menus it is in, the outermost first, such as “File” and “Export”.
    var menus: [String] = []

    var hasName: Bool { !name.isEmpty || kind.isWindowButton }
}

extension TaughtControl {
    /// How far up from what is at the spot something made for clicking is looked for: the words on a
    /// button are an element of their own, inside the button.
    static let reach = 7

    /// The control at a spot on the screen. `chain`: the elements there, from the innermost out.
    /// Nil if there is nothing there with a name or a use of its own, such as a window's background.
    init?(chain: [ElementFacts]) {
        let kinds = chain.prefix(Self.reach).map { Self.kind($0) }
        let made = kinds.firstIndex { $0.map { !$0.isPassive } ?? false }
        // Everything in a page that is written in is what the user wrote, however deep it is.
        if made == nil, let page = chain.first(where: \.isEditablePage) {
            kind = .textField
            name = Self.name(of: page, kind: .textField, inside: [])
            return
        }
        let items = kinds.indices.filter { kinds[$0] == .item }
        let item = items.first { !chain[$0].filename.isEmpty } ?? items.first { !Self.name(of: chain[$0], kind: .item, inside: chain[..<$0]).isEmpty } ?? items.first
        guard let index = made ?? item ?? kinds.firstIndex(where: { $0 != nil }), let kind = kinds[index] else { return nil }
        self.kind = kind
        name = kind.isWindowButton ? "" : Self.name(of: chain[index], kind: kind, inside: chain[..<index])
        // Something without a name that is only shown says nothing at all.
        if kind.isPassive, name.isEmpty { return nil }
        guard kind == .menuItem else { return }
        // Its menus are further out: each menu item in the way opens the one before.
        for facts in chain[(index + 1)...] {
            guard let outer = Self.kind(facts), outer == .menuItem || outer.opensMenu else { continue }
            let title = Self.name(of: facts, kind: outer, inside: [])
            if !title.isEmpty { menus.insert(title, at: 0) }
            if outer != .menuItem { break }
        }
    }

    /// Where in the chain there is the name of something in a list, if it is a text field: that is how lists show names that
    /// can be changed, such as those of files. What it holds is then what was clicked, unless it has the keyboard, and the
    /// user is changing it. Not in a web page, where a field in a table is one to type in.
    static func nameInList(in chain: [ElementFacts]) -> Int? {
        guard let index = chain.prefix(reach).firstIndex(where: { kind($0) != nil }) else { return nil }
        let field = chain[index]
        guard field.role == "AXTextField", field.subrole.isEmpty, !field.isFocused, !field.isWeb else { return nil }
        let around = chain[(index + 1)...].prefix { !["AXWindow", "AXSheet", "AXPopover", "AXWebArea"].contains($0.role) }
        return around.contains { ["AXRow", "AXCell", "AXOutline", "AXTable", "AXList", "AXBrowser", "AXGrid"].contains($0.role) } ? index : nil
    }

    /// What kind of control an element is, from its role. Nil for one that only holds others.
    static func kind(_ facts: ElementFacts) -> Kind? {
        if facts.isNameInList { return .item }
        if facts.isEditablePage { return .textField }
        switch facts.role {
        case "AXButton":
            switch facts.subrole {
            case "AXCloseButton": return .closeButton
            case "AXMinimizeButton": return .minimizeButton
            case "AXFullScreenButton", "AXZoomButton": return .fullScreenButton
            case "AXToggle", "AXSwitch": return .toggle
            case "AXIncrementArrow", "AXDecrementArrow": return nil    // half of a stepper, which is what it is known by
            default: return .button
            }
        case "AXCheckBox": return ["AXToggle", "AXSwitch"].contains(facts.subrole) ? .toggle : .checkbox
        case "AXSwitch": return .toggle
        case "AXRadioButton": return facts.subrole == "AXTabButton" ? .tab : .option
        case "AXPopUpButton": return .popUpMenu
        case "AXMenuButton": return .menuButton
        case "AXMenuBarItem": return facts.subrole == "AXMenuExtra" ? .menuBarIcon : .menuBarItem
        case "AXMenuItem": return .menuItem
        case "AXDockItem": return .dockIcon
        case "AXLink": return .link
        case "AXTextField", "AXTextArea", "AXComboBox", "AXDateField", "AXTimeField":
            return facts.subrole == "AXSearchField" ? .searchField : .textField
        case "AXSlider": return .slider
        case "AXIncrementor": return .stepper
        case "AXDisclosureTriangle": return .disclosure
        case "AXRow", "AXCell": return .item
        case "AXImage": return .picture
        case "AXStaticText", "AXHeading": return .text
        default: return nil
        }
    }

    /// Whether an element with this role and subrole hides what is typed in it.
    static func isSecure(role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    private static func name(of facts: ElementFacts, kind: Kind, inside chain: ArraySlice<ElementFacts>) -> String {
        var candidates = [facts.title, facts.label, facts.titleText, facts.placeholder]
        // What is in a text field is the user's, not its name.
        if !kind.isTextField {
            // A file goes by its name, whatever else is said of it.
            candidates.insert(contentsOf: [facts.filename] + (facts.isNameInList ? [facts.words] : []), at: 0)
            candidates += [facts.words] + facts.inside
            // The words clicked on, inside the button or the link they belong to.
            candidates += chain.flatMap { [$0.title, $0.label, $0.words] }
        }
        candidates.append(facts.help)
        let kindName = facts.roleDescription.lowercased()
        return candidates.lazy.map { TeachWording.cleaned($0) }.first { !$0.isEmpty && $0.lowercased() != kindName } ?? ""
    }
}

// MARK: - Where

/// The app and window something was done in, and the web page, if it is one.
struct TaughtPlace: Equatable, Sendable {
    var app = ""
    var bundleID: String?
    var window = ""
    /// The page's address, without what follows a “?” or “#”: that can hold what was searched for, or a key.
    var page = ""

    func isSameApp(as other: TaughtPlace) -> Bool {
        if let bundleID, let theirs = other.bundleID { return bundleID == theirs }
        return app == other.app
    }

    /// The part of a web address worth noting. Empty for anything that isn't a page on the web.
    static func page(from address: String) -> String {
        guard var parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.isEmpty == false else { return "" }
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        let page = parts.string ?? ""
        // An address this long names nothing a person would.
        return page.count <= 200 ? page : site(of: page)
    }

    /// Only the site of a page.
    static func site(of page: String) -> String {
        guard let parts = URLComponents(string: page), let host = parts.host else { return "" }
        return "\(parts.scheme ?? "https")://\(host)/"
    }
}

// MARK: - Steps

enum TaughtButton: String, Sendable {
    case left, right, middle
}

enum TaughtDirection: String, Sendable {
    case up, down, left, right
}

/// One thing the user did.
struct TaughtStep: Equatable, Identifiable, Sendable {
    enum Action: Equatable, Sendable {
        case click(TaughtControl?, button: TaughtButton, times: Int, held: [KeyModifier])
        /// An item of a menu, with the menus it is in before it. `of`: the control whose menu it is, if it isn't the menu bar's.
        case menu([String], of: TaughtControl?)
        case drag(TaughtControl?, to: TaughtControl?, in: TaughtPlace)
        /// Typed a text, which `TeachNotes.texts` holds under this number.
        case typing(Int, in: TaughtControl?)
        /// A shortcut or a single key, as macOS writes it.
        case key(String, times: Int)
        /// Typed a few letters in a list, which chose this.
        case found(TaughtControl?)
        case scroll(TaughtDirection)
        /// The app came to the front. `opened`: it wasn't running before.
        case appeared(opened: Bool)
    }

    /// For something done with the mouse, the number of the press it began with.
    var id: Int
    var action: Action
    var place: TaughtPlace
    /// For a press in a text field, which one that is: `TaughtField.id`.
    var field: Int?
    /// How the control stood a moment later.
    var result: ControlState?
    /// Where a password was typed before, and may still be: made readable, it could be in a picture.
    var secrets: [TaughtPlace] = []
}

/// A text the user typed. They say what becomes of it before anything goes to Claude.
struct TaughtText: Equatable, Identifiable, Sendable {
    enum Use: String, CaseIterable, Sendable {
        case sameEachTime, askEachTime

        var title: String {
            switch self {
            case .sameEachTime: return "Use this text each time"
            case .askEachTime: return "Ask me each time"
            }
        }
    }

    let id: Int
    /// Nil: Wingsuit couldn't tell what kind of field it was typed in, so it didn't keep it.
    var text: String?
    var field: TaughtControl?
    var place: TaughtPlace
    var use: Use
    /// The typing it began with, and the field, to tell when the user goes on writing it.
    var typing: TaughtTyping?
    /// Keys pressed on the way that change how a text looks, such as ⌘B.
    var looks: [String] = []

    init(id: Int, text: String?, field: TaughtControl?, place: TaughtPlace) {
        self.id = id
        self.text = text
        self.field = field
        self.place = place
        use = text.map { Self.looksPrivate($0, in: field) } ?? true ? .askEachTime : .sameEachTime
    }

    /// A card number, or something typed in a field for a code or a PIN. Such a thing shouldn't end up in a saved
    /// request unless the user says so.
    static func looksPrivate(_ text: String, in field: TaughtControl?) -> Bool {
        let name = words(of: field?.name ?? "")
        return isCardNumber(text) || isForPassword(field) || privateFields.contains { name.contains(" \($0) ") } || isCode(text, in: name)
    }

    /// “482 913” in a field for the code from a phone or a mail, by whatever name: “Enter code”, “Bestätigungscode”, “Entrez les 6 chiffres”.
    private static func isCode(_ text: String, in name: String) -> Bool {
        guard text.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }), (4...8).contains(text.filter(\.isNumber).count) else { return false }
        return (name.contains("code ") || name.contains(" chiffres ")) && !otherCodes.contains(where: name.contains)
    }
    /// Codes that are the same each time, or no secret: how the words for them begin or end.
    private static let otherCodes = ["post", "zip", "area", "country", "dial", "promo", "prod", "barcode"]

    /// Whether a field is for a password, by its name. It is an ordinary one while the user has the password shown.
    static func isForPassword(_ field: TaughtControl?) -> Bool {
        let name = words(of: field?.name ?? "")
        return passwords.contains { name.contains(" \($0) ") } || wholePasswordNames.contains { name == " \($0) " }
            || passwordSigns.contains(where: name.contains)
    }

    /// Its words in small letters, without accents, each with a space before and after it.
    private static func words(of name: String) -> String {
        " " + name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) }).joined(separator: " ") + " "
    }

    private static let passwords = [
        "password", "passphrase", "mot de passe", "passwort", "kennwort", "contrasena", "clave de acceso", "senha", "palavra passe", "wachtwoord",
        "losenord", "adgangskode", "kodeord", "passord", "salasana", "hasło", "haslo", "heslo", "jelszo", "sifre", "parola d ordine", "lozinka", "пароль",
        "κωδικος προσβασης", "סיסמה", "mat khau", "kata sandi",
    ]
    /// Words that can mean something else beside others.
    private static let wholePasswordNames = ["parola", "clave", "pwd", "pass"]
    /// In languages that write without spaces.
    private static let passwordSigns = ["パスワード", "密码", "密碼", "口令", "비밀번호", "암호", "รหัสผ่าน", "كلمة المرور", "كلمة السر"]

    private static let privateFields = [
        "pin", "nip", "cvc", "cvv", "csc", "otp", "passcode", "security code", "verification code", "one time code",
        "card number", "code de securite", "code de verification", "numero de carte",
    ]

    /// 13 to 19 digits, in groups or not, whose last one checks the others (Luhn's sum).
    private static func isCardNumber(_ text: String) -> Bool {
        guard text.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" || $0.isNewline }) else { return false }
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, digit in
            digit.offset % 2 == 0 ? sum + digit.element : sum + (digit.element > 4 ? digit.element * 2 - 9 : digit.element * 2)
        }
        return sum % 10 == 0
    }
}

/// One go at typing in a text field.
struct TaughtTyping: Equatable, Sendable {
    var number: Int
    /// `TaughtField.id`.
    var field: Int
    /// It was typed on where Return or Tab leads on from. If a password field turns up next, it was meant for that.
    var mayBePassword = false
}

/// Something the user did, once what it was done to is known.
indirect enum TaughtEvent: Equatable, Sendable {
    /// A mouse button went down. `press` numbers it. `field`: the text field it was in, if it was.
    case pressed(Int, on: TaughtControl?, button: TaughtButton, times: Int, held: [KeyModifier], in: TaughtPlace, field: Int? = nil)
    /// The button of that press came up somewhere else.
    case dropped(Int, on: TaughtControl?, in: TaughtPlace)
    /// Typed a text; nil if it wasn't kept.
    case typed(String?, field: TaughtControl?, in: TaughtPlace, by: TaughtTyping? = nil)
    /// Typed in the field of an earlier text again. If the user had only put the caret somewhere else, that text is now the
    /// one given for the typing it began with, by its number. If they did anything else in between, this is something of its own.
    case typedMore([Int: String], then: [TaughtEvent], otherwise: [TaughtEvent])
    /// Typed a few letters in a list, which chose this.
    case found(TaughtControl?, in: TaughtPlace)
    /// Typed a password. Nothing of it is known here, only where.
    case secret(in: TaughtPlace)
    case key(String, times: Int, in: TaughtPlace)
    case scrolled(TaughtDirection, in: TaughtPlace)
    case appeared(TaughtPlace, opened: Bool)
}

/// What the user has done so far, as steps: single clicks and keys are put together as they come.
struct TeachNotes: Equatable, Sendable {
    private(set) var steps: [TaughtStep] = []
    private(set) var texts: [TaughtText] = []
    /// Steps that didn't begin with a press of the mouse are numbered down from here.
    private var lastOwnID = 0

    var isFull: Bool { steps.count >= TeachLimits.steps }

    mutating func note(_ event: TaughtEvent) {
        switch event {
        case .pressed(let press, let control, let button, let times, let held, let place, let field):
            pressed(press, on: control, button: button, times: times, held: held, in: place, field: field)
        case .dropped(let press, let control, let place):
            dropped(press, on: control, in: place)
        case .typed(let text, let field, let place, let typing):
            if let text, text.isEmpty { return }
            let id = (texts.last?.id ?? 0) + 1
            guard add(.typing(id, in: field), in: place) else { return }
            var kept = TaughtText(id: id, text: text.map(Self.kept), field: field, place: place)
            kept.typing = typing
            texts.append(kept)
        case .typedMore(let texts, let then, let otherwise):
            (goOn(with: texts) ? then : otherwise).forEach { note($0) }
        case .found(let control, let place):
            add(.found(control), in: place)
        case .secret(let place):
            secret(in: place)
        case .key(let name, let times, var place):
            // Where the keyboard is now can be the window that the key has just opened. It was pressed in the one before.
            if let last = steps.last, last.place.isSameApp(as: place), !last.place.window.isEmpty { place = last.place }
            if let last = steps.last, case .key(name, let earlier) = last.action, last.place.isSameApp(as: place) {
                steps[steps.count - 1].action = .key(name, times: earlier + times)
            } else {
                add(.key(name, times: times), in: place)
            }
        case .scrolled(let direction, let place):
            // Up and down again on the way to something is one step.
            if let last = steps.last, case .scroll = last.action, last.place.isSameApp(as: place) {
                steps[steps.count - 1].action = .scroll(direction)
            } else {
                add(.scroll(direction), in: place)
            }
        case .appeared(let place, let opened):
            appeared(place, opened: opened)
        }
    }

    private static func kept(_ text: String) -> String { String(text.prefix(TeachLimits.text)) }

    @discardableResult
    private mutating func add(_ action: TaughtStep.Action, id: Int? = nil, in place: TaughtPlace, field: Int? = nil) -> Bool {
        guard !isFull else { return false }
        if id == nil { lastOwnID -= 1 }
        steps.append(TaughtStep(id: id ?? lastOwnID, action: action, place: place, field: field, secrets: secretsLeft(at: place)))
        return true
    }

    // MARK: Writing on

    /// The user typed on in the field of the last text. Returns false if they did anything in between but put the caret
    /// somewhere else, or change how the text looks. `texts`: what it is now, by the typing it began with.
    private mutating func goOn(with texts: [Int: String]) -> Bool {
        guard let index = self.texts.indices.last, let typing = self.texts[index].typing, let now = texts[typing.number],
              let step = steps.lastIndex(where: { if case .typing(self.texts[index].id, _) = $0.action { return true } else { return false } }),
              steps[(step + 1)...].allSatisfy({ Self.isWriting($0, in: typing.field) }) else { return false }
        for between in steps[(step + 1)...] {
            if case .key(let name, _) = between.action, TeachWording.keysForLooks.contains(name), !self.texts[index].looks.contains(name) {
                self.texts[index].looks.append(name)
            }
        }
        steps.removeSubrange((step + 1)...)
        let former = self.texts[index]
        guard now.contains(where: { !$0.isWhitespace }) else {
            // All of it was taken back again.
            steps.remove(at: step)
            self.texts.remove(at: index)
            return true
        }
        self.texts[index] = TaughtText(id: former.id, text: Self.kept(now), field: former.field, place: former.place)
        self.texts[index].typing = former.typing
        self.texts[index].looks = former.looks
        return true
    }

    /// Whether something done between two goes at the same text is part of writing it.
    private static func isWriting(_ step: TaughtStep, in field: Int) -> Bool {
        switch step.action {
        case .click(_, button: .left, _, _), .drag: return step.field == field
        case .key(let name, _): return TeachWording.keysForWriting.contains(name) || TeachWording.keysForLooks.contains(name)
        case .scroll: return true
        case .click, .menu, .typing, .found, .appeared: return false
        }
    }

    // MARK: Passwords

    /// Where a password was typed, for as long as nothing says that its window shows something else.
    private var secrets: [TaughtPlace] = []

    private mutating func secret(in place: TaughtPlace) {
        var place = place
        // While it was typed, nothing was asked, not even which window it was in. The user was there before, as a rule.
        if place.window.isEmpty, place.page.isEmpty, let last = steps.last(where: { $0.place.isSameApp(as: place) }) { place = last.place }
        // Letters pressed right before, where there was no field yet, were the beginning of it.
        while let last = steps.last, case .key(let name, _) = last.action, name.count == 1, last.place.isSameApp(as: place) { steps.removeLast() }
        // So was a text typed on in the field before, while its page was on the way.
        if let index = texts.indices.last, texts[index].typing?.mayBePassword == true, texts[index].place.isSameApp(as: place),
           let last = steps.last(where: { if case .key = $0.action { return false } else { return true } }), case .typing(texts[index].id, _) = last.action {
            let text = texts[index]
            texts[index] = TaughtText(id: text.id, text: nil, field: text.field, place: text.place)
            texts[index].typing = text.typing
        }
        guard !secrets.contains(place) else { return }
        secrets.append(place)
    }

    /// The places with a password that a picture taken now could show.
    private mutating func secretsLeft(at place: TaughtPlace) -> [TaughtPlace] {
        if !place.window.isEmpty || !place.page.isEmpty {
            for index in secrets.indices.reversed() where secrets[index].isSameApp(as: place) {
                let secret = secrets[index]
                if secret.window.isEmpty, secret.page.isEmpty {
                    secrets[index] = place    // the first that is known of where it was
                } else if !secret.page.isEmpty, !place.page.isEmpty {
                    if secret.page != place.page { secrets.remove(at: index) }
                } else if !secret.window.isEmpty, !place.window.isEmpty, secret.window != place.window {
                    secrets.remove(at: index)
                }
            }
        }
        return secrets
    }

    // MARK: What was used

    /// How the control of a press stood a moment later. `press`: that press or, for a pop-up menu, the one in it. Where that
    /// went by unseen, how the menu stands says what was chosen. Returns false if there is no such step yet.
    @discardableResult
    mutating func setResult(_ state: ControlState, ofPress press: Int) -> Bool {
        guard let index = steps.lastIndex(where: { $0.id == press }) else { return false }
        switch steps[index].action {
        case .click(let control?, .left, _, _), .drag(let control?, _, _):
            if control.kind == .popUpMenu {
                if case .value(let name) = state { steps[index].action = .menu([name], of: control) }
            } else if control.kind.hasState {
                steps[index].result = state
            }
        case .menu(let path, let owner?) where path.isEmpty:
            if case .value(let name) = state { steps[index].action = .menu([name], of: owner) }
        default:
            break
        }
        return true
    }

    /// What was pressed turns out to be something else: the name in a list that the user is changing now, say.
    mutating func setControl(_ control: TaughtControl?, field: Int?, ofPress press: Int) {
        guard let index = steps.lastIndex(where: { $0.id == press }), case .click(_, let button, let times, let held) = steps[index].action else { return }
        steps[index].action = .click(control, button: button, times: times, held: held)
        steps[index].field = field
    }

    private mutating func pressed(_ press: Int, on control: TaughtControl?, button: TaughtButton, times: Int,
                                  held: [KeyModifier], in place: TaughtPlace, field: Int?) {
        if let control, control.kind == .menuItem {
            return chose(control, id: press, in: place)
        }
        // The second press of a double-click makes one step with the first, which named what was there before it.
        if times > 1, let last = steps.last, last.place.isSameApp(as: place),
           case .click(let first, button, let earlier, held) = last.action, earlier < times {
            steps[steps.count - 1].id = press
            steps[steps.count - 1].action = .click(first ?? control, button: button, times: min(times, 3), held: held)
            return
        }
        add(.click(control, button: button, times: min(max(times, 1), 3), held: held), id: press, in: place, field: field)
    }

    /// An item of a menu was chosen. The clicks that opened the menus on the way there are part of it.
    private mutating func chose(_ item: TaughtControl, id: Int?, in place: TaughtPlace) {
        let path = item.menus + [item.name].filter { !$0.isEmpty }
        var owner: TaughtControl?
        loop: while let last = steps.last, last.place.isSameApp(as: place) {
            switch last.action {
            case .click(let control?, .left, _, _) where control.kind.opensMenu:
                // The menu bar's menu is in the path already; a pop-up menu goes by its own name.
                if control.kind != .menuBarItem { owner = control }
            case .menu(let earlier, let of) where path.count > earlier.count && Array(path.prefix(earlier.count)) == earlier:
                owner = owner ?? of
            default:
                break loop
            }
            steps.removeLast()
        }
        // A pop-up menu's name may be in the path too, as the outermost menu.
        var names = path
        if let owner, names.count > 1, names.first == owner.name { names.removeFirst() }
        add(.menu(names, of: owner), id: id, in: place)
    }

    /// A press that ended somewhere else: a drag, or a menu held open until the pointer was on an item.
    private mutating func dropped(_ press: Int, on control: TaughtControl?, in place: TaughtPlace) {
        guard let index = steps.lastIndex(where: { $0.id == press }), case .click(let from, let button, _, _) = steps[index].action else { return }
        if let control, control.kind == .menuItem, button == .right || from?.kind.opensMenu == true {
            // Right-clicked and let go on an item: the click that opened the menu stays, as it says what the menu is of.
            if button == .left { steps.remove(at: index) }
            chose(control, id: button == .left ? press : nil, in: place)
            if button == .left, let from, from.kind != .menuBarItem, let last = steps.indices.last,
               case .menu(let path, nil) = steps[last].action {
                steps[last].action = .menu(path.first == from.name && path.count > 1 ? Array(path.dropFirst()) : path, of: from)
            }
            return
        }
        // The menu was opened and nothing chosen, or a button was let go beside it.
        guard button != .right, from?.kind.opensMenu != true else { return }
        steps[index].action = .drag(from, to: control, in: place)
    }

    /// An app came to the front. What brought it there, such as a click on its icon in the Dock or ⌘⇥, says less.
    private mutating func appeared(_ place: TaughtPlace, opened: Bool) {
        guard let last = steps.last else {
            // The app the user was in when watching began, or the one Wingsuit gave the keyboard back to.
            if opened { add(.appeared(opened: true), in: place) }
            return
        }
        if last.place.isSameApp(as: place) {
            // A click in its window brought it forward: the step says which app that was.
            return
        }
        var broughtIt = false
        switch last.action {
        case .click(let control?, _, _, _) where control.kind == .dockIcon:
            broughtIt = control.name.isEmpty || control.name.caseInsensitiveCompare(place.app) == .orderedSame
        case .key(let name, _):
            broughtIt = name == TeachWording.appSwitcher || name == "⇧" + TeachWording.appSwitcher
        default:
            break
        }
        if broughtIt { steps.removeLast() }
        add(.appeared(opened: opened), in: place)
    }

    // MARK: What the user decides

    mutating func setUse(_ use: TaughtText.Use, ofText id: Int) {
        // Without the text itself, it can only be asked for.
        guard let index = texts.firstIndex(where: { $0.id == id }), texts[index].text != nil else { return }
        texts[index].use = use
    }

    func text(_ id: Int) -> TaughtText? { texts.first { $0.id == id } }

    /// Leaves a text out, as if it hadn't been typed: a slip, or something that wasn't a text at all. One that was kept stays off the
    /// notes for Claude as well as one to ask for does: it may be a secret.
    mutating func leaveOut(text id: Int) {
        if let text = text(id), text.text != nil, let index = typing(of: id) { leftOut.append(LeftOut(text: text, later: Set(steps[(index + 1)...].map(\.id)))) }
        texts.removeAll { $0.id == id }
        steps.removeAll { if case .typing(id, _) = $0.action { return true } else { return false } }
    }

    /// A text the user left out, and the steps that came after it.
    private struct LeftOut: Equatable, Sendable {
        var text: TaughtText
        var later: Set<Int>
    }
    private var leftOut: [LeftOut] = []

    /// Those that have to be kept back. After a slip, the same words can be in a text that Claude is given anyway.
    private var keptBack: [LeftOut] {
        let told = texts.filter { $0.use == .sameEachTime }.compactMap(\.text)
        return leftOut.filter { left in
            let lines = Self.lines(of: left.text)
            return lines.isEmpty || lines.contains { line in !told.contains { Self.hiding(line, as: TaughtMark.leftOut, in: $0, whenCut: []) != $0 } }
        }
    }

    /// Where texts were typed before a step that the user has left out since: a picture taken then could show them.
    func leftOutPlaces(before step: Int) -> [TaughtPlace] { keptBack.filter { $0.later.contains(step) }.map(\.text.place) }

    /// The step in which a text was typed.
    private func typing(of text: Int) -> Int? {
        steps.firstIndex { if case .typing(text, _) = $0.action { return true } else { return false } }
    }

    // MARK: As they go to Claude

    /// Without the texts that Claude is to ask for each time, wherever they turn up: the result the user clicked, say,
    /// or the title of the window can have one in it. There, “[text 2]” stands for it, which also tells Claude that
    /// the name depends on the text. What the user picked after typing only the beginning of it, such as a person from the
    /// list under “To”, says as much as the text: “[the match for text 2]” stands for that. For a text that was left out,
    /// it is “[left out]”.
    func forClaude() -> TeachNotes {
        let hidden = texts.filter { $0.use == .askEachTime }, left = keptBack
        guard !hidden.isEmpty || !left.isEmpty else { return self }
        /// `match`: what stands for its words where they are in another order, or have others between them.
        typealias Hidden = (words: String, parts: [String], mark: String, match: String, isPicked: Bool)
        var all: [Hidden] = []
        /// The texts, with the steps after each, what stands for a match of it, and what was picked for it.
        typealias Kept = (text: TaughtText, later: Set<Int>, match: String, picked: [String])
        func hide(_ text: TaughtText, _ later: [TaughtStep], as mark: String, match: String) -> Kept {
            let picked = picks(for: text, in: later)
            all += Self.lines(of: text).map { ($0, Self.words(of: $0), mark, match, false) }
            all += picked.map { ($0, Self.words(of: $0), match, match, true) }
            return (text, Set(later.map(\.id)), match, picked)
        }
        let kept = hidden.map { text in hide(text, typing(of: text.id).map { Array(steps[($0 + 1)...]) } ?? [], as: TaughtMark.text(text.id), match: TaughtMark.match(text.id)) }
            + left.map { left in hide(left.text, steps.filter { left.later.contains($0.id) }, as: TaughtMark.leftOut, match: TaughtMark.leftOut) }
        // The longest first, whatever it is: a name before the parts of it, and all that was typed before its last word.
        all.sort { $0.words.count > $1.words.count }
        func without(_ name: String) -> String {
            var name = name
            for one in all {
                name = Self.hiding(one.words, as: one.mark, in: name, whenCut: [])
                name = Self.replacing(Self.stretches(of: one.parts, isBegun: !one.isPicked, in: name), with: one.match, in: name)
                // A name cut short can be what was picked, but the very text comes first.
                if !one.isPicked { name = Self.hiding(one.words, as: one.mark, in: name) }
            }
            return TaughtMark.spelledOut(all.filter(\.isPicked).reduce(name) { Self.hiding($1.words, as: $1.mark, in: $0, whenCut: ["…", "..."]) })
        }
        func without(_ control: TaughtControl?) -> TaughtControl? {
            control.map { TaughtControl(kind: $0.kind, name: without($0.name), menus: $0.menus.map(without)) }
        }
        var made = self
        for index in made.texts.indices {
            if made.texts[index].use == .askEachTime { made.texts[index].text = nil }
            made.texts[index].field = without(made.texts[index].field)
        }
        // What each window and page was called before anything of that kind was typed in the app.
        var known: [TaughtPlace] = []
        for (index, step) in steps.enumerated() {
            var place = step.place
            let earlier = kept.filter { $0.later.contains(step.id) && $0.text.place.isSameApp(as: place) }
            if earlier.isEmpty { known.append(place) }
            let before = known.filter { $0.isSameApp(as: place) }
            if !earlier.isEmpty, !before.contains(where: { $0.window == place.window }) {
                // Of a text that wasn't kept, nobody can tell whether a new title has it.
                if earlier.contains(where: { $0.text.text == nil }) { place.window = "" }
                // Of one that was only begun, the title can have the whole of it.
                for one in earlier { place.window = Self.withoutMatch(of: one.text, picked: one.picked, as: one.match, in: place.window) }
            }
            // An address writes a text in ways of its own.
            if !earlier.isEmpty, !before.contains(where: { $0.page == place.page }) { place.page = TaughtPlace.site(of: place.page) }
            place.window = without(place.window)
            made.steps[index].place = place
            switch step.action {
            case .click(let control, let button, let times, let held):
                made.steps[index].action = .click(without(control), button: button, times: times, held: held)
            case .menu(let path, let owner):
                made.steps[index].action = .menu(path.map(without), of: without(owner))
            case .found(let control):
                made.steps[index].action = .found(without(control))
            case .drag(let from, let to, var other):
                other.window = without(other.window)
                other.page = TaughtPlace.site(of: other.page)
                made.steps[index].action = .drag(without(from), to: without(to), in: other)
            case .typing(let id, let field):
                made.steps[index].action = .typing(id, in: without(field))
            case .key, .scroll, .appeared:
                break
            }
            if case .value(let value)? = step.result { made.steps[index].result = .value(without(value)) }
        }
        return made
    }

    // MARK: What was picked for a text

    /// The names of what the user picked for a text after typing it, or only the beginning of it: each whole, and the parts of
    /// it that say who or what it is by themselves.
    /// - Parameter later: the steps after it.
    private func picks(for text: TaughtText, in later: [TaughtStep]) -> [String] {
        guard let typed = text.text, let last = Self.words(of: typed).last else { return [] }
        // The end of a message can begin some name by chance.
        let isLong = Self.words(of: typed).count > 3
        var names: [String] = []
        var isNext = true
        for step in later where step.place.isSameApp(as: text.place) {
            if case .typing = step.action { break }
            var name = "", kind = TaughtControl.Kind.item
            switch step.action {
            case .click(let control?, .left, _, _): (name, kind) = (control.name, control.kind)
            case .menu(let path, _): (name, kind) = (path.last ?? "", .menuItem)
            default: continue    // keys go through what is offered, too
            }
            defer { isNext = false }
            let offered = Self.words(of: name)
            // The very text is known for what it is; see `hiding`.
            guard offered.contains(where: { $0.hasPrefix(last) }), offered != Self.words(of: typed), isNext || !isLong else { continue }
            if !kind.canBeOffered {
                // A button has a name of its own, more often than not. It is a pick only right after the text, if all of that fits it.
                guard kind == .button, isNext, last.count > 2, Self.isPart(typed, of: name),
                      Self.words(of: Self.lastPart(of: typed)).allSatisfy({ word in offered.contains { $0.hasPrefix(word) } }) else { continue }
            }
            names.append(name)
            // “Dupont, Anna” of “Dupont, Anna (Paris)” says who it is, too.
            let parts = Self.partRanges(of: name)
            for first in parts.indices {
                for end in parts[first...].indices.dropFirst() where parts[first...end].contains(where: { Self.words(of: String(name[$0])).contains { $0.hasPrefix(last) } }) {
                    names.append(String(name[parts[first].lowerBound..<parts[end].upperBound]))
                }
            }
            for part in Self.parts(of: name) {
                let words = Self.words(of: part)
                if part.count > 3, part.contains("@") || words.contains(where: { $0.hasPrefix(last) }) || part.filter(\.isNumber).count > 6 { names.append(part) }
                names += part.split(separator: " ").map(String.init).filter { word in
                    word.count > 2 && (Self.words(of: word).first?.hasPrefix(last) ?? false)
                }
            }
        }
        return names.filter { $0.count > 2 }
    }

    /// Whether a text is only part of a name in which it stands, as “john” is of “John Smith”. Not of “Write to John…”.
    private static func isPart(_ text: String, of name: String) -> Bool {
        let hidden = hiding(TeachWording.cleaned(text, limit: .max), as: TaughtMark.text(0), in: name)
        guard let mark = hidden.firstIndex(of: Character(TaughtMark.text(0))) else { return true }
        let after = hidden[hidden.index(after: mark)...]
        return after.first == " " && after.dropFirst().first?.isLetter == true
    }

    /// A window's title without what may be the whole of a text of which the user typed the beginning.
    private static func withoutMatch(of text: TaughtText, picked: [String], as match: String, in title: String) -> String {
        guard let typed = text.text, let last = words(of: typed).last, last.count > 1 else { return title }
        // “Dupont, Anna” for “Anna Dupont” has parts that say half of it each.
        func withoutParts(_ words: [String], isBegun: Bool, _ title: String) -> String {
            let ranges = partRanges(of: title)
            return replacing(stretches(of: words, isBegun: isBegun, in: title).compactMap { stretch in
                let touched = ranges.filter { $0.overlaps(stretch) }
                return touched.count > 1 ? touched[0].lowerBound..<touched[touched.count - 1].upperBound : nil
            }, with: match, in: title)
        }
        let title = picked.sorted { $0.count > $1.count }.reduce(withoutParts(words(of: typed), isBegun: true, title)) { withoutParts(words(of: $1), isBegun: false, $0) }
        return parts(of: title).filter { part in
            words(of: part).contains { $0.hasPrefix(last) } && words(of: part) != words(of: typed) && isPart(typed, of: part)
        }.reduce(title) { title, part in title.replacingOccurrences(of: part, with: match) }
    }

    /// The lines of a text that are looked for in names.
    private static func lines(of text: TaughtText) -> [String] {
        (text.text ?? "").split(whereSeparator: \.isNewline).map { TeachWording.cleaned(String($0), limit: .max) }.filter { $0.count > 2 }
    }

    /// Where a name has all of several words, whatever their order and what stands between them: “Dupont, Anna” for “Anna Dupont”.
    /// - Parameter isBegun: the last of them may only be the beginning of one.
    static func stretches(of typed: [String], isBegun: Bool = false, in name: String) -> [Range<String.Index>] {
        guard typed.count > 1, let last = typed.last else { return [] }
        let places = name.split { !($0.isLetter || $0.isNumber) }
        guard places.count >= typed.count else { return [] }
        let offered = places.map { words(of: String($0)).joined() }
        func hasAll(_ stretch: ClosedRange<Int>) -> Bool {
            guard stretch.count >= typed.count else { return false }
            var missing = typed
            for word in offered[stretch] {
                if let index = missing.firstIndex(of: word) ?? (isBegun && last.count > 1 && word.hasPrefix(last) ? missing.lastIndex(of: last) : nil) { missing.remove(at: index) }
            }
            return missing.isEmpty
        }
        var found: [Range<String.Index>] = [], first = 0
        for end in offered.indices where end >= first && hasAll(first...end) {
            while hasAll((first + 1)...end) { first += 1 }
            found.append(places[first].startIndex..<places[end].endIndex)
            first = end + 1
        }
        return found
    }

    /// Puts `mark` in place of parts of a name, which come in order.
    private static func replacing(_ parts: [Range<String.Index>], with mark: String, in name: String) -> String {
        guard !parts.isEmpty else { return name }
        var result = "", from = name.startIndex
        for part in parts {
            if part.lowerBound >= from { result += name[from..<part.lowerBound] + mark }
            from = max(from, part.upperBound)
        }
        return result + name[from...]
    }

    /// Its words, in small letters and without accents.
    private static func words(of name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// What stands between dashes, commas, brackets and the like: “John Smith — john@example.com” has two.
    private static func parts(of name: String) -> [String] { partRanges(of: name).map { String(name[$0]) } }

    private static func partRanges(of name: String) -> [Range<String.Index>] {
        var ends: [Range<String.Index>] = [], index = name.startIndex
        while index < name.endIndex {
            let length = name[index...].hasPrefix(" - ") ? 3 : 1
            let next = name.index(index, offsetBy: length)
            if length == 3 || "—–|·•,;:<>()[]\"“”".contains(name[index]) { ends.append(index..<next) }
            index = next
        }
        return zip([name.startIndex] + ends.map(\.upperBound), ends.map(\.lowerBound) + [name.endIndex]).compactMap { start, end in
            let part = name[start..<end]
            guard let first = part.firstIndex(where: { !$0.isWhitespace }), let last = part.lastIndex(where: { !$0.isWhitespace }) else { return nil }
            return first..<part.index(after: last)
        }
    }

    /// Of several names or a sentence, what is being typed now.
    private static func lastPart(of text: String) -> String {
        String(text.split { ",;@#\n".contains($0) }.last ?? "")
    }

    /// Puts `mark` in place of a text in a name: where it stands as words of their own, whatever the capitals and
    /// accents, or where the name was cut short in the middle of it, with one of `endings` after it.
    static func hiding(_ text: String, as mark: String, in name: String, whenCut endings: [String] = ["…", "...", ""]) -> String {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var result = name
        var from = result.startIndex
        while let range = result.range(of: text, options: options, range: from..<result.endIndex) {
            let isWord = { (character: Character?) in character.map { $0.isLetter || $0.isNumber } ?? false }
            let before = range.lowerBound > result.startIndex ? result[result.index(before: range.lowerBound)] : nil
            let after = range.upperBound < result.endIndex ? result[range.upperBound] : nil
            // Part of a longer word is another word.
            if isWord(before) && isWord(text.first) || isWord(after) && isWord(text.last) {
                from = range.upperBound
                continue
            }
            let place = result.distance(from: result.startIndex, to: range.lowerBound)
            result.replaceSubrange(range, with: mark)
            from = result.index(result.startIndex, offsetBy: place + mark.count)
        }
        // Cut short: the beginning of it, and then an ellipsis or nothing more.
        for ending in endings {
            guard let end = ending.isEmpty ? result.endIndex : result.range(of: ending)?.lowerBound else { continue }
            let head = result[..<end]
            for length in stride(from: min(text.count, head.count), through: 8, by: -1) {
                let start = head.index(head.endIndex, offsetBy: -length)
                if String(head[start...]).compare(String(text.prefix(length)), options: options) == .orderedSame {
                    return result[..<start] + mark + result[(ending.isEmpty ? end : result.index(end, offsetBy: ending.count))...]
                }
            }
        }
        return result
    }
}

/// What stands for a text in a name, for as long as names are gone through: a character of its own, so that no other text is found in it.
private enum TaughtMark {
    static func text(_ id: Int) -> String { character(0xE000, id) }
    static func match(_ id: Int) -> String { character(0xE800, id) }
    static let leftOut = "\u{F000}"

    private static func character(_ first: UInt32, _ id: Int) -> String {
        Unicode.Scalar(first + UInt32(min(max(id, 0), 0x7FF))).map { String(Character($0)) } ?? ""
    }

    /// As Claude reads it.
    static func spelledOut(_ name: String) -> String {
        guard name.unicodeScalars.contains(where: { (0xE000...0xF000).contains($0.value) }) else { return name }
        return name.unicodeScalars.reduce(into: "") { result, scalar in
            switch scalar.value {
            case 0xE000..<0xE800: result += "[text \(scalar.value - 0xE000)]"
            case 0xE800..<0xF000: result += "[the match for text \(scalar.value - 0xE800)]"
            case 0xF000: result += "[left out]"
            default: result.unicodeScalars.append(scalar)
            }
        }
    }
}

/// Hands things on in the order they began, however long it takes until each is known.
struct InOrder<Value> {
    private var waiting: [(id: Int, value: Value?)] = []
    private var lastID = 0

    var isEmpty: Bool { waiting.isEmpty }

    mutating func begin() -> Int {
        lastID += 1
        waiting.append((lastID, nil))
        return lastID
    }

    /// Returns what can be handed on now: whatever is known with nothing unknown before it.
    mutating func finish(_ id: Int, with value: Value) -> [Value] {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return [] }
        waiting[index].value = value
        var ready: [Value] = []
        while let value = waiting.first?.value {
            ready.append(value)
            waiting.removeFirst()
        }
        return ready
    }

    /// Returns all that is known, and waits for nothing any more.
    mutating func finishAll() -> [Value] {
        defer { waiting = [] }
        return waiting.compactMap(\.value)
    }
}
