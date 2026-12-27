import AppKit
import Combine
import ServiceManagement

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    /// `key` is pressed together with Command.
    convenience init(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true,
                     handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(run), keyEquivalent: key)
        self.target = self
        self.handler = handler
        self.state = checked ? .on : .off
        self.isEnabled = enabled
    }

    @objc private func run() {
        handler?()
    }
}

/// Builds the menu bar icon and the menus opened from the floating bar.
@MainActor
final class MenuController: NSObject, NSMenuDelegate {
    private let app: AppState
    /// Opens the Settings window; supplied by the app.
    var openSettings: () -> Void = {}
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var watchers: Set<AnyCancellable> = []

    init(app: AppState) {
        self.app = app
        super.init()
    }

    // MARK: Menu bar icon

    func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        item.menu = statusMenu
        statusItem = item
        show(.resting)

        // The icon tells what is going on, also while the bar is closed.
        app.$phase.combineLatest(app.$voiceState, app.$approval, app.$replyWaiting)
            .map { phase, voice, approval, replied -> Activity in
                if approval != nil { return .needsAnswer }
                if voice != .off { return .listening }
                if phase != .idle { return .working }
                return replied ? .replied : .resting
            }
            // With nothing else going on: whether something is waited for, or has come of it.
            .combineLatest(app.waiting.$waits, app.waiting.$hasNews)
            .map { activity, waits, hasNews -> Activity in
                guard activity == .resting else { return activity }
                return hasNews ? .news : waits.isEmpty ? .resting : .waiting
            }
            .combineLatest(app.teaching.$stage)
            .map { activity, teaching in teaching == .watching ? .watching : activity }
            .removeDuplicates()
            .sink { [weak self] activity in self?.show(activity) }
            .store(in: &watchers)
        // Where Claude is at work in the background is said too.
        app.$backgroundApp.combineLatest(app.$leavesScreenToUser, app.$helpers).sink { [weak self] name, isInBackground, helpers in
            guard let self else { return }
            self.background = Self.background(name, isInBackground: isInBackground, helpers)
            self.show(self.shown)
        }.store(in: &watchers)
    }

    /// What the icon says now, and what it says instead while Claude works in the background.
    private var shown = Activity.resting
    private var background: String?

    /// - Parameter name: the app Claude itself works in, if it is in one.
    static func background(_ name: String?, isInBackground: Bool, _ helpers: [HelperOnShow]) -> String? {
        isInBackground || !helpers.isEmpty ? HelperWording.tip(HelperOnShow.apps(name, helpers)) : nil
    }

    /// What the menu bar icon can say.
    enum Activity: CaseIterable {
        case resting, working, listening, needsAnswer, replied
        /// Something is waited for. Then something came of it, which the user hasn't seen in the chat yet.
        case waiting, news
        /// Wingsuit watches the user do a task they teach it.
        case watching

        var description: String {
            switch self {
            case .resting: return "Wingsuit"
            case .replied: return "Wingsuit: Claude has replied"
            case .working: return "Wingsuit: Claude is working"
            case .listening: return "Wingsuit is listening"
            case .needsAnswer: return "Wingsuit: Claude needs your OK"
            case .waiting: return "Wingsuit is waiting for something you asked about"
            case .news: return "Wingsuit has news for you"
            case .watching: return "Wingsuit is watching what you do"
            }
        }

        /// The same with where Claude works, while it does that in the background: `place` says so then.
        func words(inBackground place: String?) -> String {
            self == .working ? place ?? description : description
        }

        /// What the icon says when the pointer rests on it. While Claude works, the shortcut still talks to it, if it can.
        func tip(shortcutWorks: Bool, inBackground place: String? = nil) -> String {
            words(inBackground: place) + (self == .working && shortcutWorks ? ". Use the shortcut to tell it more." : "")
        }
    }

    private func show(_ activity: Activity) {
        guard let button = statusItem?.button else { return }
        shown = activity
        button.image = Self.statusImage(activity)
        let tip = activity.tip(shortcutWorks: app.hotKeyWorks && !app.hotKeyIsSetAside, inBackground: background)
        if button.toolTip != tip { button.toolTip = tip }
        let words = activity.words(inBackground: background)
        if button.accessibilityLabel() != words { button.setAccessibilityLabel(words) }
    }

    /// The logo as a menu bar icon, with a dot while something is going on.
    /// macOS tints it to match the menu bar.
    static func statusImage(_ activity: Activity = .resting) -> NSImage {
        let symbols: [Activity: String] = [.listening: "mic.fill", .needsAnswer: "hand.raised.fill", .replied: "text.bubble.fill",
                                           .news: "bell.fill", .watching: "eye.fill"]
        if let symbol = symbols[activity] {
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: activity.description) {
                image.isTemplate = true
                return image
            }
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(LogoGeometry.path(in: rect.insetBy(dx: 1, dy: 1)))
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            if activity == .working {
                // The gap around the dot keeps it apart from the logo.
                let dot = CGRect(x: rect.maxX - 6.5, y: rect.maxY - 6.5, width: 6, height: 6)
                context.setBlendMode(.clear)
                context.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
                context.setBlendMode(.normal)
                context.fillEllipse(in: dot)
            } else if activity == .waiting {
                // Quieter than while Claude works: a small ring instead of the dot.
                let ring = CGRect(x: rect.maxX - 6, y: rect.maxY - 6, width: 5, height: 5)
                context.setBlendMode(.clear)
                context.fillEllipse(in: ring.insetBy(dx: -1.75, dy: -1.75))
                context.setBlendMode(.normal)
                context.setLineWidth(1.25)
                context.strokeEllipse(in: ring.insetBy(dx: 0.625, dy: 0.625))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        fillMainMenu(menu)
    }

    // MARK: Menus opened from the bar

    func popUpMainMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        fillMainMenu(menu, includesShow: false)
        popUp(menu)
    }

    func popUpModelMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        fillModelMenu(menu)
        popUp(menu)
    }

    private func popUp(_ menu: NSMenu) {
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Contents

    func fillMainMenu(_ menu: NSMenu, includesShow: Bool = true) {
        menu.removeAllItems()
        let busy = app.isBusy

        if app.phase == .working {
            let places = (app.leavesScreenToUser ? [BackgroundWording.menuLine(app.backgroundApp)] : [])
                + app.helpers.map { HelperWording.row(app: $0.app, label: $0.label) }
            for words in places {
                let place = NSMenuItem(title: words, action: nil, keyEquivalent: "")
                place.isEnabled = false
                menu.addItem(place)
            }
            menu.addItem(ActionMenuItem("Stop Claude") { [app] in app.stop() })
            menu.addItem(.separator())
        }
        Self.addTeachingItems(to: menu, app: app)
        if includesShow {
            let show = ActionMenuItem("Show Wingsuit") { [app] in app.showPanel(focus: true) }
            menu.addItem(show)
            // The shortcut is displayed beside the item that does what a single press of it does,
            // the way menus normally do. While voice can't work, a press opens Wingsuit.
            var withShortcut = show
            app.setup.refreshPermissions()
            if app.pressOnceTalks {
                // Also while Claude works: what is said then goes to it as part of that.
                withShortcut = ActionMenuItem("Talk to Wingsuit", enabled: app.phase != .stopping && app.voiceState == .off) { [app] in
                    app.talkFromMenu()
                }
                menu.addItem(withShortcut)
            }
            if app.hotKeyWorks, !app.hotKeyIsSetAside, let key = app.hotKey.menuKeyEquivalent {
                withShortcut.keyEquivalent = key
                withShortcut.keyEquivalentModifierMask = app.hotKey.modifiers
            }
        }
        // Ways to ask, then starting afresh.
        menu.addItem(ActionMenuItem("\(Wording.askAboutArea)…", enabled: !busy) { [app] in app.askAboutArea() })
        menu.addItem(ActionMenuItem("New Conversation", key: "n", enabled: !busy && !app.items.isEmpty) { [app] in
            app.startNewConversation()
        })
        menu.addItem(.separator())
        // What Wingsuit waits for, if anything, then a separator.
        Self.addWaitingItems(to: menu, waiting: app.waiting)
        // Requests from before: Saved Requests ▸ and History…, then a separator.
        Self.addHistoryItems(to: menu, app: app, openSettings: { [weak self] in self?.openSettings() })

        // How Wingsuit works.
        let model = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let modelMenu = NSMenu()
        modelMenu.autoenablesItems = false
        fillModelMenu(modelMenu)
        model.submenu = modelMenu
        menu.addItem(model)
        if let usage = Self.planUsageItem(app: app, openSettings: { [weak self] in self?.openSettings() }) { menu.addItem(usage) }
        menu.addItem(ActionMenuItem("Settings…", key: ",") { [weak self] in self?.openSettings() })
        menu.addItem(ActionMenuItem("Check for Updates…") { [app] in app.checkForUpdatesFromMenu() })
        menu.addItem(ActionMenuItem("Setup Checklist…", enabled: !busy) { [app] in app.showSetup() })
        menu.addItem(.separator())

        let version = NSMenuItem(title: "Wingsuit \(AppState.version)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        menu.addItem(ActionMenuItem("Quit Wingsuit", key: "q") { NSApp.terminate(nil) })
    }

    func fillModelMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let busy = app.isBusy

        let options = ModelCatalog.choices(listed: app.listedModels, auto: app.autoModels)
        let chosen = app.choiceInUse(among: options)
        func item(for option: ModelOption) -> NSMenuItem {
            // What an earlier version is good for, its newer one above says.
            let detail = [option.isEarlierVersion ? "" : option.detail, option.mayCostExtra ? "may use paid usage credits" : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")
            return ActionMenuItem(detail.isEmpty ? option.title : "\(option.title)  —  \(detail)",
                                  checked: option.id == chosen?.id, enabled: !busy) { [weak self] in
                self?.choose(option.id, title: option.title, mayCostExtra: option.mayCostExtra)
            }
        }
        menu.addItem(.sectionHeader(title: "Claude model"))
        for option in options where !option.isEarlierVersion { menu.addItem(item(for: option)) }
        if chosen == nil {
            menu.addItem(ActionMenuItem(app.modelTitle, checked: true, enabled: !busy) {})
        }
        let earlier = options.filter(\.isEarlierVersion)
        if !earlier.isEmpty {
            let versions = NSMenu()
            versions.autoenablesItems = false
            for option in earlier { versions.addItem(item(for: option)) }
            let earlierVersions = NSMenuItem(title: "Earlier Versions", action: nil, keyEquivalent: "")
            earlierVersions.submenu = versions
            // Ticked as well, so the model in use is found without opening it.
            earlierVersions.state = chosen?.isEarlierVersion == true ? .on : .off
            menu.addItem(earlierVersions)
        }
        menu.addItem(ActionMenuItem("Other Model…", enabled: !busy) { [weak self] in
            self?.askForCustomModel()
        })

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "How carefully Claude thinks"))
        for level in EffortLevel.allCases {
            menu.addItem(ActionMenuItem("\(level.title)  —  \(level.detail)", checked: level == app.effort, enabled: !busy) { [app] in
                app.setEffort(level)
            })
        }

        if !app.items.isEmpty {
            menu.addItem(.separator())
            let note = NSMenuItem(title: "Changing these starts a new conversation.", action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
    }

    // MARK: Actions that need a dialog

    /// Shows a dialog, or a few in a row. Afterwards everything is as it was:
    /// the user's app is the active one, and the bar has the keyboard if it had it before.
    private func withDialog<Answer>(_ body: () -> Answer) -> Answer {
        let barHadKeyboard = app.panel?.isKey == true
        NSApp.activate(ignoringOtherApps: true)
        defer {
            // From the Settings window, the user stays there.
            if !SettingsWindow.isOpen { ActiveApp.giveBack() }
            if barHadKeyboard {
                Task { [app] in
                    await snooze(0.2)    // by then the other app is active
                    app.showPanel(focus: true)
                }
            }
        }
        return body()
    }

    /// Switches to a model. The first time it is one that can cost extra, the user is asked.
    func choose(_ id: String, title: String, mayCostExtra: Bool) {
        guard id != app.modelID else {
            // Picked again, Auto gives the models Claude turned down another try.
            if id == ModelCatalog.autoID { app.retryAutoModels() }
            return
        }
        guard !mayCostExtra || agreesToExtraCost(of: id, title: title) else { return }
        app.setModel(id)
    }

    /// Whether the user agrees to use a model that can cost extra. They are asked the first time only.
    func agreesToExtraCost(of id: String, title: String) -> Bool {
        if app.hasAcceptedExtraCost(of: id) { return true }
        let alert = NSAlert()
        alert.messageText = "Use \(title)?"
        alert.informativeText = "Depending on your Claude plan, \(title) can use paid usage credits instead of what your plan includes. Claude Code doesn’t ask before it does."
        alert.addButton(withTitle: "Use \(title)")
        alert.addButton(withTitle: "Cancel")
        guard withDialog({ alert.askWhereTheUserIs() }) == .alertFirstButtonReturn else { return false }
        app.acceptExtraCost(of: id)
        return true
    }

    func askForCustomModel() {
        withDialog { pickCustomModel() }
    }

    private func pickCustomModel() {
        let options = ModelCatalog.choices(listed: app.listedModels, auto: app.autoModels)
        var typed = options.contains { $0.id == app.modelID } ? "" : app.modelID
        let example = ModelCatalog.example(listed: app.listedModels)
        var explanation = "Type its name, for example \(example.title) or \(example.id)."

        // Asked again, with the text still there, until it can be a model's name.
        while true {
            let alert = NSAlert()
            alert.messageText = "Use another Claude model"
            alert.informativeText = explanation
            alert.addButton(withTitle: "Use Model")
            alert.addButton(withTitle: "Cancel")

            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.placeholderString = example.title
            field.stringValue = typed
            alert.accessoryView = field
            alert.window.initialFirstResponder = field

            guard alert.askWhereTheUserIs() == .alertFirstButtonReturn else { return }

            typed = field.stringValue
            let id = ModelCatalog.normalizedID(typed)
            if !id.isEmpty, ModelCatalog.isPlausibleModelID(id) {
                // With a larger memory it is named as it was typed: the ordinary one may cost nothing extra.
                let title = id.contains("[") ? id : ModelCatalog.title(for: id, listed: app.listedModels)
                choose(id, title: title, mayCostExtra: ModelCatalog.mayCostExtra(id, listed: app.listedModels))
                return
            }
            explanation = "That doesn’t look like the name of a Claude model. Try a name such as \(example.title) or \(example.id)."
        }
    }

    static var opensAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func toggleOpenAtLogin() {
        let wanted = !Self.opensAtLogin
        do {
            if wanted {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.write("Open at Login could not be changed: \(error.localizedDescription)")
        }
        // Once it has been switched off in System Settings, it can only be switched
        // on again there. macOS does not call that an error.
        guard Self.opensAtLogin != wanted else { return }
        Log.write("Open at Login is still \(wanted ? "off" : "on")")
        let alert = NSAlert()
        alert.messageText = "Open at Login couldn’t be changed here"
        alert.informativeText = "You can switch Wingsuit \(wanted ? "on" : "off") yourself in System Settings › General › Login Items."
        alert.addButton(withTitle: Wording.openSystemSettings)
        alert.addButton(withTitle: "Cancel")
        if withDialog({ alert.askWhereTheUserIs() }) == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

/// Quits and opens the app again, for permissions that only apply after a restart.
enum AppRelauncher {
    static let relaunchFlag = "--relaunch"

    @MainActor
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", Bundle.main.bundlePath, "--args", relaunchFlag]
        do {
            try process.run()
        } catch {
            Log.write("Could not restart: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }
}
