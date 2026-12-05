//
//  LogTable.swift
//  CmTrace
//

import SwiftUI

/// The table of the visible log entries
struct LogTable: View {
    @Bindable var model: LogViewerModel
    @Binding var selection: LogItem.ID?

    @SceneStorage("LogTableColumns") private var columnCustomization: TableColumnCustomization<LogItem>

    private static let timestampFormat = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
        locale: .current,
        timeZone: .current,
        calendar: .current)

    var body: some View {
        Table(model.visibleEntries,
              selection: $selection,
              sortOrder: $model.sortOrder,
              columnCustomization: $columnCustomization) {
            TableColumn("Type", value: \.logLevelSortKey) { item in
                LogLevelIcon(item: item,
                             highlightErrors: model.highlightErrors,
                             highlightWarnings: model.highlightWarnings)
            }
            .width(min: 24, ideal: 32, max: 48)
            .customizationID("type")

            TableColumn("Message", value: \.messageSortKey) { item in
                Text(item.firstLine)
                    .lineLimit(1)
            }
            .width(min: 120, ideal: 480)
            .customizationID("message")

            TableColumn("Component", value: \.componentSortKey) { item in
                Text(item.component ?? "")
            }
            .width(min: 60, ideal: 120)
            .customizationID("component")

            TableColumn("Timestamp", value: \.timestampSortKey) { item in
                if let timestamp = item.timestamp {
                    Text(timestamp, format: Self.timestampFormat)
                        .monospacedDigit()
                }
            }
            .width(min: 120, ideal: 170)
            .customizationID("timestamp")

            TableColumn("Thread", value: \.threadIdSortKey) { item in
                if let threadId = item.threadId {
                    Text(threadId, format: .number.grouping(.never))
                }
            }
            .width(min: 40, ideal: 60)
            .customizationID("thread")

            TableColumn("File", value: \.fileSortKey) { item in
                Text(item.source.lastPathComponent)
            }
            .width(min: 60, ideal: 140)
            .defaultVisibility(.hidden)
            .customizationID("file")
        }
        // Show the file column automatically as soon as more than one file is loaded
        .onChange(of: model.loadedFiles.count) {
            columnCustomization[visibility: "file"] = model.loadedFiles.count > 1 ? .visible : .hidden
        }
    }
}

/// The colored dot marking errors and warnings
private struct LogLevelIcon: View {
    let item: LogItem
    let highlightErrors: Bool
    let highlightWarnings: Bool

    var body: some View {
        if item.logLevel == .error || (highlightErrors && item.isErrorLike) {
            Image(systemName: "circle.fill")
                .foregroundStyle(.red)
                .accessibilityLabel("Error")
        } else if item.logLevel == .warning || (highlightWarnings && item.isWarningLike) {
            Image(systemName: "circle.fill")
                .foregroundStyle(.yellow)
                .accessibilityLabel("Warning")
        } else {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
    }
}
