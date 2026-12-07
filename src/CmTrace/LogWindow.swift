//
//  LogWindow.swift
//  CmTrace
//

import SwiftUI
import AppKit
import os

/// Files the user asked to open together with the rotated counterparts found next to them
private struct PendingOpen: Identifiable {
    let id = UUID()
    let urls: [URL]
    let related: [URL]
}

/// The content of one log viewer window.
struct LogWindow: View {
    /// The id of the `OpenRequest` this window was opened for, `nil` for a plain new window
    var requestID: OpenRequest.ID?

    @State private var model = LogViewerModel()
    @State private var selection: LogItem.ID?
    @State private var isImporterPresented = false
    @State private var isDropTargeted = false
    @State private var pendingOpen: PendingOpen?
    @State private var loadTask: Task<Void, Never>?
    @State private var showsLoadIssues = false
    @State private var selectedItem: LogItem?
    @SceneStorage("ShowsInspector") private var showsInspector = false
    @State private var isExporterPresented = false
    @State private var csvDocument = CSVDocument()
    @State private var showsGoToTime = false
    @State private var scrollRequest: ScrollRequest?
    @State private var didSetUp = false
    @State private var windowID = UUID()
    @FocusState private var isSearchFocused: Bool
    /// Security scopes that stay open while files are followed
    @State private var heldScopes: [URL] = []
    @State private var suggestedTokens: [LogFilterToken] = []
    // Read-only: the highlight settings are initial values, changes in a window stay in that window
    @AppStorage(PreferenceKey.highlightErrorMessages) private var defaultHighlightErrors = false
    @AppStorage(PreferenceKey.highlightWarningMessages) private var defaultHighlightWarnings = false
    @AppStorage(PreferenceKey.presentOpenFileDialogOnLoad) private var presentOpenDialogOnLoad = false
    @Environment(\.openWindow) private var openWindow
    private let router = OpenRequestRouter.shared
    private let folderAccess = FolderAccessStore()

