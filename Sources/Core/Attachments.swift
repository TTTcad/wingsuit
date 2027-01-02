import Foundation
import UniformTypeIdentifiers

// Attachments: things the user hands Claude along with a request. Pictures, a part of
// the screen, files, and text selected in another app. Nothing here touches the screen,
// the clipboard or the disk; the app reads files and pictures and fills these in.

/// A picture, ready to send: JPEG or PNG, small enough that Claude does not resize it.
struct EncodedPicture: Equatable, Sendable {
    let data: Data
    /// "image/jpeg" or "image/png".
    let mediaType: String
    let width: Int
    let height: Int
}

/// The app the selected text came from.
struct SelectionSource: Equatable, Sendable {
    var appName: String?
    var processID: Int32?
    var bundleID: String?
}

/// A part of the screen the user marked, and where it is in Claude's screenshots.
struct ScreenArea: Equatable, Sendable {
    /// In the global coordinates of mouse events: points from the top-left of the main display, y down.
    var rect: CGRect
    var displayID: UInt32
    /// Counted from 1, the way the screenshot tool counts displays.
    var displayNumber: Int
    var displayCount: Int
    /// The size of Claude's screenshots of that display.
    var screenshotWidth: Int
    var screenshotHeight: Int
    /// The area in those screenshots, in whole pixels.
    var box: CGRect

    init(rect: CGRect, displayID: UInt32, displayNumber: Int, displayCount: Int, mapping: ScreenMapping) {
        self.rect = rect.standardized
        self.displayID = displayID
        self.displayNumber = displayNumber
        self.displayCount = displayCount
        screenshotWidth = mapping.imageWidth
        screenshotHeight = mapping.imageHeight
        box = AreaGeometry.pixelRect(for: rect, in: mapping)
    }

    /// Its size in points, e.g. "640 × 320".
    var sizeText: String { AreaGeometry.sizeText(rect.size) }
}

/// Something the user attached to their next request.
struct Attachment: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        /// A picture: an image file, or one pasted or dropped.
        case picture
        /// A part of the screen the user marked.
        case area
        /// A file read as text.
        case textFile
        /// The text of a PDF.
        case pdf
        /// A file Wingsuit can't show Claude: only its name and where it is.
        case otherFile
        /// Text the user selected in an app.
        case selection
    }

    let id: UUID
    let kind: Kind
    /// The file's name, e.g. "notes.md". Empty for a pasted picture, a part of the screen or a selection.
    var name: String
    var picture: EncodedPicture?
    var text: String?
    /// Where the file is.
    var path: String?
    /// The file's size in bytes, when known.
    var byteCount: Int?
    /// False when only the start of the text is included.
    var isComplete = true
    /// A PDF's number of pages, and how many of them were read.
    var pageCount: Int?
    var pagesRead: Int?
    /// For a file Claude only gets the name of: it is a folder.
    var isFolder = false
    /// Something else Claude should know about it, e.g. "It is the first frame of a moving picture."
    var remark: String?
    var area: ScreenArea?
    var source: SelectionSource?

    init(kind: Kind, name: String = "", id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        self.name = name
    }

    /// Whether it goes to Claude as a picture.
    var isPicture: Bool { picture != nil }

    /// The same thing attached twice is attached once.
    func isSame(as other: Attachment) -> Bool {
        guard kind == other.kind else { return false }
        switch kind {
        case .textFile, .pdf, .otherFile:
            return path != nil && path == other.path
        case .selection:
            return text == other.text
        case .picture:
            return path == nil && other.path == nil ? picture == other.picture : path == other.path
        case .area:
            return false
        }
    }
}

/// What the chat shows for an attachment: a symbol and a few words.
struct AttachmentLabel: Equatable, Sendable {
    let symbol: String
    let title: String
}

