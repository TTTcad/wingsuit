import Foundation

/// Apps made for running commands and scripts, such as Terminal. What is run there can change anything on the Mac, and much of it
/// can't be taken back. In the background the user wouldn't see it. So there Claude doesn't work in them at all: only in front, where
/// the user can watch, and stop it.
enum CommandApps {
    private static let bundleIDs: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
        "dev.warp.warp-stable", "co.zeit.hyper", "org.tabby", "com.raphaelamorim.rio",
        "com.apple.scripteditor2", "com.apple.automator",
    ]
    /// What they are called: asked for by name, one that isn't open is not even opened.
    private static let names = [
        "Terminal", "iTerm", "iTerm2", "Ghostty", "kitty", "Alacritty", "WezTerm", "Warp", "Hyper", "Tabby", "Rio", "Script Editor", "Automator",
    ]

    static func contains(_ bundleID: String?) -> Bool { bundleID.map { bundleIDs.contains($0.lowercased()) } ?? false }
    static func hasOne(called name: String) -> Bool { names.contains { OffLimits.namesMatch(name, $0) } }
}
