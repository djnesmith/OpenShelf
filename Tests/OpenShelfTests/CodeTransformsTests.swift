import Foundation
import Testing
@testable import OpenShelf

struct CodeTransformsTests {
    typealias C = CodeTransforms

    @Test(arguments: [
        (C.Format.url, "a b&c=d/é", "a%20b%26c%3Dd%2F%C3%A9"),
        (.base64, "hello é", "aGVsbG8gw6k="),
        (.html, "<a href=\"x\">Tom & 'Jerry'</a>", "&lt;a href=&quot;x&quot;&gt;Tom &amp; &#39;Jerry&#39;&lt;/a&gt;"),
        (.jsonString, "say \"hi\"\n\ttab /path", "\"say \\\"hi\\\"\\n\\ttab /path\""),
        (.hex, "Hi é", "486920c3a9"),
        (.unicode, "café 😀", "caf\\u00e9 \\ud83d\\ude00"),
    ])
    func encodesAndDecodesBack(format: C.Format, plain: String, encoded: String) {
        #expect(C.encode(plain, as: format) == encoded)
        #expect(C.decode(encoded, from: format) == plain)
    }

    @Test func decodersAreForgiving() {
        // URL-safe Base64 without padding, with a line break.
        #expect(C.decode("aGVsbG8gw6k\n", from: .base64) == "hello é")
        #expect(C.decode("_-8", from: .base64) == "_-8")
        #expect(C.decode("Pz8_", from: .base64) == "???")
        // Hex with spaces, colons or 0x.
        #expect(C.decode("48 69:21", from: .hex) == "Hi!")
        #expect(C.decode("0x4869", from: .hex) == "Hi")
        // A JSON string's content without its quotes.
        #expect(C.decode("line\\nnext", from: .jsonString) == "line\nnext")
        // \u{…} and \U escapes.
        #expect(C.decode("\\u{1F600} \\U0001F600", from: .unicode) == "😀 😀")
        // Numeric and named HTML entities.
        #expect(C.decode("&#233;&amp;&lt;", from: .html) == "é&<")
        // A lone half of a surrogate pair stays as written.
        #expect(C.decode("\\ud83d alone", from: .unicode) == "\\ud83d alone")
    }

    /// Text a decoder can't read comes back unchanged ("Nothing to change").
    @Test(arguments: [(C.Format.base64, "not base64!"), (.hex, "xyz"), (.hex, "abc"), (.jsonString, "\"unterminated"), (.url, "100%")])
    func unreadableTextIsUnchanged(format: C.Format, text: String) {
        #expect(C.decode(text, from: format) == text)
    }

    /// A decode that can't read the text says why, in words the toast shows.
    @Test(arguments: [
        (C.Format.base64, "not base64!", "Base64 uses only A–Z, a–z, 0–9, + / - _ and = padding"),
        (.base64, "//79", "It decodes to bytes that aren't UTF-8 text"),
        (.hex, "xyz", "Hex uses only 0–9 and a–f"),
        (.hex, "abc", "Hex needs two digits a byte; there's one too many or too few"),
        (.hex, "c3", "The bytes aren't UTF-8 text"),
        (.jsonString, "\"unterminated", "Not a JSON string: check for a stray quote or backslash"),
        (.url, "100%", "A % isn't followed by two hex digits, or the bytes aren't UTF-8 text"),
        (.url, "%C3", "A % isn't followed by two hex digits, or the bytes aren't UTF-8 text"),
        (.base64, "abcde", "Its length or = padding isn't right for Base64"),
        (.base64, "ab=cd", "Its length or = padding isn't right for Base64"),
        // Full-width digits are hex digits to Swift, but not to UInt8(_:radix:): no crash.
        (.hex, "０１", "Hex uses only 0–9 and a–f"),
        (.hex, "0x", "There are no hex digits"),
        (.hex, ": ,", "There are no hex digits"),
        (.base64, "", "There's no text to decode"),
        (.url, " \n\t ", "There's no text to decode"),
    ])
    func decodeSaysWhy(format: C.Format, text: String, reason: String) {
        #expect(C.decodeChecked(text, from: format) == .failure(C.DecodeProblem(reason: reason)))
        // The plain decode still leaves the text as it is.
        #expect(C.decode(text, from: format) == text)
    }

    @Test func decodeCheckedReadsGoodText() {
        #expect(C.decodeChecked("aGVsbG8gw6k=", from: .base64) == .success("hello é"))
        #expect(C.decodeChecked("caf%C3%A9%20%F0%9F%98%80", from: .url) == .success("café 😀"))
        // HTML and Unicode escapes always read: text with none is left as it is.
        #expect(C.decodeChecked("plain", from: .html) == .success("plain"))
        #expect(C.decodeChecked("plain", from: .unicode) == .success("plain"))
    }