extension Attachment {
    var label: AttachmentLabel {
        switch kind {
        case .picture:
            return AttachmentLabel(symbol: "photo", title: name.isEmpty ? "Picture" : name)
        case .area:
            return AttachmentLabel(symbol: "viewfinder", title: area.map { "Screen area \($0.sizeText)" } ?? "Screen area")
        case .textFile:
            return AttachmentLabel(symbol: "doc.text", title: name)
        case .pdf:
            return AttachmentLabel(symbol: "doc.richtext", title: name)
        case .otherFile:
            return AttachmentLabel(symbol: isFolder ? "folder" : "doc", title: name)
        case .selection:
            return AttachmentLabel(symbol: "text.quote", title: "“\(Self.snippet(of: text ?? ""))”")
        }
    }

    /// The first few words of a text, for a chip: "The quick brown fox…".
    static func snippet(of text: String, maxCharacters: Int = 26) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        var result = ""
        for word in words {
            let candidate = result.isEmpty ? String(word) : result + " " + word
            if candidate.count > maxCharacters {
                if result.isEmpty { return String(word.prefix(maxCharacters)) + "…" }
                return result + "…"
            }
            result = candidate
        }
        return result
    }
}

/// How much can be attached.
enum AttachmentLimits {
    /// Attachments at a time.
    static let maximumCount = 5
    /// A text file's text, in bytes of UTF-8. Of a longer one, the start is sent.
    static let textFileBytes = 200_000
    /// A PDF's text.
    static let pdfTextBytes = 100_000
    /// A PDF's pages: past these, the rest is not read.
    static let pdfPages = 500
    /// Selected text.
    static let selectionBytes = 100_000
    /// All the text of one request's attachments together, so they fit into what Claude can read at once.
    static let totalTextBytes = 300_000
    /// A picture file larger than this goes as a file. A pasted or dropped picture larger than
    /// this is not attached.
    static let pictureFileBytes = 150_000_000
    /// Whether a pasted or dropped picture of this size is attached.
    static func attachesPicture(bytes: Int) -> Bool {
        bytes <= pictureFileBytes
    }

    /// A document such as Word or RTF larger than this, all its files together for a package
    /// such as RTFD, goes as a file: reading its text would mean opening all of it, pictures and
    /// all, to keep a fraction of what text files may send.
    static let richTextFileBytes = 20_000_000

    /// Whether a document of this size is read for its text. Of a size not known, it is.
    static func readsRichText(bytes: Int?) -> Bool {
        (bytes ?? 0) <= richTextFileBytes
    }

    /// What Claude, and the chip's help, say about a document too large to read.
    static let tooLargeToReadRemark = "It is too large for Wingsuit to read."
}

/// How large an attached picture may be once it is saved to send.
enum PictureBudget {
    /// Larger than this, a picture is saved again with less detail, and smaller if need be. Each
    /// one stays well within what Claude takes, and a conversation can hold several.
    static let largestPicture = 1_000_000
    /// JPEG qualities to try, best first, below the one a picture starts with.
    static let qualities: [Double] = [0.72, 0.6, 0.48]
    /// How much smaller a picture is made each time, once every quality is too large.
    static let shrink = 0.75
    /// How many times it is made smaller at most.
    static let shrinkSteps = 4

    /// The qualities to try for a picture that starts at `quality`.
    static func qualities(startingAt quality: Double) -> [Double] {
        [quality] + qualities.filter { $0 < quality }
    }

    /// How many screenshots a picture counts as, towards what a conversation can hold.
    static func screenshotsWorth(bytes: Int, screenshotBytes: Int) -> Int {
        guard screenshotBytes > 0 else { return 1 }
        return max(1, (max(bytes, 0) + screenshotBytes - 1) / screenshotBytes)
    }
}

// MARK: - Kinds of files

/// How a file is sent to Claude.
enum AttachmentFileKind: Equatable {
    case picture
    case pdf
    /// A document such as RTF or Word, sent as its text.
    case richText
    case plainText
    /// Only its name and where it is.
    case other
}

