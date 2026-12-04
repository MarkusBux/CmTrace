//
//  TableViewController.swift
//  CmTrace2
//
//  Created by Markus Bux on 16.12.20.
//

import Cocoa
import CmTraceParser

/// Table header that fills its bounds with an opaque color before drawing, so rows
/// scrolling underneath it (macOS 26 floating header) are never visible through it.
private final class OpaqueTableHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        super.draw(dirtyRect)
    }
}

class TableViewController: NSViewController {
    // MARK: - Interface Builder
    @IBOutlet var tableView: NSTableView!
    
    // MARK: - View Constants and variables
    private let dataStore = LogStore()
    
    private let warningImage = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "")
    private let errorImage = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "")
    
    /// Timestamp format used in the table, e.g. `2022-11-30 00:00:57.694`
    private static let timestampFormat = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
        locale: .current,
        timeZone: .current,
        calendar: .current)

    var presentOpenFileDialogOnLoad = false
    var highLightErrorMesssages = false {
        didSet {
            if oldValue != highLightErrorMesssages {
                reloadTableViewAndKeepSelection()
            }
        }
    }
    var highLightWarningMesssages = false {
        didSet {
            if oldValue != highLightWarningMesssages {
                reloadTableViewAndKeepSelection()
            }
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // make sure the default sort direction is asc for timestamp
        tableView.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: true)]

        // macOS 26 lets rows scroll translucently behind the column header and AppKit has no
        // public API to turn that off, so swap in a header that paints an opaque background.
        if let header = tableView.headerView {
            tableView.headerView = OpaqueTableHeaderView(frame: header.frame)
        }
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        tableView.rowSizeStyle = .small
        if presentOpenFileDialogOnLoad && !dataStore.hasLoadedData, let window = view.window {
            let p = NSOpenPanel.logFilePanel
            p.beginSheetModal(for: window) { [weak self] (response) in
                guard response == NSApplication.ModalResponse.OK else { return }
                self?.loadFiles(p.urls)
            }
        }
    }
    
    /// Load all log entries from the given files
    ///
    /// - parameter files: The array of files to load
    func loadFiles(_ files:[URL]) {
        guard let progressController = NSStoryboard.main?.instantiateController(withIdentifier: NSStoryboard.SceneIdentifier("progressController")) as? ProgressViewController else { return }
        
        presentAsSheet(progressController)
        
        progressController.totalFileCount = files.count
        progressController.processedFileCount = 0

        Task {
            for await _ in dataStore.load(files) {
                progressController.processedFileCount += 1
            }

            resetFormAfterLoad(progressController)
        }
    }
    
    private func resetFormAfterLoad(_ controller : ProgressViewController) {
        self.sortTableByLastAppliedSortDescriptor()
        self.reloadTableViewAndKeepSelection()
        
        self.setWindowSubTitle()
        
        // update the toolbars and dismiss the progress view
        if let wc = self.view.window?.windowController as? WindowController {
            wc.searchTextField.stringValue = ""
        }
        dismiss(controller)
    }
    
    /// Filters the current table for the given search text
    ///
    /// - parameter searchText: string that is used as filter criteria
    func applyFilter(_ searchText: String) {
        dataStore.search(searchString: searchText)
        sortTableByLastAppliedSortDescriptor()
        setWindowSubTitle(withFilteredValue: !searchText.isEmpty)
        tableView.reloadData()
    }
}

// MARK: - Private helpers
extension TableViewController {
    /// Sets the window title and subtitle based on the informatione provided via the view model
    ///
    /// - parameter withFilteredValue: If `true` and a filter is applied, add information about the filtered and displayed entries
    private func setWindowSubTitle(withFilteredValue:Bool = false) {
        guard dataStore.loadedFiles.count > 0 else {
            self.view.window?.subtitle = "No files loaded"
            return
        }
        
        var subTitle = dataStore.loadedFiles.count == 1 ?
            "File: \(dataStore.loadedFiles[0].lastPathComponent) (\(dataStore.totalEntriesCount.formatted(.number)) entries)" :
            "\(dataStore.loadedFiles.count) files loaded (\(dataStore.totalEntriesCount.formatted(.number)) entries)"
        
        if withFilteredValue {
            subTitle += " (Filtered: \(self.dataStore.entries.count.formatted(.number)))"
        }
        
        self.view.window?.subtitle = subTitle
    }

    /// Reloads the table view and keeps the current selection
    private func reloadTableViewAndKeepSelection() {
        let selection = tableView.selectedRowIndexes
        tableView.reloadData()
        if let maxIndex = selection.max(), maxIndex < dataStore.entries.count {
            tableView.selectRowIndexes(selection, byExtendingSelection: false)
        }
    }
}

// MARK: - TableView DataSource
extension TableViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        dataStore.entries.count
    }
    
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        sortTableByLastAppliedSortDescriptor()
    }
    
    fileprivate func sortTableByLastAppliedSortDescriptor () {
        if let descriptor = tableView.sortDescriptors.first,
           let column = descriptor.key.flatMap(LogStore.SortColumn.init(rawValue:)) {
            dataStore.sort(by: column, ascending: descriptor.ascending)
        }
        reloadTableViewAndKeepSelection()
    }
}

// MARK: - TableView Delegate
extension TableViewController: NSTableViewDelegate {
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard dataStore.entries.indices.contains(row) else { return }
        guard let splitViewController = parent as? NSSplitViewController,
              splitViewController.children.count > 1,
              let detailViewController = splitViewController.children[1] as? DetailViewController else { return }
        detailViewController.displayLogItem(dataStore.entries[row])
    }
    
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn,
              dataStore.entries.indices.contains(row),
              let cellView = tableView.makeView(withIdentifier: tableColumn.identifier, owner: tableView) as? NSTableCellView else { return nil }
        
        let rowData = dataStore.entries[row]
        
        switch tableColumn.identifier.rawValue {
            case "type":
                if let (image, tintColor) = getLogTypeCellViewImageAndTintColor(for: rowData) {
                    cellView.imageView?.image = image
                    cellView.imageView?.contentTintColor = tintColor
                } else {
                    cellView.imageView?.image = nil
                }
            case "message":
                // Workaround for only displaying the first line of the message within the cell.
                // Detailview will display the whole message
                cellView.textField?.stringValue = rowData.firstLine
            case "timestamp":
                cellView.textField?.stringValue = rowData.timestamp?.formatted(Self.timestampFormat) ?? ""
            case "correlationId":
                cellView.textField?.stringValue = rowData.operationId.map { String($0) } ?? ""
            case "component":
                cellView.textField?.stringValue = rowData.component ?? ""
            default:
                cellView.textField?.stringValue = ""
        }

        return cellView
    }
    
    private func getLogTypeCellViewImageAndTintColor(for item: LogItem) -> (NSImage?, NSColor)? {
        if item.logLevel == .error || (highLightErrorMesssages && item.isErrorLike) {
            return (errorImage, .systemRed)
        } else if item.logLevel == .warning || (highLightWarningMesssages && item.isWarningLike) {
            return (warningImage, .systemYellow)
        } else {
            return nil
        }
    }
}
