import AppKit

// A closed pipe or socket must surface as an error from the write, not end the process.
signal(SIGPIPE, SIG_IGN)

// Started by Claude Code as its tool server: relay to the running app and nothing else.
if CommandLine.arguments.contains("--mcp-bridge") {
    exit(BridgeRelay.run())
}

// Run by the update helper to swap the new Wingsuit in: that, and nothing else.
if let status = UpdateInstalling.swapIfAsked(CommandLine.arguments) {
    exit(status)
}

MainActor.assumeIsolated {
    #if DEBUG
    BackgroundTrial.runIfAsked(CommandLine.arguments)    // trying the background between two processes; then it never returns
    #endif

    let mode = LaunchMode.parse(CommandLine.arguments)
    if case .normal(let relaunch) = mode, !AppDelegate.claimSingleInstance(relaunch: relaunch) {
        // Already running; that copy has been asked to show itself.
        Log.write("Another Wingsuit is running, so this one quits")
        Log.flush()
        exit(0)
    }

    let application = NSApplication.shared
    let delegate = AppDelegate(mode: mode)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        application.run()
    }
}
