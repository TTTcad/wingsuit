import AppKit

// A closed pipe or socket must surface as an error from the write, not end the process.
signal(SIGPIPE, SIG_IGN)

// Started by Claude Code as its tool server: relay to the running app and nothing else.
if CommandLine.arguments.contains("--mcp-bridge") {
    exit(BridgeRelay.run())
}

MainActor.assumeIsolated {
    let mode = LaunchMode.parse(CommandLine.arguments)
    if case .normal(let relaunch) = mode, !AppDelegate.claimSingleInstance(relaunch: relaunch) {
        exit(0)    // already running; that copy has been asked to show itself
    }

    let application = NSApplication.shared
    let delegate = AppDelegate(mode: mode)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        application.run()
    }
}
