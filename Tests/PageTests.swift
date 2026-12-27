import CoreGraphics
import CoreText
import Foundation
import ImageIO

// The project's page on GitHub: the README, the guide it leads to, their pictures, and the GIF the demo is written as.

func runPageTests() {
    testGIFs()
    testGIFColors()
    testPage()
    testPageLayout()
    testPageFacts()
    testPageExamples()
}

// MARK: - GIFs

/// A GIF as macOS reads it: what shows at each frame, and for how long.
private struct ReadGIF {
    var width = 0, height = 0
    var frames: [[UInt32]] = []
    var delays: [Double] = []
    var loops: Int?
    /// The part each frame draws, as the file says.
    var parts: [CGRect] = []

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let whole = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        loops = whole?[kCGImagePropertyGIFLoopCount] as? Int
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            width = image.width
            height = image.height
            var pixels = [UInt32](repeating: 0, count: width * height)
            pixels.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            frames.append(pixels)
            let gif = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append(gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
        }
        parts = Self.parts([UInt8](data))
    }

    private static func parts(_ bytes: [UInt8]) -> [CGRect] {
        var found: [CGRect] = [], at = 13
        func skipBlocks() {
            while at < bytes.count, bytes[at] > 0 { at += Int(bytes[at]) + 1 }
            at += 1
        }
        while at + 9 < bytes.count, bytes[at] != 0x3B {
            if bytes[at] == 0x21 {
                at += 2
            } else {
                let numbers = (0..<4).map { Int(bytes[at + 1 + 2 * $0]) | Int(bytes[at + 2 + 2 * $0]) << 8 }
                found.append(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]))
                at += 11 + (bytes[at + 9] & 0x80 == 0 ? 0 : 6 << Int(bytes[at + 9] & 7))
            }
            skipBlocks()
        }
        return found
    }
}

private func color(_ red: Int, _ green: Int, _ blue: Int) -> UInt32 {
    UInt32(red) | UInt32(green) << 8 | UInt32(blue) << 16 | 0xFF00_0000
}

/// How far two pictures are apart: the most for any colour of any pixel, and on average.
private func distance(_ first: [UInt32], _ second: [UInt32]) -> (most: Int, mean: Double) {
    var most = 0, sum = 0
    for (one, other) in zip(first, second) {
        for shift in [0, 8, 16] as [UInt32] {
            let away = abs(Int(one >> shift & 0xFF) - Int(other >> shift & 0xFF))
            most = max(most, away)
            sum += away
        }
    }
    return (most, Double(sum) / Double(max(first.count * 3, 1)))
}

