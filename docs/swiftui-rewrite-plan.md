# CmTrace – SwiftUI Rewrite: Plan & Status

This document is the single source of truth for continuing the SwiftUI rewrite. It is IDE-independent: everything needed to pick up the work is here.

- **Branch:** `swiftui-rewrite` (based on `origin/main` @ `3a935b8`)
- **Status:** all phases are done (Phase 8 `dce913b`, Phase 9 `31cdfd6`). What remains is manual UI verification, see "Remaining manual verification".

## Decisions (by the project owner)
- **Platform and app shape:**
  - Minimum macOS 26.
  - SwiftUI `WindowGroup` app, not a document-based app. One window is one viewer for one or more log files, merged into one timeline.
  - The AppKit UI is replaced in place. There is no parallel target.
- **UI choices:**
  - The detail view is an `.inspector` side panel.
  - Search gets filter tokens for severity, component and file.
  - The Touch Bar stays.
- **Sandbox:** the app stays sandboxed. To auto-load a rotated sibling (`X.lo_` ↔ `X.log`), the app asks once for folder access via `NSOpenPanel` and remembers it as a security-scoped bookmark.
- **SwiftUI `Table` performance:** still undecided. The owner tests it manually later with `~/Downloads/CMLogs/BigTest-AdminService.log` (124 MB). If scrolling feels slow, `LogTable` becomes an `NSViewRepresentable` around `NSTableView`. Everything else stays SwiftUI.
- **Workflow:**
  - One commit per phase or work package.
  - Implementation is done by a cheaper model (e.g. Claude Sonnet). The planning/reviewing model only plans, debugs and verifies.

## Architecture (target)
```
CmTraceApp (@main App)
├─ WindowGroup { LogWindow() }          one LogViewerModel per window (@State)
├─ Settings { SettingsView() }          @AppStorage, same keys as the old app
└─ .commands { … }                      Open…, Open Recent, Export CSV, highlight toggles, inspector, Go to Time
AppDelegate (@NSApplicationDelegateAdaptor)  Finder/Dock file opening only
```
- **`LogViewerModel`**: `@MainActor @Observable`.
  - Inputs: `allEntries`, `loadedFiles`, `fileResults`, `searchText`, `tokens`, `timeRange`, `sortOrder`, highlight flags, `loadProgress`.
  - `visibleEntries` is cached and recomputed only in `didSet`, never in `body`. Sorting has a fast path for the known sort keys.
- **`LogItem`**: immutable `struct`, `Identifiable` with a sequential `Int` id. Carries `timestamp: Date?`, `source: URL`, `errorCodes`, and precomputed `firstLine`, `isErrorLike` and `isWarningLike`.
- **Parser package** (`src/CmTraceParser`): Swift package, macOS 15, Swift Testing.
  - Parsers: CmTrace, CmTrace2 (`$$<…>`), SetupLog, WorkerLog, MSIVerbose.
  - `CmLogFileLoader.parse(fileAt:)` throws `LogFileLoaderError.noContent` / `.unsupportedFormat`.
  - Live-tail API: `parseInitial(fileAt:)` and `parseAppended(fileAt:state:)` with `TailState`.

## Extra features (owner-approved, #1–#9)
| # | Feature | Status |
|---|---|---|
| 1 | Live tail (follow file, append entries, auto-scroll at bottom) | Done (Phase 0 package API, Phase 8 UI `dce913b`). |
| 2 | Auto-merge rotated `.lo_` + `.log` | Done (folder access via `FolderAccessStore`, `74ce2e3`). |
| 3 | Error code lookup (HRESULT/Win32) | Done (Phase 4: `ErrorCodeCatalog`, bundled `ErrorCodes.json`, popover in the inspector). |
| 4 | Time range filter, "±5 min", "Go to time" | Done (indicator bar, inspector/context menu button, Go to Time sheet with scrolling). |
| 5 | Copy (TSV) and CSV export | Done (`LogExport`, ⌘C, context menu, `.fileExporter`). |
| 6 | Missing timestamps as `nil` (empty cell, sorted last) | Done (Phases 0, 2, 3). |
| 7 | Feedback for empty/unreadable files | Done (Phases 0, 3: banner with details). |
| 8 | "File" column with multiple files | Done (Phase 3). |
| 9 | MSI verbose log parser | Done (Phase 0). |
| – | Filter tokens (severity, component, file) and toolbar filter menu | Done (Phase 7). |

