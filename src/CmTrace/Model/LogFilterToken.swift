//
//  LogFilterToken.swift
//  CmTrace
//

import Foundation

/// A filter criterion shown as a token in the search field.
///
/// Tokens of the same kind are OR-ed, tokens of different kinds are AND-ed.
nonisolated enum LogFilterToken: Identifiable, Hashable, Sendable {
    case severity(LogLevel)
    case component(String)
    case file(URL)

    var id: String {
        switch self {
        case .severity(let level): "severity:\(level.rawValue)"
        case .component(let name): "component:\(name)"
        case .file(let url): "file:\(url.absoluteString)"
        }
    }
}