private func testGIFs() {
    section("The page: animated GIFs")
    let width = 90, height = 60
    /// A plain background, with a small square that moves.
    func scene(_ x: Int) -> [UInt32] {
        (0..<width * height).map { index in
            let column = index % width, row = index / width
            return (x..<x + 12).contains(column) && (20..<30).contains(row) ? color(240, 90 + column, 40) : color(30, 60, row * 2)
        }
    }

    var writer = GIFWriter(width: width, height: height)
    let scenes = [scene(5), scene(15), scene(15), scene(40)]
    for scene in scenes { writer.add(scene, seconds: 0.05) }
    expectEqual(writer.frameCount, 3, "a frame that shows nothing new is part of the one before")
    guard let read = ReadGIF(writer.file()) else { return expect(false, "macOS can read it") }
    expectEqual([read.width, read.height], [width, height], "its size")
    expectEqual(read.loops, 0, "it goes round for ever")
    expect(read.frames == [scenes[0], scenes[1], scenes[3]], "with few colours, each frame shows exactly what it was given")
    expectEqual(read.delays.map { ($0 * 100).rounded() }, [5, 10, 5], "and for as long")
    expectEqual(read.parts, [CGRect(x: 0, y: 0, width: 90, height: 60), CGRect(x: 5, y: 20, width: 22, height: 10), CGRect(x: 15, y: 20, width: 37, height: 10)],
                "and after the first, holds only the part that has changed")

    // Times that aren't whole hundredths don't add up to more or less than they should.
    writer = GIFWriter(width: width, height: height)
    for index in 0..<30 { writer.add(scene(index), seconds: 1.0 / 30) }
    let delays = ReadGIF(writer.file())?.delays ?? []
    expectEqual(delays.count, 30)
    expectEqual((delays.reduce(0, +) * 100).rounded(), 100, "thirty thirtieths are a second")
    expect(delays.allSatisfy { $0 >= 0.02 }, "and none is so short that browsers take it for a mistake: \(delays)")

    // What is clear in the first frame stays clear, such as rounded corners.
    func rounded(_ pixels: [UInt32]) -> [UInt32] {
        pixels.enumerated().map { index, pixel in index % width < 4 && index / width < 4 ? 0 : pixel }
    }
    writer = GIFWriter(width: width, height: height)
    for x in [5, 30] { writer.add(rounded(scene(x)), seconds: 0.1) }
    let corners = ReadGIF(writer.file())?.frames ?? []
    expect(corners == [rounded(scene(5)), rounded(scene(30))], "clear corners")
    expectEqual(corners.last?.first, 0, "are clear in every frame")

    // Everything GIF's compression does: a run of one colour, one pixel, two colours, and noise that fills its memory many times over.
    writer = GIFWriter(width: 1, height: 1)
    writer.add([color(1, 2, 3)], seconds: 1)
    expect(ReadGIF(writer.file())?.frames == [[color(1, 2, 3)]], "a single pixel")
    let short = (1...40).filter { count in
        let line = (0..<count).map { $0 % 3 == 0 ? color(200, 0, 0) : color(0, 0, 200) }
        var writer = GIFWriter(width: count, height: 1)
        writer.add(line, seconds: 1)
        return ReadGIF(writer.file())?.frames != [line]
    }
    expect(short.isEmpty, "a few pixels, down to the last one: not \(short)")
    writer = GIFWriter(width: 300, height: 200)
    writer.add([UInt32](repeating: color(9, 9, 9), count: 60_000), seconds: 1)
    expect(ReadGIF(writer.file())?.frames == [[UInt32](repeating: color(9, 9, 9), count: 60_000)], "one colour")
    expect(writer.file().count < 1000, "in next to nothing: \(writer.file().count) bytes")
    for colors in [2, 3, 16, 17, 129, 255] {
        var random: UInt64 = 42
        let noise = (0..<60_000).map { _ -> UInt32 in
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = Int(random >> 33) % colors
            return color(value, 255 - value, value * 7 % 256)
        }
        writer = GIFWriter(width: 300, height: 200)
        writer.add(noise, seconds: 1)
        expect(ReadGIF(writer.file())?.frames == [noise], "noise in \(colors) colours comes out as it went in")
    }
}

private func testGIFColors() {
    section("The page: colours in GIFs")
    // A soft change of colours across the picture and down it, thousands of them.
    let width = 200, height = 120
    let soft: [UInt32] = (0..<width * height).map { index in
        let x = index % width, y = index / width
        return color(60 + x / 2, 70 + y / 2 + x / 8, 200 - y / 2)
    }
    expect(Set(soft).count > 2000, "more colours than a GIF can have: \(Set(soft).count)")

    var writer = GIFWriter(width: width, height: height)
    writer.add(soft, seconds: 0.05)
    expectEqual(writer.frameCount, 1, "a moment gets one frame")
    guard let once = ReadGIF(writer.file())?.frames.last else { return expect(false, "macOS can read it") }
    let short = distance(once, soft)
    expect(short.most <= 12 && short.mean < 2, "every colour is close to what it should be: \(short)")

    // A plain area comes out plain and exactly right, however many colours almost like it there are around it, such as the
    // white of a window beside its shadow.
    func isPlain(_ index: Int) -> Bool { index % width < 30 && index / width < 10 }
    let window: [UInt32] = (0..<width * height).map { index in
        let x = index % width, y = index / width
        return isPlain(index) ? color(120, 130, 140) : x < 60 && y < 40 ? color(117 + x * 7 % 8, 127 + y * 5 % 8, 137 + (x + y) % 8) : soft[index]
    }
    writer = GIFWriter(width: width, height: height)
    writer.add(window, seconds: 0.05)
    let around = ReadGIF(writer.file())?.frames.last ?? []
    expectEqual(Set(around.indices.filter(isPlain).map { around[$0] }), [color(120, 130, 140)], "a plain area")

    // A picture that stays is gone over again.
    writer = GIFWriter(width: width, height: height)
    writer.add(soft, seconds: 3)
    let read = ReadGIF(writer.file())
    let long = distance(read?.frames.last ?? [], soft)
    expect(writer.frameCount > 1 && long.mean < short.mean * 0.75, "a picture that stays comes out better: \(long) instead of \(short)")
    expectEqual(((read?.delays.reduce(0, +) ?? 0) * 100).rounded(), 300, "in the same time")
    // Nothing is left over from that when the next one comes.
    writer.add([UInt32](repeating: color(20, 30, 40), count: width * height), seconds: 0.05)
    expect(ReadGIF(writer.file())?.frames.last == [UInt32](repeating: color(20, 30, 40), count: width * height), "and leaves nothing behind")

    // And while something small goes on moving, a few rows at a time.
    func moving(_ step: Int) -> [UInt32] {
        soft.enumerated().map { index, pixel in index / width < 4 && (step * 5..<step * 5 + 4).contains(index % width) ? color(255, 255, 255) : pixel }
    }
    var busy = GIFWriter(width: width, height: height)
    for step in 0..<10 { busy.add(moving(step), seconds: 0.05) }
    let last = distance(ReadGIF(busy.file())?.frames.last ?? [], moving(9))
    expectEqual(busy.frameCount, 10, "a frame for each picture")
    expect(last.mean < short.mean * 0.75, "what came out rough gets better while something else moves: \(last) after \(short)")

    var again = GIFWriter(width: width, height: height)
    again.add(soft, seconds: 3)
    again.add([UInt32](repeating: color(20, 30, 40), count: width * height), seconds: 0.05)
    expect(again.file() == writer.file(), "the same pictures make the same file")
}

