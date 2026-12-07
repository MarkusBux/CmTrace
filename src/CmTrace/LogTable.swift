//
//  LogTable.swift
//  CmTrace
//

import SwiftUI
import AppKit

/// The table of the visible log entries
struct LogTable: View {
    @Bindable var model: LogViewerModel
    @Binding var selection: LogItem.ID?
    /// Scrolls the table to a row when it changes
    var scrollRequest: ScrollRequest?
    /// Scrolls to the newest entry when entries are added while the table is scrolled to the bottom
    var followsTail = false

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
        .contextMenu(forSelectionType: LogItem.ID.self) { ids in
            if let item = item(in: ids) {
                Button("Copy Message") { Self.copy(item.message) }
                Button("Copy Row") { Self.copy(LogExport.tsv([item])) }
                if item.timestamp != nil {
                    Divider()
                    Button("Show ±5 Minutes") { model.focus(around: item) }
                }
            }
        }
        .onCopyCommand {
            guard let item = model.visibleEntry(withID: selection) else { return [] }
            return [NSItemProvider(object: LogExport.tsv([item]) as NSString)]
        }
        .background(TableScroller(request: scrollRequest, rowCount: model.visibleEntries.count, followsTail: followsTail))
        // Show the file column automatically as soon as more than one file is loaded
        .onChange(of: model.loadedFiles.count) {
            columnCustomization[visibility: "file"] = model.loadedFiles.count > 1 ? .visible : .hidden
        }
    }
}

extension LogTable {
    private func item(in ids: Set<LogItem.ID>) -> LogItem? {
        ids.first.flatMap { model.visibleEntry(withID: $0) }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Asks the table to scroll to a row. A new `token` makes a new request, even for the same row.
struct ScrollRequest: Equatable {
    let row: Int
    let token = UUID()
}

/// Decides whether the table scrolls to the newest entry after rows were added (live tail)
struct TailScrollTracker {
    private(set) var lastRowCount = 0
    /// Whether the table was scrolled to the bottom before the rows changed
    var wasAtBottom = true

    /// `true` if the visible area reaches the end of the content (within a small tolerance)
    static func isAtBottom(visibleMaxY: CGFloat, contentHeight: CGFloat) -> Bool {
        visibleMaxY >= contentHeight - 2
    }

    /// Call on every update. `true` if rows were added while following and the table was at the bottom.
    mutating func shouldScroll(rowCount: Int, followsTail: Bool) -> Bool {
        defer { lastRowCount = rowCount }
        return followsTail && rowCount > lastRowCount && wasAtBottom
    }
}

/// Scrolls the `NSTableView` behind the SwiftUI `Table`, and keeps track of whether it is scrolled to the bottom.
///
/// `Table` offers no API to scroll to a row or to read the scroll position, so this finds the table view in the window
/// and uses `scrollRowToVisible`.
private struct TableScroller: NSViewRepresentable {
    let request: ScrollRequest?
    let rowCount: Int
    let followsTail: Bool

    @MainActor
    final class Coordinator {
        var handled: UUID?
        var tracker = TailScrollTracker()
        private var observer: NSObjectProtocol?
        private weak var observedClip: NSClipView?

        /// Starts to record the scroll position of the table's scroll view
        func observe(_ table: NSTableView) {
            guard let scrollView = table.enclosingScrollView, observedClip !== scrollView.contentView else { return }
            let clip = scrollView.contentView
            observedClip = clip
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self, weak table] _ in
                MainActor.assumeIsolated {
                    guard let self, let table else { return }
                    // Only a scroll or resize changes the bounds; added rows grow the document without a notification
                    self.tracker.wasAtBottom = TailScrollTracker.isAtBottom(visibleMaxY: clip.bounds.maxY, contentHeight: table.bounds.height)
                }
            }
        }

        isolated deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        let scrollsToEnd = coordinator.tracker.shouldScroll(rowCount: rowCount, followsTail: followsTail)
        let request = request.flatMap { coordinator.handled != $0.token ? $0 : nil }
        if let request { coordinator.handled = request.token }
        // Wait until the table has the new rows
        DispatchQueue.main.async { [weak view, weak coordinator] in
            guard let root = view?.window?.contentView, let table = Self.findTableView(in: root) else { return }
            coordinator?.observe(table)
            if scrollsToEnd, table.numberOfRows > 0 {
                table.scrollRowToVisible(table.numberOfRows - 1)
            }
            if let request, request.row >= 0, request.row < table.numberOfRows {
                Self.scroll(table, toCenter: request.row)
            }
        }
    }

    private static func scroll(_ table: NSTableView, toCenter row: Int) {
        table.scrollRowToVisible(row)
        // Center the row if it was scrolled in at an edge
        if let scrollView = table.enclosingScrollView {
            let rowRect = table.rect(ofRow: row)
            let visible = scrollView.contentView.bounds
            var y = rowRect.midY - visible.height / 2
            y = max(0, min(y, table.bounds.height - visible.height))
            scrollView.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private static func findTableView(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews {
            if let found = findTableView(in: subview) { return found }
        }
        return nil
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
