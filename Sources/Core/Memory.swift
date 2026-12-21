import Foundation

/// One thing Wingsuit remembers about the user. Claude gets all of them with every request.
struct MemoryItem: Codable, Equatable, Identifiable {
    enum Source: String, Codable {
        /// Claude saved it while helping.
        case claude
        /// The user added it in Settings.
        case user
    }

    /// "m" and a number, such as "m12". Never used for anything else afterwards.
    let id: String
    var text: String
    var source: Source
    let created: Date
    var updated: Date
}

/// Everything remembered, and the rules for changing it.
struct MemoryBook: Equatable {
    static let maximumItems = 150
    static let maximumLength = 300

    /// Oldest first.
    private(set) var items: [MemoryItem] = []
    /// The number in the next id. Ids are never given out twice, so an id Claude
    /// still has from earlier can never point at something else.
    private(set) var nextNumber = 1
    /// The highest number an id can have. Far more than will ever be used; a file
    /// changed by hand with a higher one is put right, so counting on can never overflow.
    static let largestNumber = 999_999_999

    enum Change: Equatable {
        /// `dropped`: what Claude saved longest ago, let go of to make room.
        case added(MemoryItem, dropped: [MemoryItem])
        case updated(MemoryItem)
        /// It was already remembered, so nothing changed.
        case alreadyThere(MemoryItem)
        case removed(MemoryItem)
    }

    enum Problem: Error, Equatable {
        case empty
        case tooLong(count: Int)
        /// Every item is one the user added, and those are never dropped.
        case full
        case unknownID(String)
    }

    init() {}

    // MARK: Changing it

    /// Adds something new. If it is already there, nothing changes; when the user
    /// adds what Claude saved, it becomes theirs, so it is kept for good.
    mutating func add(_ text: String, source: MemoryItem.Source, at date: Date) throws -> Change {
        let text = try Self.checked(text)
        let key = Self.sameness(text)
        if let index = items.firstIndex(where: { Self.sameness($0.text) == key }) {
            guard source == .user, items[index].source == .claude else { return .alreadyThere(items[index]) }
            items[index].source = .user
            items[index].text = text
            items[index].updated = date
            return .updated(items[index])
        }
        var dropped: [MemoryItem] = []
        while items.count >= Self.maximumItems {
            guard let oldest = oldestOfClaudes() else { throw Problem.full }
            dropped.append(items.remove(at: oldest))
        }
        let item = MemoryItem(id: takeNewID(), text: text, source: source, created: date, updated: date)
        items.append(item)
        return .added(item, dropped: dropped)
    }

    /// Changes the text of something remembered. When the user rewrites it, it becomes
    /// theirs, as when they add what Claude saved; when Claude changes it, who added it stays the same.
    mutating func update(id: String, text: String, by who: MemoryItem.Source, at date: Date) throws -> Change {
        guard let index = index(of: id) else { throw Problem.unknownID(Self.normalizedID(id)) }
        let text = try Self.checked(text)
        if items[index].text == text { return .alreadyThere(items[index]) }
        items[index].text = text
        items[index].updated = date
        if who == .user { items[index].source = .user }
        return .updated(items[index])
    }

    /// "m" and the next number. Only a file changed by hand can bring the numbers to
    /// their end; then they start again at the lowest one not in use.
    private mutating func takeNewID() -> String {
        let used = Set(items.compactMap { Self.number(of: $0.id) })
        var number = (1...Self.largestNumber).contains(nextNumber) ? nextNumber : 1
        while used.contains(number) {
            number = number < Self.largestNumber ? number + 1 : 1
        }
        nextNumber = number + 1
        return "m\(number)"
    }

    mutating func remove(id: String) throws -> Change {
        guard let index = index(of: id) else { throw Problem.unknownID(Self.normalizedID(id)) }
        return .removed(items.remove(at: index))
    }

    mutating func removeAll() {
        items.removeAll()
    }

    func item(id: String) -> MemoryItem? {
        index(of: id).map { items[$0] }
    }

    private func index(of id: String) -> Int? {
        let wanted = Self.normalizedID(id)
        return items.firstIndex { $0.id == wanted }
    }

    /// The item Claude saved, or last changed, longest ago.
    private func oldestOfClaudes() -> Int? {
        items.indices.filter { items[$0].source == .claude }.min { items[$0].updated < items[$1].updated }
    }

    // MARK: Text

