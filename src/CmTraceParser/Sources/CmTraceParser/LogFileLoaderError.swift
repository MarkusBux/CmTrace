//
//  ParseHandlerError.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

public enum LogFileLoaderError: Error, Sendable, Equatable {
    /// The file is empty, contains only whitespace or only NUL padding
    case noContent
    /// The file has content, but no parser recognizes the format
    case unsupportedFormat

    @available(*, deprecated, renamed: "unsupportedFormat")
    public static var noValidParserForContentFound: LogFileLoaderError { .unsupportedFormat }
}

extension LogFileLoaderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noContent: "The file has no log content."
        case .unsupportedFormat: "The log format is not supported."
        }
    }
}
