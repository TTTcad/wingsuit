import Foundation

// Places on the Mac by name: the pages of System Settings, and the usual folders.

/// A page of the Mac's System Settings.
struct InstantSettingsPage: Equatable {
    /// As System Settings has it.
    let name: String
    let frenchName: String
    /// The page's identifier, and perhaps a part of it: “com.apple.settings.PrivacySecurity.extension?Privacy_Camera”.
    let pane: String

    var url: URL? { URL(string: "x-apple.systempreferences:" + pane) }

    func name(in language: InstantLanguage) -> String { language == .french ? frenchName : name }
}

enum InstantSettingsPages {
    struct Entry {
        let page: InstantSettingsPage
        let names: [String]
        /// Its own name alone says it, without “settings”: “open Bluetooth”.
        var standsAlone = false
    }

    /// The page a name stands for, compared as app names are (`InstantNames.squashed`).
    /// `alone`: nothing said that it is about settings.
    static func named(_ name: String, alone: Bool) -> InstantSettingsPage? {
        guard let entry = byName[name], !alone || (entry.standsAlone && [entry.page.name, entry.page.frenchName].map(InstantNames.squashed).contains(name))
        else { return nil }
        return entry.page
    }

    private static let byName: [String: Entry] = {
        var table: [String: Entry] = [:]
        for entry in all {
            for name in [entry.page.name, entry.page.frenchName] + entry.names {
                let key = InstantNames.squashed(name)
                if table[key] == nil { table[key] = entry }
            }
        }
        return table
    }()

    private static func page(_ name: String, _ french: String, _ pane: String, _ names: String = "", alone: Bool = false) -> Entry {
        Entry(page: InstantSettingsPage(name: name, frenchName: french, pane: pane),
              names: names.split(separator: "|").map(String.init), standsAlone: alone)
    }

    private static func privacy(_ name: String, _ french: String, _ part: String, _ names: String = "") -> Entry {
        page(name, french, "com.apple.settings.PrivacySecurity.extension?" + part, names)
    }

