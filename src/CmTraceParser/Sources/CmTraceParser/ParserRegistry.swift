//
//  LogFileParserRegistry.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation
import Synchronization

public final class ParserRegistry: ParserRegistryProtocol {
    
    private let parsers = Mutex<[any LogFileParser]>([])
    
    public init(){}
    
    public init(_ parser : any LogFileParser) {
        parsers.withLock { $0.append(parser) }
    }
    
    public init(_ parsers : [any LogFileParser]) {
        self.parsers.withLock { $0.append(contentsOf: parsers) }
    }
    
    public func getParser(for content: String) -> (any LogFileParser)? {
        // Copy the (small) list so the lock is not held while the content is inspected
        let current = parsers.withLock { $0 }
        return current.first { $0.canParse(content) }
    }
    
    public func registerParser(_ parser: any LogFileParser) {
        parsers.withLock { parsers in
            if !parsers.contains(where: { type(of: $0) == type(of: parser) }) {
                parsers.append(parser)
            }
        }
    }
}
