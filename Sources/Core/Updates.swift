import Foundation
import zlib

// Wingsuit's updates: which release on GitHub is newer than the running Wingsuit, which of its files to
// download, whether that file is safe to unpack, and what Settings says meanwhile. Updater.swift does
// the downloading, checking and installing.

/// A version number such as 1.1.0, as Wingsuit's releases are named. 1.1 and 1.1.0 are the same version.
struct AppVersion: Comparable, Hashable, CustomStringConvertible, Sendable {
    /// As written, e.g. [1, 1, 0].
    let numbers: [Int]

    /// Reads "1.1.0", "v1.1.0" or "1.1": one to four whole numbers between dots, after an optional "v".
    /// Nil for anything else, such as "1.1-beta", "1..1", "1.1." or "".
    init?(_ text: String) {
        var text = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            // Nine digits at most, so that no number is too big for an Int.
            guard (1...9).contains(part.count), part.allSatisfy({ ("0"..."9").contains($0) }),
                  let number = Int(part) else { return nil }
            numbers.append(number)
        }
        self.numbers = numbers
    }

    /// Without the zeros at the end, which change nothing: 1.1.0 is 1.1.
    private var significant: [Int] {
        var numbers = numbers
        while numbers.count > 1, numbers.last == 0 { numbers.removeLast() }
        return numbers
    }

    static func == (left: AppVersion, right: AppVersion) -> Bool {
        left.significant == right.significant
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(significant)
    }

    static func < (left: AppVersion, right: AppVersion) -> Bool {
        for index in 0..<max(left.numbers.count, right.numbers.count) {
            let mine = index < left.numbers.count ? left.numbers[index] : 0
            let theirs = index < right.numbers.count ? right.numbers[index] : 0
            if mine != theirs { return mine < theirs }
        }
        return false
    }

    /// As written, without the "v": "1.1.0".
    var description: String { numbers.map(String.init).joined(separator: ".") }
}

/// A file attached to a release on GitHub.
struct ReleaseAsset: Equatable, Sendable {
    let name: String
    /// In bytes, as GitHub gives it.
    let size: Int
    let downloadURL: URL
    /// GitHub has all of it. An upload still under way or that failed has another state.
    let isUploaded: Bool
    /// GitHub's number for this upload of the file: a file deleted and uploaded again gets a new one.
    var identifier: Int?

    /// This very upload of the file, as Wingsuit remembers one it refused.
    var fingerprint: String {
        "\(identifier.map(String.init) ?? "-") \(size) \(downloadURL.absoluteString)"
    }
}

/// A release of Wingsuit on GitHub, as `repos/<owner>/<name>/releases/latest` describes it.
struct Release: Equatable, Sendable {
    let tag: String
    /// Nil if the tag isn't a version number.
    var version: AppVersion? { AppVersion(tag) }
    let isDraft: Bool
    let isPrerelease: Bool
    let assets: [ReleaseAsset]
    /// What the release says about itself. Never shown or logged as it is: it is only kept.
    let notes: String

    /// Reads GitHub's answer. Nil if it isn't a release: no tag, or not JSON at all.
    static func parse(_ data: Data) -> Release? {
        guard let value = try? JSONValue.parse(data), let tag = value["tag_name"]?.stringValue, !tag.isEmpty else { return nil }
        let assets = (value["assets"]?.arrayValue ?? []).compactMap { asset -> ReleaseAsset? in
            guard let name = asset["name"]?.stringValue, let size = asset["size"]?.intValue,
                  let link = asset["browser_download_url"]?.stringValue, let url = URL(string: link) else { return nil }
            // Older answers had no state: everything listed was uploaded then.
            let state = asset["state"]?.stringValue ?? "uploaded"
            return ReleaseAsset(name: name, size: size, downloadURL: url, isUploaded: state == "uploaded",
                                identifier: asset["id"]?.intValue)
        }
        return Release(tag: tag, isDraft: value["draft"]?.boolValue ?? false,
                       isPrerelease: value["prerelease"]?.boolValue ?? false,
                       assets: assets, notes: value["body"]?.stringValue ?? "")
    }
}

/// What to do about the latest release.
enum UpdateDecision: Equatable, Sendable {
    /// There is no published release: a draft or a pre-release doesn't count.
    case noRelease
    /// The release's tag isn't a version number, so it can't be compared.
    case notAVersion
    /// The running Wingsuit is as new as the latest release, or newer.
    case upToDate
    /// A newer version, and its file to download.
    case update(AppVersion, ReleaseAsset)
    /// A newer version, published without a file Wingsuit can use.
    case nothingToDownload(AppVersion)
}

