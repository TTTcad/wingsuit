import Foundation
import zlib

// Unit tests for Wingsuit's updates: versions, GitHub's answer about the latest release, which file to
// download and from where, what to do about it, what Settings says, and the zip listing checked before
// an update is unpacked. Called from main.swift.

func runUpdatesTests() {
    testVersions()
    testReadingReleases()
    testRepositoriesAndAddresses()
    testChoosingTheFile()
    testDeciding()
    testAfterRelaunch()
    testSchedule()
    testStatusWording()
    testRefusedUpdates()
    testReplaceability()
    testZipListing()
    testSafeArchives()
    testVerifiedArchives()
    testWhatWasUnpacked()
    testProcessArguments()
}

private func version(_ text: String) -> AppVersion {
    guard let version = AppVersion(text) else {
        failures += 1
        print("  FAIL: test version did not parse: \(text)")
        return AppVersion("0")!
    }
    return version
}

private func testVersions() {
    section("Update versions")
    expectEqual(AppVersion("1.1.0")?.numbers, [1, 1, 0], "a plain version")
    expectEqual(AppVersion("v1.1.0")?.numbers, [1, 1, 0], "a tag's “v” is left out")
    expectEqual(AppVersion("V2")?.numbers, [2], "a capital V too, and a single number")
    expectEqual(AppVersion(" 1.2 \n")?.numbers, [1, 2], "space around it doesn't matter")
    expectEqual(AppVersion("1.2.3.4")?.numbers, [1, 2, 3, 4], "up to four numbers")
    expectEqual(AppVersion("01.2")?.numbers, [1, 2], "a leading zero is still the number")
    expectEqual(AppVersion("v1.1.0")?.description, "1.1.0", "written without the “v”")
    expectEqual(AppVersion("1.1")?.description, "1.1", "as many numbers as it had")

    for garbage in ["", "v", "V", "1..1", "1.1.", ".1", "1.1-beta", "1.1a", "+1", "-1", "1.2.3.4.5", "1 .2",
                    "１.2", "0x1", "1234567890", "1,2", "v 1.2", "vv1.2", "1.2\u{0}"] {
        expect(AppVersion(garbage) == nil, "“\(garbage)” isn't a version")
    }

    expectEqual(version("1.1"), version("1.1.0"), "1.1 and 1.1.0 are the same")
    expectEqual(version("v2"), version("2.0.0.0"), "however many zeros follow")
    expectEqual(Set([version("1.1"), version("1.1.0"), version("v1.1.0")]).count, 1, "and the same in a set")
    expect(version("1.1.0") < version("1.2"), "1.1.0 comes before 1.2")
    expect(version("1.9") < version("1.10"), "numbers, not letters: 1.9 before 1.10")
    expect(version("1.99.99") < version("2"), "2 is newer than 1.99.99")
    expect(version("1.1") < version("1.1.1"), "a third number makes it newer")
    expect(!(version("1.1.0") < version("1.1")), "the same version isn't newer")
    expect(!(version("1.2") < version("1.1.9")), "nor is an older one")
    expect(version("0.9") < version("1"), "0.9 before 1")
}

private let sampleRelease = """
{"tag_name":"v1.2.0","name":"Wingsuit 1.2.0","draft":false,"prerelease":false,"body":"Faster clicks.",
 "assets":[
  {"name":"Wingsuit-1.2.0.zip","size":6519715,"state":"uploaded","id":101,
   "browser_download_url":"https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/Wingsuit-1.2.0.zip"},
  {"name":"notes.txt","size":10,"state":"uploaded",
   "browser_download_url":"https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/notes.txt"},
  {"name":"half.zip","size":10,"state":"starter",
   "browser_download_url":"https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/half.zip"},
  {"name":"no-address.zip","size":10,"state":"uploaded"}
 ]}
"""

private func release(_ json: String) -> Release? {
    Release.parse(Data(json.utf8))
}

