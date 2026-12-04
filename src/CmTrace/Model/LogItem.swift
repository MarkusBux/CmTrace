//
//  LogEntry.swift
//  CmTrace
//
//  Created by Markus Bux on 08.12.20.
//

import Foundation
import AppKit
import CmTraceParser

/// A single log entry as displayed by the app.
///
/// Instances are immutable and therefore safe to create on a background task and hand over to the main actor.
/// `message`, `timestamp` and `component` stay `@objc dynamic` because the detail view binds to them
/// via `representedObject` in the storyboard.
nonisolated final class LogItem: NSObject, Sendable {
    typealias LogLevel = LogEntry.Severity
    
    @objc dynamic let timestamp: Date?
    @objc dynamic let message: String
    @objc dynamic let component: String?
    let operationId: Int?
    let logLevel: LogLevel
    let source: String?
    
    // Precomputed values used for every rendered table cell
    /// The first line of the message, used in the table
    let firstLine: String
    /// `true` if the message looks like an error (used when error highlighting is enabled)
    let isErrorLike: Bool
    /// `true` if the message looks like a warning (used when warning highlighting is enabled)
    let isWarningLike: Bool
    
    init(_ entry: LogEntry) {
        timestamp = entry.timestamp
        message = entry.message
        component = entry.component
        operationId = entry.threadId
        logLevel = entry.logLevel
        source = entry.file
        
        firstLine = entry.message.firstLine
        isErrorLike = entry.message.localizedCaseInsensitiveContains("error")
            || entry.message.localizedCaseInsensitiveContains("fail")
        isWarningLike = entry.message.localizedCaseInsensitiveContains("warn")
        super.init()
    }

    /// The properties are immutable, so there is no setter. Without this, KVO (used by the detail view bindings)
    /// falls back to a direct ivar setter, which crashes on Swift ivars without an Objective-C type encoding, such as `Date`.
    override class var accessInstanceVariablesDirectly: Bool { false }

    // Keys used for sorting; optional values sort in front of present values
    /// Entries without a timestamp sort behind all others when ascending
    var timestampSortKey: Date { timestamp ?? .distantFuture }
    var componentSortKey: String { component ?? "" }
    var operationIdSortKey: Int { operationId ?? -1 }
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
