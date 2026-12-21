import AppKit

/// Wingsuit works beside the user's apps and never needs to be the active one.
///
/// Being opened, or showing a dialog, makes it active all the same, and it
/// stays that way after its windows have gone. Every key would then go to an
/// app that has no use for it, also the keys that Claude presses.
@MainActor
enum ActiveApp {
    /// Makes the app the user was in the active one again. Does nothing if it already is.
    /// `preferring`: an app to give it to rather than the one before, such as the app where text to type over is selected.
    static func giveBack(preferring processID: pid_t? = nil) {
        guard NSRunningApplication.current.isActive else { return }
        var preferred: NSRunningApplication?
        if let processID, processID != getpid(), let app = NSRunningApplication(processIdentifier: processID), !app.isTerminated {
            preferred = app
        }
        guard let app = preferred ?? previous else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: [])
    }

    /// An app without a Dock icon has no menus in the menu bar, so those of the
    /// app that was active before stay there.
    private static var previous: NSRunningApplication? {
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        return [NSWorkspace.shared.menuBarOwningApplication, finder].compactMap { $0 }
            .first { $0.processIdentifier != getpid() && !$0.isTerminated }
    }
}
