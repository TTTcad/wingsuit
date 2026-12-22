import Foundation

/// A place whose time people ask for.
struct InstantCity: Equatable {
    /// In English, and in French with the word that goes before it: “à Tokyo”, “au Japon”, “en Alberta”.
    let name: String
    let inFrench: String
    let timeZone: String

    /// The place a name stands for, compared as app names are (`InstantNames.squashed`).
    static func named(_ name: String) -> InstantCity? { byName[name] }

    private static let byName: [String: InstantCity] = {
        var table: [String: InstantCity] = [:]
        func add(_ city: InstantCity, _ names: [String]) {
            for name in names {
                let key = InstantNames.squashed(name)
                if !key.isEmpty, table[key] == nil { table[key] = city }
            }
        }
        for line in list.split(separator: "\n") {
            let parts = line.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3 else { continue }
            let city = InstantCity(name: parts[1], inFrench: parts[2], timeZone: parts[0])
            /// The French name without its first word: “Londres” from “à Londres”.
            func bare(_ french: String) -> String { french.split(separator: " ", maxSplits: 1).last.map(String.init) ?? french }
            add(city, [parts[1], bare(parts[2])])
            var last = city
            for other in parts.dropFirst(3) {
                guard other.hasPrefix("+") else {
                    add(last, [other])
                    continue
                }
                let names = other.dropFirst().split(separator: "|").map(String.init)
                let french = names.count > 1 ? names[1] : "à " + names[0]
                last = InstantCity(name: names[0], inFrench: french, timeZone: parts[0])
                add(last, [names[0], bare(french)])
            }
        }
        return table
    }()

    /// Every place, for the unit tests.
    static var all: [InstantCity] { Array(byName.values) }

    /// Whether this place is in the one named after it, as Vancouver is in “Canada”. “London, Ontario” isn't the one here.
    func isIn(_ region: String) -> Bool {
        if let zones = Self.countries[region] { return zones.contains { timeZone.hasPrefix($0) } }
        return Self.named(region)?.timeZone == timeZone
    }

    /// Countries with more than one time, and where their places are.
    private static let countries: [String: [String]] = {
        let canada = ["St_Johns", "Halifax", "Moncton", "Toronto", "Winnipeg", "Regina", "Edmonton", "Vancouver", "Whitehorse", "Iqaluit"]
            .map { "America/" + $0 }
        let states = ["New_York", "Detroit", "Chicago", "Denver", "Phoenix", "Los_Angeles", "Anchorage"].map { "America/" + $0 }
            + ["Pacific/Honolulu"]
        let mexico = ["America/Mexico_City", "America/Cancun"]
        var table = ["canada": canada, "australia": ["Australia/"], "australie": ["Australia/"], "mexico": mexico, "mexique": mexico,
                     "brazil": ["America/Sao_Paulo"], "bresil": ["America/Sao_Paulo"], "russia": ["Europe/Moscow"],
                     "russie": ["Europe/Moscow"],
                     "indonesia": ["Asia/Jakarta", "Asia/Makassar"], "indonesie": ["Asia/Jakarta", "Asia/Makassar"]]
        for name in ["us", "usa", "unitedstates", "unitedstatesofamerica", "america", "etatsunis"] { table[name] = states }
        return table
    }()

