//
//  StringProtocol.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

extension StringProtocol {
    /// Return the content splittet by `Character.isNewLine`
    var lines: [SubSequence] { split(whereSeparator: \.isNewline) }
}

extension String {
    /// The start index of the last line for which `isStart` returns `true`, `nil` if there is none.
    /// Scans backwards, so only the tail of a large content is inspected.
    func startOfLastLine(where isStart: (Substring) -> Bool) -> String.Index? {
        var end = endIndex
        while true {
            let start = self[..<end].lastIndex(where: \.isNewline).map { index(after: $0) } ?? startIndex
            if isStart(self[start..<end]) { return start }
            guard start > startIndex else { return nil }
            end = index(before: start)
        }
    }
}

extension Array where Element : StringProtocol {
    /// Appends the value to the array in case it is not empty
    ///
    /// - parameter value: The value to append
    /// - returns: `true` if appended, otherwise `false`
    mutating func appendIfNotEmpty(_ value: Element) {
        guard !value.isEmpty else { return }
        append(value)
    }    
}
