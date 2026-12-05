//
//  LogExport.swift
//  CmTrace
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Formats log entries as CSV (export) and TSV (clipboard)
nonisolated enum LogExport {
    static let csvHeader = ["Severity", "Timestamp", "Component", "Thread", "Context", "File", "Message"]

    /// Display name of a severity
    static func severityName(_ level: LogLevel) -> String {
        switch level {
        case .information: "Information"
        case .warning: "Warning"
        case .error: "Error"
        case .unknown: "Unknown"
        }
    }

    /// `yyyy-MM-dd HH:mm:ss.SSS` in the given time zone; empty for entries without timestamp
    static func timestampText(_ date: Date?, timeZone: TimeZone = .current) -> String {
        guard let date else { return "" }
        return date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: timeZone,
            calendar: Calendar(identifier: .gregorian)))
    }

    private static func fields(_ item: LogItem, timeZone: TimeZone) -> [String] {
        [severityName(item.logLevel),
         timestampText(item.timestamp, timeZone: timeZone),
         item.component ?? "",
         item.threadId.map(String.init) ?? "",
         item.context ?? "",
         item.source.lastPathComponent,
         item.message]
    }

    /// RFC 4180 quoting: fields containing a comma, quote or line break are quoted, quotes are doubled
    static func csvField(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// A CSV document with header row; lines end with CRLF
    static func csv(_ items: [LogItem], timeZone: TimeZone = .current) -> String {
        var lines = [csvHeader.joined(separator: ",")]
        lines.reserveCapacity(items.count + 1)
        for item in items {
            lines.append(fields(item, timeZone: timeZone).map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// One tab-separated line per entry without header. Tabs and line breaks inside fields become spaces.
    static func tsv(_ items: [LogItem], timeZone: TimeZone = .current) -> String {
        items.map { item in
            fields(item, timeZone: timeZone).map { field in
                String(field.map { $0 == "\t" || $0.isNewline ? " " : $0 })
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

/// The CSV file written by the export
struct CSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]

    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