enum AttachmentFiles {
    /// Extensions of documents whose text macOS can read out of them.
    static let richTextExtensions: Set<String> = ["rtf", "rtfd", "doc", "docx", "odt", "wordml"]

    /// Extensions that are text even where macOS does not know them as such.
    static let textExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "mdown", "csv", "tsv", "json", "jsonl", "ndjson", "xml", "yaml", "yml",
        "toml", "ini", "cfg", "conf", "log", "html", "htm", "css", "scss", "less", "js", "mjs", "cjs", "jsx", "ts",
        "tsx", "swift", "py", "rb", "go", "rs", "java", "kt", "kts", "c", "h", "cc", "cpp", "hpp", "m", "mm", "cs",
        "php", "sh", "bash", "zsh", "fish", "sql", "r", "lua", "pl", "dart", "scala", "vue", "svelte", "svg", "tex",
        "bib", "srt", "vtt", "env", "gitignore", "properties", "gradle", "plist", "strings", "rst", "adoc", "org",
    ]

    /// Decides from the file's extension, the type macOS gives it if known, and its first bytes if read.
    static func kind(extension rawExtension: String, typeIdentifier: String? = nil, firstBytes: Data? = nil) -> AttachmentFileKind {
        if let known = kindByName(extension: rawExtension, typeIdentifier: typeIdentifier) { return known }
        if isTextByName(extension: rawExtension, typeIdentifier: typeIdentifier) {
            // A binary property list has a text extension, but is no text.
            if let firstBytes, !TextDecoding.looksLikeText(firstBytes) { return .other }
            return .plainText
        }
        // Unknown: text if it reads as text, e.g. a Makefile or a README without an extension.
        if let firstBytes, !firstBytes.isEmpty, TextDecoding.looksLikeText(firstBytes) { return .plainText }
        return .other
    }

    /// What a file is, from its extension and type alone. Nil when only its first bytes can tell:
    /// a text, which may turn out to be binary, or a file of no known kind. A file whose kind its
    /// name settles is never opened just to look at it.
    static func kindByName(extension rawExtension: String, typeIdentifier: String? = nil) -> AttachmentFileKind? {
        let fileExtension = rawExtension.lowercased()
        let type = fileType(extension: fileExtension, typeIdentifier: typeIdentifier)

        if let type, type.conforms(to: .pdf) { return .pdf }
        // A drawing written in text: Claude reads it better as text than ImageIO could show it.
        if fileExtension == "svg" || type?.conforms(to: .svg) == true { return .plainText }
        if let type, type.conforms(to: .image) { return .picture }
        if richTextExtensions.contains(fileExtension) || type?.conforms(to: .rtf) == true || type?.conforms(to: .rtfd) == true {
            return .richText
        }
        if isTextByName(extension: rawExtension, typeIdentifier: typeIdentifier) { return nil }
        // Formats known to be something else entirely.
        if let type, [.archive, .audiovisualContent, .executable, .application, .diskImage, .font, .database]
            .contains(where: { type.conforms(to: $0) }) {
            return .other
        }
        return nil
    }

    private static func isTextByName(extension rawExtension: String, typeIdentifier: String?) -> Bool {
        let fileExtension = rawExtension.lowercased()
        let type = fileType(extension: fileExtension, typeIdentifier: typeIdentifier)
        return textExtensions.contains(fileExtension) || type?.conforms(to: .text) == true || type?.conforms(to: .sourceCode) == true
    }

    private static func fileType(extension fileExtension: String, typeIdentifier: String?) -> UTType? {
        typeIdentifier.flatMap(UTType.init) ?? UTType(filenameExtension: fileExtension)
    }

    /// Whether copied text is no more than a link, as when a web browser copies a picture: then
    /// it is the picture that is pasted, not the link.
    static func isJustALink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        guard !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "data", "file"].contains(scheme)
    }

    /// A picture's name, from the web address it came from, if it has a sensible one.
    static func pictureName(fromAddress address: String?) -> String {
        guard let address, let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return "" }
        let last = url.lastPathComponent
        guard !last.isEmpty, last != "/", !url.pathExtension.isEmpty else { return "" }
        let name = last.removingPercentEncoding ?? last
        return name.count <= 80 ? name : ""
    }
}

