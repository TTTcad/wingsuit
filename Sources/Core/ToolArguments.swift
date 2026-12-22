import Foundation

/// Typed, forgiving access to the arguments of a tool call.
///
/// Models occasionally send a number as a string ("512") or a whole number as
/// a double (512.0). Those are accepted; anything else is reported back in
/// plain words so the model can correct itself.
struct ToolArguments {
    struct ArgumentError: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    let members: [String: JSONValue]

    init(_ value: JSONValue) {
        members = value.objectValue ?? [:]
    }

    private func present(_ key: String) -> JSONValue? {
        guard let value = members[key], !value.isNull else { return nil }
        return value
    }

    /// Whether an argument was given at all.
    func has(_ key: String) -> Bool { present(key) != nil }

    // MARK: Numbers

    func optionalDouble(_ key: String) throws -> Double? {
        guard let value = present(key) else { return nil }
        if let number = value.doubleValue, number.isFinite { return number }
        if let text = value.stringValue,
           let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite {
            return number
        }
        throw ArgumentError(description: "\"\(key)\" must be a number.")
    }

    func double(_ key: String) throws -> Double {
        guard let value = try optionalDouble(key) else {
            throw ArgumentError(description: "Missing required argument \"\(key)\".")
        }
        return value
    }

    func optionalInt(_ key: String) throws -> Int? {
        guard let value = try optionalDouble(key) else { return nil }
        guard abs(value) < 1e9 else {
            throw ArgumentError(description: "\"\(key)\" is out of range.")
        }
        return Int(value.rounded())
    }

    // MARK: Text

    func optionalString(_ key: String) throws -> String? {
        guard let value = present(key) else { return nil }
        if let text = value.stringValue { return text }
        switch value {
        case .int(let number): return String(number)
        case .double(let number): return String(number)
        case .bool(let flag): return flag ? "true" : "false"
        default: throw ArgumentError(description: "\"\(key)\" must be text.")
        }
    }

    func string(_ key: String) throws -> String {
        guard let value = try optionalString(key) else {
            throw ArgumentError(description: "Missing required argument \"\(key)\".")
        }
        return value
    }

    // MARK: Flags

    func optionalBool(_ key: String) throws -> Bool? {
        guard let value = present(key) else { return nil }
        if let flag = value.boolValue { return flag }
        if let text = value.stringValue?.lowercased() {
            if ["true", "yes", "1"].contains(text) { return true }
            if ["false", "no", "0"].contains(text) { return false }
        }
        if let number = value.intValue, number == 0 || number == 1 { return number == 1 }
        throw ArgumentError(description: "\"\(key)\" must be true or false.")
    }

    // MARK: Lists

    /// An array argument. Also accepts the array encoded as a JSON string.
    func optionalArray(_ key: String) throws -> [JSONValue]? {
        guard let value = present(key) else { return nil }
        if let array = value.arrayValue { return array }
        if let text = value.stringValue, let parsed = try? JSONValue.parse(text), let array = parsed.arrayValue {
            return array
        }
        throw ArgumentError(description: "\"\(key)\" must be a list.")
    }

    func array(_ key: String) throws -> [JSONValue] {
        guard let value = try optionalArray(key) else {
            throw ArgumentError(description: "Missing required argument \"\(key)\".")
        }
        return value
    }
}
