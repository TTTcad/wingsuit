import Foundation

/// What the user reads and hears about helpers: in Settings, in the chat, in the menu bar and in the history.
enum HelperWording {
    // MARK: Settings

    static let settingTitle = "Use helpers for big requests"

    /// Under the switch.
    static func settingDetail(_ ask: AskLevel) -> String {
        "When a big request has parts that don’t depend on each other, Claude can give one or two of them to helpers. Each works in its own app in the background while you keep the screen, "
            + "with a cursor in its own color that you see when its window isn’t covered. Small requests Claude still does alone, as that’s quicker. Helpers use more of your Claude plan."
            + (ask.allowsHelpers ? "" : " Claude works without helpers while it asks you this often.")
    }

    // MARK: While they work

    /// “Notes: Adding milk”: what a helper does right now, in the chat, or else what it is to do.
    static func line(_ helper: HelperOnShow) -> String { "\(helper.app): \(helper.step ?? helper.label)" }

    /// “Helper in Notes: Adding the list”: among what Claude did, in the menu bar menu, and what VoiceOver reads for the line in the chat.
    static func row(app: String, label: String) -> String { "Helper in \(app)" + (label.isEmpty ? "" : ": \(label)") }

    /// The chat's status line while Claude waits for them.
    static func waiting(_ count: Int) -> String { count == 1 ? "Waiting for the helper…" : "Waiting for the helpers…" }

    /// As many characters of a name as fit into the pill beside another one.
    private static let longestOfTwo = 14

    /// “Working in Notes and Safari”: at the top of the screen. `apps`: where Claude and its helpers work.
    static func pill(_ apps: [String]) -> String {
        switch apps.count {
        case 0, 1: return BackgroundWording.working(in: apps.first)
        case 2: return "Working in " + apps.map { ActionDescriber.preview($0, limit: longestOfTwo) }.joined(separator: " and ")
        default: return "Working in \(apps.count) apps"
        }
    }

    /// “Wingsuit: Claude is working in Notes and Safari, in the background”: what the menu bar icon says.
    static func tip(_ apps: [String]) -> String {
        guard apps.count > 1, let last = apps.last else { return BackgroundWording.tip(apps.first) }
        return BackgroundWording.tip(apps.dropLast().joined(separator: ", ") + " and " + last)
    }

    // MARK: In the history

    /// One line for each helper. What it was to do is left out, as that can say what it typed.
    static func historyLine(app: String) -> String { "A helper worked in \(app) in the background" }
}