## Phase status
| Phase | Content | Status / commit |
|---|---|---|
| 0 | Parser: optional timestamp, load errors, MSI parser, incremental tail reading | ✅ `d1e1478` |
| 1 | SwiftUI scaffold, storyboards/controllers removed, macOS 26 | ✅ `36c5ea1` |
| 2 | `LogViewerModel`, `LogItem` struct, tokens, time range, error codes, app test target `CmTraceTests` | ✅ `22ae74f` |
| 3 | `LogTable`, fileImporter, drag & drop, rotated-file prompt, progress overlay, load-issue banner, subtitle, perf tests | ✅ `36c8e6f` |
| A | Sandbox folder access for rotated logs; sortable message column | ✅ `74ce2e3` |
| 4 | Inspector (`LogDetailView`), error-code popover with bundled `ErrorCodes.json`, "±5 min" and time-range indicator | ✅ `89bfbd4` |
| 5 | Highlight toggles, `.commands` incl. Open Recent, Finder/Dock open, Go to Time, copy, CSV export | ✅ `4c222cb` |
| 6 | Settings scene with `@AppStorage` (highlight settings are initial values only, no write-back); open dialog for new empty windows; `AppPreferences.swift` removed | ✅ `cbaed69` |
| 7 | Filter tokens in `.searchable(text:tokens:suggestedTokens:)`, toolbar filter menu | ✅ `4943614` |
| 8 | Live tail UI: "Follow" toggle (⇧⌘F), file watching, merge new entries, auto-scroll only at bottom | ✅ `dce913b` |
| 9 | Touch Bar (`.touchBar`), `OpenRequestRouter` file routing, accessibility, localization readiness, cleanup, README | ✅ `31cdfd6` |

## Implementation notes (Phases 6-9)
- **File routing (Phase 9):** `WindowGroup(id: "log", for: OpenRequest.ID.self)` plus `OpenRequestRouter` (`Model/AppRouting.swift`), no timers.
  - A window opened for files (`openWindow(id:value:)`) takes the files of its request and never shows the open dialog.
  - A plain new window (⌘N, value `nil`) is "idle". A request that arrives while an idle window exists goes to that window; otherwise a window is opened for it.
  - Cold launch from the Finder: requests that arrive before any window exists wait and are taken by the first window that appears. The first window of a launch starts as `.launching` and presents the open dialog only if it is still empty when `applicationDidFinishLaunching` runs.
  - `WindowCloseObserver` (in `LogWindow.swift`) replaces `onDisappear` for window teardown: SwiftUI calls `onDisappear` and posts `willClose` for the first launch window although it stays; a window that was never visible is therefore not treated as closed.
  - Verified with the built app and `open -a CmTrace.app file.log`: one window, no dialog, file loaded; a second file opens a second window; plain launch shows one window.
- **Live tail (Phase 8):** `FileWatcher` (DispatchSource with `O_EVTONLY` plus a 2 s poll that also re-establishes the watch after delete/rename). `LogViewerModel` keeps a `TailState` per file, coalesces concurrent refreshes, merges appended entries incrementally for timestamp-ascending sort (`appendItems`) and recomputes for other sort orders. Security scopes (file bookmarks and folders of rotated files) are held by `LogWindow` while following. Errors stop following that file and appear in the load-issue banner. Toggling Follow on after a load re-reads each file once (`parseInitial`) to get the state.
- **Touch Bar:** `.touchBar { }` (SwiftUI `TouchBar` API, not deprecated in the documentation) with search, error and warning highlight toggles, inspector and follow.
- **Localization:** `String(localized:)` in model texts, format styles for numbers, empty `Localizable.xcstrings` registered in the project (Xcode fills it on build; no translations added). CSV headers stay English on purpose.
- **Live tail test with a real file:** `LiveTailRealFileTests` needs `/tmp/CmTraceRealLog/AdminService.log` (the sandboxed test host cannot read `~/Downloads`): `mkdir -p /tmp/CmTraceRealLog && cp ~/Downloads/CMLogs/Logs/AdminService.log /tmp/CmTraceRealLog/`. The test is skipped if the file is missing.
- **Test runs:** use `-destination 'platform=macOS,arch=arm64'` with `xcodebuild`. If a test reads a path outside the sandbox, the test host blocks on a permission prompt and the run hangs.

## Remaining manual verification
Nothing below was visually verified (no UI access). Check in the app:

