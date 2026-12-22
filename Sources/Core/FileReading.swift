import Foundation

/// What read_file says about a file.
enum FileReading {
    /// The longest text of a file that Claude gets, in bytes: a little less than of an attached one. Claude Code may put what it
    /// gets in one go into a file if that is more than 200,000 characters, and Claude can't open that here.
    static let mostText = 180_000

    /// What a file is, and the text of it. Nil for one that has none, such as a picture.
    static func text(of file: Attachment) -> String? {
        guard let text = file.text else { return nil }
        var file = file
        let start = TextClipping.prefix(text, maxBytes: mostText)
        file.isComplete = file.isComplete && start.isComplete
        return start.text.isEmpty ? introduction(of: file) : introduction(of: file) + "\n\n" + start.text
    }

    /// `file`: as an attachment of it is read.
    static func introduction(of file: Attachment) -> String {
        let name = "“\(file.name)”"
        let size = file.byteCount.map { " (\(TextClipping.size($0)))" } ?? ""
        let remark = file.remark.map { " " + $0 } ?? ""
        switch file.kind {
        case .picture:
            let pixels = file.picture.map { ", \($0.width)×\($0.height) pixels here" } ?? ""
            return "The picture \(name)\(size)\(pixels).\(remark)"
        case .textFile:
            if file.text?.isEmpty == true { return "The file \(name) is empty." }
            return file.isComplete ? "The text of \(name)\(size):" : "The start of the text of \(name)\(size); the rest is left out:"
        case .pdf:
            let pages = file.pageCount.map { $0 == 1 ? ", 1 page" : ", \($0) pages" } ?? ""
            if let read = file.pagesRead, let count = file.pageCount, read < count, file.isComplete {
                return "The text of the first \(read) pages of \(name)\(pages). Pictures in it are not included:"
            }
            return file.isComplete ? "The text of \(name)\(pages). Pictures in it are not included:"
                : "The start of the text of \(name)\(pages); the rest is left out, and pictures in it are not included:"
        case .otherFile, .area, .selection:
            return "\(name)\(size) can't be read here.\(remark.isEmpty ? " It isn't a text, a PDF, a document or a picture." : remark) Go by its name."
        }
    }

    /// The most lines of a new file shown with the question about it, and the longest a line may be.
    static let mostLines = 200
    static let longestLine = 300

    /// A text as the user sees it before a file is made of it.
    static func lines(of text: String) -> [String] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let shown = String(line.unicodeScalars.map { $0 == "\t" ? " " : FileNames.isUnseen($0) ? "�" : Character($0) })
            return shown.count > longestLine ? shown.prefix(longestLine) + "…" : shown
        }
        return lines.count > mostLines ? Array(lines.prefix(mostLines)) + ["… and \(lines.count - mostLines) more lines"] : lines
    }
}
