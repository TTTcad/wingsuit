import Foundation

// Well-known websites by name, and where to look things up on them.

/// A website, by its name or by an address the user gave.
struct InstantSite: Equatable {
    /// As the user is told: “YouTube”, or “example.com”.
    var name: String
    var address: String

    init(name: String, address: String) {
        self.name = name
        self.address = address
    }

    /// An address as it was written: “example.com/a” or “https://example.com”. Nil if it isn't one.
    init?(written: String) {
        let lowercase = written.lowercased()
        let hasScheme = lowercase.hasPrefix("http://") || lowercase.hasPrefix("https://")
        // A server on this Mac has no certificate.
        let address = hasScheme ? written : (lowercase.hasPrefix("localhost") ? "http://" : "https://") + written
        guard var components = URLComponents(string: address), let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        // “X.com” is x.com; what follows it may well be told apart by its capitals.
        components.host = host
        components.scheme = components.scheme?.lowercased()
        guard let tidy = components.string, components.url != nil else { return nil }
        self.address = tidy
        name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var url: URL? { URL(string: address) }
}

/// Somewhere to look things up.
struct InstantEngine: Equatable {
    let id: String
    /// As the user is told: “Searched YouTube for …”.
    let name: String
    /// The address, with `{q}` where the words go.
    let template: String

    static let place = "{q}"

    func address(for words: String) -> String {
        template.replacingOccurrences(of: Self.place, with: Self.encoded(words))
    }

