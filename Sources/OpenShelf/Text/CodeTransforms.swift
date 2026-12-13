import Foundation

/// The Code ▸ tools: encode and decode, read a JWT, generate. Pure Swift.
/// A decode that can't read the text returns it unchanged; `decodeChecked`
/// says why, for the wheel to show.
enum CodeTransforms {
    enum Format: CaseIterable {
        case url, base64, html, jsonString, hex, unicode
    }

    static func encode(_ text: String, as format: Format) -> String {
        switch format {
        case .url:
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            return text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
        case .base64:
            return Data(text.utf8).base64EncodedString()
        case .html:
            return text.map { c -> String in
                switch c {
                case "&": "&amp;"
                case "<": "&lt;"
                case ">": "&gt;"
                case "\"": "&quot;"
                case "'": "&#39;"
                default: String(c)
                }
            }.joined()
        case .jsonString:
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            return (try? encoder.encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? text
        case .hex:
            return text.utf8.map { String(format: "%02x", $0) }.joined()
        case .unicode:
            return text.unicodeScalars.map { scalar -> String in
                if scalar.isASCII { return String(scalar) }
                return String(scalar.utf16.map { String(format: "\\u%04x", $0) }.joined())
            }.joined()
        }
    }

    static func decode(_ text: String, from format: Format) -> String {
        (try? decodeChecked(text, from: format).get()) ?? text
    }

    /// Why a decode couldn't read the text, said to the user.
    struct DecodeProblem: Error, Equatable {
        var reason: String
    }

    /// The decoded text, or why it can't be decoded.
    static func decodeChecked(_ text: String, from format: Format) -> Result<String, DecodeProblem> {
        if text.allSatisfy(\.isWhitespace) { return .failure(DecodeProblem(reason: "There's no text to decode")) }
        switch format {
        case .url:
            guard let decoded = text.removingPercentEncoding else {
                return .failure(DecodeProblem(reason: "A % isn't followed by two hex digits, or the bytes aren't UTF-8 text"))
            }
            return .success(decoded)
        case .base64:
            guard let data = base64Data(text) else {
                let alphabet = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/-_=")
                let usesAlphabet = text.unicodeScalars.allSatisfy { alphabet.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }
                return .failure(DecodeProblem(reason: usesAlphabet
                    ? "Its length or = padding isn't right for Base64"
                    : "Base64 uses only A–Z, a–z, 0–9, + / - _ and = padding"))
            }
            guard let decoded = String(data: data, encoding: .utf8) else {
                return .failure(DecodeProblem(reason: "It decodes to bytes that aren't UTF-8 text"))
            }
            return .success(decoded)
        case .html:
            return .success(FixTransforms.decodeEntities(text))
        case .jsonString:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 ? trimmed : "\"" + trimmed + "\""
            guard let decoded = try? JSONDecoder().decode(String.self, from: Data(quoted.utf8)) else {
                return .failure(DecodeProblem(reason: "Not a JSON string: check for a stray quote or backslash"))
            }
            return .success(decoded)
        case .hex:
            var digits = text.replacingOccurrences(of: "0x", with: "").filter { !$0.isWhitespace && $0 != ":" && $0 != "," }
            // ASCII only: full-width "０" is a hex digit to Swift but not to UInt8(_:radix:).
            guard digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
                return .failure(DecodeProblem(reason: "Hex uses only 0–9 and a–f"))
            }
            guard !digits.isEmpty else {
                return .failure(DecodeProblem(reason: "There are no hex digits"))
            }
            guard digits.count % 2 == 0 else {
                return .failure(DecodeProblem(reason: "Hex needs two digits a byte; there's one too many or too few"))
            }
            var bytes: [UInt8] = []
            while !digits.isEmpty {
                bytes.append(UInt8(digits.prefix(2), radix: 16)!)
                digits.removeFirst(2)
            }
            guard let decoded = String(bytes: bytes, encoding: .utf8) else {
                return .failure(DecodeProblem(reason: "The bytes aren't UTF-8 text"))
            }
            return .success(decoded)
        case .unicode:
            return .success(decodeUnicodeEscapes(text))
        }
    }

    /// Base64, also the URL-safe kind, with or without padding and line breaks.
    static func base64Data(_ text: String) -> Data? {
        var clean = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while clean.count % 4 != 0 { clean += "=" }
        return Data(base64Encoded: clean)
    }

    /// \uXXXX (surrogate pairs joined), \UXXXXXXXX and \u{…}.
    static func decodeUnicodeEscapes(_ text: String) -> String {
        let pattern = try! NSRegularExpression(pattern: #"\\u\{([0-9a-fA-F]{1,6})\}|\\U([0-9a-fA-F]{8})|((?:\\u[0-9a-fA-F]{4})+)"#)
        var result = text
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var replacement: String?
            if let braced = Range(match.range(at: 1), in: result) ?? Range(match.range(at: 2), in: result) {
                replacement = UInt32(result[braced], radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if let run = Range(match.range(at: 3), in: result) {
                let units = result[run].split(separator: "\\").compactMap { UInt16($0.dropFirst(), radix: 16) }
                let decoded = String(utf16CodeUnits: units, count: units.count)
                // A lone half of a surrogate pair can't be read: leave it as written.
                replacement = Array(decoded.utf16) == units ? decoded : nil
            }
            if let replacement { result.replaceSubrange(range, with: replacement) }
        }
        return result
    }

    // MARK: - JWT

    /// A JWT's header and payload as indented JSON, a blank line between.
    /// The signature is not checked. Nil when the text isn't a JWT.
    static func readJWT(_ text: String) -> String? {
        try? readJWTChecked(text).get()
    }

    /// The header and payload, or why the text isn't a JWT that can be read.
    static func readJWTChecked(_ text: String) -> Result<String, DecodeProblem> {
        // As copied from a request header: "Bearer eyJ…", maybe in quotes.
        var token = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        if token.lowercased().hasPrefix("bearer ") { token = String(token.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else {
            return .failure(DecodeProblem(reason: "A JWT is three base64url parts with dots between; this has \(parts.count)"))
        }
        var decoded: [String] = []
        for (part, name) in zip(parts.prefix(2), ["header", "payload"]) {
            guard let data = base64Data(String(part)) else { return .failure(DecodeProblem(reason: "The \(name) isn't base64url")) }
            guard let object = try? JSONSerialization.jsonObject(with: data),
                  let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                  let json = String(data: pretty, encoding: .utf8) else { return .failure(DecodeProblem(reason: "The \(name) isn't JSON")) }
            decoded.append(json)
        }
        return .success(decoded.joined(separator: "\n\n"))
    }

    // MARK: - Generate

    static func uuid() -> String { UUID().uuidString }

    /// Now, as ISO 8601 with the local offset ("2026-11-19T10:15:00-05:00").
    static func timestamp(now: Date = .now, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: now)
    }

    static let loremIpsum = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat."

    /// 20 characters from letters, digits and symbols, from the system's
    /// secure random source; at least one of each kind.
    static func password(length: Int = 20) -> String {
        let lower = Array("abcdefghijkmnopqrstuvwxyz"), upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let digits = Array("23456789"), symbols = Array("!#$%&*+-=?@^_~")
        let all = lower + upper + digits + symbols
        var generator = SystemRandomNumberGenerator()
        var chars = [lower, upper, digits, symbols].map { $0.randomElement(using: &generator)! }
        while chars.count < length { chars.append(all.randomElement(using: &generator)!) }
        return String(chars.shuffled(using: &generator))
    }
}
