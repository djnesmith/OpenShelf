import Foundation

/// Smart actions: what a selection is, read from the text alone (no network), and the
/// tool that fits it, which the text wheel puts first.
enum SmartActions {
    /// Longer selections aren't looked at: they are documents, not values.
    static let maxLength = 100_000

    /// The tool for `text`, or nil when it is nothing in particular. Checked in this
    /// order, so text that is two things gets the more specific one: a JWT is also
    /// three Base64 parts. `dataFormat` is the text's, when the caller has it already.
    static func tool(for text: String, dataFormat: DataTextFormat?? = nil) -> TextTool? {
        guard text.utf8.count <= maxLength else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if CodeTransforms.readJWT(trimmed) != nil { return .jwt }
        if (dataFormat ?? TextSniffer.dataFormat(of: trimmed)) == .json { return .reindent }
        // The rest are one-line values.
        guard !trimmed.contains(where: \.isNewline) else { return nil }
        if isPercentEncoded(trimmed) { return .decodeURL }
        if isDate(trimmed) { return .convertDate }
        if Cron.parse(trimmed) != nil { return .cron }
        if ZonedTime.parse(trimmed) != nil { return .localTime }
        if UnitValue.parse(trimmed) != nil { return .convertUnits }
        if isBase64(trimmed) { return .decodeBase64 }
        return nil
    }

    /// "%20"-style escapes that decode to something else.
    static func isPercentEncoded(_ text: String) -> Bool {
        guard text.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil,
              case .success(let decoded) = CodeTransforms.decodeChecked(text, from: .url) else { return false }
        return decoded != text
    }

    /// A Unix time (9 to 13 digits: seconds or milliseconds) or an ISO 8601 date, the two
    /// the Dates tool turns into each other.
    static func isDate(_ text: String) -> Bool {
        if text.range(of: #"^\d{9,13}$"#, options: .regularExpression) != nil { return true }
        guard text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}"#, options: .regularExpression) != nil else { return false }
        return FormatTransforms.convertDate(text) != text
    }

    /// Base64 strict enough not to catch words: 16 or more characters of its alphabet,
    /// a length a whole number of bytes, a digit or symbol among them, and decoding to
    /// readable UTF-8 text.
    static func isBase64(_ text: String) -> Bool {
        guard text.count >= 16,
              text.range(of: #"^[A-Za-z0-9+/_-]+={0,2}$"#, options: .regularExpression) != nil,
              text.count % 4 != 1,
              text.contains(where: { $0.isNumber || "+/=_-".contains($0) }),
              case .success(let decoded) = CodeTransforms.decodeChecked(text, from: .base64),
              !decoded.isEmpty else { return false }
        let readable = decoded.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || "\n\r\t".unicodeScalars.contains($0) }
        return readable.count == decoded.unicodeScalars.count
    }
}

// MARK: - Cron

/// A five-field cron line (minute hour day-of-month month day-of-week), said in words
/// with its next runs. Numbers, `*`, lists, ranges and steps; month and day names.
struct Cron: Equatable {
    var minutes: Set<Int>
    var hours: Set<Int>
    var days: Set<Int>
    var months: Set<Int>
    var weekdays: Set<Int>
    /// Whether the day-of-month and day-of-week fields were `*` (cron's either-or rule).
    var anyDay: Bool
    var anyWeekday: Bool
    var fields: [String]

    /// What a line needs to be read as cron.
    static let notCron = "Cron is five fields: minute, hour, day of month, month, day of week"

    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static func parse(_ text: String) -> Cron? {
        let fields = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5,
              let minutes = values(fields[0], 0...59, names: []),
              let hours = values(fields[1], 0...23, names: []),
              let days = values(fields[2], 1...31, names: []),
              let months = values(fields[3], 1...12, names: monthNames, nameBase: 1),
              var weekdays = values(fields[4], 0...7, names: dayNames) else { return nil }
        // 7 is Sunday too.
        if weekdays.remove(7) != nil { weekdays.insert(0) }
        return Cron(minutes: minutes, hours: hours, days: days, months: months, weekdays: weekdays,
                    anyDay: fields[2].hasPrefix("*"), anyWeekday: fields[4].hasPrefix("*"), fields: fields)
    }

