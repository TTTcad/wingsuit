import Foundation

/// What a helper never does, whatever it is told. It has nobody to ask, so a step that others will see, or that is hard to undo, is
/// left to the lead, which asks the user first. Rather one too many: that costs the lead a step.
enum HelperRules {
    /// A tool that isn't here is refused, so one that comes later is too until somebody has thought about it.
    static let allowed: Set<ToolName> = [
        .useApp, .screenshot, .click, .drag, .scroll, .typeText, .pressKey, .chooseMenu, .openURL, .wait, .doActions,
    ]

    static let notThere = "You are a helper: that isn't there for you. Leave this part and say so in your report."
    /// Added to what a tool answers when that names a way out that only the lead has. Most of these answers name another way as well.
    static let noWayOut = "You are a helper: there is no way to get the screen, nor to ask the user. If something else is said here that can be done, do that first. Only if that doesn't work either, leave this part and say so in your report."
    static let needsWindow = "Not done: you are in no window of your app right now. Call use_app first."

    /// `hasPlace`: the helper is in its app. Until then there is only the user's screen to act on.
    static func refusal(for tool: ToolName, hasPlace: Bool) -> String? {
        guard allowed.contains(tool) else { return "Not done. \(notThere)" }
        return hasPlace || tool == .useApp ? nil : needsWindow
    }

    // MARK: Buttons and menu items

    /// A control that is about to be pressed. Rows, tabs, fields and the like only choose something.
    static func refusal(toPress title: String, kind: ControlKind) -> String? {
        switch kind {
        case .button, .menuButton, .menuItem: return refusal(toChoose: title)
        // “Delete old mail: how to” is something to read. “Move to Trash” isn't, though it has more than two words.
        case .link: return words(title).count <= 2 || beginnings.contains(words(title)) ? refusal(toChoose: title) : nil
        default: return nil
        }
    }

    /// An item of a menu, by its own title.
    static func refusal(toChoose title: String) -> String? { isForTheLead(title) ? leavesToLead(title) : nil }

    /// The same for one that is reached through others, by their titles from the menu bar down: under “Move to”, “Archive” says nothing of
    /// what it does. The title in the menu bar is only a place.
    static func refusal(toChooseBy titles: [String]) -> String? { titles.dropFirst().lazy.compactMap { refusal(toChoose: $0) }.first }

    private static func leavesToLead(_ title: String) -> String {
        "Not done: “\(ActionDescriber.preview(title, limit: 60))” is a step for the lead. Leave it, get everything ready up to there, and say in your report that it is left."
    }

    private static func isForTheLead(_ title: String) -> Bool {
        guard title.split(whereSeparator: \.isWhitespace).count <= 5 else { return false }
        let title = words(title)
        return beginnings.contains { title.starts(with: $0) } || wholeTitles.contains(title)
    }

    /// The words of a title, without case, accents and what is around them, such as the “…” at its end.
    private static func words(_ title: String) -> [String] {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    /// What a title begins with, as whole words, for the step to be the lead's.
    private static let beginnings = [
        "Send", "Reply All", "Forward", "Buy", "Pay", "Place Order", "Order", "Check Out", "Checkout", "Purchase", "Subscribe", "Unsubscribe",
        "Place Your Order", "Complete Purchase", "Complete Order", "Complete Payment",
        "Submit", "Post", "Publish", "Share", "Delete", "Erase", "Remove", "Move to Trash", "Move to Bin", "Move to Wastebasket", "Empty Trash", "Empty Bin",
        "Clear History", "Replace", "Discard", "Don’t Save", "Install", "Uninstall", "Sign Up", "Sign Out", "Log Out", "Create Account", "Close Account",
        "Accept", "Agree", "I Agree", "Allow", "Transfer", "Donate", "Book", "Reserve", "Confirm",
        "Envoyer", "Répondre à tous", "Transférer", "Acheter", "Payer", "Commander", "Passer la commande", "Valider la commande", "Finaliser", "S’abonner", "Se désabonner",
        "Soumettre", "Publier", "Partager", "Supprimer", "Effacer", "Retirer", "Placer dans la corbeille", "Mettre à la corbeille", "Déplacer vers la corbeille",
        "Vider la corbeille", "Remplacer", "Ne pas enregistrer", "Installer", "Désinstaller", "S’inscrire", "Se déconnecter", "Créer un compte",
        "Accepter", "J’accepte", "Autoriser", "Virer", "Faire un don", "Réserver", "Confirmer",
    ].map(words)
    /// In front of other words, these mean anything: “Get Info”, “Maybe Later”.
    private static let wholeTitles = [
        "Get", "Empty", "Trash", "Bin", "Decline", "Maybe", "Obtenir", "Vider", "Corbeille", "Refuser", "Peut-être",
    ].map(words)

    // MARK: Keys

    /// Apps in which Return sends what was typed.
    private static let messageApps: Set<String> = [
        "com.apple.mobilesms", "com.tinyspeck.slackmacgap", "com.hnc.discord", "com.hnc.discordptb", "com.hnc.discordcanary", "net.whatsapp.whatsapp",
        "desktop.whatsapp", "ru.keepcoder.telegram", "org.telegram.desktop", "com.tdesktop.telegram", "com.microsoft.teams", "com.microsoft.teams2",
        "org.whispersystems.signal-desktop", "com.facebook.archon",
    ]
    private static func returnSends(in bundleID: String?) -> Bool { bundleID.map { messageApps.contains($0.lowercased()) } ?? false }

    /// A key that sends something in this app, or in any.
    /// - Parameter isInField: the keyboard is in a text field. Anywhere else, ⌫ is for what is selected: a mail, a note.
    static func refusal(for combo: KeyCombo, in bundleID: String?, isInField: Bool = true) -> String? {
        let sends: Bool
        switch combo.key {
        case .named(.backspace), .named(.forwardDelete):
            guard !isInField else { return nil }
            return "Not done: \(combo.displayString) can delete what is selected here, which is a step for the lead. Click a text field first if it is for some text there. Else leave it, and say in your report that it is left."
        // ⇧Return and ⌥Return make a new line.
        case .named(.returnKey): sends = !combo.modifiers.isDisjoint(with: [.command, .control]) || returnSends(in: bundleID) && combo.modifiers.isDisjoint(with: [.shift, .option])
        case .character("d"): sends = combo.modifiers == [.command, .shift] && bundleID?.lowercased() == "com.apple.mail"
        default: sends = false
        }
        return sends ? "Not done: \(combo.displayString) can send something here, which is a step for the lead. Leave it, get everything ready up to there, and say in your report that it is left." : nil
    }

    /// Where a line break has to go out as a key.
    static let breaksAreKeys = "Nothing was typed: a line break has to go out as a key here, and which one is right depends on where you are. Type one line at a time, with press_key between them, all in one do_actions: shift+return for a new line in a message, return in a document or a list, and return or tab to go on to the next cell of a table. Never return in a chat or message box: it sends the message."

    /// The same for some text: a line break in it is Return.
    static func refusal(toType text: String, pressesReturn: Bool, in bundleID: String?) -> String? {
        guard returnSends(in: bundleID), pressesReturn || text.contains(where: \.isNewline) else { return nil }
        return "Not done: Return sends the message here, which is a step for the lead, and a line break is Return. Type one line at a time, with shift+return between them, and say in your report that the message is left unsent."
    }
}