private func testReadingReleases() {
    section("Reading GitHub's answer")
    guard let latest = release(sampleRelease) else {
        expect(false, "the sample release is read")
        return
    }
    expectEqual(latest.tag, "v1.2.0", "the tag")
    expectEqual(latest.version, version("1.2.0"), "and the version it names")
    expect(!latest.isDraft && !latest.isPrerelease, "published, not a draft or a pre-release")
    expectEqual(latest.notes, "Faster clicks.", "what it says about itself")
    expectEqual(latest.assets.map(\.name), ["Wingsuit-1.2.0.zip", "notes.txt", "half.zip"],
                "its files, leaving out one without an address")
    expectEqual(latest.assets.first?.size, 6_519_715, "with their sizes")
    expectEqual(latest.assets.first?.downloadURL.absoluteString,
                "https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/Wingsuit-1.2.0.zip", "and where to download them")
    expectEqual(latest.assets.map(\.isUploaded), [true, true, false], "an upload still under way isn't ready")
    expectEqual(latest.assets.map(\.identifier), [101, nil, nil], "GitHub's number for each upload, where it gives one")

    let older = release(#"{"tag_name":"v1.0","assets":[{"name":"Wingsuit-1.0.zip","size":5,"browser_download_url":"https://github.com/a/b/releases/download/v1.0/Wingsuit-1.0.zip"}]}"#)
    expect(older?.assets.first?.isUploaded == true, "a file listed without a state counts as uploaded")
    expect(older?.isDraft == false && older?.isPrerelease == false, "nothing said about drafts: it isn't one")
    expectEqual(release(#"{"tag_name":"v1.3","draft":true,"prerelease":true}"#)?.isDraft, true, "a draft is read as one")
    expectEqual(release(#"{"tag_name":"v1.3","prerelease":true}"#)?.isPrerelease, true, "and a pre-release")
    expectEqual(release(#"{"tag_name":"v1.3"}"#)?.assets, [], "a release without files has none")

    expect(release(#"{"name":"Wingsuit"}"#) == nil, "no tag: not a release")
    expect(release(#"{"tag_name":""}"#) == nil, "nor with an empty one")
    expect(release(#"{"message":"Not Found","documentation_url":"https://docs.github.com"}"#) == nil, "GitHub's “Not Found”")
    expect(release("<html>rate limited</html>") == nil, "not JSON at all")
    expect(release("[]") == nil, "a list isn't a release")
    expect(release(#"{"tag_name":"latest"}"#)?.version == nil, "a tag that isn't a version is read, without one")
}

private func testRepositoriesAndAddresses() {
    section("Where updates come from")
    expectEqual(UpdateRules.repository("TTTcad/wingsuit"), "TTTcad/wingsuit", "owner/name")
    expectEqual(UpdateRules.repository(" TTTcad/wingsuit\n"), "TTTcad/wingsuit", "space around it doesn't matter")
    expectEqual(UpdateRules.repository("a-b_c.d/e.f-g_h"), "a-b_c.d/e.f-g_h", "dashes, underscores and dots")
    for wrong in [nil, "", "TTTcad", "TTTcad/", "/wingsuit", "a/b/c", "../x", "a/..", "./b", "a/ b", "-a/b",
                  "a/b?x=1", "a/b#c", "a b/c", "ä/b", String(repeating: "a", count: 101) + "/b"] as [String?] {
        expect(UpdateRules.repository(wrong) == nil, "“\(wrong ?? "nothing")” isn't a repository")
    }
    expectEqual(UpdateRules.latestReleaseURL(repository: "TTTcad/wingsuit")?.absoluteString,
                "https://api.github.com/repos/TTTcad/wingsuit/releases/latest", "the latest release, without a sign-in")
    expectEqual(UpdateRules.assetName(for: version("v1.2.0")), "Wingsuit-1.2.0.zip", "the file a release has")
    expectEqual(UpdateRules.assetName(for: version("1.2")), "Wingsuit-1.2.zip", "named as the version is")

    func url(_ text: String) -> URL { URL(string: text)! }
    expect(UpdateRules.isGitHubAPI(url("https://api.github.com/repos/a/b/releases/latest")), "the API")
    expect(UpdateRules.isGitHubAPI(url("https://API.GitHub.com/repositories/1/releases/latest")), "in any case, after a rename")
    expect(!UpdateRules.isGitHubAPI(url("http://api.github.com/repos/a/b/releases/latest")), "never without https")
    expect(!UpdateRules.isGitHubAPI(url("https://api.github.com.example.com/x")), "nor another host that starts the same")
    expect(!UpdateRules.isGitHubAPI(url("https://github.com/a/b")), "nor github.com itself")
    expect(!UpdateRules.isGitHubAPI(url("https://api.github.com:8443/x")), "nor another port")
    expect(UpdateRules.isGitHubAPI(url("https://api.github.com:443/x")), "the usual port is fine")
    expect(!UpdateRules.isGitHubAPI(url("https://someone@api.github.com/x")), "nor with a name in it")

    expect(UpdateRules.isDownloadHost(url("https://github.com/a/b/releases/download/v1/W.zip")), "github.com")
    expect(UpdateRules.isDownloadHost(url("https://objects.githubusercontent.com/x?sig=1")), "GitHub's storage")
    expect(UpdateRules.isDownloadHost(url("https://release-assets.githubusercontent.com/x")), "the newer storage too")
    expect(!UpdateRules.isDownloadHost(url("https://githubusercontent.com/x")), "but not the bare domain")
    expect(!UpdateRules.isDownloadHost(url("https://evilgithubusercontent.com/x")), "nor one that only ends the same")
    expect(!UpdateRules.isDownloadHost(url("https://githubusercontent.com.example.com/x")), "nor one that starts the same")
    expect(!UpdateRules.isDownloadHost(url("http://objects.githubusercontent.com/x")), "never without https")
    expect(!UpdateRules.isDownloadHost(url("https://user:secret@github.com/x")), "nor with a password in it")
    expect(!UpdateRules.isDownloadHost(url("https://example.com/Wingsuit.zip")), "nor anywhere else")
    expect(!UpdateRules.isDownloadHost(url("file:///tmp/Wingsuit.zip")), "nor a file")

    let repository = "TTTcad/wingsuit"
    expect(UpdateRules.isReleaseFile(url("https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/Wingsuit-1.2.0.zip"),
                                     repository: repository), "a file of one of its releases")
    expect(UpdateRules.isReleaseFile(url("https://github.com/tttcad/Wingsuit/releases/download/v1.2.0/Wingsuit-1.2.0.zip"),
                                     repository: repository), "names on GitHub don't care about case")
    expect(!UpdateRules.isReleaseFile(url("https://github.com/someone/wingsuit/releases/download/v1.2.0/Wingsuit-1.2.0.zip"),
                                      repository: repository), "never another repository's")
    expect(!UpdateRules.isReleaseFile(url("https://github.com/TTTcad/wingsuit-evil/releases/download/v1/W.zip"),
                                      repository: repository), "nor one whose name only starts the same")
    expect(!UpdateRules.isReleaseFile(url("https://github.com/TTTcad/wingsuit/archive/refs/tags/v1.2.0.zip"),
                                      repository: repository), "nor the source code GitHub packs up")
    expect(!UpdateRules.isReleaseFile(url("https://objects.githubusercontent.com/TTTcad/wingsuit/releases/download/v1/W.zip"),
                                      repository: repository), "a download starts on github.com")
    expect(!UpdateRules.isReleaseFile(url("http://github.com/TTTcad/wingsuit/releases/download/v1/W.zip"),
                                      repository: repository), "over https")
}

private func asset(_ name: String, size: Int = 6_000_000, uploaded: Bool = true,
                   at link: String? = nil, identifier: Int? = nil) -> ReleaseAsset {
    ReleaseAsset(name: name, size: size,
                 downloadURL: URL(string: link ?? "https://github.com/TTTcad/wingsuit/releases/download/v1.2.0/\(name)")!,
                 isUploaded: uploaded, identifier: identifier)
}

private func published(_ tag: String, _ assets: [ReleaseAsset], draft: Bool = false, prerelease: Bool = false) -> Release {
    Release(tag: tag, isDraft: draft, isPrerelease: prerelease, assets: assets, notes: "")
}

private func testChoosingTheFile() {
    section("Choosing the file to download")
    let repository = "TTTcad/wingsuit"
    let wanted = version("1.2.0")
    func choose(_ assets: [ReleaseAsset], for version: AppVersion = wanted) -> ReleaseAsset? {
        UpdateRules.asset(of: published("v\(version)", assets), version: version, repository: repository)
    }
    let zip = asset("Wingsuit-1.2.0.zip")
    expectEqual(choose([asset("notes.txt"), zip, asset("Wingsuit-1.2.0.dmg")]), zip, "the zip named for the version")
    expectEqual(choose([asset("Wingsuit-1.2.zip")]), asset("Wingsuit-1.2.zip"), "1.2 names version 1.2.0 too")
    expect(choose([asset("Wingsuit-1.3.0.zip"), asset("Wingsuit-1.1.0.zip")]) == nil, "not another version's")
    expect(choose([]) == nil, "none at all")
    expect(choose([asset("wingsuit-1.2.0.zip")]) == nil, "the name is exactly as release.sh writes it")
    expect(choose([asset("Wingsuit-1.2.0.zip.part")]) == nil, "nor a name that only starts the same")
    expect(choose([zip, asset("Wingsuit-1.2.zip")]) == nil, "two that could be it: neither")
    expect(choose([asset("Wingsuit-1.2.0.zip", uploaded: false)]) == nil, "not while it is still being uploaded")
    expect(choose([asset("Wingsuit-1.2.0.zip", size: 0)]) == nil, "not an empty file")
    expect(choose([asset("Wingsuit-1.2.0.zip", size: UpdateRules.largestDownload + 1)]) == nil, "nor one too big to be Wingsuit")
    expectEqual(choose([asset("Wingsuit-1.2.0.zip", size: UpdateRules.largestDownload)])?.size, UpdateRules.largestDownload,
                "the biggest allowed is fine")
    expect(choose([asset("Wingsuit-1.2.0.zip", at: "https://example.com/Wingsuit-1.2.0.zip")]) == nil,
           "never from anywhere but the repository's releases")
    expect(choose([asset("Wingsuit-1.2.0.zip", at: "https://github.com/someone/else/releases/download/v1.2.0/Wingsuit-1.2.0.zip")]) == nil,
           "nor another repository's")
}

private func testDeciding() {
    section("What to do about the latest release")
    let repository = "TTTcad/wingsuit"
    let running = version("1.1.0")
    let zip = asset("Wingsuit-1.2.0.zip")
    func decide(_ release: Release, running: AppVersion = running) -> UpdateDecision {
        UpdateRules.decide(release, running: running, repository: repository)
    }
    expectEqual(decide(published("v1.2.0", [zip])), .update(version("1.2.0"), zip), "a newer version, with its file")
    expectEqual(decide(published("v1.2.0", [])), .nothingToDownload(version("1.2.0")), "a newer version without one")
    expectEqual(decide(published("v1.1.0", [asset("Wingsuit-1.1.0.zip")])), .upToDate, "the same version")
    expectEqual(decide(published("v1.1", [])), .upToDate, "also when written 1.1")
    expectEqual(decide(published("v1.0.9", [])), .upToDate, "an older one, such as on a build newer than any release")
    expectEqual(decide(published("v1.2.0", [zip], draft: true)), .noRelease, "a draft doesn't count")
    expectEqual(decide(published("v1.2.0", [zip], prerelease: true)), .noRelease, "nor a pre-release")
    expectEqual(decide(published("latest", [zip])), .notAVersion, "a tag that isn't a version can't be compared")
    expectEqual(decide(published("v2", [asset("Wingsuit-2.zip")]), running: version("1.9.9")),
                .update(version("2"), asset("Wingsuit-2.zip")), "2 after 1.9.9")
}

private func testAfterRelaunch() {
    section("After quitting to install an update")
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let aMomentAgo = now.addingTimeInterval(-20)
    expectEqual(RelaunchOutcome.after(pending: nil, at: nil, now: now, running: version("1.1.0")), .none, "no update was being installed")
    expectEqual(RelaunchOutcome.after(pending: "1.2.0", at: aMomentAgo, now: now, running: version("1.2.0")),
                .updated(version("1.2.0")), "this is the new version: it worked")
    expectEqual(RelaunchOutcome.after(pending: "1.2.0", at: aMomentAgo, now: now, running: version("1.3")),
                .updated(version("1.2.0")), "a newer one still counts")
    expectEqual(RelaunchOutcome.after(pending: "1.2.0", at: aMomentAgo, now: now, running: version("1.1.0")),
                .failed(version("1.2.0")), "still the old version: it was put back")
    expectEqual(RelaunchOutcome.after(pending: "1.2.0", at: nil, now: now, running: version("1.1.0")),
                .failed(version("1.2.0")), "also without a time")
    expectEqual(RelaunchOutcome.after(pending: "garbage", at: aMomentAgo, now: now, running: version("1.1.0")),
                .none, "something unreadable is ignored")
    expectEqual(RelaunchOutcome.after(pending: "1.2.0", at: now.addingTimeInterval(-3 * 24 * 3600), now: now,
                                      running: version("1.1.0")), .none, "days-old news is no news")
}

private func testSchedule() {
    section("When to check for updates")
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let planned = now.addingTimeInterval(3 * 3600)
    expectEqual(UpdateSchedule.nextCheck(afterWakeAt: now, lastCheck: nil, planned: planned),
                now.addingTimeInterval(UpdateSchedule.afterWake), "after waking, soon, once the network is back")
    expectEqual(UpdateSchedule.nextCheck(afterWakeAt: now, lastCheck: now.addingTimeInterval(-2 * 3600), planned: planned),
                now.addingTimeInterval(UpdateSchedule.afterWake), "the last check was a while ago")
    let recently = now.addingTimeInterval(-10 * 60)
    expectEqual(UpdateSchedule.nextCheck(afterWakeAt: now, lastCheck: recently, planned: recently.addingTimeInterval(UpdateSchedule.interval)),
                recently.addingTimeInterval(UpdateSchedule.interval), "not right after another check: GitHub allows only so many")
    let soon = now.addingTimeInterval(5)
    expectEqual(UpdateSchedule.nextCheck(afterWakeAt: now, lastCheck: nil, planned: soon), soon, "a check due sooner stays as it is")
    expect(UpdateSchedule.interval >= 3600, "every few hours, not more often")
    expect(UpdateSchedule.shortestGap < UpdateSchedule.interval, "waking can bring a check forward")
    expect(UpdateSchedule.startedAfter < UpdateSchedule.helperWaitsForStart,
           "the new Wingsuit says it has started well before the update helper stops waiting for it")
    expect(UpdateSchedule.helperWaitsForQuit + UpdateSchedule.helperWaitsForStart + 60 < UpdateSchedule.helperLifetime,
           "an update helper is done, one way or another, before what it works on counts as left behind")
}

private func testStatusWording() {
    section("What Settings says about updates")
    let new = version("1.2.0")
    func text(_ status: UpdateStatus, automatic: Bool = true) -> String {
        status.text(running: "1.1.0", automatic: automatic)
    }
    expectEqual(text(.notChecked), "You’re using Wingsuit 1.1.0.")
    expectEqual(text(.checking), "Checking for updates…")
    expectEqual(text(.upToDate), "Wingsuit 1.1.0 is up to date.")
    expectEqual(text(.available(new)), "Wingsuit 1.2.0 is available.")
    expectEqual(text(.downloading(new)), "Downloading Wingsuit 1.2.0…")
    expectEqual(text(.waitingToInstall(new)), "Wingsuit 1.2.0 will install when Wingsuit is idle.")
    expectEqual(text(.readyToInstall(new)), "Wingsuit 1.2.0 is ready to install.")
    expectEqual(text(.installing(new)), "Installing Wingsuit 1.2.0…")
    expectEqual(text(.updated(new)), "Wingsuit was updated to 1.2.0.")
    // What's New, for the version running.
    expectEqual(UpdateRules.releasePage(repository: "TTTcad/wingsuit", version: new)?.absoluteString, "https://github.com/TTTcad/wingsuit/releases/tag/v1.2.0")
    for status in [UpdateStatus.notChecked, .upToDate, .updated(new)] { expect(status.isAboutThisVersion, "\(status)") }
    for status in [UpdateStatus.checking, .available(new), .downloading(new), .waitingToInstall(new), .readyToInstall(new), .installing(new), .problem(.offline)] {
        expect(!status.isAboutThisVersion, "\(status) is about another version, or none")
    }
    expectEqual(text(.problem(.offline)),
                "Couldn’t check for updates: your Mac seems to be offline. Wingsuit will try again later.",
                "a problem that may go away by itself is tried again")
    expectEqual(text(.problem(.offline), automatic: false), "Couldn’t check for updates: your Mac seems to be offline.",
                "but not with updating by itself off: then only Check Now checks")
    expectEqual(text(.problem(.noReleases)),
                "You’re using Wingsuit 1.1.0. There’s no release on GitHub yet, or the repository isn’t public.",
                "no release yet is said calmly")
    expect(!UpdateProblem.noReleases.isWorrying, "and isn't shown as a problem")
    expectEqual(text(.problem(.nothingToDownload(new))),
                "Wingsuit 1.2.0 is out, but its release has no Wingsuit-1.2.0.zip to download.")
    expectEqual(text(.problem(.wrongSignature(new))),
                "Wingsuit 1.2.0 isn’t signed with your “Wingsuit Local Signing” identity, so it wasn’t installed.",
                "a wrong signature isn't something waiting fixes")
    expect(text(.problem(.needsSigningIdentity(new))).contains("Scripts/make-signing-identity.sh"),
           "a build signed for this Mac only says how to make the identity")
    expectEqual(text(.problem(.installFailed(new))), "Wingsuit 1.2.0 couldn’t be installed, so you still have Wingsuit 1.1.0.")
    expectEqual(text(.problem(.damaged(new))), "The download of Wingsuit 1.2.0 was incomplete or damaged, so it wasn’t installed.",
                "a damaged file isn't downloaded again by itself, so nothing is promised")
    expectEqual(text(.problem(.downloadFailed(new))), "Wingsuit 1.2.0 couldn’t be downloaded. Wingsuit will try again later.",
                "a download the network let down is")
    expect(text(.problem(.cannotReplace(new))).hasSuffix("Move it to your Applications folder."),
           "a Wingsuit kept somewhere it can't change is told where to go")
    expect(text(.problem(.applicationsFolderLocked(new))).contains("Applications folder in your home folder"),
           "one already in the Applications folder, which the account can't change, is told of the one in the home folder")

    let problems: [UpdateProblem] = [.offline, .unreachable, .rateLimited, .noReleases, .unreadable, .notAVersion,
                                     .nothingToDownload(new), .downloadFailed(new), .damaged(new), .wrongSignature(new),
                                     .needsSigningIdentity(new), .cannotReplace(new), .applicationsFolderLocked(new),
                                     .installFailed(new), .notSetUp]
    let statuses: [UpdateStatus] = [.notChecked, .checking, .upToDate, .available(new), .downloading(new),
                                    .waitingToInstall(new), .readyToInstall(new), .installing(new), .updated(new)]
        + problems.map(UpdateStatus.problem)
    for status in statuses {
        for automatic in [true, false] {
            let line = text(status, automatic: automatic)
            expect(!line.isEmpty && !line.contains("'") && !line.contains("\""), "“\(line)” has curly quotes only")
            expect(line.hasSuffix(".") || line.hasSuffix("…"), "“\(line)” is a whole sentence")
        }
    }
    expectEqual(Set(problems.map { text(.problem($0)) }).count, problems.count, "each problem says something of its own")
    expectEqual(problems.filter(\.goesAwayByItself), [.offline, .unreachable, .rateLimited, .unreadable, .downloadFailed(new)],
                "only problems that may go away by themselves promise another try")
    expectEqual(problems.filter(\.isTheNetwork), [.offline, .unreachable, .rateLimited, .downloadFailed(new)],
                "only the network's problems have a file downloaded again by itself")
    expectEqual(problems.filter { !$0.isWorrying }, [.noReleases], "every problem but no release yet looks like one")
    for problem in problems {
        expectEqual(UpdateProblem(code: problem.code, version: new), problem, "“\(problem.code)” names its problem again")
    }
    expectEqual(Set(problems.map(\.code)).count, problems.count, "each problem has a name of its own")
    expect(UpdateProblem(code: "nonsense", version: new) == nil, "a name it doesn't know is no problem")

    expectEqual(statuses.filter(\.isWorking), [.checking, .downloading(new), .installing(new)], "Check Now waits for these")
    expectEqual(statuses.filter(\.offersInstallNow), [.available(new), .waitingToInstall(new), .readyToInstall(new)],
                "Install Now comes with an update to install")
    expectEqual(statuses.filter(\.isProblem).count, problems.count, "and the problems are problems")
}

private func testRefusedUpdates() {
    section("Updates refused, and not downloaded again by themselves")
    let new = version("1.2.0")
    let file = asset("Wingsuit-1.2.0.zip", identifier: 7)
    let refused = RefusedUpdate(version: new, file: file.fingerprint, problem: .wrongSignature(new))
    expect(refused.matches(new, file), "the very file that was refused")
    expect(refused.matches(version("1.2"), file), "1.2 is 1.2.0")
    expect(!refused.matches(version("1.3.0"), file), "not a newer version")
    expect(!refused.matches(new, asset("Wingsuit-1.2.0.zip", identifier: 8)), "nor the file uploaded again")
    expect(!refused.matches(new, asset("Wingsuit-1.2.0.zip", size: 6_000_001, identifier: 7)), "nor one of another size")
    expect(!refused.matches(new, asset("Wingsuit-1.2.0.zip", at: "https://github.com/TTTcad/wingsuit/releases/download/v1.2/Wingsuit-1.2.0.zip",
                                       identifier: 7)), "nor one somewhere else")
    expect(asset("Wingsuit-1.2.0.zip").fingerprint != file.fingerprint, "a file GitHub gave no number is still told apart")
    let anyFile = RefusedUpdate(version: new, file: nil, problem: .installFailed(new))
    expect(anyFile.matches(new, file) && anyFile.matches(new, asset("Wingsuit-1.2.0.zip")), "with no file known, any file of that version")

    expectEqual(RefusedUpdate(saved: refused.saved), refused, "kept in the settings and read back")
    expectEqual(RefusedUpdate(saved: anyFile.saved), anyFile, "also without a file")
    for wrong in [nil, [:], ["version": "1.2.0"], ["version": "garbage", "problem": "damaged"],
                  ["version": "1.2.0", "problem": "nonsense"]] as [[String: String]?] {
        expect(RefusedUpdate(saved: wrong) == nil, "“\(wrong ?? [:])” isn't one")
    }
}

private func testReplaceability() {
    section("Whether Wingsuit can replace itself where it is")
    func place(_ folder: String, app: Bool = true, translocated: Bool = false, readOnly: Bool = false,
               swaps: Bool = true, writable: Bool = true) -> Replaceability {
        UpdateRules.replaceability(folder: folder, isApp: app, isTranslocated: translocated, isReadOnlyVolume: readOnly,
                                   swaps: swaps, writable: writable)
    }
    expectEqual(place("/Applications"), .fine, "in the Applications folder")
    expectEqual(place("/Users/someone/Applications"), .fine, "or the one in the home folder")
    expectEqual(place("/Applications", writable: false), .applicationsFolderLocked, "an account that can't change Applications")
    expectEqual(place("/Applications/Utilities", writable: false), .applicationsFolderLocked, "nor a folder in it")
    expectEqual(place("/Applications Old", writable: false), .elsewhere, "a folder whose name only starts the same isn't it")
    expectEqual(place("/Users/someone/Downloads", writable: false), .elsewhere, "somewhere else it can't change")
    expectEqual(place("/Volumes/Wingsuit", readOnly: true), .elsewhere, "a disk image")
    expectEqual(place("/Applications", swaps: false), .elsewhere, "a disk that can't swap two apps in a single step")
    expectEqual(place("/private/var/folders/x/AppTranslocation/y/d", translocated: true), .elsewhere, "a copy macOS made to run it")
    expectEqual(place("/Applications", app: false), .elsewhere, "not an app")
    let new = version("1.2.0")
    expect(Replaceability.fine.problem(new) == nil, "fine: no problem")
    expectEqual(Replaceability.applicationsFolderLocked.problem(new), .applicationsFolderLocked(new), "each says so")
    expectEqual(Replaceability.elsewhere.problem(new), .cannotReplace(new), "in its own words")
}

/// One entry of a made-up zip archive. `mode` nil: made on a system without Unix modes.
private struct FakeEntry {
    var name: String
    var mode: Int? = 0o100644
    var size: Int = 10
    var utf8Flag = false
    var rawName: [UInt8]?
}

/// A zip archive with only what its central directory says: the files themselves are made-up bytes.
private func fakeZip(_ entries: [FakeEntry], comment: String = "", count: Int? = nil) -> Data {
    var bytes = [UInt8](repeating: 0x41, count: 40)
    func u16(_ value: Int) { bytes += [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)] }
    func u32(_ value: Int) { u16(value & 0xFFFF); u16((value >> 16) & 0xFFFF) }
    let start = bytes.count
    for entry in entries {
        let name = entry.rawName ?? Array(entry.name.utf8)
        u32(0x0201_4B50)
        u16(entry.mode == nil ? 20 : 3 << 8 | 20)     // made by: Unix, or not
        u16(20)                                       // needed to unpack
        u16(entry.utf8Flag ? 0x0800 : 0)
        u16(8)                                        // deflated
        u16(0); u16(0)                                // time and date
        u32(0)                                        // checksum
        u32(entry.size == 0xFFFF_FFFF ? entry.size : entry.size / 2)
        u32(entry.size)
        u16(name.count); u16(0); u16(0)               // name, extra and comment lengths
        u16(0); u16(0)                                // disk, internal attributes
        u32((entry.mode ?? 0) << 16)                  // external attributes: the mode
        u32(0)                                        // where its local header is
        bytes += name
    }
    let directorySize = bytes.count - start
    u32(0x0605_4B50); u16(0); u16(0)
    u16(count ?? entries.count); u16(count ?? entries.count)
    u32(directorySize); u32(start)
    let commentBytes = Array(comment.utf8)
    u16(commentBytes.count)
    bytes += commentBytes
    return Data(bytes)
}

private func testZipListing() {
    section("Reading a zip archive's listing")
    let listed = ZipListing.entries(of: fakeZip([
        FakeEntry(name: "Wingsuit.app/", mode: 0o040755, size: 0),
        FakeEntry(name: "Wingsuit.app/Contents/MacOS/Wingsuit", mode: 0o100755, size: 17_156_784),
        FakeEntry(name: "Wingsuit.app/Contents/Link", mode: 0o120755, size: 12),
        FakeEntry(name: "README", mode: nil, size: 3),
        FakeEntry(name: "Wingsuit.app/Contents/Résumé", utf8Flag: true),
    ]))
    expectEqual(listed?.map(\.path), ["Wingsuit.app/", "Wingsuit.app/Contents/MacOS/Wingsuit", "Wingsuit.app/Contents/Link",
                                      "README", "Wingsuit.app/Contents/Résumé"], "every entry, in order")
    expectEqual(listed?.map(\.isDirectory), [true, false, false, false, false], "a folder is one")
    expectEqual(listed?.map(\.isSymbolicLink), [false, false, true, false, false], "a link is one")
    expectEqual(listed?.map(\.size), [0, 17_156_784, 12, 3, 10], "with their sizes unpacked")

    // The record's signature at the start of the comment, where the search for the record comes across it first.
    let withComment = ZipListing.entries(of: fakeZip([FakeEntry(name: "Wingsuit.app/")],
                                                     comment: "PK\u{5}\u{6} and then a comment of some length, made by ditto"))
    expectEqual(withComment?.count, 1, "a comment at the end, even one with the record's signature in it")
    expectEqual(ZipListing.entries(of: fakeZip([]))?.count, 0, "an empty archive lists nothing")

    let whole = fakeZip([FakeEntry(name: "Wingsuit.app/Contents/Info.plist")])
    expect(ZipListing.entries(of: whole.dropLast(3)) == nil, "cut short: not read")
    expect(ZipListing.entries(of: whole + Data([0, 0])) == nil, "with bytes after its end: not read")
    expect(ZipListing.entries(of: Data()) == nil, "nothing at all")
    expect(ZipListing.entries(of: Data("not a zip archive at all, just some words".utf8)) == nil, "not a zip archive")
    expect(ZipListing.entries(of: fakeZip([FakeEntry(name: "a"), FakeEntry(name: "b")], count: 3)) == nil,
           "a listing shorter than it says")
    expect(ZipListing.entries(of: fakeZip([FakeEntry(name: "big", size: 0xFFFF_FFFF)])) == nil, "a Zip64 archive")
    expect(ZipListing.entries(of: fakeZip([FakeEntry(name: "", rawName: [0x57, 0xE9])])) == nil,
           "a name that isn't UTF-8")
    expect(ZipListing.entries(of: fakeZip([FakeEntry(name: "", rawName: [0x57, 0xC3, 0xA9])])) == nil,
           "nor a UTF-8 name the archive doesn't mark as one")
}

private func testSafeArchives() {
    section("Whether an update's archive is safe to unpack")
    func entry(_ path: String, size: UInt64 = 10, link: Bool = false) -> ZipEntry {
        ZipEntry(path: path, isDirectory: path.hasSuffix("/"), isSymbolicLink: link, size: size)
    }
    let good = [entry("Wingsuit.app/", size: 0), entry("Wingsuit.app/Contents/", size: 0),
                entry("Wingsuit.app/Contents/MacOS/Wingsuit"), entry("Wingsuit.app/Contents/Info.plist"),
                entry("__MACOSX/", size: 0), entry("__MACOSX/Wingsuit.app/Contents/._Info.plist")]
    expect(ZipListing.isSafeUpdate(good), "Wingsuit.app, with what ditto keeps beside it")
    expect(ZipListing.isSafeUpdate([entry("Wingsuit.app/Contents/MacOS/Wingsuit")]), "folders needn't be listed")

    for wrong in ["../evil", "/Applications/Evil.app/x", "Wingsuit.app/../../x", "Wingsuit.app/Contents/../../../x",
                  "Wingsuit.app//x", "Wingsuit.app/./x", "Wingsuit.app\\..\\x", "Other.app/Contents/x", "Wingsuit.app2/x",
                  "wingsuit.app/x", "x", "", "Wingsuit.app/Contents/\u{1}", "Wingsuit.app/Contents/a\nb", "__MACOSX/.."] {
        expect(!ZipListing.isSafeUpdate(good + [entry(wrong)]), "“\(wrong)” is refused")
    }
    expect(!ZipListing.isSafeUpdate(good + [entry("Wingsuit.app/Contents/Frameworks", link: true)]), "a link is refused")
    expect(!ZipListing.isSafeUpdate([]), "an empty archive isn't an update")
    expect(!ZipListing.isSafeUpdate([entry("__MACOSX/Wingsuit.app/._x")]), "nor one without Wingsuit.app")
    expect(!ZipListing.isSafeUpdate([entry("Wingsuit.app/a", size: 600), entry("Wingsuit.app/b", size: 500)], largest: 1000),
           "nor one bigger, unpacked, than Wingsuit could be")
    expect(ZipListing.isSafeUpdate([entry("Wingsuit.app/a", size: 600), entry("Wingsuit.app/b", size: 400)], largest: 1000),
           "up to the limit is fine")
    expect(!ZipListing.isSafeUpdate([entry("Wingsuit.app/a", size: .max), entry("Wingsuit.app/b", size: 2)], largest: .max),
           "sizes that add up past what can be counted are refused")
    expect(ZipListing.isSafeUpdate([entry("Notes.app/x")], app: "Notes.app"), "the app's name is the one given")
    expect(!ZipListing.isSafeUpdate(good + [entry("Wingsuit.app/Contents/info.plist")]),
           "two names a Mac takes for the same, as they differ only in case, are refused")
    expect(!ZipListing.isSafeUpdate([entry("Wingsuit.app/R\u{E9}sum\u{E9}"), entry("Wingsuit.app/Re\u{301}sume\u{301}")]),
           "and so are two that differ only in how an accent is written")
    expect(!ZipListing.isSafeUpdate(good + [entry("Wingsuit.app/Contents")]), "or a file named like a folder")
}

// MARK: Real archives, with their entries' own headers and data

/// One entry of a real zip archive, as ditto writes it: folders and empty files stored, files deflated with
/// their sizes after the data. The other fields make it lie, one way at a time.
private struct ZipPart {
    var name: String
    var bytes: [UInt8] = []
    var deflates = true
    /// The name in the entry's own header, when it isn't the listed one.
    var ownName: String?
    /// The size and checksum it is said to have, in the listing and the entry's own header or data descriptor alike.
    var saidSize: Int?
    var saidChecksum: UInt32?
    var ownExtra: [UInt8]?
    var flags: Int?
    var method: Int?
    /// Bytes cut off the end of its packed data.
    var cut = 0

    init(_ name: String, _ bytes: [UInt8] = [], deflates: Bool = true) {
        self.name = name
        self.bytes = bytes
        self.deflates = deflates
    }
}

private func crcOf(_ bytes: [UInt8]) -> UInt32 {
    UInt32(bytes.withUnsafeBufferPointer { crc32(0, $0.baseAddress, uInt($0.count)) })
}

/// Deflated as zip archives have it: no zlib header or trailer.
private func deflated(_ bytes: [UInt8]) -> [UInt8] {
    var stream = z_stream()
    guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                        ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return [] }
    defer { deflateEnd(&stream) }
    var input = bytes
    var output = [UInt8](repeating: 0, count: Int(deflateBound(&stream, uLong(bytes.count))) + 64)
    let made = input.withUnsafeMutableBufferPointer { source in
        output.withUnsafeMutableBufferPointer { target -> Int in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(source.count)
            stream.next_out = target.baseAddress
            stream.avail_out = uInt(target.count)
            guard deflate(&stream, Z_FINISH) == Z_STREAM_END else { return -1 }
            return target.count - Int(stream.avail_out)
        }
    }
    return made < 0 ? [] : Array(output.prefix(made))
}

/// ditto's extra field: Unix times, and the owner in an entry's own header.
private let listedExtra: [UInt8] = [0x55, 0x58, 8, 0] + [UInt8](repeating: 1, count: 8)
private let ownExtra: [UInt8] = [0x55, 0x58, 12, 0] + [UInt8](repeating: 1, count: 12)

private func bytes16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)] }
private func bytes32(_ value: Int) -> [UInt8] { bytes16(value & 0xFFFF) + bytes16((value >> 16) & 0xFFFF) }

/// A zip archive of the parts, with `before` in front of the first entry and `after` between the last
/// one and the listing.
private func realZip(_ parts: [ZipPart], before: [UInt8] = [], after: [UInt8] = []) -> Data {
    var bytes = before
    var listing: [UInt8] = []
    for part in parts {
        let isFolder = part.name.hasSuffix("/")
        let stored = isFolder || part.bytes.isEmpty || !part.deflates
        let method = part.method ?? (stored ? 0 : 8)
        var packed = stored ? part.bytes : deflated(part.bytes)
        packed.removeLast(min(part.cut, packed.count))
        let flags = part.flags ?? (stored ? 0 : 0x0008)
        let described = flags & 0x0008 != 0
        let size = part.saidSize ?? part.bytes.count
        let checksum = Int(part.saidChecksum ?? crcOf(part.bytes))
        let start = bytes.count
        let ownName = Array((part.ownName ?? part.name).utf8)
        let extra = part.ownExtra ?? ownExtra
        bytes += bytes32(0x0403_4B50) + bytes16(20) + bytes16(flags) + bytes16(method) + bytes16(0) + bytes16(0)
        bytes += described ? bytes32(0) + bytes32(0) + bytes32(0) : bytes32(checksum) + bytes32(packed.count) + bytes32(size)
        bytes += bytes16(ownName.count) + bytes16(extra.count) + ownName + extra + packed
        if described { bytes += bytes32(0x0807_4B50) + bytes32(checksum) + bytes32(packed.count) + bytes32(size) }
        let name = Array(part.name.utf8)
        listing += bytes32(0x0201_4B50) + bytes16(3 << 8 | 20) + bytes16(20) + bytes16(flags) + bytes16(method)
        listing += bytes16(0) + bytes16(0) + bytes32(checksum) + bytes32(packed.count) + bytes32(size)
        listing += bytes16(name.count) + bytes16(listedExtra.count) + bytes16(0) + bytes16(0) + bytes16(0)
        listing += bytes32((isFolder ? 0o040755 : 0o100644) << 16) + bytes32(start) + name + listedExtra
    }
    bytes += after
    let directoryStart = bytes.count
    bytes += listing
    bytes += bytes32(0x0605_4B50) + bytes16(0) + bytes16(0) + bytes16(parts.count) + bytes16(parts.count)
    bytes += bytes32(listing.count) + bytes32(directoryStart) + bytes16(0)
    return Data(bytes)
}

/// An entry's own header and data, stored, with nothing listing it.
private func unlistedEntry(_ name: String, _ data: [UInt8]) -> [UInt8] {
    let nameBytes = Array(name.utf8)
    return bytes32(0x0403_4B50) + bytes16(20) + bytes16(0) + bytes16(0) + bytes16(0) + bytes16(0)
        + bytes32(Int(crcOf(data))) + bytes32(data.count) + bytes32(data.count)
        + bytes16(nameBytes.count) + bytes16(0) + nameBytes + data
}

private let sampleInfo = Array("<plist><dict><key>CFBundleShortVersionString</key><string>1.2.0</string></dict></plist>".utf8)
private let sampleProgram = (0..<300_000).map { UInt8(truncatingIfNeeded: $0 % 251) }

/// An update as release.sh makes one: Wingsuit.app, and what ditto keeps beside it.
private func sampleParts() -> [ZipPart] {
    [ZipPart("Wingsuit.app/"), ZipPart("Wingsuit.app/Contents/"),
     ZipPart("Wingsuit.app/Contents/Info.plist", sampleInfo),
     ZipPart("Wingsuit.app/Contents/MacOS/"),
     ZipPart("Wingsuit.app/Contents/MacOS/Wingsuit", sampleProgram),
     ZipPart("Wingsuit.app/Contents/PkgInfo", Array("APPL????".utf8), deflates: false),
     ZipPart("Wingsuit.app/Contents/Empty"),
     ZipPart("__MACOSX/"), ZipPart("__MACOSX/Wingsuit.app/Contents/._Info.plist", [UInt8](repeating: 7, count: 163))]
}

private func testVerifiedArchives() {
    section("Whether an update's archive holds exactly what it lists")
    let parts = sampleParts()
    let checked = ZipListing.verify(realZip(parts))
    expectEqual(checked?.map(\.path), parts.map(\.name), "an archive as ditto makes them: every entry")
    expectEqual(checked?.first(where: { $0.path.hasSuffix("MacOS/Wingsuit") })?.size, UInt64(sampleProgram.count),
                "each of the size it unpacks to")

    func refused(_ change: (inout ZipPart) -> Void, at name: String = "Wingsuit.app/Contents/MacOS/Wingsuit",
                 largest: UInt64 = UpdateRules.largestUnpacked) -> Bool {
        var changed = sampleParts()
        guard let index = changed.firstIndex(where: { $0.name == name }) else { return false }
        change(&changed[index])
        return ZipListing.verify(realZip(changed), largest: largest) == nil
    }
    expect(refused { $0.ownName = "Wingsuit.app/Contents/MacOS/Wingsuix" }, "an entry whose own header names another file")
    expect(refused { $0.ownName = "../../../../../Wingsuit" }, "or a way out of the folder it is unpacked in")
    expect(refused { $0.ownName = "/Applications/Wingsuit" }, "or a path from the top of the disk")
    expect(refused { $0.saidSize = 10 }, "a file that unpacks bigger than listed, before anything is unpacked")
    expect(refused { $0.saidSize = sampleProgram.count + 1 }, "or smaller")
    expect(refused { $0.saidChecksum = 0x1234_5678 }, "or to other bytes than were packed")
    expect(refused({ $0.saidSize = 3 }, at: "Wingsuit.app/Contents/PkgInfo"), "a stored file listed as another size")
    expect(refused { $0.cut = 20 }, "packed data that stops short")
    expect(refused { $0.flags = 0x0009 }, "an encrypted file")
    expect(refused { $0.method = 12 }, "a file packed in a way Wingsuit doesn't unpack itself")
    expect(refused { $0.ownExtra = [0x75, 0x70, 5, 0, 1, 0, 0, 0, 0] }, "an extra field that could name the file again")
    expect(refused { $0.ownExtra = [0x55, 0x58, 40, 0] }, "an extra field longer than the space it has")
    expect(refused({ $0.bytes = [1, 2, 3] }, at: "Wingsuit.app/Contents/"), "a folder with something in it")
    expect(refused({ _ in }, largest: 100_000), "an archive bigger, unpacked, than any Wingsuit")

    let hidden = unlistedEntry("Wingsuit.app/Contents/Hidden", Array("not listed".utf8))
    expect(ZipListing.verify(realZip(parts, before: hidden)) == nil, "an entry nobody listed, before the first one")
    expect(ZipListing.verify(realZip(parts, after: hidden)) == nil, "or after the last one")
    expect(ZipListing.verify(realZip(parts, after: [0])) == nil, "or a single stray byte")
    expect(ZipListing.verify(Data("not a zip archive".utf8)) == nil, "something else altogether")
}

private func testWhatWasUnpacked() {
    section("Whether what was unpacked is what the archive listed")
    guard let entries = ZipListing.verify(realZip(sampleParts())) else {
        expect(false, "the sample archive is read")
        return
    }
    let unpacked: [UnpackedItem] = [
        .folder("Wingsuit.app"), .folder("Wingsuit.app/Contents"),
        .file("Wingsuit.app/Contents/Info.plist", size: UInt64(sampleInfo.count)),
        .folder("Wingsuit.app/Contents/MacOS"), .file("Wingsuit.app/Contents/MacOS/Wingsuit", size: UInt64(sampleProgram.count)),
        .file("Wingsuit.app/Contents/PkgInfo", size: 8), .file("Wingsuit.app/Contents/Empty", size: 0),
    ]
    expect(ZipListing.unpackedMatches(unpacked, entries), "everything listed, with __MACOSX turned into extended attributes")
    expect(ZipListing.unpackedMatches(unpacked + [.folder("__MACOSX"), .folder("__MACOSX/Wingsuit.app"),
                                                  .folder("__MACOSX/Wingsuit.app/Contents"),
                                                  .file("__MACOSX/Wingsuit.app/Contents/._Info.plist", size: 163)], entries),
           "or kept as files, as listed")
    expect(ZipListing.unpackedMatches(Array(unpacked.prefix(3)), entries), "something missing is for the signature to notice")
    expect(!ZipListing.unpackedMatches(unpacked + [.file("Wingsuit.app/Contents/Extra", size: 1)], entries), "a file nobody listed")
    expect(!ZipListing.unpackedMatches(unpacked + [.folder("Wingsuit.app/Extra")], entries), "or a folder")
    expect(!ZipListing.unpackedMatches(unpacked + [.other("Wingsuit.app/Contents/Link")], entries), "or a link")
    expect(!ZipListing.unpackedMatches(unpacked.map { item in
        if case .file(let path, let size) = item { return .file(path, size: size + 1) }
        return item
    }, entries), "or a file of another size than listed")
    let onlyFiles = [ZipEntry(path: "Wingsuit.app/Contents/MacOS/Wingsuit", isDirectory: false, isSymbolicLink: false, size: 5)]
    expect(ZipListing.unpackedMatches([.folder("Wingsuit.app"), .folder("Wingsuit.app/Contents"), .folder("Wingsuit.app/Contents/MacOS"),
                                       .file("Wingsuit.app/Contents/MacOS/Wingsuit", size: 5)], onlyFiles),
           "the folders a listed file is in needn't be listed themselves")
}

// MARK: Which other copies of Wingsuit count

/// A new version waits for the app before it to go, but not for copies that test themselves: it tells them by what they
/// were started with.
private func testProcessArguments() {
    section("What another process was started with")
    func block(_ count: Int32, _ parts: [String], padding: Int = 5) -> [UInt8] {
        var bytes = withUnsafeBytes(of: count) { Array($0) }
        bytes += Array("/Applications/Wingsuit.app/Contents/MacOS/Wingsuit".utf8) + [UInt8](repeating: 0, count: padding)
        for part in parts { bytes += Array(part.utf8) + [0] }
        return bytes
    }
    expectEqual(ProcessArguments.parse(block(3, ["Wingsuit", "--self-test", "/tmp/results é.json", "PATH=/usr/bin", "HOME=/"])),
                ["Wingsuit", "--self-test", "/tmp/results é.json"], "the arguments, without the environment")
    expectEqual(ProcessArguments.parse(block(1, ["Wingsuit", "--self-test"], padding: 1)), ["Wingsuit"],
                "a variable of the environment that looks like an argument isn't one")
    expectEqual(ProcessArguments.parse(block(3, ["Wingsuit", "", "--relaunch"])), ["Wingsuit", "", "--relaunch"], "an empty one counts")
    expect(ProcessArguments.parse(block(3, ["Wingsuit", "--relaunch"])) == nil, "fewer than there should be")
    expect(ProcessArguments.parse(block(0, [])) == nil && ProcessArguments.parse(block(-1, ["Wingsuit"])) == nil, "none at all")
    expect(ProcessArguments.parse([]) == nil && ProcessArguments.parse([1, 0, 0]) == nil && ProcessArguments.parse([1, 0, 0, 0]) == nil
            && ProcessArguments.parse([1, 0, 0, 0, 47, 97]) == nil, "a block cut short")

    expectEqual(ProcessArguments.of(getpid()), CommandLine.arguments, "this process")
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["20"]
    guard (try? other.run()) != nil else {
        expect(false, "a process to look at could be started")
        return
    }
    // For a moment, it is still a copy of this one.
    let deadline = Date().addingTimeInterval(5)
    while ProcessArguments.of(other.processIdentifier)?.last != "20", Date() < deadline { usleep(10_000) }
    expectEqual(ProcessArguments.of(other.processIdentifier), ["/bin/sleep", "20"], "another one")
    other.terminate()
    other.waitUntilExit()
    expect(ProcessArguments.of(other.processIdentifier) == nil, "one that has gone")
}