    /// One field's values, or nil when any part of it isn't cron.
    private static func values(_ field: String, _ range: ClosedRange<Int>, names: [String], nameBase: Int = 0) -> Set<Int>? {
        var result: Set<Int> = []
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count <= 2 else { return nil }
            var step = 1
            if pieces.count == 2 {
                guard let parsed = Int(pieces[1]), parsed > 0 else { return nil }
                step = parsed
            }
            let span: ClosedRange<Int>
            if pieces[0] == "*" {
                span = range
            } else {
                let ends = pieces[0].split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count <= 2, let low = number(ends[0], names, nameBase),
                      let high = ends.count == 2 ? number(ends[1], names, nameBase) : (pieces.count == 2 ? range.upperBound : low),
                      range.contains(low), range.contains(high), low <= high else { return nil }
                span = low...high
            }
            result.formUnion(stride(from: span.lowerBound, through: span.upperBound, by: step))
        }
        return result
    }

    private static func number(_ text: Substring, _ names: [String], _ base: Int) -> Int? {
        if let value = Int(text), text.allSatisfy(\.isASCII) { return value }
        return names.firstIndex(of: text.lowercased()).map { $0 + base }
    }

    func matches(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.minute, .hour, .day, .month, .weekday], from: date)
        guard let minute = parts.minute, let hour = parts.hour, let day = parts.day, let month = parts.month, let weekday = parts.weekday else { return false }
        guard minutes.contains(minute), hours.contains(hour), months.contains(month) else { return false }
        let dayMatches = days.contains(day), weekdayMatches = weekdays.contains(weekday - 1)
        // Both restricted: either one will do, as cron has it.
        if !anyDay, !anyWeekday { return dayMatches || weekdayMatches }
        return dayMatches && weekdayMatches
    }

    /// The next `count` times it runs after `start`, looking up to about four years ahead
    /// (so "Feb 29" is found).
    func nextRuns(after start: Date, count: Int, calendar: Calendar) -> [Date] {
        guard var minute = calendar.dateInterval(of: .minute, for: start)?.end else { return [] }
        var runs: [Date] = []
        let limit = calendar.date(byAdding: .year, value: 4, to: start) ?? start
        while runs.count < count, minute <= limit {
            // Skip whole days that can't match, so a rare day stays quick to find.
            if !dayCanMatch(minute, calendar: calendar) {
                guard let next = calendar.dateInterval(of: .day, for: minute)?.end else { break }
                minute = next
                continue
            }
            // The hour repeated when clocks go back runs once, as cron runs it.
            if matches(minute, calendar: calendar), runs.last.map({ !sameWallClock($0, minute, calendar: calendar) }) ?? true {
                runs.append(minute)
            }
            minute = calendar.date(byAdding: .minute, value: 1, to: minute) ?? limit.addingTimeInterval(1)
        }
        return runs
    }

    private func sameWallClock(_ a: Date, _ b: Date, calendar: Calendar) -> Bool {
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        return calendar.dateComponents(fields, from: a) == calendar.dateComponents(fields, from: b)
    }

    private func dayCanMatch(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.day, .month, .weekday], from: date)
        guard let day = parts.day, let month = parts.month, let weekday = parts.weekday, months.contains(month) else { return false }
        if !anyDay, !anyWeekday { return days.contains(day) || weekdays.contains(weekday - 1) }
        return days.contains(day) && weekdays.contains(weekday - 1)
    }

    /// "Minute 0, hour 9, Monday to Friday", from the fields as written.
    var summary: String {
        var parts: [String] = []
        parts.append(fields[0] == "*" ? "every minute" : "minute \(describe(minutes))")
        if fields[1] != "*" { parts.append("hour \(describe(hours))") }
        let weekday = weekdays.sorted().map { Self.dayNames[$0].capitalized }.joined(separator: ", ")
        // Both restricted means either one, so the summary says "or".
        let either = !anyDay && !anyWeekday
        if fields[2] != "*" { parts.append("day \(describe(days))" + (either ? " or \(weekday)" : "")) }
        if fields[3] != "*" { parts.append(months.sorted().map { Self.monthNames[$0 - 1].capitalized }.joined(separator: ", ")) }
        if fields[4] != "*", !either { parts.append(weekday) }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func describe(_ values: Set<Int>) -> String {
        let sorted = values.sorted()
        return sorted.count > 6 ? "\(sorted.prefix(3).map(String.init).joined(separator: ", ")) … (\(sorted.count) in all)" : sorted.map(String.init).joined(separator: ", ")
    }

    /// The toast: what it means and when it runs next, on this Mac's clock.
    func report(after now: Date = .now, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE MMM d, HH:mm"
        let runs = nextRuns(after: now, count: 3, calendar: calendar).map(formatter.string)
        return runs.isEmpty ? "\(summary). Never runs." : "\(summary). Next: \(runs.joined(separator: "; "))"
    }
}

