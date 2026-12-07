//
//  LogEntry.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

public struct LogEntry: Sendable, Hashable {
    public enum Severity: Int, Sendable, Hashable {
        case unknown = 0
        case information
        case warning
        case error
    }
    
    init(_ message:String,
         threadId:Int?,
         timestamp:Date?,
         component:String?,
         logLevel level:Severity,
         logFile file:String? = nil,
         context:String? = nil) {
        self.message = message
        self.timestamp = timestamp
        self.threadId = threadId
        self.component = component
        self.logLevel = level
        self.context = context
        self.file = file
    }
    
    init(_ message: String) {
        self.init(message,
                  threadId: 0,
                  timestamp: nil,
                  component: nil,
                  logLevel: .information
        )
    }
    
    init(_ message: String.SubSequence) {
        self.init(String(message),
                  threadId: 0,
                  timestamp: nil,
                  component: nil,
                  logLevel: .information
        )
    }
    
    /// `nil` if the entry has no timestamp or it could not be parsed
    public var timestamp:Date?
    public var threadId:Int?
    public var message:String
    public var component:String?
    public var logLevel:Severity
    public var file:String?
    public var context:String?
    
}

extension LogEntry.Severity: CustomStringConvertible {
    /// Display name of the severity
    public var description: String {
        switch self {
        case .information: "Information"
        case .warning: "Warning"
        case .error: "Error"
        case .unknown: "N/A"
        }
    }
}