    /// On one line, without runs of spaces. Characters apps take for keys are left out.
    static func cleaned(_ text: String) -> String {
        let scalars = text.unicodeScalars.map { scalar -> Character in
            scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .lineSeparator
                || scalar.properties.generalCategory == .paragraphSeparator ? " " : Character(scalar)
        }
        return String(scalars).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Ready to keep, or why not.
    static func checked(_ text: String) throws -> String {
        let text = cleaned(text)
        guard !text.isEmpty else { throw Problem.empty }
        guard text.count <= maximumLength else { throw Problem.tooLong(count: text.count) }
        return text
    }

    /// Two texts that only differ in case, accents, spacing or a full stop at the end say the same.
    static func sameness(_ text: String) -> String {
        var key = cleaned(text).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        while let last = key.last, ".!".contains(last) || last == " " { key.removeLast() }
        return key
    }

    /// What Claude may write for an id: "m3", " M3 " or just "3".
    static func normalizedID(_ id: String) -> String {
        let trimmed = String(id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(24))
        if !trimmed.isEmpty, trimmed.allSatisfy(\.isASCII), trimmed.allSatisfy(\.isNumber) { return "m" + trimmed }
        return trimmed
    }

    /// The number in an id Wingsuit could have given out, such as 12 for "m12".
    static func number(of id: String) -> Int? {
        guard id.hasPrefix("m"), id.count > 1, id.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(id.dropFirst()), (1...largestNumber).contains(number), id == "m\(number)" else { return nil }
        return number
    }

    // MARK: Saving

    /// The format this version writes. A file that says it is in a later one may hold more than
    /// this version knows: a copy of it is kept before it is written over.
    static let writtenVersion = 1

    private struct Stored: Codable {
        var version: Int
        var nextNumber: Int
        var items: [MemoryItem]
    }

    /// One entry of a file, taken as it comes, so that one bad entry does not cost the others.
    private struct LooseItem: Decodable {
        var id: String?
        var text: String?
        var source: String?
        var created: Date?
        var updated: Date?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decodeIfPresent(String.self, forKey: .id)
            text = try? container.decodeIfPresent(String.self, forKey: .text)
            source = try? container.decodeIfPresent(String.self, forKey: .source)
            created = try? container.decodeIfPresent(Date.self, forKey: .created)
            updated = try? container.decodeIfPresent(Date.self, forKey: .updated)
        }

        enum CodingKeys: String, CodingKey { case id, text, source, created, updated }
    }

    private struct LooseFile: Decodable {
        var nextNumber: Int?
        var items: [LooseItem?]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            nextNumber = try? container.decodeIfPresent(Int.self, forKey: .nextNumber)
            var list = try container.nestedUnkeyedContainer(forKey: .items)
            var items: [LooseItem?] = []
            while !list.isAtEnd {
                let before = list.currentIndex
                if (try? list.decodeNil()) == true {
                    items.append(nil)
                } else if let item = try? list.decode(LooseItem.self) {
                    items.append(item)
                } else {
                    // Something else entirely: move past it.
                    _ = try? list.decode(Skipped.self)
                    items.append(nil)
                }
                guard list.currentIndex > before else {
                    throw DecodingError.dataCorrupted(.init(codingPath: list.codingPath, debugDescription: "Unreadable entry"))
                }
            }
            self.items = items
        }

        enum CodingKeys: String, CodingKey { case nextNumber, items }
    }

    private struct Skipped: Decodable {
        init(from decoder: Decoder) throws {}
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Stored(version: Self.writtenVersion, nextNumber: nextNumber, items: items))
    }

    /// Reads a saved file. `repaired` is true when something in it had to be
    /// left out or put right, so the file as it was is worth keeping a copy of.
    /// Throws if it is not a memory file at all.
    static func decoded(from data: Data, now: Date) throws -> (book: MemoryBook, repaired: Bool) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(LooseFile.self, from: data)
        var repaired = false
        var usedIDs = Set<String>()
        var highest = 0
        // Each with whether it keeps its id, or needs a new one.
        var read: [(item: MemoryItem, keepsID: Bool)] = []
        for loose in file.items {
            guard let loose, let text = loose.text.map(cleaned), !text.isEmpty else {
                repaired = true
                continue
            }
            let kept = String(text.prefix(maximumLength))
            if kept != loose.text { repaired = true }
            let source = MemoryItem.Source(rawValue: loose.source ?? "") ?? .claude
            if loose.source != source.rawValue { repaired = true }
            let created = loose.created ?? loose.updated ?? now
            let updated = loose.updated ?? created
            if loose.created == nil || loose.updated == nil { repaired = true }
            let id = loose.id.map(normalizedID) ?? ""
            var keepsID = false
            if let number = number(of: id), !usedIDs.contains(id) {
                usedIDs.insert(id)
                highest = max(highest, number)
                keepsID = true
            } else {
                repaired = true
            }
            read.append((MemoryItem(id: id, text: kept, source: source, created: created, updated: updated), keepsID))
        }
        // Only a file changed by hand can hold more than fits. As when memory fills up,
        // what Claude saved or changed longest ago goes first; the user's own go last.
        if read.count > maximumItems {
            repaired = true
            var leaving = Set<Int>()
            let claudes = read.indices.filter { read[$0].item.source == .claude }
                .sorted { (read[$0].item.updated, $0) < (read[$1].item.updated, $1) }
            leaving.formUnion(claudes.prefix(read.count - maximumItems))
            for index in read.indices where read.count - leaving.count > maximumItems && !leaving.contains(index) {
                leaving.insert(index)
            }
            read = read.indices.filter { !leaving.contains($0) }.map { read[$0] }
        }
        // A number past the end can only come from a file changed by hand. The ids in use
        // say where to go on from instead.
        var saved = file.nextNumber ?? 1
        if file.nextNumber == nil || saved > largestNumber + 1 {
            repaired = true
            saved = 1
        }
        var book = MemoryBook()
        book.items = read.map(\.item)
        book.nextNumber = max(saved, highest + 1, 1)
        for index in read.indices where !read[index].keepsID {
            let old = book.items[index]
            book.items[index] = MemoryItem(id: book.takeNewID(), text: old.text, source: old.source,
                                           created: old.created, updated: old.updated)
        }
        return (book, repaired)
    }
}

