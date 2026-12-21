import Foundation

/// A small JSON value type.
///
/// Integers and doubles are kept apart so that a JSON-RPC id is echoed back
/// exactly as it was received (`1` stays `1`, never `1.0`).
enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: - Parsing and writing

extension JSONValue {
    static func parse(_ data: Data) throws -> JSONValue {
        do {
            return JSONValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
        } catch {
            guard let repaired = replacingHalfCharacters(in: data) else { throw error }
            return JSONValue(any: try JSONSerialization.jsonObject(with: repaired, options: [.fragmentsAllowed]))
        }
    }

    /// An emoji is written as two escapes in a row, such as `\ud83d\ude00`. When
    /// a program cuts a text between them, half a character is left. JavaScript
    /// passes that on without complaint, but here it would cost the whole
    /// message. Puts the usual "unknown character" in its place. Nil if there
    /// is nothing to repair.
    static func replacingHalfCharacters(in data: Data) -> Data? {
        let bytes = [UInt8](data)
        let backslash = UInt8(ascii: "\\"), letterU = UInt8(ascii: "u")

        /// The value of an escape like `\ud83d` that starts at `index`.
        func escape(at index: Int) -> UInt16? {
            guard index + 5 < bytes.count, bytes[index] == backslash, bytes[index + 1] == letterU else { return nil }
            return UInt16(String(decoding: bytes[(index + 2)...(index + 5)], as: UTF8.self), radix: 16)
        }

        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var foundOne = false
        var index = 0
        while index < bytes.count {
            guard bytes[index] == backslash else {
                result.append(bytes[index])
                index += 1
                continue
            }
            var length = 6
            if let value = escape(at: index) {
                if (0xD800...0xDBFF).contains(value), let next = escape(at: index + 6), (0xDC00...0xDFFF).contains(next) {
                    length = 12    // both halves
                } else if (0xD800...0xDFFF).contains(value) {
                    result.append(contentsOf: Array("\\ufffd".utf8))
                    foundOne = true
                    index += length
                    continue
                }
            } else {
                length = 2    // another escape, such as `\n` or `\\`
            }
            let end = min(index + length, bytes.count)
            result.append(contentsOf: bytes[index..<end])
            index = end
        }
        return foundOne ? Data(result) : nil
    }

    static func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    init(any: Any) {
        if any is NSNull {
            self = .null
        } else if let string = any as? String {
            self = .string(string)
        } else if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if !CFNumberIsFloatType(number), let exact = Int(exactly: number) {
                self = .int(exact)
            } else {
                // Also whole numbers too big for an Int, which would otherwise wrap around.
                self = .double(number.doubleValue)
            }
        } else if let array = any as? [Any] {
            self = .array(array.map { JSONValue(any: $0) })
        } else if let dictionary = any as? [String: Any] {
            self = .object(dictionary.mapValues { JSONValue(any: $0) })
        } else {
            self = .null
        }
    }

    private func foundationValue() -> Any {
        switch self {
        case .null:
            return NSNull()
        case .bool(let value):
            return NSNumber(value: value)
        case .int(let value):
            return NSNumber(value: value)
        case .double(let value):
            // JSON has no NaN or infinity; JSONSerialization raises on them.
            return value.isFinite ? NSNumber(value: value) : NSNull()
        case .string(let value):
            return value
        case .array(let values):
            return values.map { $0.foundationValue() }
        case .object(let members):
            return members.mapValues { $0.foundationValue() }
        }
    }

    /// Compact JSON on a single line (newlines inside strings are escaped),
    /// which is what newline-delimited protocols need.
    func serialized(sortedKeys: Bool = false) -> Data {
        var options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        if sortedKeys { options.insert(.sortedKeys) }
        let data = try? JSONSerialization.data(withJSONObject: foundationValue(), options: options)
        return data ?? Data("null".utf8)
    }

    func serializedString(sortedKeys: Bool = false) -> String {
        String(decoding: serialized(sortedKeys: sortedKeys), as: UTF8.self)
    }
}

// MARK: - Reading

extension JSONValue {
    subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }

    var isNull: Bool { self == .null }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// A number as a double. Accepts integers and doubles only.
    var doubleValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    /// A whole number. Accepts integers, and doubles with no fractional part.
    var intValue: Int? {
        switch self {
        case .int(let value):
            return value
        case .double(let value):
            guard value.isFinite, value == value.rounded(), abs(value) < 1e15 else { return nil }
            return Int(value)
        default:
            return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let members) = self { return members }
        return nil
    }
}

// MARK: - Literals

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringInterpolation, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral {

    init(nilLiteral: ()) { self = .null }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(floatLiteral value: Double) { self = .double(value) }
    init(stringLiteral value: String) { self = .string(value) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
