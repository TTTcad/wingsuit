import Foundation

/// A request the user saved to run again with one click, such as “Tidy my Downloads”.
struct SavedRequest: Equatable, Identifiable {
    var id: UUID
    /// What the menu shows.
    var name: String
    /// What Claude is asked.
    var text: String
    /// The mode it runs in, as `AssistMode.rawValue`.
    var mode: String

    init(id: UUID = UUID(), name: String, text: String, mode: String) {
        self.id = id
        self.name = name
        self.text = text
        self.mode = mode
    }

    static let longestName = 80
    static let longestText = 10_000

    /// The name a request gets unless the user gives it one: its first words.
    static func defaultName(for text: String) -> String {
        HistoryWording.shortened(ActionDescriber.preview(text, limit: .max), limit: 60)
    }

    /// The name as it is kept: one line, not too long, and never empty.
    static func cleanName(_ name: String, text: String) -> String {
        let line = ActionDescriber.preview(name, limit: .max)
        return line.isEmpty ? defaultName(for: text) : HistoryWording.shortened(line, limit: longestName)
    }

    static func cleanText(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longestText))
    }
}

extension SavedRequest: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, text, mode }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = SavedRequest.cleanText(try container.decode(String.self, forKey: .text))
        guard !text.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .text, in: container, debugDescription: "No words to send")
        }
        self.text = text
        id = ((try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID()
        name = SavedRequest.cleanName(((try? container.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? "", text: text)
        mode = ((try? container.decodeIfPresent(String.self, forKey: .mode)) ?? nil) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(text, forKey: .text)
        try container.encode(mode, forKey: .mode)
    }
}

/// The saved requests, in the order the user put them in, at most `limit`.
struct SavedRequestList: Equatable {
    static let limit = 30

    private(set) var items: [SavedRequest] = []

    init(items: [SavedRequest] = []) {
        var seen = Set<UUID>()
        self.items = Array(items.filter { seen.insert($0.id).inserted }.prefix(Self.limit))
    }

    var isFull: Bool { items.count >= Self.limit }

    func item(id: UUID) -> SavedRequest? {
        items.first { $0.id == id }
    }

    /// One already saved with the same words, in the same mode. Case and spacing don't count.
    func existing(text: String, mode: String) -> SavedRequest? {
        let wanted = Self.comparable(text)
        return items.first { $0.mode == mode && Self.comparable($0.text) == wanted }
    }

    private static func comparable(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    enum AddResult: Equatable {
        case added(SavedRequest)
        case alreadySaved(SavedRequest)
        case full
        /// There were no words to save.
        case empty
    }

    /// Adds a request at the end. An empty name becomes the request's first words.
    mutating func add(name: String, text: String, mode: String, id: UUID = UUID()) -> AddResult {
        let text = SavedRequest.cleanText(text)
        guard !text.isEmpty else { return .empty }
        if let existing = existing(text: text, mode: mode) { return .alreadySaved(existing) }
        guard !isFull else { return .full }
        let item = SavedRequest(id: id, name: SavedRequest.cleanName(name, text: text), text: text, mode: mode)
        items.append(item)
        return .added(item)
    }

    /// Changes a saved request's name, words and mode. Returns false if it is gone, or the words are empty.
    @discardableResult
    mutating func update(id: UUID, name: String, text: String, mode: String) -> Bool {
        let text = SavedRequest.cleanText(text)
        guard !text.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].text = text
        items[index].name = SavedRequest.cleanName(name, text: text)
        items[index].mode = mode
        return true
    }

    mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Moves a saved request up (negative) or down the list. Returns false if it can't go further.
    @discardableResult
    mutating func move(id: UUID, by offset: Int) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let target = index + offset
        guard target != index, items.indices.contains(target) else { return false }
        let item = items.remove(at: index)
        items.insert(item, at: target)
        return true
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(items)) ?? Data()
    }

    /// Reads what `encoded` wrote, leaving out anything damaged.
    static func decoded(from data: Data) -> SavedRequestList {
        let listed = (try? JSONDecoder().decode([Lenient<SavedRequest>].self, from: data)) ?? []
        return SavedRequestList(items: listed.compactMap(\.value))
    }
}
