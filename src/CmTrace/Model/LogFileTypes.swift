//
//  LogFileTypes.swift
//  CmTrace
//

import Foundation
import UniformTypeIdentifiers

/// The file types the app can open and helpers to filter candidate URLs (open panel, drag and drop)
nonisolated enum LogFileTypes {
    /// File name extensions of supported log files, lowercase
    static let fileExtensions: Set<String> = ["log", "lo_"]

    /// Type of rotated log files (`.lo_`). There is no system-declared type for it, so a dynamic type is used.
    static let rotatedLog = UTType(filenameExtension: "lo_", conformingTo: .data)

    /// Content types accepted by the open panel
    static var allowedContentTypes: [UTType] {
        [UTType.log] + [rotatedLog].compactMap { $0 }
    }

    /// `true` for file URLs with the extension `.log` or `.lo_` (case-insensitive)
    static func isSupported(_ url: URL) -> Bool {
        url.isFileURL && fileExtensions.contains(url.pathExtension.lowercased())
    }

    /// The supported URLs of `urls` without duplicates, in their original order
    static func supportedURLs(in urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        return urls.filter { isSupported($0) && seen.insert($0.standardizedFileURL).inserted }
    }
}