// MARK: - Text

enum TextDecoding {
    /// Reads bytes as text: UTF-8 (with or without a byte order mark), UTF-16 with one, or else
    /// Windows Latin 1, as long as the bytes look like text at all. Nil for binary data.
    /// `isPrefix`: the bytes are the start of a longer file, so the last character may be cut
    /// off; if it is, it is left out.
    static func decode(_ data: Data, isPrefix: Bool = false) -> String? {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return decodeUTF8(Array(bytes.dropFirst(3)), isPrefix: isPrefix)
        }
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            let encoding: String.Encoding = bytes[0] == 0xFF ? .utf16LittleEndian : .utf16BigEndian
            var body = Array(bytes.dropFirst(2))
            if body.count % 2 == 1 { body.removeLast() }
            if let text = String(data: Data(body), encoding: encoding) { return text }
            // Half of a pair that makes one character.
            guard isPrefix, body.count >= 2 else { return nil }
            return String(data: Data(body.dropLast(2)), encoding: encoding)
        }
        guard looksLikeText(data) else { return nil }
        if let text = decodeUTF8(bytes, isPrefix: isPrefix) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func decodeUTF8(_ bytes: [UInt8], isPrefix: Bool) -> String? {
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        guard isPrefix else { return nil }
        let cut = incompleteEnd(bytes)
        guard cut > 0 else { return nil }
        return String(bytes: bytes.dropLast(cut), encoding: .utf8)
    }

    /// How many bytes at the end start a UTF-8 character without finishing it.
    static func incompleteEnd(_ bytes: [UInt8]) -> Int {
        var index = bytes.count - 1
        var following = 0
        while index >= 0, following < 3, bytes[index] & 0xC0 == 0x80 {
            following += 1
            index -= 1
        }
        guard index >= 0 else { return 0 }
        let lead = bytes[index]
        let length = lead & 0xE0 == 0xC0 ? 2 : lead & 0xF0 == 0xE0 ? 3 : lead & 0xF8 == 0xF0 ? 4 : 0
        return following + 1 < length ? following + 1 : 0
    }

    /// Whether the bytes look like text: no zero bytes, and hardly any other control characters.
    static func looksLikeText(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(8192))
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) { return true }
        var controls = 0
        for byte in bytes {
            if byte == 0 { return false }
            if byte < 0x20, byte != 0x09, byte != 0x0A, byte != 0x0D, byte != 0x0C, byte != 0x1B { controls += 1 }
        }
        return controls * 100 <= bytes.count
    }
}

enum TextClipping {
    /// The start of `text`, at most `maxBytes` of UTF-8, ending at a line break or a space if
    /// there is one near the end. `isComplete` is false if anything was left out.
    static func prefix(_ text: String, maxBytes: Int) -> (text: String, isComplete: Bool) {
        guard text.utf8.count > maxBytes else { return (text, true) }
        guard maxBytes > 0 else { return ("", false) }
        var bytes = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            if bytes + size > maxBytes { break }
            bytes += size
            end = text.index(after: index)
        }
        var cut = text[..<end]
        // A whole line, or at least a whole word, if one ends close by.
        if let newline = cut.lastIndex(of: "\n"), cut.utf8.distance(from: newline, to: cut.endIndex) <= 2_000 {
            cut = cut[..<newline]
        } else if let space = cut.lastIndex(of: " "), cut.utf8.distance(from: space, to: cut.endIndex) <= 200 {
            cut = cut[..<space]
        }
        return (String(cut), false)
    }

    /// A number of bytes the way people read it: "812 bytes", "200 KB", "1.2 MB".
    static func size(_ bytes: Int) -> String {
        if bytes < 1_000 { return "\(bytes) bytes" }
        if bytes < 1_000_000 { return "\(Int((Double(bytes) / 1_000).rounded())) KB" }
        if bytes < 1_000_000_000 { return String(format: "%.1f MB", Double(bytes) / 1_000_000) }
        return String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }
}

