import AppKit
import SwiftUI

/// What the process was started to do.
enum LaunchMode: Equatable {
    /// The app itself.
    case normal(relaunch: Bool)
    /// Checks the app's own machinery and writes the results to a file.
    case selfTest(resultsPath: String)
    /// Draws the interface in each of its states into image files.
    case snapshot(directory: String)
    #if DEBUG
    /// Draws the pictures of the README, or only those named.
    case pictures(directory: String, only: Set<String>?)
    #endif

    static func parse(_ arguments: [String]) -> LaunchMode {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        if let path = value(after: "--self-test") { return .selfTest(resultsPath: path) }
        if let directory = value(after: "--snapshot") { return .snapshot(directory: directory) }
        #if DEBUG
        if let directory = value(after: "--pictures") {
            return .pictures(directory: directory, only: value(after: "--only").map { Set($0.split(separator: ",").map(String.init)) })
        }
        #endif
        return .normal(relaunch: arguments.contains(AppRelauncher.relaunchFlag))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let bundleIdentifier = "local.wingsuit.app"
    private static let showNotification = Notification.Name("local.wingsuit.app.show")

    private let mode: LaunchMode
    private var state: AppState?
    private var panelController: PanelController?
    private var menus: MenuController?
    private var settings: SettingsWindowController?
    private var selfTest: SelfTest?

    init(mode: LaunchMode) {
        self.mode = mode
        super.init()
    }

    // MARK: One copy at a time

    /// Other running copies of the app (not counting helper processes of this one, nor copies that test themselves or draw
    /// pictures: a new version would give up its place to one of those, and the update would be taken back).
    static func otherInstances() -> [NSRunningApplication] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != me && !$0.isTerminated && isTheAppItself($0.processIdentifier) }
    }

    /// Whether a running copy was started as the app somebody uses. One that macOS says nothing about counts as such.
    static func isTheAppItself(_ pid: pid_t) -> Bool {
        guard let arguments = ProcessArguments.of(pid) else { return true }
        if case .normal = LaunchMode.parse(arguments) { return true }
        return false
    }

    /// Returns false if another copy is already running; that copy is asked to show itself.
    static func claimSingleInstance(relaunch: Bool) -> Bool {
        if relaunch {
            // The copy that asked for the restart is on its way out. Give it a moment.
            let deadline = Date().addingTimeInterval(6)
            while !otherInstances().isEmpty && Date() < deadline { usleep(100_000) }
        }
        guard otherInstances().isEmpty else {
            DistributedNotificationCenter.default().postNotificationName(showNotification, object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
            return false
        }
        return true
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch mode {
        case .normal(let relaunch):
            startApp(afterRestart: relaunch)
        case .selfTest(let resultsPath):
            let test = SelfTest(resultsPath: resultsPath)
            selfTest = test
            test.run()
        case .snapshot(let directory):
            Snapshots.render(into: directory)
            NSApp.terminate(nil)
        #if DEBUG
        case .pictures(let directory, let only):
            exit(Pictures.render(into: directory, only: only) ? 0 : 1)
        #endif
        }
    }

    private func startApp(afterRestart: Bool) {
        Log.write("Wingsuit \(AppState.version) started")

        let state = AppState()
        let panelController = PanelController()
        let menus = MenuController(app: state)
        state.panel = panelController
        panelController.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions(
            showModelMenu: { [weak menus] in menus?.popUpModelMenu() },
            showMainMenu: { [weak menus] in menus?.popUpMainMenu() }
        )))
        menus.installStatusItem()
        state.agreesToExtraCost = { [weak menus] model in menus?.agreesToExtraCost(of: model.id, title: model.title) ?? false }

        let settings = SettingsWindowController(app: state, actions: SettingsActions(
            chooseModel: { [weak menus] option in
                menus?.choose(option.id, title: option.title, mayCostExtra: option.mayCostExtra)
            },
            chooseOtherModel: { [weak menus] in menus?.askForCustomModel() },
            opensAtLogin: { MenuController.opensAtLogin },
            toggleOpenAtLogin: { [weak menus] in menus?.toggleOpenAtLogin() }
        ))
        menus.openSettings = { [weak settings] in settings?.show() }
        state.openSettings = { [weak settings] in settings?.show() }
        state.installHistoryUI(openSettings: { [weak settings] in settings?.show() })

        self.state = state
        self.panelController = panelController
        self.menus = menus
        self.settings = settings

        state.start()

        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showRequested),
                                                            name: Self.showNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Opened again by the update helper, Wingsuit stays out of the way, as it does at login.
        state.presentAtLaunch(openedAtLogin: Self.wasLaunchedAtLogin(), afterRestart: afterRestart,
                              afterUpdate: state.updater.openedByHelper)
        state.startUpdates()
    }

    private static func wasLaunchedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    @objc private func showRequested() {
        state?.showPanel(focus: true)
    }

    @objc private func screensChanged() {
        state?.lookAtMicrophones()
        state?.displaysChanged()
    }

    /// The app's icon was opened again while it is already running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        state?.showPanel(focus: true)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.shutDown()
    }
}