    /// The wheel asks the tool, which only Decode tools answer, with one decode.
    @Test func decodeToolsNameTheProblem() {
        #expect(TextTool.decodeBase64.decodeOutcome("not base64!") == .failure(C.DecodeProblem(reason: "Base64 uses only A–Z, a–z, 0–9, + / - _ and = padding")))
        #expect(TextTool.decodeBase64.decodeOutcome("aGk=") == .success("hi"))
        #expect(TextTool.encodeBase64.decodeOutcome("not base64!") == nil)
        #expect(TextTool.trim.decodeOutcome("") == nil)
        #expect(TextPreview.make(for: .tool(.decodeHex), text: "abc") == .note("Hex needs two digits a byte; there's one too many or too few."))
        #expect(TextPreview.make(for: .tool(.decodeHex), text: "4869") == .result("Hi"))
        #expect(TextPreview.make(for: .tool(.decodeURL), text: "plain") == .note("Nothing to change."))
    }

    /// A token that can't be read says which part is wrong.
    @Test func jwtSaysWhy() {
        let header = Data(#"{"alg":"none"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let notJSON = Data("hello".utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        #expect(C.readJWTChecked("a.b") == .failure(C.DecodeProblem(reason: "A JWT is three base64url parts with dots between; this has 2")))
        #expect(C.readJWTChecked("1.2.3") == .failure(C.DecodeProblem(reason: "The header isn't base64url")))
        #expect(C.readJWTChecked("\(header).\(notJSON).sig") == .failure(C.DecodeProblem(reason: "The payload isn't JSON")))
        #expect(C.readJWTChecked("\(header).!!.sig") == .failure(C.DecodeProblem(reason: "The payload isn't base64url")))
        #expect(C.readJWTChecked("") == .failure(C.DecodeProblem(reason: "A JWT is three base64url parts with dots between; this has 1")))
    }

    /// A long selection decodes whole, and a long bad one fails without hanging.
    @Test func largeText() {
        let big = String(repeating: "OpenShelf é ", count: 50_000)
        #expect(C.decodeChecked(C.encode(big, as: .base64), from: .base64) == .success(big))
        #expect(C.decodeChecked(C.encode(big, as: .url), from: .url) == .success(big))
        #expect(TextTool.decodeBase64.decodeOutcome(big + "!") != nil)
    }

    /// Non-ASCII is percent-encoded as its UTF-8 bytes.
    @Test func urlEncodesNonASCII() {
        #expect(C.encode("naïve 東京 😀", as: .url) == "na%C3%AFve%20%E6%9D%B1%E4%BA%AC%20%F0%9F%98%80")
    }

    @Test func jwtHeaderAndPayload() {
        let header = Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let payload = Data(#"{"sub":"42","name":"Ann/B"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let read = C.readJWT("\(header).\(payload).signature")
        #expect(read == "{\n  \"alg\" : \"HS256\",\n  \"typ\" : \"JWT\"\n}\n\n{\n  \"name\" : \"Ann/B\",\n  \"sub\" : \"42\"\n}")
        #expect(C.readJWT("not.a.jwt") == nil)
        // Two parts that decode are still not a JWT.
        #expect(C.readJWT("\(header).\(payload)") == nil)
        #expect(C.readJWT("plain text") == nil)
        // As copied from a request header.
        #expect(C.readJWT("Bearer \(header).\(payload).sig") == read)
        #expect(C.readJWT("\"\(header).\(payload).sig\"") == read)
        // Five parts is an encrypted JWE, not readable here.
        #expect(C.readJWT("\(header).\(payload).c.d.e") == nil)
    }

    @Test func generators() throws {
        #expect(UUID(uuidString: C.uuid()) != nil)
        let noon = Date(timeIntervalSince1970: 1_763_553_600)
        #expect(C.timestamp(now: noon, timeZone: try #require(TimeZone(identifier: "America/New_York"))) == "2025-11-19T07:00:00-05:00")
        let passwords = (0..<50).map { _ in C.password() }
        #expect(Set(passwords).count == 50)
        for password in passwords {
            #expect(password.count == 20)
            #expect(password.contains(where: \.isLowercase) && password.contains(where: \.isUppercase))
            #expect(password.contains(where: \.isNumber) && password.contains(where: { "!#$%&*+-=?@^_~".contains($0) }))
        }
        #expect(C.loremIpsum.hasPrefix("Lorem ipsum"))
    }
}
