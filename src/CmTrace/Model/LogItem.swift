//
//  LogItem.swift
//  CmTrace
//
//  Created by Markus Bux on 08.12.20.
//

import Foundation
import AppKit
import CmTraceParser

typealias LogLevel = LogEntry.Severity

/// A single log entry as displayed by the app.
///
/// Instances are immutable value types and therefore safe to create on a background task and hand over to the main actor.
nonisolated struct LogItem: Identifiable, Sendable, Hashable {
    /// Assigned sequentially while loading, unique within one `LogViewerModel`
    let id: Int
    let timestamp: Date?
    let message: String
    let component: String?
    let threadId: Int?
    let logLevel: LogLevel
    let context: String?
    /// The file this entry was read from
    let source: URL

    // Precomputed values used for every rendered table cell
    /// The first line of the message, used in the table
    let firstLine: String
    /// `true` if the message looks like an error (used when error highlighting is enabled)
    let isErrorLike: Bool
    /// `true` if the message looks like a warning (used when warning highlighting is enabled)
    let isWarningLike: Bool
    /// Error codes (`0x…`) found in the message
    let errorCodes: [String]

    init(_ entry: LogEntry, id: Int, source: URL) {
        self.init(id: id,
                  timestamp: entry.timestamp,
                  message: entry.message,
                  component: entry.component,
                  threadId: entry.threadId,
                  logLevel: entry.logLevel,
                  context: entry.context,
                  source: source)
    }

    init(id: Int,
         timestamp: Date?,
         message: String,
         component: String? = nil,
         threadId: Int? = nil,
         logLevel: LogLevel = .information,
         context: String? = nil,
         source: URL) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
        self.component = component
        self.threadId = threadId
        self.logLevel = logLevel
        self.context = context
        self.source = source

        firstLine = message.firstLine
        isErrorLike = message.localizedCaseInsensitiveContains("error")
            || message.localizedCaseInsensitiveContains("fail")
        isWarningLike = message.localizedCaseInsensitiveContains("warn")
        errorCodes = ErrorCodeExtractor.codes(in: message)
    }

    // Keys used for sorting
    /// Entries without a timestamp sort behind all others when ascending
    var timestampSortKey: Date { timestamp ?? .distantFuture }
    /// The first line of the message; compared case-insensitively
    var messageSortKey: String { firstLine }
    var componentSortKey: String { component ?? "" }
    var threadIdSortKey: Int { threadId ?? -1 }
    var fileSortKey: String { source.lastPathComponent }
    var logLevelSortKey: Int { logLevel.rawValue }
}

extension String {
    /// The first line of the string
    nonisolated var firstLine: String {
        guard let end = firstIndex(where: \.isNewline) else { return self }
        return String(self[..<end])
    }
}

extension LogEntry.Severity {
    /// Color used to mark entries of this severity, `nil` if the severity is not marked
    var color: NSColor? {
        switch self {
        case .information: .systemBlue
        case .warning: .systemYellow
        case .error: .systemRed
        case .unknown: nil
        }
    }
}