    /// The words as an address holds them: everything but letters, digits and a few marks written as its code, so that no
    /// word can change where the address leads.
    static func encoded(_ words: String) -> String {
        words.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    private static let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

/// Something to look up, or a place to find the way to.
struct InstantSearch: Equatable {
    var words: String
    var engine: InstantEngine
    /// No place to look was named: Google, unless the words around it say otherwise.
    var isUsualEngine = false
    /// For directions: from where, if that was said.
    var from: String?

    var address: String {
        guard engine.id == InstantEngine.directionsID, let from else { return engine.address(for: words) }
        return engine.address(for: words) + "&origin=" + InstantEngine.encoded(from)
    }

    var url: URL? { URL(string: address) }

    /// The same in the app of the site, where that is on this Mac: only Spotify's takes it.
    var addressInApp: String? { engine.id == "spotify" ? "spotify:search:" + InstantEngine.encoded(words) : nil }
}

extension InstantEngine {
    static let directionsID = "directions"

    static let google = InstantEngine(id: "google", name: "Google", template: "https://www.google.com/search?q={q}")
    static let images = InstantEngine(id: "images", name: "Google Images", template: "https://www.google.com/search?tbm=isch&q={q}")
    static let maps = InstantEngine(id: "maps", name: "Google Maps", template: "https://www.google.com/maps/search/?api=1&query={q}")
    static let directions = InstantEngine(id: directionsID, name: "Google Maps", template: "https://www.google.com/maps/dir/?api=1&destination={q}")
    static let youTube = InstantEngine(id: "youtube", name: "YouTube", template: "https://www.youtube.com/results?search_query={q}")

    /// The place `name` stands for, compared as `InstantWord.key`s are, joined with spaces; nil if it is none known.
    /// `region`: where the user is, such as “CA”, for shops that have a site for each country.
    static func named(_ name: String, region: String, language: InstantLanguage) -> InstantEngine? {
        guard let id = ids[name] else { return nil }
        switch id {
        case "google": return google
        case "images": return images
        case "maps": return maps
        case "youtube": return youTube
        case "amazon": return InstantEngine(id: id, name: "Amazon", template: "https://www.amazon.\(amazonEnd(region))/s?k={q}")
        case "ebay": return InstantEngine(id: id, name: "eBay", template: "https://www.ebay.\(ebayEnd(region))/sch/i.html?_nkw={q}")
        case "wikipedia":
            let subdomain = language == .french ? "fr" : "en"
            return InstantEngine(id: id, name: "Wikipedia", template: "https://\(subdomain).wikipedia.org/w/index.php?search={q}")
        default:
            return others[id].map { InstantEngine(id: id, name: $0.0, template: $0.1) }
        }
    }

    static func amazonEnd(_ region: String) -> String {
        ["CA": "ca", "FR": "fr", "GB": "co.uk", "IE": "ie", "DE": "de", "AT": "de", "ES": "es", "IT": "it", "NL": "nl", "BE": "com.be",
         "SE": "se", "PL": "pl", "JP": "co.jp", "IN": "in", "AU": "com.au", "MX": "com.mx", "BR": "com.br", "SG": "sg",
         "AE": "ae"][region] ?? "com"
    }

    static func ebayEnd(_ region: String) -> String {
        ["CA": "ca", "FR": "fr", "GB": "co.uk", "IE": "ie", "DE": "de", "AT": "at", "ES": "es", "IT": "it", "NL": "nl", "BE": "be",
         "AU": "com.au"][region]
            ?? "com"
    }

    /// Name and address of the rest, by id.
    private static let others: [String: (String, String)] = [
        "reddit": ("Reddit", "https://www.reddit.com/search/?q={q}"),
        "github": ("GitHub", "https://github.com/search?type=repositories&q={q}"),
        "spotify": ("Spotify", "https://open.spotify.com/search/{q}"),
        "netflix": ("Netflix", "https://www.netflix.com/search?q={q}"),
        "twitch": ("Twitch", "https://www.twitch.tv/search?term={q}"),
        "tiktok": ("TikTok", "https://www.tiktok.com/search?q={q}"),
        "pinterest": ("Pinterest", "https://www.pinterest.com/search/pins/?q={q}"),
        "etsy": ("Etsy", "https://www.etsy.com/search?q={q}"),
        "imdb": ("IMDb", "https://www.imdb.com/find/?q={q}"),
        "x": ("X", "https://x.com/search?q={q}"),
        "stackoverflow": ("Stack Overflow", "https://stackoverflow.com/search?q={q}"),
        "duckduckgo": ("DuckDuckGo", "https://duckduckgo.com/?q={q}"),
        "bing": ("Bing", "https://www.bing.com/search?q={q}"),
        "ecosia": ("Ecosia", "https://www.ecosia.org/search?q={q}"),
        "news": ("Google News", "https://news.google.com/search?q={q}"),
        "shopping": ("Google Shopping", "https://www.google.com/search?tbm=shop&q={q}"),
        "scholar": ("Google Scholar", "https://scholar.google.com/scholar?q={q}"),
        "drive": ("Google Drive", "https://drive.google.com/drive/search?q={q}"),
        "youtubemusic": ("YouTube Music", "https://music.youtube.com/search?q={q}"),
        "soundcloud": ("SoundCloud", "https://soundcloud.com/search?q={q}"),
        "roblox": ("Roblox", "https://www.roblox.com/discover/?Keyword={q}"),
        "steam": ("Steam", "https://store.steampowered.com/search/?term={q}"),
        "thingiverse": ("Thingiverse", "https://www.thingiverse.com/search?q={q}"),
        "printables": ("Printables", "https://www.printables.com/search/models?q={q}"),
        "makerworld": ("MakerWorld", "https://makerworld.com/en/search/models?keyword={q}"),
        "walmart": ("Walmart", "https://www.walmart.com/search?q={q}"),
        "wolframalpha": ("Wolfram Alpha", "https://www.wolframalpha.com/input?i={q}"),
        "genius": ("Genius", "https://genius.com/search?q={q}"),
        "npm": ("npm", "https://www.npmjs.com/search?q={q}"),
        "mdn": ("MDN", "https://developer.mozilla.org/en-US/search?q={q}"),
        "quora": ("Quora", "https://www.quora.com/search?q={q}"),
        "goodreads": ("Goodreads", "https://www.goodreads.com/search?q={q}"),
        "unsplash": ("Unsplash", "https://unsplash.com/s/photos/{q}"),
        "giphy": ("GIPHY", "https://giphy.com/search/{q}"),
        "archive": ("the Internet Archive", "https://archive.org/search?query={q}"),
        "dictionary": ("Dictionary.com", "https://www.dictionary.com/browse/{q}"),
    ]

    /// What people call each of them.
    private static let ids: [String: String] = {
        let names: [(String, String)] = [
            ("google", "google|google search|web|internet|net|online|recherche google|toile"),
            ("images", "google images|google image|images|google photos search|images google|google picture"),
            ("maps", "google maps|google map|maps|plans|carte|apple maps|map|google carte"),
            ("youtube", "youtube|you tube|yt"), ("amazon", "amazon"), ("ebay", "ebay|e bay"),
            ("wikipedia", "wikipedia|wiki|wikipedia org"), ("reddit", "reddit"), ("github", "github|git hub"),
            ("spotify", "spotify"), ("netflix", "netflix"), ("twitch", "twitch"), ("tiktok", "tiktok|tik tok"),
            ("pinterest", "pinterest"), ("etsy", "etsy"), ("imdb", "imdb"), ("x", "x|twitter"),
            ("stackoverflow", "stack overflow|stackoverflow"), ("duckduckgo", "duckduckgo|duck duck go"), ("bing", "bing"),
            ("ecosia", "ecosia"), ("news", "google news|google actualites"), ("shopping", "google shopping"),
            ("scholar", "google scholar"), ("drive", "google drive"), ("youtubemusic", "youtube music|you tube music"),
            ("soundcloud", "soundcloud|sound cloud"), ("roblox", "roblox"), ("steam", "steam"),
            ("thingiverse", "thingiverse|thingi verse"), ("printables", "printables"), ("makerworld", "makerworld|maker world"),
            ("walmart", "walmart"), ("wolframalpha", "wolfram alpha|wolframalpha|wolfram"), ("genius", "genius"),
            ("npm", "npm"), ("mdn", "mdn"), ("quora", "quora"), ("goodreads", "goodreads|good reads"), ("unsplash", "unsplash"),
            ("giphy", "giphy"), ("archive", "internet archive|archive org"), ("dictionary", "dictionary com"),
        ]
        var ids: [String: String] = [:]
        for (id, all) in names { for name in all.split(separator: "|") { ids[String(name)] = id } }
        return ids
    }()

    /// Every name a place to look things up goes by, for finding one at the end of what was said.
    static let mostWordsInName = 3
}

/// The websites Wingsuit knows by name.
enum InstantSites {
    /// The site `name` stands for, compared as app names are (`InstantNames.squashed`). `region`: where the user is.
    /// Whether that is what was meant is for `InstantNaming.isSite`: many of the names are ordinary words too.
    static func named(_ name: String, region: String) -> InstantSite? {
        guard let entry = byName[name]?.entry else { return nil }
        return InstantSite(name: entry.name, address: entry.regional[region] ?? entry.address)
    }

    /// The article a name has of its own, such as “le” in Le Monde and “the” in The Guardian.
    static func article(of name: String) -> String? { byName[name]?.article }

    /// Whether nothing but a website, or its app, has this name: “the Spotify” is Spotify all the same.
    static func isBrand(_ name: String) -> Bool {
        guard let named = byName[name] else { return false }
        return !InstantNaming.isDoubtful(name) && (named.article == nil || named.article == "the")
    }

    struct Entry {
        let name: String
        let address: String
        let names: [String]
        var regional: [String: String] = [:]
    }

    private static let byName: [String: (entry: Entry, article: String?)] = {
        var table: [String: (entry: Entry, article: String?)] = [:]
        for entry in all {
            for name in [entry.name] + entry.names {
                let words = InstantText.words(of: name).map(\.key), key = InstantNames.squashed(words)
                guard table[key] == nil else { continue }
                table[key] = (entry, words.count > 1 && ["the", "le", "la", "les", "l"].contains(words[0]) ? words[0] : nil)
            }
        }
        return table
    }()

    private static func site(_ name: String, _ address: String, _ names: String = "", _ regional: [String: String] = [:]) -> Entry {
        Entry(name: name, address: "https://" + address, names: names.split(separator: "|").map(String.init),
              regional: regional.mapValues { "https://" + $0 })
    }

    static let all: [Entry] = [
        // Watching and listening.
        site("YouTube", "www.youtube.com", "you tube|yt|u tube"),
        site("YouTube Music", "music.youtube.com"), site("YouTube Studio", "studio.youtube.com"),
            site("YouTube Kids", "www.youtubekids.com"),
        site("Netflix", "www.netflix.com", "net flix|netflicks|net flicks"),
            site("Prime Video", "www.primevideo.com", "amazon prime video|amazon video|amazon prime"),
        site("Disney+", "www.disneyplus.com", "disney plus|disney"), site("Crave", "www.crave.ca"), site("Hulu", "www.hulu.com"),
        site("HBO Max", "www.hbomax.com", "max|hbo"), site("Paramount+", "www.paramountplus.com", "paramount plus|paramount"),
        site("Peacock", "www.peacocktv.com", "peacock tv"), site("Apple TV", "tv.apple.com", "apple tv plus"),
            site("Tou.tv", "ici.tou.tv", "tou tv|ici tou tv"),
        site("CBC Gem", "gem.cbc.ca"), site("Twitch", "www.twitch.tv", "twitch tv"),
            site("Crunchyroll", "www.crunchyroll.com", "crunchy roll"),
        site("Vimeo", "vimeo.com"), site("Dailymotion", "www.dailymotion.com", "daily motion"), site("Plex", "app.plex.tv"),
        site("Spotify", "open.spotify.com", "spotify web"), site("SoundCloud", "soundcloud.com", "sound cloud"),
            site("Deezer", "www.deezer.com"),
        site("Tidal", "listen.tidal.com"), site("Bandcamp", "bandcamp.com", "band camp"), site("Pandora", "www.pandora.com"),
        site("Audible", "www.audible.com", "", ["CA": "www.audible.ca", "FR": "www.audible.fr", "GB": "www.audible.co.uk"]),
        site("Genius", "genius.com"), site("Last.fm", "www.last.fm", "last fm"),
        // Google.
        site("Google", "www.google.com", "google search"), site("Gmail", "mail.google.com", "g mail|google mail"),
        site("Google Drive", "drive.google.com", "g drive"), site("Google Docs", "docs.google.com/document", "google doc|google documents"),
        site("Google Sheets", "docs.google.com/spreadsheets", "google sheet"),
            site("Google Slides", "docs.google.com/presentation", "google slide"),
        site("Google Forms", "docs.google.com/forms", "google form"), site("Google Calendar", "calendar.google.com", "google agenda"),
        site("Google Photos", "photos.google.com"), site("Google Maps", "www.google.com/maps", "google map"),
        site("Google Translate", "translate.google.com", "google traduction|google trad"),
            site("Google Classroom", "classroom.google.com", "classroom"),
        site("Google Meet", "meet.google.com"), site("Google Chat", "chat.google.com"), site("Google Keep", "keep.google.com"),
        site("Google News", "news.google.com", "google actualites"), site("Google Scholar", "scholar.google.com"),
        site("Google Flights", "www.google.com/travel/flights", "google flight|google vols"), site("Google Earth", "earth.google.com/web"),
        site("Google Finance", "www.google.com/finance"), site("Google Images", "images.google.com"),
            site("Google Analytics", "analytics.google.com"),
        site("Google Play", "play.google.com", "google play store|play store"), site("Google Fonts", "fonts.google.com"),
        site("Google Colab", "colab.research.google.com", "colab"),
            site("Google Cloud", "console.cloud.google.com", "google cloud console"),
        site("Google Search Console", "search.google.com/search-console", "search console"),
            site("NotebookLM", "notebooklm.google.com", "notebook lm"),
        // Mail and office.
        site("Outlook", "outlook.live.com", "outlook web|hotmail|outlook com"),
            site("Microsoft 365", "m365.cloud.microsoft", "office 365|microsoft office|office online"),
        site("OneDrive", "onedrive.live.com", "one drive"), site("Microsoft Teams", "teams.microsoft.com", "teams web"),
        site("Yahoo", "www.yahoo.com"), site("Yahoo Mail", "mail.yahoo.com"), site("Yahoo Finance", "finance.yahoo.com"),
        site("Proton Mail", "mail.proton.me", "protonmail|proton"), site("iCloud", "www.icloud.com", "i cloud|icloud com"),
        site("iCloud Mail", "www.icloud.com/mail"), site("Fastmail", "app.fastmail.com", "fast mail"), site("Zoho", "www.zoho.com"),
        // People.
        site("Facebook", "www.facebook.com", "face book|fb"), site("Messenger", "www.messenger.com", "facebook messenger"),
        site("Facebook Marketplace", "www.facebook.com/marketplace", "marketplace"), site("Instagram", "www.instagram.com", "insta|ig"),
        site("Threads", "www.threads.com"), site("WhatsApp", "web.whatsapp.com", "whatsapp web|whats app"),
            site("TikTok", "www.tiktok.com", "tik tok|tick tock|tic tac toc"),
        site("Snapchat", "web.snapchat.com", "snap chat|snapchat web"), site("X", "x.com", "twitter"),
            site("Bluesky", "bsky.app", "blue sky"),
        site("Mastodon", "mastodon.social"), site("LinkedIn", "www.linkedin.com", "linked in"), site("Pinterest", "www.pinterest.com"),
        site("Reddit", "www.reddit.com"), site("Tumblr", "www.tumblr.com", "tumbler"), site("Quora", "www.quora.com"),
        site("Discord", "discord.com/app", "discord web"), site("Telegram", "web.telegram.org", "telegram web"),
            site("Medium", "medium.com"),
        site("Substack", "substack.com", "sub stack"), site("Patreon", "www.patreon.com"), site("Meetup", "www.meetup.com"),
            site("Eventbrite", "www.eventbrite.com"),
        // Shopping.
        site("Amazon", "www.amazon.com", "", ["CA": "www.amazon.ca", "FR": "www.amazon.fr", "GB": "www.amazon.co.uk", "DE": "www.amazon.de",
                                               "ES": "www.amazon.es", "IT": "www.amazon.it", "JP": "www.amazon.co.jp",
                                               "AU": "www.amazon.com.au",
                                               "BE": "www.amazon.com.be", "NL": "www.amazon.nl", "IN": "www.amazon.in",
                                               "MX": "www.amazon.com.mx",
                                               "BR": "www.amazon.com.br", "SE": "www.amazon.se", "PL": "www.amazon.pl",
                                               "IE": "www.amazon.ie"]),
        site("eBay", "www.ebay.com", "e bay",
             ["CA": "www.ebay.ca", "FR": "www.ebay.fr", "GB": "www.ebay.co.uk", "DE": "www.ebay.de", "AU": "www.ebay.com.au"]),
        site("Etsy", "www.etsy.com"), site("Walmart", "www.walmart.com", "wal mart", ["CA": "www.walmart.ca"]),
        site("Best Buy", "www.bestbuy.com", "bestbuy", ["CA": "www.bestbuy.ca"]),
            site("Costco", "www.costco.com", "", ["CA": "www.costco.ca", "GB": "www.costco.co.uk"]),
        site("IKEA", "www.ikea.com", "i kea"), site("Target", "www.target.com"), site("AliExpress", "www.aliexpress.com", "ali express"),
        site("Temu", "www.temu.com"), site("Shein", "www.shein.com"), site("Kijiji", "www.kijiji.ca"),
            site("Craigslist", "www.craigslist.org", "craigs list"),
        site("Canadian Tire", "www.canadiantire.ca"), site("Home Depot", "www.homedepot.com", "the home depot", ["CA": "www.homedepot.ca"]),
        site("Lowe’s", "www.lowes.com", "lowes"),
            site("Wayfair", "www.wayfair.com", "", ["CA": "www.wayfair.ca", "GB": "www.wayfair.co.uk"]),
        site("Newegg", "www.newegg.com", "new egg", ["CA": "www.newegg.ca"]),
            site("Apple", "www.apple.com", "apple com|apple store online"),
        site("Nike", "www.nike.com"), site("Adidas", "www.adidas.com", "", ["CA": "www.adidas.ca", "FR": "www.adidas.fr"]),
        site("Sephora", "www.sephora.com"), site("Zara", "www.zara.com"), site("H&M", "www2.hm.com", "h and m"),
            site("Uniqlo", "www.uniqlo.com"),
        site("Simons", "www.simons.ca", "la maison simons"), site("Indigo", "www.indigo.ca", "chapters"),
        site("Uber Eats", "www.ubereats.com", "ubereats"), site("DoorDash", "www.doordash.com", "door dash"),
            site("Skip", "www.skipthedishes.com", "skip the dishes"),
        site("Instacart", "www.instacart.com", "insta cart"), site("Uber", "www.uber.com"),
        // Travel.
        site("Airbnb", "www.airbnb.com", "air bnb|air b and b|air b n b",
             ["CA": "www.airbnb.ca", "FR": "www.airbnb.fr", "GB": "www.airbnb.co.uk"]),
        site("Booking.com", "www.booking.com", "booking"),
            site("Expedia", "www.expedia.com", "", ["CA": "www.expedia.ca", "FR": "www.expedia.fr"]),
        site("Tripadvisor", "www.tripadvisor.com", "trip advisor", ["CA": "www.tripadvisor.ca", "FR": "www.tripadvisor.fr"]),
        site("Kayak", "www.kayak.com", "", ["CA": "www.ca.kayak.com", "FR": "www.kayak.fr"]),
            site("Skyscanner", "www.skyscanner.com", "sky scanner", ["CA": "www.skyscanner.ca", "FR": "www.skyscanner.fr"]),
        site("Air Canada", "www.aircanada.com"), site("WestJet", "www.westjet.com", "west jet"),
            site("VIA Rail", "www.viarail.ca", "via rail canada"),
        site("Air France", "www.airfrance.com"), site("SNCF Connect", "www.sncf-connect.com", "sncf"),
            site("Flightradar24", "www.flightradar24.com", "flight radar|flight radar 24"),
        // Looking things up, and learning.
        site("Wikipedia", "www.wikipedia.org", "wiki|wikipedia org"), site("Wiktionary", "www.wiktionary.org"),
            site("IMDb", "www.imdb.com", "i m d b"),
        site("Rotten Tomatoes", "www.rottentomatoes.com"), site("Letterboxd", "letterboxd.com", "letterbox d|letterboxed"),
            site("Goodreads", "www.goodreads.com", "good reads"),
        site("Wolfram Alpha", "www.wolframalpha.com", "wolfram"), site("Khan Academy", "www.khanacademy.org"),
            site("Duolingo", "www.duolingo.com", "duo lingo"),
        site("Quizlet", "quizlet.com"), site("Kahoot", "kahoot.com", "kahoot it"), site("Coursera", "www.coursera.org"),
            site("Udemy", "www.udemy.com"),
        site("edX", "www.edx.org", "ed x"), site("Brilliant", "brilliant.org"),
            site("Desmos", "www.desmos.com/calculator", "desmos calculator|desmos graphing calculator"),
        site("GeoGebra", "www.geogebra.org", "geo gebra"), site("DeepL", "www.deepl.com/translator", "deep l"),
            site("Dictionary.com", "www.dictionary.com", "dictionary com"),
        site("Merriam-Webster", "www.merriam-webster.com", "merriam webster"), site("Thesaurus.com", "www.thesaurus.com", "thesaurus"),
        site("WordReference", "www.wordreference.com", "word reference"),
            site("Internet Archive", "archive.org", "the internet archive|archive org"),
        site("Wayback Machine", "web.archive.org"), site("WikiHow", "www.wikihow.com", "wiki how"),
            site("Alloprof", "www.alloprof.qc.ca", "allo prof"),
        site("NASA", "www.nasa.gov"),
        // Assistants.
        site("ChatGPT", "chatgpt.com", "chat gpt|chat g p t|chat gbt"), site("Claude", "claude.ai", "claude ai|claude web"),
            site("Gemini", "gemini.google.com", "google gemini"),
        site("Copilot", "copilot.microsoft.com", "microsoft copilot"), site("Perplexity", "www.perplexity.ai", "perplexity ai"),
        site("Midjourney", "www.midjourney.com", "mid journey"), site("Hugging Face", "huggingface.co", "huggingface"),
            site("OpenAI", "openai.com"),
        site("Anthropic", "www.anthropic.com"), site("Claude Console", "platform.claude.com", "anthropic console"),
            site("Poe", "poe.com"), site("Grok", "grok.com"),
        site("Character.AI", "character.ai", "character ai"), site("Suno", "suno.com", "suno ai"),
            site("Le Chat", "chat.mistral.ai", "mistral|mistral le chat"),
        // Making things.
        site("GitHub", "github.com", "git hub"), site("GitLab", "gitlab.com", "git lab"), site("Bitbucket", "bitbucket.org", "bit bucket"),
        site("Stack Overflow", "stackoverflow.com", "stackoverflow"), site("npm", "www.npmjs.com", "n p m"), site("PyPI", "pypi.org"),
        site("Docker Hub", "hub.docker.com"), site("MDN", "developer.mozilla.org", "mdn web docs"),
            site("W3Schools", "www.w3schools.com", "w3 schools|w three schools"),
        site("CodePen", "codepen.io", "code pen"), site("Replit", "replit.com", "repl it"), site("Vercel", "vercel.com"),
            site("Netlify", "app.netlify.com"),
        site("AWS", "console.aws.amazon.com", "amazon web services|aws console"),
            site("Azure", "portal.azure.com", "microsoft azure|azure portal"),
        site("Cloudflare", "dash.cloudflare.com", "cloud flare"), site("DigitalOcean", "cloud.digitalocean.com", "digital ocean"),
            site("Supabase", "supabase.com"),
        site("Figma", "www.figma.com"), site("Canva", "www.canva.com"), site("Notion", "www.notion.so", "notion web"),
            site("Trello", "trello.com"),
        site("Asana", "app.asana.com"), site("Airtable", "airtable.com", "air table"), site("Miro", "miro.com"),
            site("Jira", "www.atlassian.com/software/jira"),
        site("Linear", "linear.app"), site("Slack", "app.slack.com", "slack web"), site("Zoom", "zoom.us", "zoom us"),
            site("Dropbox", "www.dropbox.com", "drop box"),
        site("Box", "app.box.com"), site("WeTransfer", "wetransfer.com", "we transfer"), site("Adobe", "www.adobe.com"),
            site("Behance", "www.behance.net"),
        site("Dribbble", "dribbble.com", "dribble"), site("Unsplash", "unsplash.com"), site("Pexels", "www.pexels.com"),
            site("Shutterstock", "www.shutterstock.com", "shutter stock"),
        site("Freepik", "www.freepik.com", "free pik"), site("LeetCode", "leetcode.com", "leet code"),
            site("Hacker News", "news.ycombinator.com", "hackernews"),
        site("Product Hunt", "www.producthunt.com"), site("Kaggle", "www.kaggle.com"),
            site("WordPress", "wordpress.com", "word press"), site("Wix", "www.wix.com"),
        site("Squarespace", "www.squarespace.com", "square space"), site("Shopify", "www.shopify.com"),
            site("Overleaf", "www.overleaf.com", "over leaf"),
        site("Thingiverse", "www.thingiverse.com", "thingi verse"), site("Printables", "www.printables.com"),
            site("MakerWorld", "makerworld.com", "maker world"),
        site("Tinkercad", "www.tinkercad.com", "tinker cad"), site("Onshape", "cad.onshape.com", "on shape"),
            site("Instructables", "www.instructables.com"),
        site("GrabCAD", "grabcad.com", "grab cad"), site("Arduino", "www.arduino.cc"), site("Scratch", "scratch.mit.edu"),
            site("Autodesk", "www.autodesk.com"),
        // News, sport and weather.
        site("CNN", "www.cnn.com", "c n n"), site("BBC", "www.bbc.com", "bbc news|b b c"),
            site("The New York Times", "www.nytimes.com", "new york times|ny times|nyt"),
        site("The Washington Post", "www.washingtonpost.com", "washington post"), site("The Guardian", "www.theguardian.com", "guardian"),
        site("The Globe and Mail", "www.theglobeandmail.com", "globe and mail"), site("CBC", "www.cbc.ca", "cbc news|c b c"),
        site("Radio-Canada", "ici.radio-canada.ca", "radio canada|ici radio canada"),
            site("La Presse", "www.lapresse.ca", "lapresse"), site("Le Devoir", "www.ledevoir.com"),
        site("Le Journal de Montréal", "www.journaldemontreal.com", "journal de montreal"), site("Le Monde", "www.lemonde.fr"),
            site("Le Figaro", "www.lefigaro.fr"),
        site("Libération", "www.liberation.fr"), site("TVA Nouvelles", "www.tvanouvelles.ca", "tva"),
            site("Noovo", "www.noovo.info"), site("CTV News", "www.ctvnews.ca", "ctv"),
        site("Global News", "globalnews.ca"), site("Reuters", "www.reuters.com"), site("AP News", "apnews.com", "associated press"),
            site("NPR", "www.npr.org"),
        site("Fox News", "www.foxnews.com"), site("Bloomberg", "www.bloomberg.com"),
            site("The Wall Street Journal", "www.wsj.com", "wall street journal|wsj"),
        site("Forbes", "www.forbes.com"), site("The Verge", "www.theverge.com", "verge"),
            site("TechCrunch", "techcrunch.com", "tech crunch"), site("Wired", "www.wired.com"),
        site("Ars Technica", "arstechnica.com"), site("MacRumors", "www.macrumors.com", "mac rumors|mac rumours"),
            site("9to5Mac", "9to5mac.com", "nine to five mac"),
        site("ESPN", "www.espn.com", "e s p n"), site("TSN", "www.tsn.ca"), site("RDS", "www.rds.ca"),
            site("Sportsnet", "www.sportsnet.ca", "sports net"),
        site("NHL", "www.nhl.com"), site("NBA", "www.nba.com"), site("NFL", "www.nfl.com"), site("MLB", "www.mlb.com"),
            site("FIFA", "www.fifa.com"),
        site("L’Équipe", "www.lequipe.fr", "lequipe"), site("Formula 1", "www.formula1.com", "f1|formula one"),
        site("The Weather Network", "www.theweathernetwork.com", "weather network"),
            site("MétéoMédia", "www.meteomedia.com", "meteo media"),
        site("Weather.com", "weather.com", "the weather channel|weather channel"),
            site("AccuWeather", "www.accuweather.com", "accu weather"),
        site("Météo-France", "meteofrance.com", "meteo france"), site("Environment Canada", "weather.gc.ca"),
        // Playing.
        site("Roblox", "www.roblox.com", "roblox website"), site("Minecraft", "www.minecraft.net", "minecraft website"),
            site("Steam", "store.steampowered.com", "steam store"),
        site("Epic Games", "store.epicgames.com", "epic games store"), site("itch.io", "itch.io", "itch|itch io"),
            site("Xbox", "www.xbox.com", "x box"),
        site("PlayStation", "www.playstation.com", "play station"), site("Nintendo", "www.nintendo.com"),
            site("Chess.com", "www.chess.com", "chess com"), site("Lichess", "lichess.org", "li chess"),
        site("Poki", "poki.com"), site("Coolmath Games", "www.coolmathgames.com", "cool math games|cool math"),
            site("Wordle", "www.nytimes.com/games/wordle"),
        site("CurseForge", "www.curseforge.com", "curse forge"), site("Modrinth", "modrinth.com"),
            site("GeoGuessr", "www.geoguessr.com", "geo guesser|geoguesser"),
        site("Neal.fun", "neal.fun", "neal fun"), site("Speedrun.com", "www.speedrun.com", "speedrun"), site("Fandom", "www.fandom.com"),
        // Reading and drawing.
        site("Wattpad", "www.wattpad.com", "watt pad"), site("Archive of Our Own", "archiveofourown.org", "ao3|a o 3"),
            site("Webtoon", "www.webtoons.com", "web toon|webtoons"),
        site("Project Gutenberg", "www.gutenberg.org", "gutenberg"), site("DeviantArt", "www.deviantart.com", "deviant art"),
            site("GIPHY", "giphy.com"), site("Tenor", "tenor.com"),
        // Useful.
        site("PayPal", "www.paypal.com", "pay pal"), site("Wise", "wise.com"),
            site("Speedtest", "www.speedtest.net", "speed test|speedtest net|test de vitesse"),
            site("Fast.com", "fast.com", "fast com"),
        site("Downdetector", "downdetector.com", "down detector", ["CA": "downdetector.ca", "FR": "downdetector.fr"]),
            site("Zillow", "www.zillow.com"), site("Realtor.ca", "www.realtor.ca", "realtor"),
        site("Centris", "www.centris.ca"), site("DuProprio", "duproprio.com", "du proprio"),
            site("Indeed", "www.indeed.com", "", ["CA": "ca.indeed.com", "FR": "fr.indeed.com", "GB": "uk.indeed.com"]),
        site("Glassdoor", "www.glassdoor.com", "glass door", ["CA": "www.glassdoor.ca"]),
            site("Canada Post", "www.canadapost-postescanada.ca", "postes canada"),
        site("UPS", "www.ups.com"), site("FedEx", "www.fedex.com", "fed ex"), site("DHL", "www.dhl.com"),
            site("USPS", "www.usps.com"), site("La Poste", "www.laposte.fr"),
        site("Canada.ca", "www.canada.ca", "canada ca|government of canada|gouvernement du canada"),
            site("Québec.ca", "www.quebec.ca", "quebec ca|gouvernement du quebec"),
        site("Leboncoin", "www.leboncoin.fr", "le bon coin"), site("Doctolib", "www.doctolib.fr", "docto lib"),
            site("Marmiton", "www.marmiton.org"), site("Ricardo", "www.ricardocuisine.com", "ricardo cuisine"),
        site("Allrecipes", "www.allrecipes.com", "all recipes"),
            site("Yelp", "www.yelp.com", "", ["CA": "www.yelp.ca", "FR": "www.yelp.fr"]),
            site("OpenTable", "www.opentable.com", "open table", ["CA": "www.opentable.ca"]),
        site("Strava", "www.strava.com"), site("Bitwarden", "vault.bitwarden.com", "bitwarden web"),
            site("DuckDuckGo", "duckduckgo.com", "duck duck go"), site("Bing", "www.bing.com"),
        site("Ecosia", "www.ecosia.org"),
    ]
}
