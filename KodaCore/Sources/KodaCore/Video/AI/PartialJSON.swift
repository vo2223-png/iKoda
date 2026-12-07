import Foundation

/// Reads a text field out of a JSON object that is still being written, so a streamed answer can
/// be shown before its closing brace arrives.
enum PartialJSON {
    /// The text of `key`'s string value so far: everything up to its closing quote, or to the end
    /// of `text` while it is still open. Nil until the value has begun. An escape cut short by the
    /// end of the text is left out until the rest of it arrives.
    static func string(forKey key: String, in text: String) -> String? {
        guard let keyRange = text.range(of: "\"\(key)\"") else { return nil }
        var rest = text[keyRange.upperBound...].drop(while: \.isWhitespace)
        guard rest.first == ":" else { return nil }
        rest = rest.dropFirst().drop(while: \.isWhitespace)
        guard rest.first == "\"" else { return nil }

        let characters = Array(rest.dropFirst())
        var result = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\"" { return result }
            guard character == "\\" else {
                result.append(character)
                index += 1
                continue
            }
            guard index + 1 < characters.count else { break }
            switch characters[index + 1] {
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "b": result.append("\u{8}")
            case "f": result.append("\u{C}")
            case "u":
                guard let unit = hex(characters, at: index + 2) else { return result }
                if (0xD800..<0xDC00).contains(unit) {
                    // A high surrogate needs its low half, which may not have arrived yet.
                    guard index + 11 < characters.count else { return result }
                    guard characters[index + 6] == "\\", characters[index + 7] == "u",
                          let low = hex(characters, at: index + 8), (0xDC00..<0xE000).contains(low) else {
                        result.append("\u{FFFD}")
                        index += 6
                        continue
                    }
                    let scalar = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                    result.unicodeScalars.append(Unicode.Scalar(scalar) ?? "\u{FFFD}")
                    index += 12
                    continue
                }
                result.unicodeScalars.append(Unicode.Scalar(unit) ?? "\u{FFFD}")
                index += 6
                continue
            default: result.append(characters[index + 1])
            }
            index += 2
        }
        return result
    }

    /// Four hex digits starting at `index`, or nil if they aren't all there.
    private static func hex(_ characters: [Character], at index: Int) -> UInt32? {
        guard index + 4 <= characters.count else { return nil }
        return UInt32(String(characters[index..<index + 4]), radix: 16)
    }
}