// MARK: - The README and the guide

/// A page in GitHub's Markdown, as far as its links go.
private struct MarkdownPage {
    let path: String
    let text: String
    /// Everything a link in it can lead to, after the #.
    let anchors: Set<String>
    /// Where its links and pictures lead.
    let targets: [String]

    init?(_ path: String) {
        guard let whole = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        self.path = path
        // Not what is in blocks of code: nothing is a link there.
        var isCode = false
        text = whole.components(separatedBy: "\n").filter { line in
            if line.hasPrefix("```") { isCode.toggle(); return false }
            return !isCode
        }.joined(separator: "\n")

        var anchors = Set<String>()
        for heading in Self.matches(#"(?m)^#{1,6}\s+(.+?)\s*$"#, in: text) + Self.matches(#"(?s)<h[1-6][^>]*>(.*?)</h[1-6]>"#, in: text) {
            // A heading that comes twice is counted.
            let name = Self.anchor(heading)
            var candidate = name, count = 0
            while anchors.contains(candidate) { count += 1; candidate = "\(name)-\(count)" }
            anchors.insert(candidate)
        }
        anchors.formUnion(Self.matches(#"<a\s+(?:name|id)="([^"]+)""#, in: text))
        self.anchors = anchors
        targets = Self.matches(#"\]\(([^)\s]+)\)"#, in: text) + Self.matches(#"(?:href|src|srcset)="([^"]+)""#, in: text)
    }

    /// What GitHub makes of a heading: small letters and hyphens for spaces, without the other marks.
    static func anchor(_ heading: String) -> String {
        String(heading.lowercased().compactMap { character -> Character? in
            if character == " " || character == "-" { return "-" }
            return character.isLetter || character.isNumber || character == "_" ? character : nil
        })
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: match.numberOfRanges - 1), in: text).map { String(text[$0]) }
        }
    }
}

