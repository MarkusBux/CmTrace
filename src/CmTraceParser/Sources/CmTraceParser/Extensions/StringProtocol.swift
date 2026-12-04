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
