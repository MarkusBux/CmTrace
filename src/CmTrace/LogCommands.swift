//
//  LogCommands.swift
//  CmTrace
//

import SwiftUI

/// What the menu commands can do with the active window
struct LogWindowActions {
    let model: LogViewerModel
    let showsInspector: Binding<Bool>
    let follows: Binding<Bool>
    let open: () -> Void
    let openRecent: (URL) -> Void
    let exportCSV: () -> Void
    let goToTime: () -> Void
}

extension FocusedValues {
    @Entry var logWindow: LogWindowActions?
}

struct LogCommands: Commands {
    @FocusedValue(\.logWindow) private var window
    private var recents = RecentFiles.shared

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open…") { window?.open() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(window == nil)
            Menu("Open Recent") {
                ForEach(recents.urls, id: \.self) { url in
                    Button(url.lastPathComponent) { window?.openRecent(url) }
                }
                Divider()
                Button("Clear Menu") { recents.clear() }
                    .disabled(recents.urls.isEmpty)
            }
            Divider()
            Button("Export Filtered View as CSV…") { window?.exportCSV() }
                .keyboardShortcut("e", modifiers: [.shift, .command])
                .disabled(window?.model.visibleEntries.isEmpty ?? true)
        }

        CommandGroup(after: .toolbar) {
            Toggle("Highlight Errors", isOn: Binding(get: { window?.model.highlightErrors ?? false },
                                                     set: { window?.model.highlightErrors = $0 }))
                .disabled(window == nil)
            Toggle("Highlight Warnings", isOn: Binding(get: { window?.model.highlightWarnings ?? false },
                                                       set: { window?.model.highlightWarnings = $0 }))
                .disabled(window == nil)
            Divider()
            Toggle("Show Inspector", isOn: Binding(get: { window?.showsInspector.wrappedValue ?? false },
                                                   set: { window?.showsInspector.wrappedValue = $0 }))
                .keyboardShortcut("i", modifiers: [.option, .command])
                .disabled(window == nil)
            Toggle("Follow", isOn: Binding(get: { window?.follows.wrappedValue ?? false },
                                           set: { window?.follows.wrappedValue = $0 }))
                .keyboardShortcut("f", modifiers: [.shift, .command])
                .disabled(window?.model.hasLoadedData != true)
            Divider()
            Button("Go to Time…") { window?.goToTime() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(window?.model.hasLoadedData != true)
            Button("Clear Time Range") { window?.model.clearTimeRange() }
                .disabled(window?.model.timeRange == nil)
        }
    }
}