private func testPage() {
    section("The page: links and pictures")
    expectEqual(MarkdownPage.anchor("Keep your permissions when you update"), "keep-your-permissions-when-you-update")
    expectEqual(MarkdownPage.anchor("What’s never kept, or C++"), "whats-never-kept-or-c")

    // Read from where the tests are run: the top of the repository.
    let files = FileManager.default
    guard let readme = MarkdownPage("README.md"), let guide = MarkdownPage("docs/guide.md") else {
        // Somewhere else, there is nothing to look at.
        expect(!files.fileExists(atPath: "Resources/Info.plist"), "the README and the guide are where they belong")
        return
    }
    let pages = [readme.path: readme, guide.path: guide]
    for page in [readme, guide] {
        expect(page.targets.count > 5, "\(page.path) has links")
        for target in Set(page.targets).sorted() {
            if target.contains("://") {
                expect(target.hasPrefix("https://"), "\(page.path): \(target) is a safe link")
                continue
            }
            let parts = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let folder = (page.path as NSString).deletingLastPathComponent
            let path = parts[0].isEmpty ? page.path : ((folder as NSString).appendingPathComponent(parts[0]) as NSString).standardizingPath
            expect(files.fileExists(atPath: path), "\(page.path): \(target) leads to a file")
            if parts.count > 1 {
                expect(pages[path]?.anchors.contains(parts[1]) == true, "\(page.path): \(target) leads to a heading")
            }
        }
    }

    // Where the README had its headings before most of it moved to the guide: links to them still lead somewhere.
    for old in ["what-it-does", "talking-to-wingsuit", "showing-claude-what-you-mean", "while-claude-works", "claude-and-its-models", "memory",
                "off-limits-apps", "history-and-saved-requests", "get-started", "what-you-need", "build", "install", "set-up",
                "keep-your-permissions-when-you-update", "updates", "settings", "privacy", "tests", "how-it-works", "license"] {
        expect(readme.anchors.contains(old), "README.md#\(old) still leads somewhere")
        expect(guide.anchors.contains(old), "and so does docs/guide.md#\(old)")
    }

    // Pictures: each says what it shows, for those who can't see it, and none is there for nothing.
    let pictures = MarkdownPage.matches(#"(?s)(<img\b[^>]*>)"#, in: readme.text)
    expect(!pictures.isEmpty, "the README has pictures")
    for picture in pictures {
        expect(MarkdownPage.matches(#"alt="([^"]{12,})""#, in: picture).count == 1, "a picture without words: \(picture.prefix(80))")
    }
    let folder = "docs/images"
    let used = Set(readme.targets.filter { $0.hasPrefix(folder + "/") })
    for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
        expect(used.contains("\(folder)/\(name)"), "\(folder)/\(name) is used in the README")
        let bytes = (try? files.attributesOfItem(atPath: "\(folder)/\(name)"))?[.size] as? Int ?? .max
        let most = name.hasSuffix(".gif") ? 4000 : 500
        expect(bytes <= most * 1024, "\(name) loads quickly: \(bytes / 1024) KB, of \(most) at most")
    }

    // The demo: long enough to follow, short enough to watch, and starting over. GitHub gives a GIF a pause button, and keeps it
    // still for those who have Reduce Motion on, but not in a <picture>.
    if let demo = files.contents(atPath: "\(folder)/demo.gif").flatMap({ CGImageSourceCreateWithData($0 as CFData, nil) }) {
        let whole = (CGImageSourceCopyProperties(demo, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        expectEqual(whole?[kCGImagePropertyGIFLoopCount] as? Int, 0, "the demo goes round for ever")
        let seconds = (0..<CGImageSourceGetCount(demo)).reduce(0.0) { sum, index in
            let gif = (CGImageSourceCopyPropertiesAtIndex(demo, index, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return sum + (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
        }
        expect((8...12).contains(seconds), "the demo takes \(seconds) seconds")
    } else {
        expect(false, "the demo is there")
    }
    expect(!MarkdownPage.matches(#"(?s)<picture>(.*?)</picture>"#, in: readme.text).contains { $0.contains(".gif") }, "the demo can be paused on GitHub")

    // The icon stands on the page itself, which is white or nearly black: its shadow has to end by itself, not at the edge.
    if let icon = files.contents(atPath: "\(folder)/icon.png").flatMap({ CGImageSourceCreateWithData($0 as CFData, nil) })
        .flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) {
        let width = icon.width, height = icon.height
        var pixels = [UInt32](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(icon, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let rim = pixels.indices.filter { $0 < width || $0 >= width * (height - 1) || $0 % width == 0 || $0 % width == width - 1 }
        let most = rim.map { pixels[$0] >> 24 }.max() ?? 255
        expect(most <= 2, "nothing of the icon is cut off: up to \(most) of 255 at its edges")
        expect(pixels.contains { $0 >> 24 == 255 }, "and it is there")
    } else {
        expect(false, "the icon is there")
    }
}

/// How the page falls into place on GitHub, as measured there in windows of different widths.
private func testPageLayout() {
    section("The page: how it fits")
    guard let readme = MarkdownPage("README.md") else { return }
    // What GitHub gives a README in a window of 1200 points with a scroll bar beside it: 743 points. From 1280 on it is 838,
    // and 324 on a phone.
    let room = 743.0

    // The sentence at the top is on one line there. A little wider, and a single word would stand alone on the second.
    let sentence = MarkdownPage.matches(#"(?s)<p align="center">\s*<b>([^<]*)</b>"#, in: readme.text).first ?? ""
    expect(sentence.hasPrefix("Ask your Mac"), "the sentence at the top: \(sentence)")
    let plain = CTFontCreateUIFontForLanguage(.system, 16, nil) ?? CTFontCreateWithName("Helvetica" as CFString, 16, nil)
    // <b> is semibold on GitHub.
    let semibold = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(plain), [kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.3]] as CFDictionary)
    let words = NSAttributedString(string: sentence, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithFontDescriptor(semibold, 16, nil)])
    let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(words), nil, nil, nil)
    expect((500...room).contains(width), "is on one line: \(Int(width)) points, of \(Int(room))")

    // What it does: each thing in a small table of its own, on the left and on the right in turn. Two stand beside each other
    // where there is room, and one below the other on a phone, as wide as it is. In one table for all, they would be side by
    // side there too, each too small to make anything out.
    let tables = MarkdownPage.matches(#"(?s)(<table\b.*?</table>)"#, in: readme.text).filter { $0.contains("<img") }
    expect(tables.count.isMultiple(of: 2) && (2...14).contains(tables.count), "\(tables.count) things it does: two in a row, and fourteen at most")
    for (index, table) in tables.enumerated() {
        expectEqual(MarkdownPage.matches(#"(<td\b)"#, in: table).count, 1, "one picture in a table: \(table.prefix(120))")
        expectEqual(MarkdownPage.matches(#"^<table align="(\w+)">"#, in: table), [index % 2 == 0 ? "left" : "right"])
        let widths = MarkdownPage.matches(#"<td width="(\d+)""#, in: table).compactMap(Double.init)
        // And a point for its border.
        expect(widths.count == 1 && widths[0] + 1 <= room / 2, "two fit beside each other: \(widths)")

        // The words under the picture, in three lines: the height each of them has is made for that, so that they stand in rows.
        let title = MarkdownPage.matches("<b>(.*?)</b>", in: table).first ?? "", rest = MarkdownPage.matches(#"</b>\s*(.*?)\s*</td>"#, in: table).first ?? ""
        expect(!title.isEmpty && !rest.isEmpty && MarkdownPage.matches(#"height="(306)""#, in: table).count == 1, "it says what it is: \(table.prefix(120))")
        let words = NSMutableAttributedString(string: title + " ", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithFontDescriptor(semibold, 16, nil)])
        words.append(NSAttributedString(string: rest, attributes: [.init(kCTFontAttributeName as String): plain]))
        let column = CGPath(rect: CGRect(x: 0, y: 0, width: (widths.first ?? 0) - 27, height: 1000), transform: nil)
        let lines = CTFrameGetLines(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(), column, nil)) as? [CTLine] ?? []
        expect((1...3).contains(lines.count), "in three lines at most, not \(lines.count): \(title) \(rest)")
    }
}

/// What the page says about Wingsuit, compared with what Wingsuit does. That it names the right keys is checked by the self-test,
/// which knows them.
private func testPageFacts() {
    section("The page: what it says")
    guard let readme = MarkdownPage("README.md"), let guide = MarkdownPage("docs/guide.md") else { return }
    func paragraph(_ start: String) -> String {
        readme.text.components(separatedBy: "\n").first { $0.replacingOccurrences(of: #"<a name="[^"]*"></a>"#, with: "", options: .regularExpression).hasPrefix(start) } ?? ""
    }
    /// The words under the picture of something it does, by its title.
    func card(_ title: String) -> String {
        let found = readme.text.components(separatedBy: "\n").first { $0.contains("<b>\(title)</b>") }
        expect(found != nil, "it does this: \(title)")
        return found?.components(separatedBy: "</b>").last ?? ""
    }

    // Get started. Wingsuit has to be in Applications before it is opened for the first time: a browser may have unpacked it
    // already, and opened straight from Downloads, macOS runs it from a temporary place, where it can't update itself.
    let download = paragraph("1. "), open = paragraph("2. ")
    expect(download.contains("starts with “Wingsuit”") && UpdateRules.assetName(for: AppVersion("1.2.0")!).hasPrefix("Wingsuit"), "which file to download")
    expect(download.contains("move Wingsuit to your Applications folder, before you open it"), "first it is moved: \(download)")
    expect(UpdateRules.replaceability(folder: "/private/var/folders/x", isApp: true, isTranslocated: true, isReadOnlyVolume: false, swaps: true, writable: true) != .fine,
           "as it can’t update itself otherwise")
    expect(open.contains("**Open Wingsuit.**") && open.contains("**Open Anyway**") && open.contains("don’t move Wingsuit to the Trash"),
           "then opened, past what macOS says: \(open)")
    // Whoever talks to Wingsuit before macOS lets it listen, or with Dictation off, isn't heard: the steps say so before that.
    expect(paragraph("3. ").contains("listen if you like") && paragraph("4. ").contains("Dictation"), "and what talking needs")
    // Someone who downloaded Wingsuit follows the link from there to how updating works. That is told for those who build it
    // themselves, so it has to say first that the rest have nothing to do.
    let downloaded = guide.text.range(of: "**If you downloaded Wingsuit,**"), own = guide.text.range(of: "**Only your own builds are installed.**")
    expect(downloaded != nil && own != nil && downloaded!.lowerBound < own!.lowerBound, "the guide says that updates install by themselves, before it speaks of keys")

    // Good to know. Whatever Claude can do to the Mac is in it: a new tool needs words here too, or a reason why not.
    let limits = paragraph("**What it can’t do.**")
    let ways: [ToolName: String] = [
        .screenshot: "looks at your screen", .click: "clicks", .drag: "clicks", .scroll: "clicks", .moveMouse: "clicks", .typeText: "types",
        .pressKey: "types", .chooseMenu: "picks from menus", .openApp: "opens apps", .openURL: "web pages",
        .useApp: "also in the background while you go on in another app", .bringToFront: "clicks",
        .listFiles: "folders you choose", .readFile: "folders you choose", .changeFiles: "folders you choose", .newFile: "folders you choose", .undoFiles: "folders you choose",
    ]
    let harmless: Set<ToolName> = [.wait, .doActions, .highlight, .clearHighlights, .requestApproval, .remember, .forget, .watchFor, .setTimer, .stopWaiting, .learnTask,
                                  .startHelper, .waitForHelpers]
    for tool in ToolName.allCases {
        if let words = ways[tool] {
            expect(limits.contains(words), "Claude has a tool for it, \(tool.rawValue), so the README says so: \(words)")
        } else {
            expect(harmless.contains(tool), "Claude has a new tool, \(tool.rawValue): is “What it can’t do” still true, and “What goes to Claude”?")
        }
    }
    let managers = OffLimits.passwordManagers.map(\.name)
    expect(limits.contains("password managers are off limits from the start") && managers.contains("1Password") && managers.contains("Passwords"),
           "and so are \(managers)")
    expect(limits.contains("none at first") && limits.contains("deletes nothing for good") && ToolCatalog.offered(withFolders: false).allSatisfy { ToolName(rawValue: $0.name)?.worksWithFiles == false },
           "without a folder, Claude has no tools for files")

    // What leaves the Mac: also the pictures taken while something is watched for, and what is looked up on the web.
    let goes = paragraph("**What goes to Claude.**")
    for words in ["Your requests", "what you attach", "what Claude remembers about you", "pictures of your screen: while Claude helps you",
                  "while Wingsuit watches for something you asked about", "what’s in a window Claude uses in the background",
                  "the files it reads in folders you choose and the names of the others there",
                  "the steps of a task you teach it, with small pictures, once you click \(TeachWording.done)",
                  "So do the words Claude searches the web for", "Apple may do that on its servers"] {
        expect(goes.contains(words), "it says: \(words)")
    }
    var launch = ClaudeLaunchOptions(model: "sonnet", effort: .medium, mcpConfigPath: "", systemPrompt: "")
    let without = ClaudeLaunch.arguments(launch).contains { $0.contains(WebLookup.toolName) }
    launch.webLookups = true
    expect(goes.contains("unless you turn web searches off") && ClaudeLaunch.arguments(launch).contains { $0.contains(WebLookup.toolName) } && !without,
           "and that searching the web can be turned off")
    expect(paragraph("**Just answer.**").contains("or the web"), "Claude looks there too when it only answers")

    // How long the microphone stays on: until a quiet, for less long after something simple, and again after an answer.
    let listens = paragraph("**When it listens.**"), seconds = Int(ListeningTimings.pressOnce.forFollowUp.firstWords)
    expect(listens.contains("until you’ve been quiet for a few seconds") && [ListeningTimings.pressOnce, .microphoneButton].allSatisfy { (2...3).contains($0.quiet) },
           "how long a quiet ends it")
    expect(listens.contains("it listens for \(seconds) more seconds") && guide.text.contains("it listens for \(seconds) more seconds"),
           "for how long Wingsuit listens on, here and in the guide: \(listens)")
    // Not noise: a fan is still in what recognition hears.
    expect(!listens.contains("noise") && listens.contains("whoever is closest and loudest") && guide.text.contains("**It follows the closest voice.**") && guide.text.contains("Turn off **Focus on the closest voice** in Settings"),
           "whom it listens to, and how to change that")
    let simple = MarkdownPage.matches("Something simple, such as “([^”]+)”", in: listens).first ?? ""
    let quiet = InstantParser.parse(simple, knowing: InstantTestMac.context()).map { InstantQuiet.seconds(for: $0, words: simple.split(separator: " ").count) }
    // Recognizing the words takes a moment as well.
    expect(listens.contains("it’s done about half a second after you say it") && (0.3...1).contains(quiet ?? 0),
           "“\(simple)” doesn’t wait that long: \(quiet ?? 0) seconds")
    expect(guide.text.contains("such as “\(simple)”, doesn’t wait that long: it’s done about half a second after you say it"), "as the guide has it")

    // What Claude asks before, in the words Settings has for it, and how it can be answered.
    let asks = paragraph("**What it asks before doing.**"), before = AskLevel.important.detail
    expect(asks.contains("Claude asks " + before.prefix(1).lowercased() + before.dropFirst()), "when Claude asks: \(asks)")
    let question = "Send this reply to Sam: “I’d love to! What can I bring?”"
    expect(card("It asks first.").contains("Just say yes or no") && SaidWhileWorking.of("Yes", question: question) == .allow
               && SaidWhileWorking.of("No", question: question) == .dontAllow, "a spoken yes or no will do")
    // Not always with Esc: while Claude works in the background, that key belongs to the app the user is in. The guide has all the ways.
    expect(card("It asks first.").contains("You can stop it any time") && guide.text.contains("**You can stop it any time.**"), "Claude can be stopped at any time")
    expect(!card("It asks first.").contains("Esc") || !guide.text.contains("Esc belongs to the app you’re in"), "but not at any time with Esc")
    // And what is done without Claude, which nobody is asked about.
    expect(asks.contains("What Wingsuit does by itself, without Claude, is never one of these"), "none of these happens without a question")
    for text in ["Send it", "Reply to Sam", "Delete this file", "Empty the Trash", "Buy it", "Pay the bill", "Install Zoom", "Turn off the firewall", "Restart"] {
        expect(InstantParser.parse(text, knowing: InstantTestMac.context()) == nil, "“\(text)” is for Claude")
    }

    // What it does.
    expect(card("Make it yours.").contains("one of \(["no", "one", "two", "three", "four", "five"][ChatSize.allCases.count]) chat sizes"), "how many sizes the chat has")
    expect(card("Simple things, instantly.").contains("in English or French") && InstantLanguage.allCases == [.english, .french], "what Wingsuit understands itself")
    // In the background, only what is asked for that way, unless Settings says so. What can't be done there, Claude asks about.
    let beside = card("It works beside you."), aside = quotes(in: beside).first ?? ""
    expect(!aside.isEmpty && BackgroundWish.of("Add milk to my shopping list, \(aside)", always: false) == .asked
               && BackgroundWish.of("Add milk to my shopping list", always: false) == .none, "“\(aside)” leaves the user their screen")
    expect(beside.contains("If it needs your screen, it asks") && guide.text.contains("when it can’t go on without your screen, it asks you first"),
           "and what comes of it, as the guide has it: \(beside)")
    // In folders: whatever can be done to files is there, and none of it is for good.
    let tidies = card("It tidies your files.")
    expect(tidies.contains("sorts, finds and reads them in folders you choose") && tidies.contains("Nothing is deleted for good, and Undo puts things back"),
           "what Claude does in folders: \(tidies)")
    expect(FileChangeInput.Action.allCases == [.move, .rename, .copy, .trash, .newFolder] && ToolName.allCases.contains(.undoFiles),
           "Claude can do something else to files now: is nothing deleted for good, and can all of it be undone?")
    // Taught: how it begins, and how the request is run that comes of it.
    let teaches = card("Teach it once."), watch = quotes(in: teaches).first ?? ""
    expect(TeachPhrase.isMeant(by: watch), "“\(watch)” has Wingsuit watch")
    expect(teaches.contains("Claude writes it down, and does it again with a click, like any request you save")
               && [TeachWording.help, TeachWording.savedDetail].allSatisfy { $0.contains("with a click") }, "and a click runs what was taught: \(teaches)")
    let correction = quotes(in: card("Talk to it while it works.")).first ?? ""
    expect(!correction.isEmpty && SaidWhileWorking.of(correction, question: nil) == .addition(correction),
           "“\(correction)” goes to Claude while it works, and doesn’t stop it")
    let tools = ToolCatalog.tools.filter { [ToolName.watchFor.rawValue, ToolName.setTimer.rawValue].contains($0.name) }
    expect(card("“Tell me when…”").contains("Claude can go on from there") && tools.count == 2
               && tools.allSatisfy { $0.inputSchema["properties"]?["then"] != nil }, "what comes after something waited for")
    expect(card("In full screen, too.").contains("in games: best in those that wait for your move") && guide.text.contains("better at games that wait for your move"),
           "about games, no more than the guide says")
    expect(paragraph("You need").contains("Settings shows how much of your plan is used") && guide.text.contains("**\(PlanUsageWording.sectionTitle)**"),
           "where to see how much of the plan is used")
}

/// Everything in quotes in a text, but for what is quoted within it.
private func quotes(in text: String) -> [String] {
    MarkdownPage.matches("“([^“”]+)”", in: text)
}

/// The examples on the page are done the way it says: the simple ones by Wingsuit itself, at once, and the others by Claude.
private func testPageExamples() {
    section("The page: what you can say")
    guard let readme = MarkdownPage("README.md") else { return }
    let part = readme.text.components(separatedBy: "\n## ").first { $0.hasPrefix("What you can say") } ?? ""
    let examples = quotes(in: part.components(separatedBy: "\n").filter { $0.hasPrefix(">") }.joined(separator: "\n"))
    // What becomes of each, in a few words. Whoever changes the examples says here what they come to.
    let expected = [
        ("Find a banana bread recipe and open the best one.", "Claude"),
        ("Open Safari.", "open Safari"),
        ("Volume 40%.", "sound to 40"),
        ("Set a timer for 10 minutes.", "timer 600"),
        ("Tell me when the download finishes.", "Claude"),
        ("Tidy my Downloads folder.", "Claude"),
        ("In the background, add milk to my shopping list.", "Claude"),
        ("Show me how to turn on Dark Mode.", "Claude"),
        ("How do I share my screen in this call?", "Claude"),
        ("What does this error mean?", "Claude"),
        ("Will it rain in Paris tomorrow?", "Claude"),
    ]
    expectEqual(examples, expected.map(\.0), "the examples on the page")
    for (example, comesTo) in expected { expectEqual(TeachPhrase.isMeant(by: example) ? "teaching" : InstantTestMac.brief(example), comesTo, "“\(example)”") }
    expect(examples.filter { BackgroundWish.isAsked($0) } == ["In the background, add milk to my shopping list."], "one of them leaves the user their screen")
    expect(part.contains("Simple things happen the moment you ask"), "and it says that some are done at once")

    // The ones under the picture as well.
    let card = MarkdownPage.matches(#"(?s)<b>Simple things, instantly.</b>(.*?)</td>"#, in: readme.text).first ?? ""
    let simple = quotes(in: card)
    expect(simple.count >= 2 && simple.allSatisfy { InstantTestMac.brief($0) != "Claude" }, "simple things: \(simple.map { InstantTestMac.brief($0) })")
}
