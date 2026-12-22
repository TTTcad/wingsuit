import Foundation

/// Short commands as speech recognition may write them. It has little to go by with a single word, and some voices' “pause”
/// comes out as “cause”. These were seen in recordings of eight voices, and are no requests by themselves. Others that were
/// seen are left out, as people begin requests with them: “for” and “call”.
///
/// Only when it was said, not typed; only when that is all there is; and only where it can't be about something Claude does
/// or has just said: see `InstantRequest.isGuess`.
enum InstantMisheard {
    private static let commands: [String: InstantCommand] = [
        "cause": .media(.pauseIfPlaying),
        "nude": .sound(.mute), "muted": .sound(.mute),
        // “Open a new tab.”
        "open the new tab": .page(.newTab), "open a new time": .page(.newTab), "open the new time": .page(.newTab),
    ]

    /// What `text`, made up of the words `keys`, was most likely meant to be. Nil if it is itself.
    static func command(for text: String, _ keys: [String]) -> InstantCommand? {
        // “Cause?” asks about something.
        text.contains("?") ? nil : commands[keys.joined(separator: " ")]
    }
}
