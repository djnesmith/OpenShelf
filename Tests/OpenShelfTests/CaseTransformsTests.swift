import Foundation
import Testing
@testable import OpenShelf

struct CaseTransformsTests {
    typealias C = CaseTransforms

    @Test func upperAndLowerHandleUnicode() {
        #expect(C.upper("straße café\n") == "STRASSE CAFÉ\n")
        #expect(C.lower("ÉCOLE Ω\r\n") == "école ω\r\n")
        #expect(C.upper("") == "")
    }

    @Test func titleCapitalisesWordsAndKeepsInnerCapitals() {
        #expect(C.title("the lord of the rings") == "The Lord Of The Rings")
        #expect(C.title("my iPhone and NASA on eBay") == "My iPhone And NASA On eBay")
        #expect(C.title("'quoted' words") == "'Quoted' Words")
        #expect(C.title("2nd place") == "2nd Place")
        #expect(C.title("SHOUTING TEXT") == "Shouting Text")
        #expect(C.title("don't stop-me now\n") == "Don't Stop-Me Now\n")
        #expect(C.title("élan vital") == "Élan Vital")
    }

    @Test func sentenceCaseStartsSentencesAndParagraphs() {
        #expect(C.sentence("HELLO THERE. how ARE you? fine!") == "Hello there. How are you? Fine!")
        #expect(C.sentence("first line\nsame sentence\n\nnew paragraph") == "First line\nsame sentence\n\nNew paragraph")
        #expect(C.sentence("v1.2 is out") == "V1.2 is out")
        #expect(C.sentence("") == "")
        #expect(C.sentence("ÉTÉ CHAUD.\r\n\r\nnouveau") == "Été chaud.\r\n\r\nNouveau")
    }

    @Test(arguments: [
        ("hello world", ["hello", "world"]),
        ("fooBarBaz", ["foo", "Bar", "Baz"]),
        ("HTTPServer", ["HTTP", "Server"]),
        ("parseJSON", ["parse", "JSON"]),
        ("version2Update", ["version2", "Update"]),
        ("snake_case-and kebab", ["snake", "case", "and", "kebab"]),
        ("CONSTANT_VALUE", ["CONSTANT", "VALUE"]),
        ("  --  ", []),
        ("naïveCafé", ["naïve", "Café"]),
    ])
    func wordsSplitIdentifiersAndPhrases(text: String, words: [String]) {
        #expect(C.words(text) == words)
    }

    @Test func identifierCasesFromAnyStyle() {
        for text in ["user id count", "userIdCount", "UserIdCount", "user_id_count", "user-id-count", "USER_ID_COUNT", "User ID count"] {
            #expect(C.camel(text) == "userIdCount", "\(text)")
            #expect(C.pascal(text) == "UserIdCount", "\(text)")
            #expect(C.snake(text) == "user_id_count", "\(text)")
            #expect(C.kebab(text) == "user-id-count", "\(text)")
            #expect(C.constant(text) == "USER_ID_COUNT", "\(text)")
        }
    }

    @Test func identifierCasesWorkLineByLine() {
        #expect(C.snake("First Name\n  lastName  \n\n") == "first_name\n  last_name  \n\n")
        #expect(C.camel("a b\r\nc d\r\n") == "aB\r\ncD\r\n")
        #expect(C.kebab("") == "")
        #expect(C.pascal("---") == "---")
        #expect(C.camel("HTTPServer") == "httpServer")
    }

    @Test(arguments: [
        ("Crème Brûlée Recipe", "creme-brulee-recipe"),
        ("  Hello, World!  ", "hello-world"),
        ("Don't Stop Me Now", "dont-stop-me-now"),
        ("Straße & Æsir — Øresund", "strasse-aesir-oresund"),
        ("I ❤️ Swift 🚀 6.0", "i-swift-6-0"),
        ("Привет мир", "privet-mir"),
        ("already-a-slug", "already-a-slug"),
        ("snake_case_Name", "snake-case-name"),
        ("Don’t Panic", "dont-panic"),
        // Line by line, as the other code cases: line breaks and a final newline stay.
        ("First Line!\r\nSecond — Line\r\n", "first-line\r\nsecond-line\r\n"),
        ("tab\tseparated\n\n🎉\nend", "tab-separated\n\n\nend"),
    ])
    func slug(text: String, expected: String) {
        #expect(CaseTransforms.slug(text) == expected)
    }

    /// Only emoji, only symbols, or nothing at all leaves no slug, and the tool changes nothing.
    @Test(arguments: ["🍮🎉", "!!! ---", "", "   ", "\n🎉\n"])
    func slugOfNothing(text: String) {
        #expect(CaseTransforms.slug(text) == nil)
        #expect(TextTool.slug.apply(to: text) == text)
    }

    /// Very long lines slug in about linear time. ICU's Any-Latin on a whole line of
    /// accented Latin took 2 s at 600 KB and 35 s at 2.6 MB, measured. Alone this takes
    /// about 1.6 s; the bound is loose because the full suite runs in parallel.
    @Test(.timeLimit(.minutes(1))) func longLinesStayQuick() {
        let started = ContinuousClock.now
        let words = CaseTransforms.slug(String(repeating: "Crème Brûlée ", count: 150_000))  // 2.3 MB, one line
        let oneWord = CaseTransforms.slug(String(repeating: "é", count: 1_000_000))  // 2 MB, no spaces
        #expect(ContinuousClock.now - started < .seconds(20))
        #expect(words?.hasPrefix("creme-brulee-creme-brulee") == true)
        #expect(words?.contains("--") == false)
        // A long word is cut into pieces for ICU, and stays one word.
        #expect(oneWord == String(repeating: "e", count: 1_000_000))
        #expect(CaseTransforms.slug(String(repeating: "д", count: 1_000)) == String(repeating: "d", count: 1_000))
    }

    @Test func slugIsOnTheCodeCaseWheel() {
        #expect(TextGroup.codeCase.wedges.last == .tool(.slug))
        #expect(TextTool.slug.apply(to: String(repeating: "Ünïcode Text ", count: 20_000))?.hasPrefix("unicode-text-unicode") == true)
    }
}