/// The rules updates follow: where they come from, which file is the right one, and where it may be downloaded from.
enum UpdateRules {
    /// The key in Info.plist that names the GitHub repository whose releases are Wingsuit's updates.
    static let repositoryKey = "WingsuitUpdateRepository"
    /// The one app in every update.
    static let appName = "Wingsuit.app"
    static let bundleIdentifier = "local.wingsuit.app"
    /// The identity that signs every build that may be installed as an update.
    static let signingIdentity = "Wingsuit Local Signing"
    /// No release of Wingsuit is anywhere near this big, packed or unpacked.
    static let largestDownload = 200 * 1024 * 1024
    static let largestUnpacked: UInt64 = 600 * 1024 * 1024
    /// More of GitHub's answer about a release than this isn't read.
    static let largestAnswer = 2 * 1024 * 1024
    /// The Applications folder every account shares. Only administrators can change it.
    static let applicationsFolder = "/Applications"

    /// "owner/name", as Info.plist gives it. Nil if it isn't one: only letters, digits, "-", "_" and "."
    /// in each half, and neither half "." or "..".
    static func repository(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let halves = value.split(separator: "/", omittingEmptySubsequences: false)
        guard halves.count == 2 else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        for half in halves {
            guard (1...100).contains(half.count), half.allSatisfy({ allowed.contains($0) }),
                  half != ".", half != "..", !half.hasPrefix("-") else { return nil }
        }
        return value
    }

    /// Where GitHub tells about the latest release, without a sign-in.
    static func latestReleaseURL(repository: String) -> URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    /// The page on GitHub that says what is new in a version: its release, as Scripts/release.sh names it.
    static func releasePage(repository: String, version: AppVersion) -> URL? {
        URL(string: "https://github.com/\(repository)/releases/tag/v\(version)")
    }

    /// The name of the file a release has for its version: "Wingsuit-1.2.0.zip".
    static func assetName(for version: AppVersion) -> String {
        "Wingsuit-\(version).zip"
    }

    /// GitHub's API, where the latest release is asked for, and where it may send the question on to.
    static func isGitHubAPI(_ url: URL) -> Bool {
        isPlainHTTPS(url) && url.host?.lowercased() == "api.github.com"
    }

    /// Where a download may come from, or be sent on to: github.com, which hands release files on to
    /// GitHub's own storage, *.githubusercontent.com.
    static func isDownloadHost(_ url: URL) -> Bool {
        guard isPlainHTTPS(url), let host = url.host?.lowercased() else { return false }
        return host == "github.com" || (host.hasSuffix(".githubusercontent.com") && host.count > ".githubusercontent.com".count)
    }

    /// A file of a release of this repository, on github.com, where downloads start.
    static func isReleaseFile(_ url: URL, repository: String) -> Bool {
        guard isPlainHTTPS(url), url.host?.lowercased() == "github.com" else { return false }
        return url.path.lowercased().hasPrefix("/\(repository.lowercased())/releases/download/")
    }

    /// https, on the usual port, with no name or password in it.
    private static func isPlainHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    /// The file to download for a release: the one named for its version, uploaded in full, of a size that
    /// makes sense, and on github.com among the repository's releases. Nil unless there is exactly one.
    static func asset(of release: Release, version: AppVersion, repository: String) -> ReleaseAsset? {
        let named = release.assets.filter { asset in
            guard asset.name.hasPrefix("Wingsuit-"), asset.name.hasSuffix(".zip") else { return false }
            let middle = asset.name.dropFirst("Wingsuit-".count).dropLast(".zip".count)
            return AppVersion(String(middle)) == version
        }
        guard named.count == 1, let asset = named.first, asset.isUploaded,
              (1...largestDownload).contains(asset.size),
              isReleaseFile(asset.downloadURL, repository: repository) else { return nil }
        return asset
    }

    /// What to do about the latest release, for the version that is running.
    static func decide(_ release: Release, running: AppVersion, repository: String) -> UpdateDecision {
        guard !release.isDraft, !release.isPrerelease else { return .noRelease }
        guard let version = release.version else { return .notAVersion }
        guard running < version else { return .upToDate }
        guard let asset = asset(of: release, version: version, repository: repository) else { return .nothingToDownload(version) }
        return .update(version, asset)
    }

