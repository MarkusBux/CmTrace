//
//  FilterTokenViews.swift
//  CmTrace
//

import SwiftUI

extension LogFilterToken {
    /// Text of the token, e.g. "Severity: Error"
    var title: String {
        switch self {
        case .severity(let level): String(localized: "Severity: \(level.displayName)")
        case .component(let name): String(localized: "Component: \(name)")
        case .file(let url): String(localized: "File: \(url.lastPathComponent)")
        }
    }

    var systemImage: String {
        switch self {
        case .severity(let level):
            switch level {
            case .error: "xmark.octagon"
            case .warning: "exclamationmark.triangle"
            default: "info.circle"
            }
        case .component: "puzzlepiece"
        case .file: "doc.text"
        }
    }
}

extension LogLevel {
    var displayName: String {
        switch self {
        case .error: String(localized: "Error")
        case .warning: String(localized: "Warning")
        case .information: String(localized: "Information")
        case .unknown: String(localized: "Unknown")
        }
    }
}

/// How a token looks in the search field and in the suggestions
struct FilterTokenLabel: View {
    let token: LogFilterToken

    var body: some View {
        Label(token.title, systemImage: token.systemImage)
            .accessibilityLabel(token.title)
    }
}

/// Toolbar menu to set the filter tokens without typing
struct FilterMenu: View {
    let model: LogViewerModel

    /// Above this many distinct components the menu would be unwieldy, so only the search suggestions offer them
    static let maximumListedComponents = 50

    var body: some View {
        Menu("Filter", systemImage: model.tokens.isEmpty
             ? "line.3.horizontal.decrease.circle"
             : "line.3.horizontal.decrease.circle.fill") {
            ForEach([LogLevel.error, .warning, .information], id: \.self) { level in
                toggle(.severity(level))
            }
            if !model.components.isEmpty && model.components.count < Self.maximumListedComponents {
                Divider()
                Menu("Component") {
                    ForEach(model.components, id: \.self) { toggle(.component($0)) }
                }
            }
            if model.loadedFiles.count > 1 {
                Menu("File") {
                    ForEach(model.loadedFiles, id: \.self) { toggle(.file($0)) }
                }
            }
            if !model.tokens.isEmpty {
                Divider()
                Button("Clear Filters") { model.tokens = [] }
            }
        }
        .help("Filter by severity, component or file")
        .disabled(!model.hasLoadedData)
    }

    private func toggle(_ token: LogFilterToken) -> some View {
        Toggle(isOn: Binding(get: { model.tokens.contains(token) },
                             set: { model.setToken(token, active: $0) })) {
            Label(token.title, systemImage: token.systemImage)
        }
    }
}
