import Foundation

/// What a key pressed in the chat does while Wingsuit listens on after a reply. Nobody asked for that
/// listening, so it gives way to whatever the user does with the text field.
enum KeyWhileListeningOn: Equatable {
    /// It leaves the text alone, like an arrow key, Return or ⌘C: listening goes on.
    case leavesText
    /// It types: listening ends, and what it types goes into the text field.
    case types
    /// Delete or Forward Delete: listening ends, and the text field is as it was before.
    case deletes
    /// It changes the text in another way, like ⌘V, ⌘X, ⌘Z or ⌘Delete: listening ends, the text field
    /// is as it was before, and then the key does what it does.
    case edits

    /// - Parameters:
    ///   - characters: what the key types, as macOS reports it.
    ///   - ignoringModifiers: what it would type without ⌘ and the like.
    ///   - keyCode: which key it is.
    static func of(characters: String, ignoringModifiers: String, keyCode: UInt16, command: Bool, control: Bool) -> KeyWhileListeningOn {
        let isDelete = keyCode == deleteKey || keyCode == forwardDeleteKey
        if command || control {
            guard command, !control else { return .leavesText }
            // The letter the shortcut is meant with, worked out as the chat does: with ⌘ held, macOS gives the
            // Latin one in `characters` on layouts such as Greek, and the QWERTY one on Dvorak – QWERTY ⌘.
            let letter = [characters, ignoringModifiers].map { $0.lowercased() }
                .first { $0.count == 1 && $0.unicodeScalars.allSatisfy(\.isASCII) } ?? ""
            return isDelete || ["v", "x", "z"].contains(letter) ? .edits : .leavesText
        }
        // Arrows and other keys that type nothing have characters of their own, in this range.
        let typesText = !characters.isEmpty && characters.unicodeScalars.allSatisfy {
            !(0xF700...0xF8FF).contains($0.value) && !CharacterSet.controlCharacters.contains($0)
        }
        if typesText { return .types }
        return isDelete ? .deletes : .leavesText
    }

    static let deleteKey: UInt16 = 51
    static let forwardDeleteKey: UInt16 = 117
}