    /// Whether the running Wingsuit, in `folder`, can be replaced there. `writable`: the folder and the app
    /// can both be changed. `swaps`: the disk can swap two apps in a single step, so that the folder never
    /// lacks a Wingsuit, even for a moment (every Mac disk of recent years can).
    static func replaceability(folder: String, isApp: Bool, isTranslocated: Bool, isReadOnlyVolume: Bool,
                               swaps: Bool, writable: Bool) -> Replaceability {
        guard isApp, !isTranslocated, !isReadOnlyVolume, swaps else { return .elsewhere }
        if writable { return .fine }
        let inApplications = folder == applicationsFolder || folder.hasPrefix(applicationsFolder + "/")
        return inApplications ? .applicationsFolderLocked : .elsewhere
    }
}

/// Whether the running Wingsuit can put a new version in its own place.
enum Replaceability: Equatable, Sendable {
    case fine
    /// It is in the Applications folder, which this account can't change: only an administrator can.
    case applicationsFolderLocked
    /// Somewhere it can't change, such as a disk image or another user's folder.
    case elsewhere

    /// What Settings says when there is a new version.
    func problem(_ version: AppVersion) -> UpdateProblem? {
        switch self {
        case .fine: return nil
        case .applicationsFolderLocked: return .applicationsFolderLocked(version)
        case .elsewhere: return .cannotReplace(version)
        }
    }
}

/// What happened to the update Wingsuit quit to install, as the Wingsuit that opens next tells.
enum RelaunchOutcome: Equatable, Sendable {
    /// No update was being installed.
    case none
    /// It worked: this is the new version.
    case updated(AppVersion)
    /// This is still the old version: the update was put back.
    case failed(AppVersion)

    /// `pending`: the version Wingsuit quit to install, `at` when. `running`: the version now running.
    static func after(pending: String?, at time: Date?, now: Date, running: AppVersion) -> RelaunchOutcome {
        guard let pending = pending.flatMap(AppVersion.init) else { return .none }
        // Written days ago and never read: whatever happened then, it is old news.
        if let time, abs(now.timeIntervalSince(time)) > 24 * 60 * 60 { return .none }
        return running < pending ? .failed(pending) : .updated(pending)
    }
}

/// When Wingsuit checks for updates by itself, and how long installing one may take.
enum UpdateSchedule {
    /// After Wingsuit opens.
    static let firstCheck: TimeInterval = 60
    /// Then this often.
    static let interval: TimeInterval = 4 * 60 * 60
    /// After the Mac wakes, once the network is likely back.
    static let afterWake: TimeInterval = 30
    /// But not if Wingsuit checked this recently: GitHub allows only so many questions an hour.
    static let shortestGap: TimeInterval = 30 * 60
    /// An update waits for Wingsuit to have been left alone this long before it installs by itself.
    static let quietBeforeInstalling: TimeInterval = 2 * 60
    /// A chat that is open with the keyboard in it, but nothing else, may be about to be used. Once nobody has pressed a key or
    /// clicked for this long, in any app, the user is away, and it no longer holds an update back.
    static let chatLeftAlone: TimeInterval = 10 * 60
    /// With an answer in it, which would be gone afterwards, it holds one back for a day, as Undo does.
    static let answerLeftAlone: TimeInterval = 24 * 60 * 60
    /// The new Wingsuit tells the update helper it has started once it has run this long without trouble.
    static let startedAfter: TimeInterval = 5
    /// The longest the update helper waits for Wingsuit to quit, and then for the new Wingsuit to say it has started.
    static let helperWaitsForQuit: TimeInterval = 10 * 60
    static let helperWaitsForStart: TimeInterval = 2 * 60
    /// An update helper started longer ago than this has finished, one way or another.
    static let helperLifetime: TimeInterval = 15 * 60

    /// The next check after the Mac wakes.
    static func nextCheck(afterWakeAt now: Date, lastCheck: Date?, planned: Date) -> Date {
        if let lastCheck, now.timeIntervalSince(lastCheck) >= 0, now.timeIntervalSince(lastCheck) < shortestGap {
            return min(planned, lastCheck.addingTimeInterval(interval))
        }
        return min(planned, now.addingTimeInterval(afterWake))
    }
}