/// What the Memory section of Settings lists: newest first, the first few until the user
/// asks for all of them, and a search once there are more than that.
struct MemoryListing: Equatable {
    /// Rows shown before "Show All".
    static let rowsAtFirst = 8

    /// Whether the search field is there: only once there are more than fit at first.
    let showsSearch: Bool
    /// The search that applies. What was typed counts only while the field is there,
    /// so a search left behind can never hide anything once the field has gone.
    let search: String
    /// Everything that matches the search, newest first.
    let matches: [MemoryItem]
    /// The rows shown.
    let rows: [MemoryItem]

    init(items: [MemoryItem], search typed: String, showsAll: Bool) {
        showsSearch = items.count > Self.rowsAtFirst
        search = showsSearch ? typed.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let newestFirst = Array(items.reversed())
        let search = search
        matches = search.isEmpty ? newestFirst : newestFirst.filter { $0.text.localizedCaseInsensitiveContains(search) }
        rows = showsAll || !search.isEmpty ? matches : Array(matches.prefix(Self.rowsAtFirst))
    }

    /// "Show All 12", while some are not shown.
    var showAllTitle: String? {
        rows.count < matches.count ? "Show All \(matches.count)" : nil
    }

    /// When a search finds nothing.
    var nothingMatches: String? {
        !search.isEmpty && matches.isEmpty ? "Nothing matches “\(search)”." : nil
    }
}

/// What Claude is told about what it remembers.
struct MemoryNote: Equatable {
    let id: String
    let text: String
    let byUser: Bool

    init(_ item: MemoryItem) {
        id = item.id
        text = item.text
        byUser = item.source == .user
    }

    init(id: String, text: String, byUser: Bool) {
        self.id = id
        self.text = text
        self.byUser = byUser
    }
}

/// What the remember and forget tools tell Claude.
enum MemoryReplies {
    static let switchedOff = "Memory is switched off in Wingsuit's settings, so nothing was saved or changed. Don't use remember or forget unless the user switches memory back on."
    /// While Wingsuit can't open the file memory is kept in.
    static let unavailable = "Wingsuit can't open its memory file right now, so nothing was saved or changed. Don't use remember or forget for now."

    static func reply(_ change: MemoryBook.Change) -> String {
        switch change {
        case .added(let item, let dropped):
            var text = "Saved to memory as \(item.id)."
            if !dropped.isEmpty {
                text += " Memory was full, so the oldest thing you saved (\(dropped.map(\.id).joined(separator: ", "))) was let go."
            }
            return text
        case .updated(let item):
            return "Updated \(item.id) in memory."
        case .alreadyThere(let item):
            return "That is already remembered as \(item.id), so nothing changed."
        case .removed(let item):
            return "Forgot \(item.id)."
        }
    }

    static func problem(_ problem: MemoryBook.Problem) -> String {
        switch problem {
        case .empty:
            return "Nothing was saved: the text is empty."
        case .tooLong(let count):
            return "Nothing was saved: that is \(count) characters, and a memory can have at most \(MemoryBook.maximumLength). Say it in one short sentence."
        case .full:
            return "Nothing was saved: memory is full of things the user added themselves. Tell the user they can make room in Wingsuit's settings."
        case .unknownID(let id):
            return "There is no memory with the id “\(id)”. Use an id from the latest memory list."
        }
    }
}