    /// The identifiers are those of macOS 13 and later. One that is gone opens System Settings all the same.
    static let all: [Entry] = [
        page("Wi-Fi", "Wi-Fi", "com.apple.wifi-settings-extension",
             "wifi|wireless|wifi network|reseau wifi|reseaux wifi|wifi networks|internet", alone: true),
        page("Bluetooth", "Bluetooth", "com.apple.BluetoothSettings", "blue tooth|bluetooth devices|appareils bluetooth", alone: true),
        page("Network", "Réseau", "com.apple.Network-Settings.extension", "networks|ethernet|firewall|dns|reseaux|coupe feu|pare feu"),
        page("VPN", "VPN", "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", "v p n"),
        page("Notifications", "Notifications", "com.apple.Notifications-Settings.extension", "notification"),
        page("Sound", "Son", "com.apple.Sound-Settings.extension",
             "audio|sounds|volume|speaker|speakers|microphone input|audio output|sound output|sortie audio|haut parleurs|alert sound"),
        page("Focus", "Concentration", "com.apple.Focus-Settings.extension", "do not disturb|focus mode|ne pas deranger"),
        page("Screen Time", "Temps d’écran", "com.apple.Screen-Time-Settings.extension",
             "screentime|parental controls|controle parental", alone: true),
        page("General", "Général", "com.apple.systempreferences.GeneralSettings"),
        page("Appearance", "Apparence", "com.apple.Appearance-Settings.extension",
             "dark mode|light mode|theme|accent color|accent colour|mode sombre"),
        page("Accessibility", "Accessibilité", "com.apple.Accessibility-Settings.extension", "voiceover|voice over|zoom accessibility"),
        page("Control Center", "Centre de contrôle", "com.apple.ControlCenter-Settings.extension",
             "control centre|menu bar|menubar|barre des menus|barre de menus"),
        page("Siri", "Siri", "com.apple.Siri-Settings.extension", "apple intelligence|siri and spotlight|apple intelligence and siri"),
        page("Spotlight", "Spotlight", "com.apple.Spotlight-Settings.extension", "spotlight search"),
        page("Privacy & Security", "Confidentialité et sécurité", "com.apple.settings.PrivacySecurity.extension",
             "privacy|security|privacy security|security and privacy|gatekeeper|confidentialite|securite|securite et confidentialite"),
        page("Desktop & Dock", "Bureau et Dock", "com.apple.Desktop-Settings.extension",
             "desktop|dock|desktop dock|stage manager|hot corners|widgets|windows|bureau|coins actifs"),
        page("Displays", "Moniteurs", "com.apple.Displays-Settings.extension",
             "display|screen|screens|monitor|monitors|resolution|screen resolution|brightness|night shift|true tone|external display|ecran|ecrans|moniteur|affichage|luminosite"),
        page("Wallpaper", "Fond d’écran", "com.apple.Wallpaper-Settings.extension",
             "background|desktop background|desktop picture|wall paper|screen saver|screensaver|fonds d’ecran|image de fond|economiseur d’ecran|ecran de veille"),
        page("Battery", "Batterie", "com.apple.Battery-Settings.extension",
             "power|energy|energy saver|low power mode|battery health|energie|economiseur d’energie"),
        page("Lock Screen", "Écran verrouillé", "com.apple.Lock-Screen-Settings.extension",
             "ecran de verrouillage|verrouillage|sleep|auto lock"),
        page("Touch ID & Password", "Touch ID et mot de passe", "com.apple.Touch-ID-Settings.extension",
             "touch id|touchid|fingerprint|login password|touch id password|touch i d|empreinte|empreintes"),
        page("Users & Groups", "Utilisateurs et groupes", "com.apple.Users-Groups-Settings.extension",
             "users|user accounts|users groups|utilisateurs|groupes"),
        page("Internet Accounts", "Comptes Internet", "com.apple.Internet-Accounts-Settings.extension",
             "mail accounts|email accounts|internet account|comptes mail"),
        page("Game Center", "Game Center", "com.apple.Game-Center-Settings.extension", "gamecenter"),
        page("iCloud", "iCloud", "com.apple.systempreferences.AppleIDSettings?iCloud", "i cloud"),
        page("Apple Account", "Compte Apple", "com.apple.systempreferences.AppleIDSettings", "apple id|appleid|identifiant apple"),
        page("Family", "Famille", "com.apple.Family-Settings.extension", "family sharing|partage familial"),
        page("Wallet & Apple Pay", "Cartes et Apple Pay", "com.apple.WalletSettingsExtension", "wallet|apple pay|cartes|wallet apple pay"),
        page("Keyboard", "Clavier", "com.apple.Keyboard-Settings.extension",
             "keyboards|keyboard shortcuts|keyboard shortcut|shortcuts|dictation|key repeat|input sources|text replacements|text replacement|dictee|raccourcis clavier|claviers"),
        page("Mouse", "Souris", "com.apple.Mouse-Settings.extension", "mouse speed|scroll direction|pointer speed|vitesse de la souris"),
        page("Trackpad", "Trackpad", "com.apple.Trackpad-Settings.extension", "track pad|touchpad|pave tactile|gestures"),
        page("Printers & Scanners", "Imprimantes et scanners", "com.apple.Print-Scan-Settings.extension",
             "printers|printer|scanners|scanner|printers scanners|print and scan|imprimante|imprimantes"),
        page("Game Controllers", "Manettes de jeu", "com.apple.Game-Controller-Settings.extension",
             "game controller|controller|controllers|manette|manettes"),
        // Under General.
        page("About", "Informations", "com.apple.SystemProfiler.AboutExtension",
             "about this mac|about my mac|serial number|a propos|numero de serie"),
        page("Software Update", "Mise à jour logicielle", "com.apple.Software-Update-Settings.extension",
             "software updates|updates|update|system update|macos update|mac update|mises a jour|mise a jour", alone: true),
        page("Storage", "Stockage", "com.apple.settings.Storage", "disk space|hard drive|disk usage|espace disque|disque dur"),
        page("AirDrop & Handoff", "AirDrop et Handoff", "com.apple.AirDrop-Handoff-Settings.extension",
             "airdrop|handoff|air drop|airplay receiver|airdrop handoff"),
        page("Login Items", "Ouverture", "com.apple.LoginItems-Settings.extension",
             "startup items|startup apps|startup programs|login item|login items extensions|elements d’ouverture|extensions|apps au demarrage"),
        page("Language & Region", "Langue et région", "com.apple.Localization-Settings.extension",
             "language|region|languages|language region|langue|langues"),
        page("Date & Time", "Date et heure", "com.apple.Date-Time-Settings.extension",
             "date|time|time zone|timezone|date time|clock|fuseau horaire|heure"),
        page("Sharing", "Partage", "com.apple.Sharing-Settings.extension", "file sharing|screen sharing|remote login|partage de fichiers"),
        page("Time Machine", "Time Machine", "com.apple.Time-Machine-Settings.extension", "backup|backups|sauvegarde|sauvegardes"),
        page("Startup Disk", "Disque de démarrage", "com.apple.Startup-Disk-Settings.extension", "boot disk"),
        page("Transfer or Reset", "Transférer ou réinitialiser", "com.apple.Transfer-Reset-Settings.extension", "transfer reset"),
        page("Device Management", "Gestion de l’appareil", "com.apple.Profiles-Settings.extension", "profiles|profile|profils"),
        page("AppleCare & Warranty", "AppleCare et garantie", "com.apple.Coverage-Settings.extension",
             "applecare|warranty|coverage|garantie"),
        // Who may use what.
        privacy("Location Services", "Service de localisation", "Privacy_LocationServices", "location|localisation|location privacy"),
        privacy("Camera", "Caméra", "Privacy_Camera", "webcam|camera access|camera permission|camera permissions|appareil photo"),
        privacy("Microphone", "Microphone", "Privacy_Microphone", "mic|microphone access|microphone permission|microphone permissions|micro|mic access"),
        privacy("Screen Recording", "Enregistrement de l’écran", "Privacy_ScreenCapture", "screen recording permission|screen and system audio recording|screen capture"),
        privacy("Accessibility Access", "Accès à l’accessibilité", "Privacy_Accessibility", "accessibility permission|accessibility permissions|accessibility privacy"),
        privacy("Full Disk Access", "Accès complet au disque", "Privacy_AllFiles", "disk access"),
        privacy("Files & Folders", "Fichiers et dossiers", "Privacy_FilesAndFolders", "files folders|file access|files and folders access"),
        privacy("Automation", "Automatisation", "Privacy_Automation", "automation permission|automation permissions"),
        privacy("Input Monitoring", "Surveillance de l’entrée", "Privacy_ListenEvent", "keyboard monitoring"),
        privacy("Speech Recognition", "Reconnaissance vocale", "Privacy_SpeechRecognition"),
        privacy("Contacts Access", "Accès aux contacts", "Privacy_Contacts", "contacts privacy|contacts permission|contacts permissions"),
        privacy("Calendars Access", "Accès aux calendriers", "Privacy_Calendars", "calendar privacy|calendar access|calendar permission|calendar permissions"),
        privacy("Photos Access", "Accès aux photos", "Privacy_Photos", "photos privacy|photo access|photos permission|photos permissions"),
    ]
}