/// Why updating didn't work. Each says so in a line in Settings.
enum UpdateProblem: Error, Equatable, Sendable {
    case offline
    case unreachable
    case rateLimited
    /// GitHub has no release: none was published, or the repository isn't public.
    case noReleases
    case unreadable
    /// The latest release isn't named for a version.
    case notAVersion
    case nothingToDownload(AppVersion)
    case downloadFailed(AppVersion)
    /// Incomplete, too big, not a single Wingsuit.app, or not the version it should be.
    case damaged(AppVersion)
    /// Not signed with the identity the running Wingsuit is signed with.
    case wrongSignature(AppVersion)
    /// The running Wingsuit isn't signed with “Wingsuit Local Signing”, so nothing can be checked against it.
    case needsSigningIdentity(AppVersion)
    /// The folder Wingsuit is in can't be changed, or the disk can't swap apps in a single step.
    case cannotReplace(AppVersion)
    /// Wingsuit is in the Applications folder, which this account can't change.
    case applicationsFolderLocked(AppVersion)
    /// It couldn't be put in place, or Wingsuit quit to install it and opened again as the old version.
    case installFailed(AppVersion)
    /// This build doesn't say where its updates come from.
    case notSetUp

    /// What Settings says. `retrying`: Wingsuit checks again by itself later, and says so for the problems
    /// that may well go away by themselves.
    func text(running: String, retrying: Bool) -> String {
        let sentence = text(running: running)
        return retrying && goesAwayByItself ? sentence + " Wingsuit will try again later." : sentence
    }

    /// Not the release's fault, nor something to put right on this Mac: it may well work next time.
    var goesAwayByItself: Bool {
        switch self {
        case .offline, .unreachable, .rateLimited, .unreadable, .downloadFailed: return true
        default: return false
        }
    }

    /// The network let the download down, rather than the file: the next check downloads it again.
    var isTheNetwork: Bool {
        switch self {
        case .offline, .unreachable, .rateLimited, .downloadFailed: return true
        default: return false
        }
    }

    /// Something has gone wrong, as opposed to there being nothing to update to yet.
    var isWorrying: Bool { self != .noReleases }

    private func text(running: String) -> String {
        switch self {
        case .offline:
            return "Couldn’t check for updates: your Mac seems to be offline."
        case .unreachable:
            return "Couldn’t reach GitHub to check for updates."
        case .rateLimited:
            return "GitHub asked Wingsuit to check less often."
        case .noReleases:
            return "You’re using Wingsuit \(running). There’s no release on GitHub yet, or the repository isn’t public."
        case .unreadable:
            return "GitHub’s answer about updates couldn’t be read."
        case .notAVersion:
            return "The latest release on GitHub isn’t named like a Wingsuit version, such as v1.2.0."
        case .nothingToDownload(let version):
            return "Wingsuit \(version) is out, but its release has no \(UpdateRules.assetName(for: version)) to download."
        case .downloadFailed(let version):
            return "Wingsuit \(version) couldn’t be downloaded."
        case .damaged(let version):
            return "The download of Wingsuit \(version) was incomplete or damaged, so it wasn’t installed."
        case .wrongSignature(let version):
            return "Wingsuit \(version) isn’t signed with your “\(UpdateRules.signingIdentity)” identity, so it wasn’t installed."
        case .needsSigningIdentity(let version):
            return "Wingsuit \(version) is out, but updates need the “\(UpdateRules.signingIdentity)” identity: run Scripts/make-signing-identity.sh, then build and install Wingsuit again."
        case .cannotReplace(let version):
            return "Wingsuit \(version) is out, but Wingsuit can’t replace itself where it is. Move it to your Applications folder."
        case .applicationsFolderLocked(let version):
            return "Wingsuit \(version) is out, but your account can’t change the Applications folder. Move Wingsuit to the Applications folder in your home folder, or ask an administrator to install the update."
        case .installFailed(let version):
            return "Wingsuit \(version) couldn’t be installed, so you still have Wingsuit \(running)."
        case .notSetUp:
            return "This copy of Wingsuit doesn’t say where its updates come from."
        }
    }

    /// A short name, to keep the problem in the settings.
    var code: String {
        switch self {
        case .offline: return "offline"
        case .unreachable: return "unreachable"
        case .rateLimited: return "rateLimited"
        case .noReleases: return "noReleases"
        case .unreadable: return "unreadable"
        case .notAVersion: return "notAVersion"
        case .nothingToDownload: return "nothingToDownload"
        case .downloadFailed: return "downloadFailed"
        case .damaged: return "damaged"
        case .wrongSignature: return "wrongSignature"
        case .needsSigningIdentity: return "needsSigningIdentity"
        case .cannotReplace: return "cannotReplace"
        case .applicationsFolderLocked: return "applicationsFolderLocked"
        case .installFailed: return "installFailed"
        case .notSetUp: return "notSetUp"
        }
    }

