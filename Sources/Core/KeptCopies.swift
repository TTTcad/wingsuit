import Foundation

// Copies Wingsuit keeps of its own files (the history and the memory) before it would lose
// something in them: a file it can't read, one it had to put right, or one a later version of
// Wingsuit wrote. Kept next to the file, under a name with the date and time, and never in place of
// an earlier copy. They go when the user deletes what the file holds: Clear History, Forget Everything.

enum KeptCopies {
    /// Why a copy was kept, as its name says.
    enum Reason: String, CaseIterable {
        /// The file couldn't be read, or only in part.
        case unreadable
        /// A later version of Wingsuit wrote it, perhaps with more than this one knows.
        case newerVersion = "newer-version"
    }

    /// The name of a copy of the file named `base` plus ".json", such as
    /// "memory-unreadable-20261221-154200.json", or with "-2" and on if `taken` has that name already.
    static func name(base: String, reason: Reason, date: Date, taken: (String) -> Bool) -> String {
        let stem = "\(base)-\(reason.rawValue)-\(stamp(date))"
        var name = stem + ".json"
        var number = 2
        while taken(name) {
            name = "\(stem)-\(number).json"
            number += 1
        }
        return name
    }

    /// Whether `name` is a copy of the file named `base` plus ".json", kept for any reason.
    static func isCopy(_ name: String, of base: String) -> Bool {
        reason(ofCopy: name, of: base) != nil
    }

    /// Why `name` was kept as a copy of the file named `base` plus ".json"; nil if it isn't one. Also
    /// the one name an earlier test version of Wingsuit gave a damaged history: "history (unreadable).json".
    static func reason(ofCopy name: String, of base: String) -> Reason? {
        if name == "\(base) (unreadable).json" { return .unreadable }
        for reason in Reason.allCases {
            let start = "\(base)-\(reason.rawValue)-"
            guard name.hasPrefix(start), name.hasSuffix(".json") else { continue }
            let middle = name.dropFirst(start.count).dropLast(".json".count)
            // yyyyMMdd-HHmmss, and perhaps -N.
            let parts = middle.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 || parts.count == 3,
                  parts[0].count == 8, parts[1].count == 6,
                  parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { continue }
            return reason
        }
        return nil
    }

    /// "20261221-154200", in the Mac's time zone.
    static func stamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

/// The format version a file of Wingsuit's says it is written in.
enum StoredVersion {
    private struct Versioned: Decodable {
        var version: Int?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try? container.decodeIfPresent(Int.self, forKey: .version)
        }

        enum CodingKeys: String, CodingKey { case version }
    }

    /// Nil if it doesn't say, or isn't a file of that kind at all.
    static func read(from data: Data) -> Int? {
        (try? JSONDecoder().decode(Versioned.self, from: data))?.version
    }

    /// Whether data in a file that says it is in `version` may hold more than a version that writes
    /// `written` knows, so a copy is kept before it is written over.
    static func isNewer(_ version: Int?, than written: Int) -> Bool {
        guard let version else { return false }
        return version > written
    }
}