// MARK: - Time in a time zone

/// "3pm PST", "14:30 UTC", "9:05 am Europe/Paris": a time of day in a named zone, to
/// show on this Mac's clock. Abbreviations are their fixed offsets (EST is always
/// UTC−5, EDT UTC−4), so what was written is what is converted.
struct ZonedTime: Equatable {
    var hour: Int
    var minute: Int
    var zone: TimeZone

    /// Minutes from UTC. IST is India's.
    static let offsets: [String: Int] = [
        "UTC": 0, "GMT": 0, "Z": 0,
        "EST": -300, "EDT": -240, "CST": -360, "CDT": -300, "MST": -420, "MDT": -360, "PST": -480, "PDT": -420,
        "AKST": -540, "AKDT": -480, "HST": -600,
        "BST": 60, "CET": 60, "CEST": 120, "EET": 120, "EEST": 180, "IST": 330, "JST": 540, "AEST": 600, "AEDT": 660,
    ]

    static func parse(_ text: String) -> ZonedTime? {
        let pattern = #"^(\d{1,2})(?::(\d{2}))?\s*([AaPp]\.?[Mm]\.?)?\s+([A-Za-z]{1,4}|[A-Za-z]+/[A-Za-z_]+(?:/[A-Za-z_]+)?)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              var hour = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }) else { return nil }
        let minute = Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) } ?? 0
        let meridiem = Range(match.range(at: 3), in: text).map { text[$0].lowercased().filter(\.isLetter) }
        guard let zoneRange = Range(match.range(at: 4), in: text), minute < 60 else { return nil }
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (meridiem == "pm" ? 12 : 0)
        } else if Range(match.range(at: 2), in: text) == nil {
            // "15 UTC" is too thin; a bare hour needs am or pm.
            return nil
        }
        guard hour < 24 else { return nil }
        let name = String(text[zoneRange])
        let zone: TimeZone?
        if let offset = offsets[name.uppercased()] {
            zone = TimeZone(secondsFromGMT: offset * 60)
        } else {
            zone = name.contains("/") ? TimeZone(identifier: name) : nil
        }
        guard let zone else { return nil }
        return ZonedTime(hour: hour, minute: minute, zone: zone)
    }

    /// The same moment on `local`'s clock, on `day` in the written zone: "9:00 AM EST",
    /// with ", next day" or ", day before" when the date differs there.
    func converted(to local: TimeZone = .current, on day: Date = .now) -> String {
        var source = Calendar(identifier: .gregorian)
        source.timeZone = zone
        var parts = source.dateComponents([.year, .month, .day], from: day)
        parts.hour = hour
        parts.minute = minute
        guard let moment = source.date(from: parts) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = local
        formatter.dateFormat = "h:mm a zzz"
        let time = formatter.string(from: moment)
        // The date as written there, against the date it falls on here.
        var here = Calendar(identifier: .gregorian)
        here.timeZone = local
        let there = source.dateComponents([.year, .month, .day], from: moment)
        let landed = here.dateComponents([.year, .month, .day], from: moment)
        let thereDay = (there.year ?? 0, there.month ?? 0, there.day ?? 0)
        let localDay = (landed.year ?? 0, landed.month ?? 0, landed.day ?? 0)
        if localDay == thereDay { return time }
        return localDay > thereDay ? "\(time), next day" : "\(time), day before"
    }
}