    /// The problem a `code` names, for the version given. Nil for a code it doesn't know.
    init?(code: String, version: AppVersion) {
        let all: [UpdateProblem] = [.offline, .unreachable, .rateLimited, .noReleases, .unreadable, .notAVersion,
                                    .nothingToDownload(version), .downloadFailed(version), .damaged(version),
                                    .wrongSignature(version), .needsSigningIdentity(version), .cannotReplace(version),
                                    .applicationsFolderLocked(version), .installFailed(version), .notSetUp]
        guard let problem = all.first(where: { $0.code == code }) else { return nil }
        self = problem
    }
}

/// An update Wingsuit refused, or that didn't install. While the latest release still offers that very file,
/// Wingsuit doesn't download it again by itself: Try Again in Settings does.
struct RefusedUpdate: Equatable, Sendable {
    let version: AppVersion
    /// The file, as `ReleaseAsset.fingerprint` gives it. Nil: whichever file this version comes with.
    let file: String?
    let problem: UpdateProblem

    /// The latest release offers the update that was refused.
    func matches(_ version: AppVersion, _ asset: ReleaseAsset) -> Bool {
        version == self.version && (file == nil || file == asset.fingerprint)
    }

    /// As it is kept in the settings.
    var saved: [String: String] {
        var saved = ["version": version.description, "problem": problem.code]
        if let file { saved["file"] = file }
        return saved
    }

    init(version: AppVersion, file: String?, problem: UpdateProblem) {
        self.version = version
        self.file = file
        self.problem = problem
    }

    /// Nil unless `saved` is one, as `saved` writes it.
    init?(saved: [String: String]?) {
        guard let saved, let version = saved["version"].flatMap(AppVersion.init),
              let problem = saved["problem"].flatMap({ UpdateProblem(code: $0, version: version) }) else { return nil }
        self.init(version: version, file: saved["file"], problem: problem)
    }
}

/// What the Updates section of Settings says.
enum UpdateStatus: Equatable, Sendable {
    /// Not checked yet since Wingsuit opened.
    case notChecked
    case checking
    case upToDate
    /// Found by Check Now while updating by itself is off: Install Now gets it.
    case available(AppVersion)
    case downloading(AppVersion)
    /// Downloaded and checked; it installs once Wingsuit is idle.
    case waitingToInstall(AppVersion)
    /// Downloaded and checked while updating by itself is off: Install Now installs it.
    case readyToInstall(AppVersion)
    case installing(AppVersion)
    /// Wingsuit has just been updated to the version running.
    case updated(AppVersion)
    case problem(UpdateProblem)

    /// `automatic`: "Update Wingsuit automatically" is on, so Wingsuit checks again by itself.
    func text(running: String, automatic: Bool) -> String {
        switch self {
        case .notChecked: return "You’re using Wingsuit \(running)."
        case .checking: return "Checking for updates…"
        case .upToDate: return "Wingsuit \(running) is up to date."
        case .available(let version): return "Wingsuit \(version) is available."
        case .downloading(let version): return "Downloading Wingsuit \(version)…"
        case .waitingToInstall(let version): return "Wingsuit \(version) will install when Wingsuit is idle."
        case .readyToInstall(let version): return "Wingsuit \(version) is ready to install."
        case .installing(let version): return "Installing Wingsuit \(version)…"
        case .updated(let version): return "Wingsuit was updated to \(version)."
        case .problem(let problem): return problem.text(running: running, retrying: automatic)
        }
    }

    /// It speaks of the version running, not of another one.
    var isAboutThisVersion: Bool {
        switch self {
        case .notChecked, .upToDate, .updated: return true
        default: return false
        }
    }

