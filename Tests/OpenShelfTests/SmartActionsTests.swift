import Foundation
import Testing
@testable import OpenShelf

/// Smart actions: what a selection is, and the tool that goes first on the text wheel.
struct SmartActionsTests {
    static let jwt = [#"{"alg":"HS256","typ":"JWT"}"#, #"{"sub":"42"}"#]
        .map { Data($0.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") }
        .joined(separator: ".") + ".c2ln"

    @Test(arguments: [
        (jwt, TextTool.jwt),
        ("Bearer \(jwt)", .jwt),
        (#"{"a": 1, "b": [true]}"#, .reindent),
        ("[1, 2, 3]\n", .reindent),
        ("{\n  \"multi\": \"line\"\n}", .reindent),
        ("caf%C3%A9%20au%20lait", .decodeURL),
        ("1700000000", .convertDate),
        ("1700000000123", .convertDate),
        ("2026-12-13T09:30:00Z", .convertDate),
        ("*/15 9-17 * * mon-fri", .cron),
        ("0 0 31 2 *", .cron),
        ("3pm PST", .localTime),
        ("14:30 UTC", .localTime),
        ("9:05 a.m. Europe/Paris", .localTime),
        ("5 km", .convertUnits),
        ("70°F", .convertUnits),
        ("2.5 lb", .convertUnits),
        ("aGVsbG8gd29ybGQgZnJvbSBPcGVuU2hlbGY=", .decodeBase64),
        ("  T3BlblNoZWxmIHJ1bGVz  ", .decodeBase64),
    ])
    func recognizes(text: String, tool: TextTool) {
        #expect(SmartActions.tool(for: text) == tool)
    }

    /// Text that is nothing in particular, or looks like one thing but isn't.
    @Test(arguments: [
        "", "   \n\t ", "hello world",
        // A JSON number is valid JSON, but only objects and arrays are formatted, and 42 is no date.
        "42", "\"just a string\"",
        // Three dotted parts that aren't a JWT: a version, a host, a sentence.
        "1.2.3", "a.b.c", "www.example.com",
        // Five words that aren't cron, and cron with values out of range.
        "I am a good boy", "60 * * * *", "* 24 * * *", "*/0 * * * *", "1-2-3 * * * *",
        // Not quite a time, or not a zone this knows.
        "15 UTC", "13pm PST", "12:60 UTC", "3pm Mars/Base", "3pm XYZ",
        // Units it doesn't know, or a bare C or F after a space ("5 f" is not a temperature).
        "5 parsecs", "5 f",
        // Base64's alphabet, but a word, an identifier, a hex digest, or bytes that aren't text.
        "ThisIsJustACamelCaseIdentifier", "abcdefghijklmnop",
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "//////////////////8=",
        // Valid UTF-8, but control characters (bytes 0 to 15), not text.
        "AAECAwQFBgcICQoLDA0ODw==",
        // Real Base64, but too short to tell from a word ("hi", "Hello").
        "aGk=", "SGVsbG8=",
        // Letters only: real Base64 of "the the cat the", but just as likely an id, so left alone.
        "dGhlIHRoZSBjYXQgdGhl",
        // Too short for a Unix time, and percent signs that encode nothing.
        "12345678", "50% off",
        // Two lines of one-line values: a crontab, encoded lines.
        "5 km\n3pm PST", "0 9 * * *\n0 10 * * *", "a%20b\nc%20d",
    ])
    func recognizesNothing(text: String) {
        #expect(SmartActions.tool(for: text) == nil)
    }

    /// A selection over 100 KB isn't looked at, even when it is JSON.
    @Test func largeSelectionsAreLeftAlone() {
        let small = "[" + Array(repeating: "1", count: 1_000).joined(separator: ",") + "]"
        let large = "[" + Array(repeating: "1", count: 60_000).joined(separator: ",") + "]"
        #expect(SmartActions.tool(for: small) == .reindent)
        #expect(SmartActions.tool(for: large) == nil)
    }

    // MARK: - On the wheel

    static func context(_ text: String, canUndo: Bool = false) -> TextContext {
        TextContext(text: text, hasRichText: false, canUndo: canUndo)
    }

    static func commands(_ context: TextContext, recent: [TextTool] = [], favorites: [TextTool] = []) -> [TextCommand] {
        TextWheel.items(for: context, recent: recent, favorites: favorites).compactMap { item in
            if case .text(let command) = item.command { command } else { nil }
        }
    }

    @Test func theSmartActionComesFirstOnce() {
        let json = Self.commands(Self.context(#"{"a":1}"#, canUndo: true))
        #expect(json.first == .tool(.reindent))
        #expect(json.filter { $0 == .tool(.reindent) }.count == 1)
        #expect(json[1] == .undo)
        // A recent tool that is also the smart action isn't shown twice.
        let jwt = Self.commands(Self.context(Self.jwt), recent: [.jwt, .sortAZ])
        #expect(jwt.prefix(2) == [.tool(.jwt), .tool(.sortAZ)])
        #expect(jwt.filter { $0 == .tool(.jwt) }.count == 1)
        // Plain text has no smart action: Edit comes first, as before.
        #expect(Self.commands(Self.context("hello")).first == .edit)
    }

    /// The fullest first page (smart action, Undo, Re-indent, Convert, four favourites, three
    /// recent) still fits one wheel without paging; the defaults give way too.
    @Test func theFirstPageNeverPages() {
        var context = Self.context("5 km", canUndo: true)
        context.codeExtension = "json"
        context.dataFormat = .yaml
        for favorites in [[], [TextTool.sortAZ, .upperCase, .lowerCase, .titleCase]] {
            let commands = Self.commands(context, recent: [.md5, .shuffleLines, .snakeCase], favorites: favorites)
            #expect(commands.count <= WheelPaging.slotCount)
            #expect(commands.first == .tool(.convertUnits))
            #expect(commands.last == .open(.more))
            #expect(commands.contains(.undo))
        }
    }

    @Test func newToolsAreOnTheirWheels() {
        #expect(TextGroup.code.wedges.contains(.tool(.cron)))
        #expect(TextGroup.format.wedges.suffix(2) == [.tool(.convertUnits), .tool(.localTime)])
        #expect(TextGroup.format.wedges.count + 1 <= WheelPaging.slotCount)
        #expect(TextGroup.code.wedges.count + 1 <= WheelPaging.slotCount)
    }

    // MARK: - Units

    @Test(arguments: [
        ("5 km", "3.11 mi"), ("1 mi", "1.61 km"), ("100 °C", "212 °F"), ("70°F", "21.11 °C"),
        ("-40 °C", "-40 °F"), ("2.5 lb", "1.13 kg"), ("1 gal", "3.79 L"), ("60 mph", "96.56 km/h"),
        ("10 in", "25.4 cm"), ("500 g", "17.64 oz"), ("12 fl oz", "354.88 mL"),
        // A selection with spaces or a line break around the value.
        ("  5 km\n", "3.11 mi"),
    ])
    func convertsUnits(text: String, expected: String) {
        #expect(TextTool.convertUnits.apply(to: text) == expected)
    }

    @Test func unitsLeaveOtherTextAlone() {
        #expect(TextTool.convertUnits.apply(to: "5 parsecs") == "5 parsecs")
        #expect(TextTool.convertUnits.apply(to: "") == "")
    }

    /// A number past what an Int holds converts without crashing.
    @Test func unitsTakeHugeNumbers() {
        #expect(SmartActions.tool(for: "99999999999999999999 km") == .convertUnits)
        let result = TextTool.convertUnits.apply(to: "99999999999999999999 km")
        #expect(result?.hasPrefix("6213711922373") == true)
        #expect(result?.hasSuffix(" mi") == true)
    }

    /// The snippets wheel skips detection: it has no first page to put a tool on.
    @Test func snippetsSkipDetection() {
        #expect(TextContext(text: "5 km", hasRichText: false, canUndo: false).smart == .convertUnits)
        #expect(TextContext(text: "5 km", hasRichText: false, canUndo: false, detects: false).smart == nil)
    }

    @Test func localTimeLeavesOtherTextAlone() {
        #expect(TextTool.localTime.apply(to: "lunch at noon") == "lunch at noon")
        #expect(TextTool.localTime.apply(to: "25:00 UTC") == "25:00 UTC")
    }

    // MARK: - Time zones

    static let newYork = TimeZone(identifier: "America/New_York")!
    /// 2026-12-13 noon UTC: a winter day, EST.
    static let day = Date(timeIntervalSince1970: 1_797_163_200)

    @Test(arguments: [
        ("3pm PST", "6:00 PM EST"),
        ("14:30 UTC", "9:30 AM EST"),
        ("9:05 a.m. Europe/Paris", "3:05 AM EST"),
        // A fixed offset: EDT is UTC−4 even in December.
        ("12pm EDT", "11:00 AM EST"),
        // India is UTC+5:30.
        ("12:00 IST", "1:30 AM EST"),
        ("12am UTC", "7:00 PM EST, day before"),
        ("11pm PST", "2:00 AM EST, next day"),
    ])
    func convertsTimes(text: String, expected: String) throws {
        let time = try #require(ZonedTime.parse(text))
        #expect(time.converted(to: Self.newYork, on: Self.day) == expected)
    }

    // MARK: - Cron

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar
    }

    /// Sunday 2026-12-13 09:12 in New York.
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 9, minute: 12))!

    static func runs(_ line: String, count: Int = 3) throws -> [DateComponents] {
        let cron = try #require(Cron.parse(line))
        return cron.nextRuns(after: now, count: count, calendar: calendar).map {
            calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0)
        }
    }

    static func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, year: Int = 2026) -> DateComponents {
        DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
    }

    @Test func nextRuns() throws {
        // Weekdays at 9:00: Sunday's has passed, so Monday, Tuesday, Wednesday.
        #expect(try Self.runs("0 9 * * 1-5") == [Self.at(12, 14, 9, 0), Self.at(12, 15, 9, 0), Self.at(12, 16, 9, 0)])
        #expect(try Self.runs("*/15 * * * *") == [Self.at(12, 13, 9, 15), Self.at(12, 13, 9, 30), Self.at(12, 13, 9, 45)])
        // Day and weekday both set: either will do (the 15th, or a Friday).
        #expect(try Self.runs("0 0 15 * fri") == [Self.at(12, 15, 0, 0), Self.at(12, 18, 0, 0), Self.at(12, 25, 0, 0)])
        // 7 is Sunday as well as 0.
        #expect(try Self.runs("30 8 * * 7", count: 1) == [Self.at(12, 20, 8, 30)])
        // Leap day: found years ahead.
        #expect(try Self.runs("0 12 29 feb *", count: 1) == [Self.at(2, 29, 12, 0, year: 2028)])
        // February 31st never comes.
        #expect(try Self.runs("0 0 31 2 *").isEmpty)
        // A step from one value, and a range with a step.
        #expect(try Self.runs("5/15 * * * *") == [Self.at(12, 13, 9, 20), Self.at(12, 13, 9, 35), Self.at(12, 13, 9, 50)])
        #expect(try Self.runs("10-20/5 9 * * *") == [Self.at(12, 13, 9, 15), Self.at(12, 13, 9, 20), Self.at(12, 14, 9, 10)])
        // Names in any case: Friday, New Year's Day.
        #expect(try Self.runs("0 9 * JAN-mar MON-FRI", count: 1) == [Self.at(1, 1, 9, 0, year: 2027)])
        // A day field starting with * counts as unrestricted, as in cronie: odd days AND Mondays.
        #expect(try Self.runs("0 0 */2 * 1") == [Self.at(12, 21, 0, 0), Self.at(1, 11, 0, 0, year: 2027), Self.at(1, 25, 0, 0, year: 2027)])
    }

    /// 1:30 comes twice when New York's clocks go back on Nov 1; it runs once.
    @Test func theRepeatedHourRunsOnce() throws {
        let cron = try #require(Cron.parse("30 1 * * *"))
        let start = try #require(Self.calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12)))
        let runs = cron.nextRuns(after: start, count: 3, calendar: Self.calendar).map {
            Self.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0)
        }
        #expect(runs == [Self.at(11, 1, 1, 30), Self.at(11, 2, 1, 30), Self.at(11, 3, 1, 30)])
    }

