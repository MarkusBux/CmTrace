//
//  CmLogFileLoader.swift

//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

public struct CmLogFileLoader: Sendable {
    
    let parserRegistry: any ParserRegistryProtocol
    
    public init() {
        self.parserRegistry = ParserRegistry([CmTraceParser(), CmTraceParser2(), SetupLogParser(), WorkerLogParser(), MSIVerboseParser()])
    }
    
    public init(_ parserRegistry: any ParserRegistryProtocol) {
        self.parserRegistry = parserRegistry
    }
        
    /// Handler instance using the default parserRegistry
    public static let `default` = CmLogFileLoader()
    
    /// Reads the file, picks a matching parser and returns the parsed entries.
    ///
    /// - Throws: `LogFileLoaderError.noContent` if the file is empty or consists only of whitespace or NUL padding,
    ///   `LogFileLoaderError.unsupportedFormat` if no parser can handle the content, or the error of the underlying read.
    public func parse(fileAt file: URL) async throws -> [LogEntry] {
        let fileContent = try await readFileContent(from: file)
        
        // Preallocated or rolled-over CM logs can consist of NUL padding only
        guard fileContent.contains(where: { !$0.isWhitespace }) else { throw LogFileLoaderError.noContent }
        
        guard let parser = parserRegistry.getParser(for: fileContent) else {
            throw LogFileLoaderError.unsupportedFormat
        }

        return await parser.parse(fileContent)
    }
    

    private func readFileContent(from file: URL) async throws -> String {
        let loadContentTask = Task { () -> String in
            let data = try Data(contentsOf: file)
            return Self.sanitize(Self.decode(data))
        }
        
        return try await loadContentTask.value
    }
    
    /// Removes NUL padding (CM preallocates log files with zero bytes) and byte order marks
    /// that appear mid-file when a log was appended to by several writers.
    static func sanitize(_ content: String) -> String {
        guard content.unicodeScalars.contains(where: { $0 == "\0" || $0 == "\u{FEFF}" }) else { return content }
        return content.replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
    }
    
    /// Decodes the raw file data. CM logs are frequently UTF-16 (with BOM) or UTF-8 (with or without BOM);
    /// anything else falls back to Windows-1252.
    static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        }
        if bytes.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }
}