    /// Checking, downloading or installing: Check Now waits.
    var isWorking: Bool {
        switch self {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    /// An update is there to install: Settings offers Install Now.
    var offersInstallNow: Bool {
        switch self {
        case .available, .waitingToInstall, .readyToInstall: return true
        default: return false
        }
    }

    var isProblem: Bool {
        if case .problem = self { return true }
        return false
    }
}

/// One file or folder in a zip archive, as its central directory lists it.
struct ZipEntry: Equatable, Sendable {
    let path: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    /// Unpacked, in bytes.
    let size: UInt64
    /// How the central directory says it is stored, to hold its own header and data to.
    var storage = ZipStorage()
}

/// Where and how a zip entry is stored, as the central directory says.
struct ZipStorage: Equatable, Sendable {
    /// The name, byte for byte.
    var name: [UInt8] = []
    var flags = 0
    /// 0: stored as it is. 8: deflated.
    var method = 0
    var checksum: UInt32 = 0
    var packedSize = 0
    /// Where the entry's own header starts.
    var headerStart = 0
    /// The extra fields, as the central directory has them, and as the entry's own header has them.
    var extraIsKnown = true
}

/// What unpacking an archive left: a path inside the folder it was unpacked in, and what is there.
enum UnpackedItem: Equatable, Sendable {
    case file(String, size: UInt64)
    case folder(String)
    /// A link, or anything else that is neither a plain file nor a folder.
    case other(String)
}

/// What a zip archive holds, read before anything in it is unpacked.
enum ZipListing {
    private static let directorySignature = 0x0201_4B50
    private static let headerSignature = 0x0403_4B50
    private static let descriptorSignature = 0x0807_4B50
    private static let endSignature = 0x0605_4B50

    private struct Listing {
        let entries: [ZipEntry]
        let directoryStart: Int
    }

    /// Every entry of the archive. Nil if it can't be read: not a zip archive, cut short, split over
    /// several files, a Zip64 archive (no update is that big), or a name that isn't UTF-8.
    static func entries(of data: Data) -> [ZipEntry]? {
        data.withUnsafeBytes { listing(in: $0)?.entries }
    }

    /// The entries of an update's archive, if it may be unpacked: `isSafeUpdate` says so of its listing, and
    /// the archive holds exactly what its listing says, read the way ditto reads it. Each entry's own header
    /// names and describes it as the listing does; the entries follow one another from the very start of the
    /// archive to its listing, with nothing in between; and each one's data unpacks, here and now, to the
    /// size and checksum listed. So nothing unpacks bigger than listed, or under another name.
    static func verify(_ data: Data, app: String = UpdateRules.appName,
                       largest: UInt64 = UpdateRules.largestUnpacked) -> [ZipEntry]? {
        data.withUnsafeBytes { bytes -> [ZipEntry]? in
            guard let listing = listing(in: bytes), isSafeUpdate(listing.entries, app: app, largest: largest) else { return nil }
            var next = 0
            for entry in listing.entries {
                guard entry.storage.headerStart == next, let end = check(entry, in: bytes, before: listing.directoryStart)
                else { return nil }
                next = end
            }
            return next == listing.directoryStart ? listing.entries : nil
        }
    }

    private static func listing(in bytes: UnsafeRawBufferPointer) -> Listing? {
        func u16(_ offset: Int) -> Int? {
            guard offset >= 0, offset + 2 <= bytes.count else { return nil }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        func u32(_ offset: Int) -> Int? {
            guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
            return low | high << 16
        }

        // The end-of-central-directory record: 22 bytes and a comment of up to 65,535 more, at the very end.
        let recordSize = 22
        guard bytes.count >= recordSize else { return nil }
        var end: Int?
        var offset = bytes.count - recordSize
        let earliest = max(0, bytes.count - recordSize - 0xFFFF)
        while offset >= earliest {
            if u32(offset) == endSignature, let commentLength = u16(offset + 20), offset + recordSize + commentLength == bytes.count {
                end = offset
                break
            }
            offset -= 1
        }
        guard let end, let disk = u16(end + 4), let directoryDisk = u16(end + 6), let onThisDisk = u16(end + 8),
              let count = u16(end + 10), let directorySize = u32(end + 12), let directoryStart = u32(end + 16),
              disk == 0, directoryDisk == 0, onThisDisk == count,
              count != 0xFFFF, directorySize != 0xFFFF_FFFF, directoryStart != 0xFFFF_FFFF,
              directoryStart + directorySize <= end else { return nil }

        var entries: [ZipEntry] = []
        var cursor = directoryStart
        for _ in 0..<count {
            guard u32(cursor) == directorySignature, let madeBy = u16(cursor + 4), let flags = u16(cursor + 8),
                  let method = u16(cursor + 10), let checksum = u32(cursor + 16),
                  let compressedSize = u32(cursor + 20), let size = u32(cursor + 24),
                  let nameLength = u16(cursor + 28), let extraLength = u16(cursor + 30), let commentLength = u16(cursor + 32),
                  let external = u32(cursor + 38), let localStart = u32(cursor + 42),
                  compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF, localStart != 0xFFFF_FFFF,
                  cursor + 46 + nameLength + extraLength + commentLength <= end else { return nil }
            // Names are UTF-8 when bit 11 says so; ditto writes plain ASCII names without it.
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + nameLength)])
            guard let path = String(bytes: nameBytes, encoding: .utf8), flags & 0x0800 != 0 || nameBytes.allSatisfy({ $0 < 0x80 })
            else { return nil }
            // Made on a Mac or another Unix: the file's mode is in the top half of its external attributes.
            let mode = madeBy >> 8 == 3 ? (external >> 16) & 0o170000 : 0
            let extra = UnsafeRawBufferPointer(rebasing: bytes[(cursor + 46 + nameLength)..<(cursor + 46 + nameLength + extraLength)])
            let storage = ZipStorage(name: nameBytes, flags: flags, method: method, checksum: UInt32(checksum),
                                     packedSize: compressedSize, headerStart: localStart, extraIsKnown: hasKnownFieldsOnly(extra))
            entries.append(ZipEntry(path: path, isDirectory: path.hasSuffix("/") || mode == 0o040000,
                                    isSymbolicLink: mode == 0o120000, size: UInt64(size), storage: storage))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return Listing(entries: entries, directoryStart: directoryStart)
    }

    /// Extra fields that only say when a file was made and whose it is, as ditto and Info-ZIP write them,
    /// filling the space given exactly. Any other kind, such as one that names the file again, is refused.
    private static func hasKnownFieldsOnly(_ extra: UnsafeRawBufferPointer) -> Bool {
        // "UX" and "ux" (Unix owner and times), "UT" (times).
        let known: Set<Int> = [0x5855, 0x7875, 0x5455]
        var cursor = 0
        while cursor < extra.count {
            guard cursor + 4 <= extra.count else { return false }
            let kind = Int(extra[cursor]) | Int(extra[cursor + 1]) << 8
            let length = Int(extra[cursor + 2]) | Int(extra[cursor + 3]) << 8
            guard known.contains(kind), cursor + 4 + length <= extra.count else { return false }
            cursor += 4 + length
        }
        return true
    }

    /// Holds an entry's own header, data and data descriptor to what the listing says, and unpacks the data
    /// to count it. Returns where the next entry must start, or nil.
    private static func check(_ entry: ZipEntry, in bytes: UnsafeRawBufferPointer, before limit: Int) -> Int? {
        func u16(_ offset: Int) -> Int? {
            guard offset >= 0, offset + 2 <= limit else { return nil }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        func u32(_ offset: Int) -> Int? {
            guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
            return low | high << 16
        }
        let listed = entry.storage
        let start = listed.headerStart
        // Not encrypted (bits 0, 6 and 13), and packed in a way ditto and Wingsuit both know.
        guard listed.extraIsKnown, listed.flags & 0x2041 == 0, listed.method == 0 || listed.method == 8,
              u32(start) == headerSignature, let flags = u16(start + 6), let method = u16(start + 8),
              let checksum = u32(start + 14), let packedSize = u32(start + 18), let size = u32(start + 22),
              let nameLength = u16(start + 26), let extraLength = u16(start + 28),
              flags == listed.flags, method == listed.method, nameLength == listed.name.count,
              start + 30 + nameLength + extraLength <= limit else { return nil }
        let name = UnsafeRawBufferPointer(rebasing: bytes[(start + 30)..<(start + 30 + nameLength)])
        let extra = UnsafeRawBufferPointer(rebasing: bytes[(start + 30 + nameLength)..<(start + 30 + nameLength + extraLength)])
        guard name.elementsEqual(listed.name), hasKnownFieldsOnly(extra) else { return nil }

        let dataStart = start + 30 + nameLength + extraLength
        let dataEnd = dataStart + listed.packedSize
        guard dataEnd <= limit else { return nil }
        let listedSize = Int(entry.size)
        var end = dataEnd
        if flags & 0x0008 != 0 {
            // The sizes and checksum follow the data, in a data descriptor; the header has nothing, or the same.
            guard method == 8,
                  (checksum == 0 && packedSize == 0 && size == 0)
                    || (UInt32(checksum) == listed.checksum && packedSize == listed.packedSize && size == listedSize),
                  u32(dataEnd) == descriptorSignature, let described = u32(dataEnd + 4).map(UInt32.init),
                  described == listed.checksum, u32(dataEnd + 8) == listed.packedSize, u32(dataEnd + 12) == listedSize
            else { return nil }
            end = dataEnd + 16
        } else {
            guard UInt32(checksum) == listed.checksum, packedSize == listed.packedSize, size == listedSize else { return nil }
        }
        // A folder holds no data.
        if entry.isDirectory, listedSize != 0 || listed.packedSize != 0 { return nil }

        let data = UnsafeRawBufferPointer(rebasing: bytes[dataStart..<dataEnd])
        switch method {
        case 0:
            guard listed.packedSize == listedSize, checksumOf(data) == listed.checksum else { return nil }
        default:
            guard inflates(data, to: entry.size, checksum: listed.checksum) else { return nil }
        }
        return end
    }

    private static func checksumOf(_ data: UnsafeRawBufferPointer) -> UInt32 {
        let empty = crc32(0, nil, 0)
        guard let base = data.baseAddress, !data.isEmpty else { return UInt32(empty) }
        return UInt32(crc32(empty, base.assumingMemoryBound(to: Bytef.self), uInt(data.count)))
    }

    /// The deflated data unpacks to exactly `size` bytes with the checksum given, and ends where it should.
    /// Nothing is kept: the bytes are only counted, and it stops as soon as there are too many.
    private static func inflates(_ data: UnsafeRawBufferPointer, to size: UInt64, checksum expected: UInt32) -> Bool {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return false }
        defer { inflateEnd(&stream) }
        let input = data.baseAddress?.assumingMemoryBound(to: Bytef.self)
        stream.next_in = UnsafeMutablePointer(mutating: input)
        stream.avail_in = uInt(data.count)
        var buffer = [Bytef](repeating: 0, count: 64 * 1024)
        var total: UInt64 = 0
        var checksum = crc32(0, nil, 0)
        while true {
            let status = buffer.withUnsafeMutableBufferPointer { output -> Int32 in
                stream.next_out = output.baseAddress
                stream.avail_out = uInt(output.count)
                let status = inflate(&stream, Z_NO_FLUSH)
                let made = output.count - Int(stream.avail_out)
                if made > 0 { checksum = crc32(checksum, output.baseAddress, uInt(made)) }
                total += UInt64(made)
                return status
            }
            if total > size { return false }
            if status == Z_STREAM_END { break }
            // Anything else, including running out of data before the end, is a damaged archive.
            guard status == Z_OK else { return false }
        }
        return total == size && stream.avail_in == 0 && UInt32(checksum) == expected
    }

    /// Whether an update's archive may be unpacked: everything in it is in `app`, or in the folder ditto keeps
    /// extended attributes in, with no way out of the folder it is unpacked in, no links, no two entries
    /// that a Mac would take for the same, and not too big.
    static func isSafeUpdate(_ entries: [ZipEntry], app: String = UpdateRules.appName,
                             largest: UInt64 = UpdateRules.largestUnpacked) -> Bool {
        guard !entries.isEmpty else { return false }
        var total: UInt64 = 0
        var hasApp = false
        var seen: Set<String> = []
        for entry in entries {
            guard !entry.isSymbolicLink, isPlainPath(entry.path) else { return false }
            let top = entry.path.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            guard top == app || top == "__MACOSX" else { return false }
            if top == app { hasApp = true }
            // Names that differ only in case or in how an accent is written are the same name on a Mac.
            var plain = entry.path
            if plain.hasSuffix("/") { plain.removeLast() }
            guard seen.insert(plain.precomposedStringWithCanonicalMapping.lowercased()).inserted else { return false }
            let (sum, overflow) = total.addingReportingOverflow(entry.size)
            guard !overflow, sum <= largest else { return false }
            total = sum
        }
        return hasApp
    }

    /// A relative path with no "." or ".." in it, no empty part but a last one after a folder's "/",
    /// and nothing a file system might read in a surprising way.
    private static func isPlainPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        var parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if path.hasSuffix("/") { parts.removeLast() }
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// Whether what unpacking left is what the archive listed: nothing but plain files and folders, each
    /// file listed and of its listed size, each folder listed or holding something listed. (ditto turns
    /// what it keeps in `__MACOSX` into extended attributes, so what is listed needn't all be there.)
    static func unpackedMatches(_ items: [UnpackedItem], _ entries: [ZipEntry]) -> Bool {
        var files: [String: UInt64] = [:]
        var folders: Set<String> = []
        for entry in entries {
            var path = entry.path
            if path.hasSuffix("/") { path.removeLast() }
            let parts = path.split(separator: "/")
            for depth in parts.indices.dropLast() { folders.insert(parts[...depth].joined(separator: "/")) }
            if entry.isDirectory { folders.insert(path) } else { files[path] = entry.size }
        }
        return items.allSatisfy { item in
            switch item {
            case .file(let path, let size): return files[path] == size
            case .folder(let path): return folders.contains(path)
            case .other: return false
            }
        }
    }
}
