//
//  Logger+CmTrace.swift
//  CmTrace
//
//  Created by Markus Bux on 16.12.20.
//

import Foundation
import os

extension Logger {
    private nonisolated static let subsystem = Bundle.main.bundleIdentifier ?? "com.markusbux.CmTrace"
    
    nonisolated static let appDelegate = Logger(subsystem: subsystem, category: "AppDelegate")
    nonisolated static let appPreferences = Logger(subsystem: subsystem, category: "AppPreferences")
    nonisolated static let logWindow = Logger(subsystem: subsystem, category: "LogWindow")
    nonisolated static let logViewerModel = Logger(subsystem: subsystem, category: "LogViewerModel")
}
