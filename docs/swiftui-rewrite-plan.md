# CmTrace – SwiftUI Rewrite: Plan & Status

This document is the single source of truth for continuing the SwiftUI rewrite. It is IDE-independent: everything needed to pick up the work is here.

- **Branch:** `swiftui-rewrite` (based on `origin/main` @ `3a935b8`)
- **Last completed commit:** `36c8e6f` Phase 3: Log table, loading, drag & drop
- **Next step:** Commit A (folder access + message sorting), then Phase 4, then Phase 5 (see "Next work package").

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
| 2 | Auto-merge rotated `.lo_` + `.log` | Detection and prompt done (Phases 2–3). Sandbox folder access open (Commit A). |
| 3 | Error code lookup (HRESULT/Win32) | Extraction done (Phase 2). Inspector popover open (Phase 4). |
| 4 | Time range filter, "±5 min", "Go to time" | Model done (Phase 2). UI open (Phases 4/5). |
| 5 | Copy (TSV) and CSV export | Open (Phase 5). |
| 6 | Missing timestamps as `nil` (empty cell, sorted last) | Done (Phases 0, 2, 3). |
| 7 | Feedback for empty/unreadable files | Done (Phases 0, 3: banner with details). |
| 8 | "File" column with multiple files | Done (Phase 3). |
| 9 | MSI verbose log parser | Done (Phase 0). |

## Phase status
| Phase | Content | Status / commit |
|---|---|---|
| 0 | Parser: optional timestamp, load errors, MSI parser, incremental tail reading | ✅ `d1e1478` |
| 1 | SwiftUI scaffold, storyboards/controllers removed, macOS 26 | ✅ `36c5ea1` |
| 2 | `LogViewerModel`, `LogItem` struct, tokens, time range, error codes, app test target `CmTraceTests` | ✅ `22ae74f` |
| 3 | `LogTable`, fileImporter, drag & drop, rotated-file prompt, progress overlay, load-issue banner, subtitle, perf tests | ✅ `36c8e6f` |
| A | Sandbox folder access for rotated logs; sortable message column | ⏳ next |
| 4 | Inspector (`LogDetailView`), error-code popover with bundled `ErrorCodes.json`, "±5 min" and time-range indicator | ⏳ |
| 5 | Highlight toggles, `.commands` incl. Open Recent, Finder/Dock open, Go to Time, copy, CSV export | ⏳ |
| 6 | Settings scene with `@AppStorage`: `highlightWarningMessages`, `highlightErrorMessages`, `presentOpenFileDialogOnLoad`; remove `AppPreferences.swift` | ⏳ |
| 7 | Filter tokens in `.searchable(text:tokens:suggestedTokens:)` using `model.suggestedTokens(for:)` | ⏳ |
| 8 | Live tail UI: "Follow" toggle (⇧⌘F), file watching, merge new entries, auto-scroll only at bottom | ⏳ |
| 9 | Touch Bar (`.touchBar`), accessibility, localization readiness, cleanup, README | ⏳ |

## Next work package (three commits)
**Commit A: "Folder access for rotated logs and message sorting"**
1. **Folder access.** When the user picks "Load Together" for rotated siblings:
   - Look up a stored security-scoped bookmark for the directory. If there is none, show an `NSOpenPanel` that only selects that directory, pre-selected, with an explanatory message.
   - Store the bookmark in UserDefaults, keyed by the standardized directory path. Add the entitlement `com.apple.security.files.bookmarks.app-scope`.
   - Resolve the bookmark and refresh it if stale, and start/stop access around the load.
   - If the user cancels, load only the selected files.
   - Put this in a testable `FolderAccessStore`.
2. **Message sorting.** Make the message column sortable again (case-insensitive, like the old app). Add a fast-path sort case and a test.

**Commit B: Phase 4, Inspector**
- `.inspector` with `LogDetailView`, toggled via toolbar and ⌥⌘I, state in `@SceneStorage`. The view shows:
  - a severity badge (Information blue, Warning yellow, Error red, Unknown grey)
  - timestamp (or "—"), component, thread, context, file
  - the full message: monospaced, selectable, scrollable
- **Error codes:**
  - Chips open a popover with the description from a bundled `ErrorCodes.json`, plus a decomposition: severity bit, facility (name for well-known ones, e.g. WIN32 = 7, ITF = 4) and code. For `0x8007xxxx`, also the Win32 code.
  - **Strict rule: only well-established descriptions, never invented ones.** Unknown codes show "No description available" plus the decomposition.
- **Time range:** a "Show ±5 minutes" button, and a visible time-range indicator above the table with a clear button.
- Tests: decomposition, JSON lookup, Win32 mapping.

**Commit C: Phase 5, highlighting, menus and commands**
- Highlight toggles in the toolbar (`xmark.octagon(.fill)`, `exclamationmark.triangle(.fill)`). Initial values come from UserDefaults.
- `focusedSceneValue`/`@FocusedValue` and `.commands`:
  - File: New Window, Open… (⌘O), Open Recent (from `NSDocumentController.recentDocumentURLs`, plus Clear Menu), Export Filtered View as CSV… (⇧⌘E, `.fileExporter`).
  - View: highlight toggles, inspector, Clear Time Range.
  - Go to Time… (⌘L): a sheet with a `DatePicker` with seconds; select and scroll to `model.nearestEntry(to:)`.
- Security-scoped bookmarks per opened file, so Open Recent works in the sandbox.
- Finder/Dock open via `AppDelegate.application(_:open:)`, routed to the front window or a new window.
- ⌘C copies the row as TSV. Context menu: Copy Message, Copy Row, Show ±5 minutes. CSV/TSV formatting lives in a tested helper.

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