    @Test func cronSaysWhatItMeans() throws {
        let weekdays = try #require(Cron.parse("0 9 * * mon-fri"))
        #expect(weekdays.summary == "Minute 0, hour 9, Mon, Tue, Wed, Thu, Fri")
        #expect(weekdays.report(after: Self.now, calendar: Self.calendar)
            == "Minute 0, hour 9, Mon, Tue, Wed, Thu, Fri. Next: Mon Dec 14, 09:00; Tue Dec 15, 09:00; Wed Dec 16, 09:00")
        #expect(try #require(Cron.parse("* * * * *")).summary == "Every minute")
        #expect(try #require(Cron.parse("*/5 * * jan,jul *")).summary == "Minute 0, 5, 10 … (12 in all), Jan, Jul")
        #expect(try #require(Cron.parse("0 0 31 2 *")).report(after: Self.now, calendar: Self.calendar) == "Minute 0, hour 0, day 31, Feb. Never runs.")
        // Both day fields set: either one, so it says "or".
        #expect(try #require(Cron.parse("0 0 15 * fri")).summary == "Minute 0, hour 0, day 15 or Fri")
        #expect(try #require(Cron.parse("0 0 15 jun fri")).summary == "Minute 0, hour 0, day 15 or Fri, Jun")
    }

    @Test func cronIsAReportThatChangesNothing() {
        #expect(TextTool.cron.isReport)
        #expect(TextTool.cron.apply(to: "0 9 * * *") == nil)
        #expect(TextPreview.make(for: .tool(.cron), text: "not cron") == .note(Cron.notCron))
        guard case .note(let note) = TextPreview.make(for: .tool(.cron), text: "0 9 * * *") else {
            Issue.record("expected a note")
            return
        }
        #expect(note.hasPrefix("Minute 0, hour 9. Next: "))
    }
}