    /// Time zone; name; in French; other names. With “+”, another place there, and how French says it unless that is with
    /// “à”; the names after it are for that one.
    private static let list = """
    America/St_Johns; St. John’s; à Saint-Jean de Terre-Neuve; Saint John's Newfoundland; +Newfoundland|à Terre-Neuve
    America/St_Johns; Newfoundland time; heure de Terre-Neuve; NST; NDT
    America/Halifax; Halifax; à Halifax; +Nova Scotia|en Nouvelle-Écosse; +Prince Edward Island|à l’Île-du-Prince-Édouard; +Charlottetown
    America/Halifax; Atlantic time; heure de l’Atlantique; Atlantic; AST; ADT; Atlantic Standard Time
    America/Moncton; Moncton; à Moncton; +New Brunswick|au Nouveau-Brunswick; +Fredericton
    America/Toronto; Montreal; à Montréal; Montreal Quebec
    America/Toronto; Quebec City; à Québec; Ville de Québec; +Quebec|au Québec; +Laval; +Sherbrooke; +Trois-Rivières; +Gatineau
    America/Toronto; Toronto; à Toronto; Toronto Ontario; +Ontario|en Ontario; +Hamilton; +Mississauga
    America/Toronto; Ottawa; à Ottawa
    America/Winnipeg; Winnipeg; à Winnipeg; +Manitoba|au Manitoba
    America/Regina; Regina; à Regina; +Saskatchewan|en Saskatchewan; +Saskatoon
    America/Edmonton; Calgary; à Calgary; +Alberta|en Alberta; +Edmonton; +Banff
    America/Vancouver; Vancouver; à Vancouver; Vancouver BC; +British Columbia|en Colombie-Britannique; BC; +Whistler
    America/Whitehorse; Whitehorse; à Whitehorse; +Yukon|au Yukon
    America/Iqaluit; Iqaluit; à Iqaluit
    America/New_York; New York; à New York; New York City; NYC; +Manhattan; +Brooklyn
    America/New_York; Eastern time; heure de l’Est; Eastern; EST; EDT; ET; East Coast; the east coast; Côte Est; Eastern Standard Time
    America/New_York; Boston; à Boston; +Massachusetts|au Massachusetts
    America/New_York; Washington; à Washington; Washington DC; DC; D.C.
    America/New_York; Philadelphia; à Philadelphie; +Pittsburgh; +Cleveland; +Charlotte; +Baltimore; +Buffalo
    America/New_York; Atlanta; à Atlanta
    America/New_York; Miami; à Miami; +Orlando; +Tampa
    America/Detroit; Detroit; à Detroit; +Michigan|au Michigan
    America/Chicago; Chicago; à Chicago; +Illinois|en Illinois
    America/Chicago; Central time; heure du Centre; Central; CST; CDT; CT; Central Standard Time
    America/Chicago; Dallas; à Dallas; +Texas|au Texas; +Fort Worth; +Houston; +San Antonio; +Austin
    America/Chicago; New Orleans; à La Nouvelle-Orléans; Nouvelle-Orléans; +Louisiana|en Louisiane; +Nashville; +Memphis; +Minneapolis; +Milwaukee; +St. Louis; +Kansas City
    America/Denver; Denver; à Denver; +Colorado|au Colorado; +Salt Lake City; +Utah|en Utah
    America/Denver; Mountain time; heure des Rocheuses; MST; MDT; Mountain; Mountain Standard Time
    America/Phoenix; Phoenix; à Phoenix; +Arizona|en Arizona
    America/Los_Angeles; Los Angeles; à Los Angeles; LA; L.A.; +Hollywood; +San Diego
    America/Los_Angeles; San Francisco; à San Francisco; Bay Area; +Silicon Valley|dans la Silicon Valley; +San Jose; +Cupertino; +Sacramento
    America/Los_Angeles; California; en Californie
    America/Los_Angeles; Pacific time; heure du Pacifique; Pacific; PST; PDT; PT; West Coast; the west coast; Côte Ouest; Pacific Standard Time
    America/Los_Angeles; Seattle; à Seattle; +Washington State|dans l’État de Washington
    America/Los_Angeles; Las Vegas; à Las Vegas; Vegas; +Nevada|au Nevada
    America/Los_Angeles; Portland; à Portland; +Oregon|en Oregon
    America/Anchorage; Anchorage; à Anchorage; +Alaska|en Alaska
    Pacific/Honolulu; Honolulu; à Honolulu; +Hawaii|à Hawaï
    America/Mexico_City; Mexico City; à Mexico; CDMX; +Guadalajara
    America/Cancun; Cancun; à Cancún
    America/Havana; Havana; à La Havane; +Cuba
    America/Jamaica; Jamaica; en Jamaïque; Kingston Jamaica
    America/Santo_Domingo; the Dominican Republic; en République dominicaine; Dominican Republic; +Punta Cana; +Santo Domingo|à Saint-Domingue
    America/Port-au-Prince; Haiti; en Haïti; +Port-au-Prince
    America/Puerto_Rico; Puerto Rico; à Porto Rico; +San Juan
    America/Martinique; Martinique; en Martinique
    America/Guadeloupe; Guadeloupe; en Guadeloupe
    America/Bogota; Bogotá; à Bogota; +Colombia|en Colombie; +Medellín
    America/Lima; Lima; à Lima; +Peru|au Pérou
    America/Santiago; Santiago; à Santiago; +Chile|au Chili
    America/Caracas; Caracas; à Caracas; +Venezuela|au Venezuela
    America/Argentina/Buenos_Aires; Buenos Aires; à Buenos Aires; +Argentina|en Argentine
    America/Sao_Paulo; São Paulo; à São Paulo; +Rio de Janeiro; Rio; +Brasília|à Brasilia
    America/Costa_Rica; Costa Rica; au Costa Rica
    America/Panama; Panama; au Panama
    Atlantic/Reykjavik; Reykjavik; à Reykjavik; +Iceland|en Islande
    Europe/London; London; à Londres; London England; London UK
    Europe/London; the UK; au Royaume-Uni; UK; United Kingdom; +England|en Angleterre; +Britain|en Grande-Bretagne; Great Britain; +Manchester; +Birmingham; +Liverpool
    Europe/London; Edinburgh; à Édimbourg; +Scotland|en Écosse; +Glasgow
    Europe/Dublin; Dublin; à Dublin; +Ireland|en Irlande
    Europe/Lisbon; Lisbon; à Lisbonne; +Porto; +Portugal|au Portugal
    Europe/Paris; Paris; à Paris; Paris France; +France|en France; +Lyon; +Marseille; +Nice; +Toulouse; +Bordeaux; +Lille; +Nantes; +Strasbourg
    Europe/Brussels; Brussels; à Bruxelles; +Bruges; +Antwerp|à Anvers; +Belgium|en Belgique
    Europe/Amsterdam; Amsterdam; à Amsterdam; +Rotterdam; +the Netherlands|aux Pays-Bas; Netherlands; Holland; Hollande
    Europe/Luxembourg; Luxembourg; au Luxembourg
    Europe/Zurich; Zurich; à Zurich; +Geneva|à Genève; +Lausanne; +Bern|à Berne; +Switzerland|en Suisse
    Europe/Berlin; Berlin; à Berlin; +Hamburg|à Hambourg; +Frankfurt|à Francfort; +Cologne; +Munich; +Germany|en Allemagne
    Europe/Madrid; Madrid; à Madrid; +Barcelona|à Barcelone; +Seville|à Séville; +Valencia|à Valence; +Spain|en Espagne
    Europe/Rome; Rome; à Rome; +Milan; +Naples; +Venice|à Venise; +Florence; +Italy|en Italie
    Europe/Monaco; Monaco; à Monaco
    Europe/Vienna; Vienna; à Vienne; +Austria|en Autriche
    Europe/Prague; Prague; à Prague; +the Czech Republic|en République tchèque; Czech Republic; Czechia; République tchèque
    Europe/Warsaw; Warsaw; à Varsovie; +Kraków|à Cracovie; Krakow; +Poland|en Pologne
    Europe/Budapest; Budapest; à Budapest; +Hungary|en Hongrie
    Europe/Copenhagen; Copenhagen; à Copenhague; +Denmark|au Danemark
    Europe/Stockholm; Stockholm; à Stockholm; +Sweden|en Suède
    Europe/Oslo; Oslo; à Oslo; +Norway|en Norvège
    Europe/Helsinki; Helsinki; à Helsinki; +Finland|en Finlande
    Europe/Athens; Athens; à Athènes; +Greece|en Grèce
    Europe/Bucharest; Bucharest; à Bucarest; +Romania|en Roumanie
    Europe/Sofia; Sofia; à Sofia; +Bulgaria|en Bulgarie
    Europe/Belgrade; Belgrade; à Belgrade; +Serbia|en Serbie
    Europe/Zagreb; Zagreb; à Zagreb; +Croatia|en Croatie
    Europe/Kyiv; Kyiv; à Kyiv; Kiev; +Ukraine|en Ukraine
    Europe/Moscow; Moscow; à Moscou; +Saint Petersburg|à Saint-Pétersbourg
    Europe/Istanbul; Istanbul; à Istanbul; +Ankara; +Turkey|en Turquie
    Africa/Casablanca; Casablanca; à Casablanca; +Marrakesh|à Marrakech; +Rabat; +Morocco|au Maroc
    Africa/Algiers; Algiers; à Alger; +Algeria|en Algérie
    Africa/Tunis; Tunis; à Tunis; +Tunisia|en Tunisie
    Africa/Cairo; Cairo; au Caire; +Egypt|en Égypte; Le Caire
    Africa/Dakar; Dakar; à Dakar; +Senegal|au Sénégal
    Africa/Abidjan; Abidjan; à Abidjan; +Ivory Coast|en Côte d’Ivoire
    Africa/Accra; Accra; à Accra; +Ghana|au Ghana
    Africa/Lagos; Lagos; à Lagos; +Nigeria|au Nigeria
    Africa/Nairobi; Nairobi; à Nairobi; +Kenya|au Kenya
    Africa/Addis_Ababa; Addis Ababa; à Addis-Abeba; +Ethiopia|en Éthiopie
    Africa/Kinshasa; Kinshasa; à Kinshasa
    Africa/Johannesburg; Johannesburg; à Johannesburg; +Cape Town|au Cap; +South Africa|en Afrique du Sud
    Indian/Mauritius; Mauritius; à l’île Maurice; Île Maurice
    Indian/Reunion; Réunion; à La Réunion; Reunion Island
    Asia/Jerusalem; Jerusalem; à Jérusalem; +Tel Aviv|à Tel-Aviv; +Israel|en Israël
    Asia/Beirut; Beirut; à Beyrouth; +Lebanon|au Liban
    Asia/Riyadh; Riyadh; à Riyad; +Saudi Arabia|en Arabie saoudite
    Asia/Dubai; Dubai; à Dubaï; +Abu Dhabi|à Abou Dabi; +the UAE|aux Émirats arabes unis; UAE; United Arab Emirates
    Asia/Qatar; Doha; à Doha; +Qatar|au Qatar
    Asia/Tehran; Tehran; à Téhéran; +Iran|en Iran
    Asia/Karachi; Karachi; à Karachi; +Lahore; +Islamabad; +Pakistan|au Pakistan
    Asia/Kolkata; India; en Inde; IST
    Asia/Kolkata; Mumbai; à Mumbai; Bombay; +Delhi; +New Delhi; +Bangalore; +Bengaluru; +Chennai; +Kolkata|à Calcutta; +Hyderabad; +Pune
    Asia/Dhaka; Dhaka; à Dacca; +Bangladesh|au Bangladesh
    Asia/Kathmandu; Kathmandu; à Katmandou; +Nepal|au Népal
    Asia/Colombo; Colombo; à Colombo; +Sri Lanka|au Sri Lanka
    Asia/Bangkok; Bangkok; à Bangkok; +Thailand|en Thaïlande; +Phuket
    Asia/Ho_Chi_Minh; Ho Chi Minh City; à Hô Chi Minh-Ville; Saigon; Ho Chi Minh; +Hanoi|à Hanoï; +Vietnam|au Vietnam
    Asia/Phnom_Penh; Phnom Penh; à Phnom Penh; +Cambodia|au Cambodge
    Asia/Kuala_Lumpur; Kuala Lumpur; à Kuala Lumpur; +Malaysia|en Malaisie
    Asia/Singapore; Singapore; à Singapour
    Asia/Jakarta; Jakarta; à Jakarta
    Asia/Makassar; Bali; à Bali
    Asia/Manila; Manila; à Manille; +the Philippines|aux Philippines; Philippines
    Asia/Hong_Kong; Hong Kong; à Hong Kong
    Asia/Taipei; Taipei; à Taipei; +Taiwan|à Taïwan
    Asia/Shanghai; Shanghai; à Shanghai; +Beijing|à Pékin; Peking; +Shenzhen; +Guangzhou; +China|en Chine
    Asia/Seoul; Seoul; à Séoul; +Busan; +South Korea|en Corée du Sud; Korea; Corée
    Asia/Tokyo; Tokyo; à Tokyo; +Osaka; +Kyoto; +Japan|au Japon
    Asia/Tokyo; Japan Standard Time; heure du Japon; JST
    Australia/Perth; Perth; à Perth
    Australia/Adelaide; Adelaide; à Adélaïde
    Australia/Darwin; Darwin; à Darwin
    Australia/Brisbane; Brisbane; à Brisbane; +Queensland|au Queensland; +Gold Coast
    Australia/Sydney; Sydney; à Sydney; +Canberra; +New South Wales|en Nouvelle-Galles du Sud
    Australia/Melbourne; Melbourne; à Melbourne
    Australia/Hobart; Hobart; à Hobart; +Tasmania|en Tasmanie
    Pacific/Auckland; Auckland; à Auckland; +Wellington; +Christchurch; +New Zealand|en Nouvelle-Zélande
    Pacific/Fiji; Fiji; aux Fidji
    Pacific/Tahiti; Tahiti; à Tahiti; +French Polynesia|en Polynésie française
    Pacific/Noumea; Nouméa; à Nouméa; +New Caledonia|en Nouvelle-Calédonie
    Europe/Paris; Central European time; heure d’Europe centrale; CET; CEST; +Central Europe|en Europe centrale
    Europe/London; British time; heure britannique; BST; UK time
    GMT; UTC; temps universel; GMT; Greenwich; Greenwich Mean Time; Zulu; Zulu time; Z
    """
}