extension InstantFolder {
    /// The folder a name stands for, compared as app names are.
    static func named(_ name: String) -> InstantFolder? { byName[name] }

    /// Names that are apps as well, or a single thing: only “the Music folder” and “the download folder” are the folders.
    static func needsToBeCalledFolder(_ name: String) -> Bool { oneOfMany.contains(name) }
    private static let oneOfMany: Set<String> = ["music", "musique", "home", "maison", "depart", "personal", "personnel", "download", "telechargement", "recent"]

    private static let byName: [String: InstantFolder] = {
        let names: [(InstantFolder, String)] = [
            (.downloads, "downloads|download|downloaded files|telechargements|telechargement"),
            (.documents, "documents"),
            (.desktop, "desktop|bureau"),
            (.pictures, "pictures|images"),
            (.movies, "movies|videos|films"),
            (.music, "music|musique"),
            (.applications, "applications"),
            (.home, "home|home directory|personal|maison|depart|personnel"),
            (.iCloudDrive, "icloud drive|i cloud drive|icloud files"),
            (.trash, "trash|trash can|bin|recycle bin|garbage|corbeille|poubelle"),
            (.recents, "recents|recent files|recent documents|recent|fichiers recents|documents recents|recents files"),
        ]
        var table: [String: InstantFolder] = [:]
        for (folder, all) in names { for name in all.split(separator: "|") { table[InstantNames.squashed(String(name))] = folder } }
        return table
    }()

    func name(in language: InstantLanguage) -> String {
        switch (self, language) {
        case (.downloads, .english): return "Downloads"
        case (.downloads, .french): return "Téléchargements"
        case (.documents, _): return "Documents"
        case (.desktop, .english): return "Desktop"
        case (.desktop, .french): return "Bureau"
        case (.pictures, .english): return "Pictures"
        case (.pictures, .french): return "Images"
        case (.movies, .english): return "Movies"
        case (.movies, .french): return "Vidéos"
        case (.music, .english): return "Music"
        case (.music, .french): return "Musique"
        case (.applications, _): return "Applications"
        case (.home, .english): return "home"
        case (.home, .french): return "départ"
        case (.iCloudDrive, _): return "iCloud Drive"
        case (.trash, .english): return "Trash"
        case (.trash, .french): return "Corbeille"
        case (.recents, .english): return "Recents"
        case (.recents, .french): return "Récents"
        }
    }
}