// MARK: - Units

/// "5 km", "70°F", "2.5 lb": a number and a unit, to show in the other system
/// (metric to US and back). Foundation does the arithmetic.
struct UnitValue {
    var value: Double
    var unit: Dimension
    var target: Dimension

    /// Spelling → (unit, the unit it converts to).
    static let units: [String: (Dimension, Dimension)] = [
        "km": (UnitLength.kilometers, UnitLength.miles), "mi": (UnitLength.miles, UnitLength.kilometers),
        "miles": (UnitLength.miles, UnitLength.kilometers), "mile": (UnitLength.miles, UnitLength.kilometers),
        "m": (UnitLength.meters, UnitLength.feet), "ft": (UnitLength.feet, UnitLength.meters), "feet": (UnitLength.feet, UnitLength.meters),
        "cm": (UnitLength.centimeters, UnitLength.inches), "mm": (UnitLength.millimeters, UnitLength.inches),
        "in": (UnitLength.inches, UnitLength.centimeters), "inches": (UnitLength.inches, UnitLength.centimeters),
        "kg": (UnitMass.kilograms, UnitMass.pounds), "lb": (UnitMass.pounds, UnitMass.kilograms), "lbs": (UnitMass.pounds, UnitMass.kilograms),
        "g": (UnitMass.grams, UnitMass.ounces), "oz": (UnitMass.ounces, UnitMass.grams),
        "°c": (UnitTemperature.celsius, UnitTemperature.fahrenheit), "c": (UnitTemperature.celsius, UnitTemperature.fahrenheit),
        "°f": (UnitTemperature.fahrenheit, UnitTemperature.celsius), "f": (UnitTemperature.fahrenheit, UnitTemperature.celsius),
        "l": (UnitVolume.liters, UnitVolume.gallons), "gal": (UnitVolume.gallons, UnitVolume.liters),
        "ml": (UnitVolume.milliliters, UnitVolume.fluidOunces), "fl oz": (UnitVolume.fluidOunces, UnitVolume.milliliters),
        "km/h": (UnitSpeed.kilometersPerHour, UnitSpeed.milesPerHour), "kph": (UnitSpeed.kilometersPerHour, UnitSpeed.milesPerHour),
        "mph": (UnitSpeed.milesPerHour, UnitSpeed.kilometersPerHour),
    ]

    /// How each target unit is written.
    static func symbol(_ unit: Dimension) -> String {
        switch unit {
        case UnitTemperature.celsius: "°C"
        case UnitTemperature.fahrenheit: "°F"
        case UnitVolume.gallons: "gal"
        case UnitVolume.fluidOunces: "fl oz"
        case UnitVolume.liters: "L"
        case UnitVolume.milliliters: "mL"
        case UnitSpeed.kilometersPerHour: "km/h"
        default: unit.symbol
        }
    }

    static func parse(_ text: String) -> UnitValue? {
        guard let regex = try? NSRegularExpression(pattern: #"^(-?\d+(?:\.\d+)?)\s*(°?[A-Za-z]+(?: oz|/h)?)$"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let number = Range(match.range(at: 1), in: text).flatMap({ Double(text[$0]) }), number.isFinite,
              let name = Range(match.range(at: 2), in: text).map({ text[$0].lowercased() }),
              let (unit, target) = units[name] else { return nil }
        // A bare "C" or "F" only with a degree sign or right after the number: "5 f" is not a temperature.
        if ["c", "f"].contains(name), text.contains(" ") { return nil }
        return UnitValue(value: number, unit: unit, target: target)
    }

    /// "3.11 mi": at most two decimals, none when whole.
    var converted: String {
        let result = Measurement(value: value, unit: unit).converted(to: target).value
        let rounded = (result * 100).rounded() / 100
        // "%.0f", not Int(): a 20-digit number is past Int.max.
        let number = rounded == rounded.rounded() ? String(format: "%.0f", rounded) : String(format: "%.2f", rounded).replacingOccurrences(of: #"0$"#, with: "", options: .regularExpression)
        return "\(number) \(Self.symbol(target))"
    }
}