    var body: some View {
        Group {
            if model.hasLoadedData {
                VStack(spacing: 0) {
                    if showsLoadIssues, let summary = model.loadIssueSummary {
                        LoadIssuesBanner(summary: summary, issues: model.loadIssues) {
                            showsLoadIssues = false
                        }
                    }
                    if let range = model.timeRange {
                        TimeRangeBar(range: range) { model.clearTimeRange() }
                    }
                    LogTable(model: model, selection: $selection, scrollRequest: scrollRequest,
                             followsTail: model.isFollowing && model.sortsByTimestampAscending)
                }
            } else {
                ContentUnavailableView {
                    Label("No log files loaded", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text("Open a .log or .lo_ file, or drop it onto this window.")
                } actions: {
                    Button("Open…") { isImporterPresented = true }
                }
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .overlay {
            if let progress = model.loadProgress {
                LoadingView(progress: progress) { loadTask?.cancel() }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.tint, lineWidth: 4)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
        .inspector(isPresented: $showsInspector) {
            LogDetailView(item: selectedItem) { model.focus(around: $0) }
                .inspectorColumnWidth(min: 260, ideal: 340, max: 600)
        }
        .focusedSceneValue(\.logWindow, LogWindowActions(
            model: model,
            showsInspector: $showsInspector,
            follows: followBinding,
            open: { isImporterPresented = true },
            openRecent: { openRecent($0) },
            exportCSV: { exportCSV() },
            goToTime: { showsGoToTime = true }))
        .fileExporter(isPresented: $isExporterPresented,
                      document: csvDocument,
                      contentType: .commaSeparatedText,
                      defaultFilename: exportFileName) { result in
            if case .failure(let error) = result {
                Logger.logWindow.error("CSV export failed: \(error.localizedDescription, privacy: .public)")
            }
            csvDocument = CSVDocument()
        }
        .sheet(isPresented: $showsGoToTime) {
            GoToTimeSheet(initial: goToTimeInitialDate) { goTo($0) }
        }
        .onAppear {
            guard !didSetUp else { return }
            didSetUp = true
            model.highlightErrors = defaultHighlightErrors
            model.highlightWarnings = defaultHighlightWarnings
            let start = router.windowAppeared(windowID: windowID,
                                              requestID: requestID,
                                              openWindow: { openWindow(id: "log", value: $0) },
                                              accept: { urls in
                                                  // The open dialog may already be showing in a window that was just created
                                                  isImporterPresented = false
                                                  requestOpen(urls)
                                              },
                                              launchDidFinish: { presentOpenDialogIfWanted(.empty) })
            if case .files(let urls) = start { requestOpen(urls) }
            presentOpenDialogIfWanted(start)
        }
        .onChange(of: model.loadIssues) { _, issues in
            // Following a file can fail later on
            if !issues.isEmpty { showsLoadIssues = true }
        }
        .onChange(of: selection) { selectedItem = model.visibleEntry(withID: selection) }
        .searchable(text: $model.searchText,
                    tokens: $model.tokens,
                    suggestedTokens: $suggestedTokens,
                    prompt: "Filter messages") { token in
            FilterTokenLabel(token: token)
        }
        .searchFocused($isSearchFocused)
        .touchBar {
            Button { isSearchFocused = true } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .accessibilityLabel("Search")
            Toggle(isOn: $model.highlightErrors) {
                Label("Highlight Errors", systemImage: model.highlightErrors ? "xmark.octagon.fill" : "xmark.octagon")
            }
            Toggle(isOn: $model.highlightWarnings) {
                Label("Highlight Warnings", systemImage: model.highlightWarnings ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
            }
            Toggle(isOn: $showsInspector) {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            Toggle(isOn: followBinding) {
                Label {
                    Text("Follow")
                } icon: {
                    Image(systemName: "dot.radiowaves.forward")
                        .symbolEffect(.variableColor.iterative, isActive: model.isFollowing)
                }
            }
            .disabled(!model.hasLoadedData)
        }
        .onChange(of: model.searchText) { updateSuggestions() }
        .onChange(of: model.tokens) { updateSuggestions() }
        .onChange(of: model.loadedFiles) { updateSuggestions() }
        .navigationSubtitle(model.subtitle)
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $model.highlightErrors) {
                    Label("Highlight Errors", systemImage: model.highlightErrors ? "xmark.octagon.fill" : "xmark.octagon")
                }
                .help("Mark messages that look like errors")
                Toggle(isOn: $model.highlightWarnings) {
                    Label("Highlight Warnings", systemImage: model.highlightWarnings ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                }
                .help("Mark messages that look like warnings")
            }
            ToolbarItem {
                Toggle(isOn: followBinding) {
                    Label {
                        Text("Follow")
                    } icon: {
                        Image(systemName: "dot.radiowaves.forward")
                            .symbolEffect(.variableColor.iterative, isActive: model.isFollowing)
                    }
                }
                .disabled(!model.hasLoadedData)
                .accessibilityValue(model.isFollowing ? "On" : "Off")
                .accessibilityHint("New entries are shown as they are written to the files")
                .help("Show new entries as they are written to the files")
            }
            ToolbarItem {
                FilterMenu(model: model)
            }
            ToolbarItem {
                Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $showsInspector)
                    .help("Show or hide the inspector")
            }
            ToolbarItem {
                Button("Open", systemImage: "folder") { isImporterPresented = true }
                    .help("Open log files")
            }
        }
        .fileImporter(isPresented: $isImporterPresented,
                      allowedContentTypes: LogFileTypes.allowedContentTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { requestOpen(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let supported = LogFileTypes.supportedURLs(in: urls)
            guard !supported.isEmpty else { return false }
            requestOpen(supported)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .confirmationDialog("Also load rotated log files?",
                            isPresented: Binding(get: { pendingOpen != nil }, set: { if !$0 { pendingOpen = nil } }),
                            presenting: pendingOpen) { pending in
            Button("Load Together") { loadTogether(pending) }
            Button("Only Selected") { startLoading(pending.urls, opened: pending.urls) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("Also load \(pending.related.map(\.lastPathComponent).formatted(.list(type: .and)))?")
        }
        .background(WindowCloseObserver {
            loadTask?.cancel()
            model.stopFollowing()
            releaseScopes()
            router.windowGone(windowID)
        })
    }

    private func presentOpenDialogIfWanted(_ start: WindowStart) {
        if WindowPreferences.shouldPresentOpenDialog(setting: presentOpenDialogOnLoad, start: start) {
            isImporterPresented = true
        }
    }

    private var followBinding: Binding<Bool> {
        Binding(get: { model.isFollowing }, set: { setFollowing($0) })
    }

    private func setFollowing(_ on: Bool) {
        if on {
            guard model.hasLoadedData, !model.isFollowing else { return }
            releaseScopes()
            heldScopes = acquireScopes(for: model.loadedFiles)
            let started = model.startFollowing()
            Task {
                await started.value
                scrollToEnd()
            }
        } else {
            model.stopFollowing()
            releaseScopes()
        }
    }

    private func scrollToEnd() {
        guard model.sortsByTimestampAscending, !model.visibleEntries.isEmpty else { return }
        scrollRequest = ScrollRequest(row: model.visibleEntries.count - 1)
    }

    /// Opens the security scopes needed to read the files again later: the file bookmarks and the folders of rotated files
    private func acquireScopes(for files: [URL]) -> [URL] {
        var started: [URL] = []
        func hold(_ url: URL?) {
            if let url, url.startAccessingSecurityScopedResource() { started.append(url) }
        }
        for file in files {
            hold(folderAccess.resolvedFile(at: file) ?? file)
            hold(folderAccess.resolvedFolder(covering: file.deletingLastPathComponent()))
        }
        return started
    }

    private func releaseScopes() {
        heldScopes.forEach { $0.stopAccessingSecurityScopedResource() }
        heldScopes = []
    }

    private func updateSuggestions() {
        suggestedTokens = model.suggestedTokens(for: model.searchText)
    }

    private func openRecent(_ url: URL) {
        // Without a bookmark the sandbox may still allow the file, e.g. if it was opened from the Finder
        requestOpen([folderAccess.resolvedFile(at: url) ?? url])
    }

    private func exportCSV() {
        csvDocument = CSVDocument(text: LogExport.csv(model.visibleEntries))
        isExporterPresented = true
    }

    private var exportFileName: String {
        let base = model.loadedFiles.count == 1 ? model.loadedFiles[0].deletingPathExtension().lastPathComponent : "CmTrace"
        return base + (model.isFiltered ? " (filtered)" : "")
    }

    private var goToTimeInitialDate: Date {
        model.visibleEntry(withID: selection)?.timestamp
            ?? model.visibleEntries.lazy.compactMap(\.timestamp).first
            ?? .now
    }

    /// Selects the entry nearest to `date` and scrolls to it
    private func goTo(_ date: Date) {
        guard let item = model.nearestEntry(to: date),
              let row = model.visibleEntries.firstIndex(where: { $0.id == item.id }) else { return }
        selection = item.id
        scrollRequest = ScrollRequest(row: row)
    }

    /// Asks whether rotated counterparts should be loaded as well, then loads
    private func requestOpen(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        router.windowIsBusy(windowID)
        let related = model.relatedRotatedFiles(for: urls)
        if related.isEmpty {
            startLoading(urls, opened: urls)
        } else {
            pendingOpen = PendingOpen(urls: urls, related: related)
        }
    }

    /// Loads the files together with their rotated counterparts, asking for access to their folders if necessary
    private func loadTogether(_ pending: PendingOpen) {
        loadTask?.cancel()
        loadTask = Task {
            var folders: [URL] = []
            var related: [URL] = []
            for file in pending.related {
                if let folder = await accessibleFolder(for: file.deletingLastPathComponent()) {
                    related.append(file)
                    if !folders.contains(folder) { folders.append(folder) }
                }
            }
            guard !Task.isCancelled else { return }
            await load(pending.urls + related, opened: pending.urls, folders: folders)
        }
    }

    /// The security-scoped URL of a folder the app may read: the remembered one or one the user picks now.
    /// `nil` if the user declines.
    private func accessibleFolder(for directory: URL) async -> URL? {
        if let folder = folderAccess.resolvedFolder(covering: directory) { return folder }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = directory
        panel.prompt = String(localized: "Allow Access")
        panel.message = String(localized: "To load the rotated log files next to the selected ones, CmTrace needs access to the folder “\(directory.lastPathComponent)”. The choice is remembered.")
        guard await panel.begin() == .OK, let chosen = panel.url else { return nil }
        do {
            try folderAccess.remember(chosen)
        } catch {
            Logger.logWindow.error("Could not remember folder access: \(error.localizedDescription, privacy: .public)")
        }
        return chosen
    }

    private func startLoading(_ urls: [URL], opened: [URL]) {
        loadTask?.cancel()
        loadTask = Task { await load(urls, opened: opened, folders: []) }
    }

    private func load(_ urls: [URL], opened: [URL], folders: [URL]) async {
        // The sandbox grants access to user-selected files and folders only while the scope is open
        let scoped = (urls + folders).filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }

        for url in opened {
            RecentFiles.shared.note(url)
            // Bookmark the file so that Open Recent keeps working in the sandbox
            try? folderAccess.rememberFile(url)
        }
        showsLoadIssues = false
        await model.load(urls, follow: model.isFollowing)
        guard !Task.isCancelled else { return }
        // Following keeps the access open beyond this load
        releaseScopes()
        if model.isFollowing {
            heldScopes = acquireScopes(for: model.loadedFiles)
            scrollToEnd()
        }
        selection = nil
        selectedItem = nil
        showsLoadIssues = !model.loadIssues.isEmpty
    }
}

/// Indicates that only a time range is shown and allows removing the restriction
private struct TimeRangeBar: View {
    let range: ClosedRange<Date>
    let clear: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "clock")
                .accessibilityHidden(true)
            Text("Time range: \(range.lowerBound.formatted(Self.format)) – \(range.upperBound.formatted(Self.format))")
            Spacer()
            Button("Clear", systemImage: "xmark.circle.fill", action: clear)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear time range")
                .help("Show all entries again")
        }
        .padding(8)
        .background(.bar)
    }

    private static let format = Date.FormatStyle(date: .abbreviated, time: .standard)
}

/// Dismissible banner listing the files that could not be loaded
private struct LoadIssuesBanner: View {
    let summary: String
    let issues: [LoadIssue]
    let dismiss: () -> Void

    @State private var showsDetails = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text(summary)
            Button("Details") { showsDetails.toggle() }
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(issues) { issue in
                            VStack(alignment: .leading) {
                                Text(issue.url.lastPathComponent).bold()
                                Text(issue.description).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding()
                    .textSelection(.enabled)
                }
            Spacer()
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .accessibilityLabel("Dismiss load issues")
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(8)
        .background(.bar)
    }
}

/// Progress indicator shown while files are being loaded
private struct LoadingView: View {
    let progress: LoadProgress
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ProgressView(value: progress.fraction) {
                Text("Loading \(progress.processed) of \(progress.total) files…")
            }
            Button("Cancel", action: cancel)
        }
        .padding(20)
        .frame(width: 280)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    LogWindow()
}

/// Calls `onClose` when the window that hosts the view closes.
///
/// `onDisappear` is not suitable for this: SwiftUI also calls it for a window that stays open.
private struct WindowCloseObserver: NSViewRepresentable {
    let onClose: () -> Void

    final class ObserverView: NSView {
        var onClose: () -> Void = {}
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // SwiftUI posts this for the first window of a launch that opens files, although the window is shown afterwards.
                    // A window that was never visible is not really closing.
                    guard window.isVisible else { return }
                    self?.onClose()
                }
            }
        }

        isolated deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onClose = onClose
    }
}