// MARK: - The part of the screen

enum AreaGeometry {
    /// The pixels of a screenshot that a rectangle on the screen covers, in whole pixels, inside the picture.
    static func pixelRect(for rect: CGRect, in mapping: ScreenMapping) -> CGRect {
        let rect = rect.standardized
        let topLeft = mapping.imagePoint(screenX: Double(rect.minX), screenY: Double(rect.minY))
        let bottomRight = mapping.imagePoint(screenX: Double(rect.maxX), screenY: Double(rect.maxY))
        let width = Double(mapping.imageWidth)
        let height = Double(mapping.imageHeight)
        let left = min(max(topLeft.x.rounded(.down), 0), width)
        let top = min(max(topLeft.y.rounded(.down), 0), height)
        let right = min(max(bottomRight.x.rounded(.up), left), width)
        let bottom = min(max(bottomRight.y.rounded(.up), top), height)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func sizeText(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

/// The box being dragged out on the screen to pick an area.
struct AreaDrag: Equatable {
    /// Smaller than this, in points, it was a click, which cancels.
    static let minimumSide: CGFloat = 6

    let start: CGPoint
    var current: CGPoint
    /// The display's frame: the box stays on it.
    let bounds: CGRect

    init(start: CGPoint, bounds: CGRect) {
        self.bounds = bounds
        self.start = Self.clamped(start, to: bounds)
        current = self.start
    }

    mutating func move(to point: CGPoint) {
        current = Self.clamped(point, to: bounds)
    }

    var rect: CGRect {
        CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
               width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    var isBigEnough: Bool { rect.width >= Self.minimumSide && rect.height >= Self.minimumSide }

    private static func clamped(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }
}

// MARK: - The message to Claude

enum AttachmentMessage {
    /// The content of a request: each attachment, introduced by a line that says what it is, its
    /// picture after that line, and last the request itself. All the attachments' text together
    /// stays within `textBudget` bytes; what does not fit is left out, and Claude is told so.
    static func content(_ attachments: [Attachment], request: String,
                        textBudget: Int = AttachmentLimits.totalTextBytes) -> [JSONValue] {
        var blocks: [JSONValue] = []
        var budget = textBudget
        let numbered = attachments.count > 1
        for (index, attachment) in attachments.enumerated() {
            let number = numbered ? index + 1 : nil
            if let picture = attachment.picture {
                blocks.append(textBlock(introduction(of: attachment, number: number)))
                blocks.append(imageBlock(picture))
            } else if let text = attachment.text {
                if text.isEmpty {
                    blocks.append(textBlock(introduction(of: attachment, number: number, hasNoText: true)))
                    continue
                }
                let (fitted, isWhole) = TextClipping.prefix(text, maxBytes: max(budget, 0))
                budget -= fitted.utf8.count
                var shown = attachment
                shown.isComplete = attachment.isComplete && isWhole
                var block = introduction(of: shown, number: number, isLeftOut: fitted.isEmpty)
                if !fitted.isEmpty { block += "\n\n" + fitted }
                blocks.append(textBlock(block))
            } else {
                blocks.append(textBlock(introduction(of: attachment, number: number)))
            }
        }
        blocks.append(textBlock(request))
        return blocks
    }

    static func textBlock(_ text: String) -> JSONValue {
        ["type": "text", "text": .string(text)]
    }

    static func imageBlock(_ picture: EncodedPicture) -> JSONValue {
        ["type": "image", "source": ["type": "base64", "media_type": .string(picture.mediaType),
                                     "data": .string(picture.data.base64EncodedString())]]
    }

    /// What a tool answered, for a message: a picture is written differently there.
    static func block(_ content: MCPContent) -> JSONValue {
        switch content {
        case .text(let text): return textBlock(text)
        case .image(let base64, let kind): return ["type": "image", "source": ["type": "base64", "media_type": .string(kind), "data": .string(base64)]]
        }
    }

    /// How many screenshots the pictures among the attachments count as, towards what one
    /// conversation can hold: a picture counts once for every `screenshotBytes` it takes.
    static func screenshotsWorth(_ attachments: [Attachment], screenshotBytes: Int) -> Int {
        attachments.compactMap(\.picture).reduce(0) { sum, picture in
            sum + PictureBudget.screenshotsWorth(bytes: picture.data.count, screenshotBytes: screenshotBytes)
        }
    }

    /// The line that says what an attachment is. `isLeftOut`: none of its text fitted in.
    /// `hasNoText`: it has no text at all, such as an empty file.
    static func introduction(of attachment: Attachment, number: Int?, isLeftOut: Bool = false, hasNoText: Bool = false) -> String {
        let what = number.map { "Attachment \($0)" } ?? "Attached"
        let quotedName = "“\(attachment.name)”"
        let isEmpty = isLeftOut || hasNoText
        let leftOut = hasNoText ? " It is empty."
            : isLeftOut ? " Its text is left out: the other attachments already hold as much text as fits into one request." : ""
        switch attachment.kind {
        case .picture:
            var line = "\(what): a picture"
            if !attachment.name.isEmpty { line += ", \(quotedName)" }
            if let picture = attachment.picture { line += " (\(picture.width)×\(picture.height) pixels)" }
            line += "."
            if let remark = attachment.remark { line += " " + remark }
            return line

        case .area:
            guard let area = attachment.area else { return "\(what): a part of the screen the user marked." }
            // Off-limits apps whose windows were left out of it.
            let remark = attachment.remark.map { " " + $0 } ?? ""
            return "\(what): \(areaDescription(area))\(remark)"

        case .textFile:
            let size = attachment.byteCount.map { " (\(TextClipping.size($0)))" } ?? ""
            if isEmpty { return "\(what): the text file \(quotedName)\(size).\(leftOut)" }
            return attachment.isComplete
                ? "\(what): the text file \(quotedName)\(size):"
                : "\(what): the start of the text file \(quotedName)\(size); the rest is left out:"

        case .pdf:
            var pages = ""
            if let count = attachment.pageCount { pages = count == 1 ? ", 1 page" : ", \(count) pages" }
            if isEmpty { return "\(what): the PDF \(quotedName)\(pages).\(leftOut)" }
            var line = attachment.isComplete
                ? "\(what): the text of the PDF \(quotedName)\(pages). Pictures in it are not included:"
                : "\(what): the start of the text of the PDF \(quotedName)\(pages); the rest is left out, and pictures in it are not included:"
            if let read = attachment.pagesRead, let count = attachment.pageCount, read < count, attachment.isComplete {
                line = "\(what): the text of the first \(read) pages of the PDF \(quotedName)\(pages). Pictures in it are not included:"
            }
            return line

        case .otherFile:
            let thing = attachment.isFolder ? "the folder" : "the file"
            let size = attachment.byteCount.map { " (\(TextClipping.size($0)))" } ?? ""
            let place = attachment.path.map { ", at \($0)" } ?? ""
            var line = "\(what): \(thing) \(quotedName)\(size)\(place)."
            if let remark = attachment.remark { line += " " + remark }
            // A file an app handed over only for the drop has no place any more: it was read, then removed.
            let goBy = attachment.path == nil ? "Go by its name" : "Go by its name and place"
            // The remark says why, when it is not the kind of file.
            let inside = attachment.isFolder ? "what is inside" : attachment.remark == nil ? "what is in this kind of file" : "what is in it"
            line += " Wingsuit can't show you \(inside), and you can't open files yourself. \(goBy), or ask the user."
            return line

        case .selection:
            let app = attachment.source?.appName.map { " in “\($0)”" } ?? ""
            if isEmpty { return "\(what): the text the user selected\(app).\(leftOut)" }
            return attachment.isComplete
                ? "\(what): the text the user selected\(app):"
                : "\(what): the start of the text the user selected\(app); the rest is left out:"
        }
    }

    /// Where a part of the screen is, in the coordinates of Claude's screenshots.
    static func areaDescription(_ area: ScreenArea) -> String {
        let box = area.box
        let several = area.displayCount > 1
        let display = several ? ", on display \(area.displayNumber) of \(area.displayCount)" : ""
        let screenshots = several ? "In your screenshots of that display" : "In your screenshots"
        let left = Int(box.minX), top = Int(box.minY), right = Int(box.maxX), bottom = Int(box.maxY)
        let centerX = Int(box.midX.rounded()), centerY = Int(box.midY.rounded())
        return "a part of the screen the user marked\(display). \(screenshots) "
            + "(\(area.screenshotWidth)×\(area.screenshotHeight) pixels) it is the box from (\(left), \(top)) "
            + "to (\(right), \(bottom)), around (\(centerX), \(centerY)). The picture shows just that part, in more detail. "
            + "To click or circle something in it, take a screenshot first and use that screenshot's coordinates."
    }
}

// MARK: - Requests about attachments

enum AttachmentRequests {
    /// Sent when the user sends attachments without writing anything.
    static func standard(for attachments: [Attachment]) -> String {
        if !attachments.isEmpty, attachments.allSatisfy({ $0.kind == .selection }) {
            return QuickAction.explain.request(sourceApp: nil, userLanguage: "en")
        }
        if !attachments.isEmpty, attachments.allSatisfy({ $0.kind == .area }) {
            return "What is this?"
        }
        return "Have a look at what I attached."
    }
}

/// A request on its way to Claude: what Claude is asked, what the chat shows of it, and where
/// the words came from.
struct RequestWords: Equatable, Sendable {
    /// What Claude is asked.
    var text: String
    /// What the chat shows as the user's request.
    var shown: String
    /// Typed or spoken by the user. Words Wingsuit made up for them, such as for a button, are
    /// not put back in the text field when nothing comes of the request.
    var areTheUsers: Bool
    /// For Rewrite: keys may go only to this app, where the text to type over is selected.
    var keysOnlyFor: SelectionSource?
    /// Made up for one of the buttons offered for selected text.
    var quickAction: QuickAction?
    /// A tag for Claude that comes before the words, which the user never sees: why something they asked for
    /// earlier comes only now (`WaitPrompts.goingOnNote`).
    var context: String?
    /// Made again from a saved request or the history: they are no answer to what Claude has just asked.
    var areMadeAgain = false
    /// They were spoken, all or in part: some may be misheard, and Claude is told so.
    var spoken: SpokenWords?

    /// The user's own words.
    init(_ text: String, madeAgain: Bool = false) {
        self.text = text
        shown = text
        areTheUsers = true
        areMadeAgain = madeAgain
    }

    /// Words Wingsuit made up. `shown`: what the chat shows instead, if the request is long.
    static func madeUp(_ text: String, shown: String? = nil, keysOnlyFor: SelectionSource? = nil,
                       quickAction: QuickAction? = nil) -> RequestWords {
        var words = RequestWords(text)
        words.shown = shown ?? text
        words.areTheUsers = false
        words.keysOnlyFor = keysOnlyFor
        words.quickAction = quickAction
        return words
    }

    /// Where the words came from, as the history keeps it.
    var origin: WordsOrigin {
        if areTheUsers { return .user }
        return quickAction.map(WordsOrigin.quickAction) ?? .attachmentsAlone
    }
}

/// The buttons offered for selected text.
enum QuickAction: String, CaseIterable, Identifiable {
    case explain, summarize, translate, rewrite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .explain: return "Explain"
        case .summarize: return "Summarize"
        case .translate: return "Translate"
        case .rewrite: return "Rewrite"
        }
    }

    var symbol: String {
        switch self {
        case .explain: return "questionmark.bubble"
        case .summarize: return "list.bullet"
        case .translate: return "character.bubble"
        case .rewrite: return "pencil.line"
        }
    }

    /// Rewriting types over the selection; the others only answer.
    var mode: AssistMode { self == .rewrite ? .act : .answer }

    /// The buttons offered for a selection. Rewrite only where it can be typed over: not text
    /// selected in Wingsuit's own chat, which can't be typed in.
    static func offered(canTypeOver: Bool) -> [QuickAction] {
        allCases.filter { $0 != .rewrite || canTypeOver }
    }

    /// `userLanguage`: the language the user's Mac is in, e.g. "en" or "fr-CA".
    func help(userLanguage: String) -> String {
        switch self {
        case .explain: return "Claude explains the selected text."
        case .summarize: return "Claude sums up the selected text."
        case .translate:
            let pair = Self.translationPair(userLanguage: userLanguage)
            return "Claude translates the selected text into \(pair.other) if it’s in \(pair.mine), and into \(pair.mine) otherwise."
        case .rewrite: return "Claude rewrites the selected text and types it over the selection, in the app it came from."
        }
    }

    /// What the chat shows as the request: a few words, where Claude is told more.
    func shownRequest(sourceApp: String?) -> String {
        switch self {
        case .explain: return "Explain the selected text."
        case .summarize: return "Summarize the selected text."
        case .translate: return "Translate the selected text."
        case .rewrite: return sourceApp.map { "Rewrite the selected text in \($0)." } ?? "Rewrite the selected text."
        }
    }

    /// What Claude is asked. `sourceApp`: the app the text is selected in. `isOneOfSeveral`:
    /// more than one selected text is attached; the newest is the one still selected.
    func request(sourceApp: String?, userLanguage: String, isOneOfSeveral: Bool = false) -> String {
        switch self {
        case .explain, .summarize:
            return shownRequest(sourceApp: sourceApp)
        case .translate:
            let pair = Self.translationPair(userLanguage: userLanguage)
            return "Translate the selected text into \(pair.other) if it’s in \(pair.mine), and into \(pair.mine) otherwise."
        case .rewrite:
            let which = isOneOfSeveral ? "the last of the selected texts attached" : "the selected text"
            let app = sourceApp.map { "“\($0)”" } ?? "the app it was selected in"
            return "Rewrite \(which) so it reads clearly and naturally, keeping its meaning, its language and its tone. "
                + "Then put the new version in its place in \(app), which Wingsuit has brought to the front. First take a "
                + "screenshot to check that the text is still selected there. If it is, type the new version with type_text, "
                + "without clicking anywhere first (a click would lose the selection), so it takes the place of the selection; "
                + "then check with a screenshot that it worked, and say in a sentence what you changed. If it is not selected, "
                + "type nothing: give the new version in your reply, and tell the user to select the text again if they "
                + "want it replaced."
        }
    }

    /// The user's own language, and the one to translate into when the text is already in it.
    /// French goes with English, as in Quebec.
    static func translationPair(userLanguage: String) -> (mine: String, other: String) {
        let code = String(userLanguage.lowercased().prefix { $0.isLetter })
        let english = Locale(identifier: "en_US")
        let mine = english.localizedString(forLanguageCode: code.isEmpty ? "en" : code) ?? "English"
        switch code {
        case "", "en": return ("English", "French")
        default: return (mine, "English")
        }
    }
}
