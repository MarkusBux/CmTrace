//
//  Timestamp.swift
//  CmTraceParser
//

import Foundation

/// Fast parser for the fixed timestamp formats found in CM logs.
///
/// This replaces a `DateFormatter` per line, which is by far the most expensive part of parsing.
enum Timestamp {

    /// Parses `MM-dd-yyyy` (also `MM/dd/yyyy` and `MM/dd/yy`) and `HH:mm:ss[.fraction]` into a `Date`.
    ///
    /// - Parameters:
    ///   - date: date in the format `MM-dd-yyyy`; `/` is accepted as separator and a two-digit year is read as 20yy (70-99: 19yy)
    ///   - time: time in the format `HH:mm:ss` followed by an optional fraction of a second (any number of digits)
    ///   - minuteOffsetToUtc: the offset of the log's time zone as written in the log (minutes, positive values are west of UTC,
    ///     e.g. `-60` for UTC+1). `nil` interprets the value in the current time zone.
    ///   - calendar: calendar used when no offset is given
    static func parse(date: Substring, time: Substring, minuteOffsetToUtc offset: Int?, calendar: Calendar) -> Date? {
        guard let d = parseDate(date), let t = parseTime(time) else { return nil }
        return makeDate(d, t, minuteOffsetToUtc: offset, calendar: calendar)
    }

    /// Parses a date with a textual month, e.g. `Sep 14 2026` (`month` = `Sep`, `day` = `14`, `year` = `2026`) and a time.
    /// English month names only; the time zone is always the current one.
    static func parse(monthName: Substring, day: Substring, year: Substring, time: Substring, calendar: Calendar) -> Date? {
        guard let month = monthNames.firstIndex(where: { monthName.lowercased() == $0 }),
              let day = Int(day), (1...31).contains(day), let year = Int(year),
              let t = parseTime(time) else { return nil }
        return makeDate((year, month + 1, day), t, minuteOffsetToUtc: nil, calendar: calendar)
    }

    /// Builds a date from components in the given calendar's time zone. Out-of-range days roll over into the next month.
    static func make(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, millisecond: Int, calendar: Calendar) -> Date? {
        makeDate((year, month, day), (hour, minute, second, millisecond * 1_000_000), minuteOffsetToUtc: nil, calendar: calendar)
    }

    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    private static func makeDate(_ d: (year: Int, month: Int, day: Int),
                                 _ t: (hour: Int, minute: Int, second: Int, nanosecond: Int),
                                 minuteOffsetToUtc offset: Int?, calendar: Calendar) -> Date? {
        if let offset {
            let days = daysFromCivil(year: d.year, month: d.month, day: d.day)
            let seconds = days * 86_400 + t.hour * 3_600 + t.minute * 60 + t.second + offset * 60
            return Date(timeIntervalSince1970: Double(seconds) + Double(t.nanosecond) / 1_000_000_000)
        }

        let components = DateComponents(year: d.year, month: d.month, day: d.day,
                                        hour: t.hour, minute: t.minute, second: t.second, nanosecond: t.nanosecond)
        return calendar.date(from: components)
    }

    /// Splits a trailing `[-+]d{1,3}` offset off a time string such as `01:03:34.174-60`.
    static func splitOffset(_ time: Substring) -> (time: Substring, offset: Int?) {
        guard let signIndex = time.lastIndex(where: { $0 == "-" || $0 == "+" }), signIndex != time.startIndex else {
            return (time, nil)
        }
        let digits = time[time.index(after: signIndex)...]
        guard (1...3).contains(digits.count), digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
              let value = Int(digits) else {
            return (time, nil)
        }
        return (time[..<signIndex], time[signIndex] == "-" ? -value : value)
    }

    private static func parseDate(_ s: Substring) -> (year: Int, month: Int, day: Int)? {
        let parts = s.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == "/" })
        guard parts.count == 3,
              let month = Int(parts[0]), let day = Int(parts[1]), var year = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        if parts[2].count <= 2 { year += year < 70 ? 2000 : 1900 }
        return (year, month, day)
    }

    private static func parseTime(_ s: Substring) -> (hour: Int, minute: Int, second: Int, nanosecond: Int)? {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }

        let secondParts = parts[2].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let second = Int(secondParts[0]), (0...60).contains(second) else { return nil }

        var nanosecond = 0
        if secondParts.count == 2 {
            // Normalize the fraction to exactly nine digits.
            var digits = 0
            for ch in secondParts[1].prefix(9) {
                guard let v = ch.wholeNumberValue, ch.isASCII else { return nil }
                nanosecond = nanosecond * 10 + v
                digits += 1
            }
            for _ in digits..<9 { nanosecond *= 10 }
        }
        return (hour, minute, second, nanosecond)
    }

    /// Days since 1970-01-01 in the proleptic Gregorian calendar.
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
