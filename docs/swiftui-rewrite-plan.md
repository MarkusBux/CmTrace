# CmTrace – SwiftUI Rewrite: Plan & Status

This document is the single source of truth for continuing the SwiftUI rewrite. It is IDE-independent: everything needed to pick up the work is here.

- **Branch:** `swiftui-rewrite` (based on `origin/main` @ `3a935b8`)
- **Last completed commit:** Phase 7 (see `git log`)
- **Next step:** Phase 8 + 9 (see "Next work package").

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
| 1 | Live tail (follow file, append entries, auto-scroll at bottom) | Package API done (Phase 0). UI open (Phase 8). |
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
| 5 | Highlight toggles, `.commands` incl. Open Recent, Finder/Dock open, Go to Time, copy, CSV export | ✅ (commit "Phase 5", see `git log`) |
| 6 | Settings scene with `@AppStorage` (highlight settings are initial values only, no write-back); open dialog for new empty windows; `AppPreferences.swift` removed | ✅ `cbaed69` |
| 7 | Filter tokens in `.searchable(text:tokens:suggestedTokens:)`, toolbar filter menu | ✅ (commit "Phase 7", see `git log`) |
| 8 | Live tail UI: "Follow" toggle (⇧⌘F), file watching, merge new entries, auto-scroll only at bottom | ⏳ |
| 9 | Touch Bar (`.touchBar`), accessibility, localization readiness, cleanup, README | ⏳ |

## Next work package (Phase 8 + 9)
**Phase 8: Live tail UI**
- "Follow" toggle (⇧⌘F), file watching with the package API (`parseInitial` / `parseAppended`), merge new entries into the model, auto-scroll only when the table is at the bottom.

**Phase 9: Polish**
- Touch Bar (`.touchBar`), accessibility, localization readiness, cleanup, README.

**Phase 6/7 notes:**
- `presentOpenFileDialogOnLoad`: `LogWindow` waits 400 ms (longer than the 200 ms of `OpenRequestRouter`), then presents the importer only if the window is still empty, idle and no files are pending (`WindowPreferences.shouldPresentOpenDialog`). Window state restoration does not restore files (the model is not persisted), so restored windows count as empty.
- Filter menu: components are listed only if fewer than 50 distinct ones exist; files only if more than one file is loaded.

**Manual checks needed after Phase 7 (nothing below was visually verified):**
- Settings window, and that the highlight toggles in a window do not change the defaults.
- Open dialog on a new empty window with the setting on (also: not shown for Finder/Dock open).
- Search field tokens: suggestions while typing, token chips with icons, toolbar filter menu, subtitle "(Filtered: m)".
- Folder access panel for rotated files and the bookmark reuse on the second open.
- Scrolling in Go to Time (`TableScroller` finds the `NSTableView` behind `Table` and calls `scrollRowToVisible`, then centers the row).
- ⌘C via `.onCopyCommand` on the Table, context menu, File menu (Open Recent, CSV export with the new read-write entitlement), View menu toggles.
- Finder/Dock open (`AppDelegate.application(_:open:)` → `OpenRequestRouter`): an empty window claims the files, otherwise a new window opens after 200 ms. Check that SwiftUI does not open an additional window by itself.
- Inspector layout and error-code popovers.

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
- **Manual checks still pending:**
  - table performance with the 124 MB file
  - open panel, drag & drop, rotated-file prompt, load-issue banner
  - column customization and the File column