**Performance decision (open)**
- SwiftUI `Table` versus `NSTableView` with `~/Downloads/CMLogs/BigTest-AdminService.log` (124 MB): scrolling, sorting and selection. If scrolling feels slow, `LogTable` becomes an `NSViewRepresentable` around `NSTableView` (`TableScroller` and the follow auto-scroll then go away or move into it).

**Windows, open and routing**
- Settings window, and that the highlight toggles in a window do not change the defaults.
- Open dialog on a new empty window (⌘N) with the setting on; not shown for Finder/Dock open, Open Recent or windows opened for files.
- Cold launch from the Finder with one and with several files: exactly one window for the first request, no extra empty window, no dialog. Open files from the Finder while the app runs: new window, or the empty window.
- Restored windows after a relaunch (empty, no dialog).
- An unexplained off-screen "Open" panel window was seen once in the window list after opening a second file; check that no stray dialog appears.
- Open panel, drag & drop, rotated-file prompt, folder access panel and the bookmark reuse on the second open, load-issue banner (also for follow errors).
- ⌘C via `.onCopyCommand` on the table, context menu, File menu (Open Recent, CSV export with the read-write entitlement), View menu toggles.

**Table and inspector**
- Column customization and the File column (appears with more than one file).
- Search field tokens: suggestions while typing, token chips with icons, toolbar filter menu, subtitle "(Filtered: m)".
- Go to Time scrolling (`TableScroller` finds the `NSTableView` behind `Table`, `scrollRowToVisible`, centering the row).
- Inspector layout, error-code popovers, "Show ±5 Minutes", time range bar.

**Live tail**
- Follow toggle in the toolbar and View menu (⇧⌘F): enabled only with files loaded, state matches the menu.
- New entries appear while following (also with a real writing process, preallocated/NUL-padded CM logs, rotation `.log` to `.lo_`).
- Auto-scroll only when the table was at the bottom (scroll up: no jump; scroll back down: follows again). Only for the default timestamp-ascending sort.
- Follow toggle icon animates (variable color) only while following; toolbar items do not shift.
- File deleted or access lost while following: banner appears and following of that file stops.
- Security scope stays valid while following in the sandbox (file opened via panel, Open Recent and a rotated sibling via folder access).
- Following multiple files, and loading other files while Follow is on.

**Touch Bar (no Touch Bar hardware or simulator was used)**
- The five items appear (search, error, warning, inspector, follow) and work; the search button focuses the search field.

**Accessibility (check with VoiceOver)**
- Labels for toolbar buttons, severity icons in the table, token chips, error-code chips, the follow indicator, the time-range clear and banner dismiss buttons.

## Working conventions
- **Build and test** (from the repo root):
  - Package: `cd src/CmTraceParser && swift test`
  - App (build + `CmTraceTests`): `xcodebuild -workspace CmTraceWS.xcworkspace -scheme CmTrace -destination 'platform=macOS' test`
  - Builds must be free of warnings. The AppIntents metadata note can be ignored.
- **Project file:**
  - The app target uses explicit file references, so new source files must be added to `src/CmTrace/CmTrace.xcodeproj/project.pbxproj`.
  - The test target `CmTraceTests` uses a synchronized folder (`src/CmTrace/CmTraceTests`).
- **Workspace file:** do not commit `CmTraceWS.xcworkspace/contents.xcworkspacedata` if Xcode re-adds the stale `CmTraceParser.xcodeproj` reference.
- **Apple guidance for SwiftUI code:**
  - Use `@Observable` with `@MainActor`.
  - Use stable cheap ids.
  - Never sort or filter in `body`.
  - Keep table/list rows unary.
  - Avoid soft-deprecated APIs.
  - Verify new APIs against Apple's documentation.
- **Commit message trailer:** `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- **Real test data:** ConfigMgr server logs are in `~/Downloads/CMLogs/Logs` (429 files: many NUL-only, rotated `.lo_` files, MSI, setup and worker logs). Do not commit them.

## Known limitations / open checks
- No automated UI verification: screenshots and keystroke injection are blocked by macOS permissions, so visual checks are manual.
- **Live tail:** setup, worker and MSI logs hold back the newest entry until the next one starts. CmTrace logs emit an entry as soon as its record end `file="…">` is complete.
- **Load time:** about 3.4 s for 63 MB of real logs; about 17 s for a synthetic 116 MB / 700k-entry file, dominated by the parser. Possible package optimisation later.
- **Manual checks still pending:** see "Remaining manual verification".
