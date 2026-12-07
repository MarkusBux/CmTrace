# CmTrace

This is a macOS clone of the Configuration Manager log viewer for Windows. It parses the log file tokens and displays the result in a easily readable table structure. The app provides sorting, filtering as well as highlighting error or warning messages that have specified tokens within the log message.

The main purpose of this project is to learn Swift and macOS programming with a real life project. I'm a macOS user who administers Configuration Manager within client environments. Therefore this tool helps me to view the logs on my mac without the need to fire up a Windows machine.

![Screenshot](doc/images/CmTraceForMac.png)

**Features**
* Native SwiftUI app for macOS 26 (sandboxed)
* Open one or more log files in a window; the files are merged into one timeline to track an operation through different components. Several windows can be open at the same time
* Supported formats: CmTrace logs, `$$<...>` logs, setup logs, worker logs and MSI verbose logs
* Rotated logs: the matching `.lo_` / `.log` sibling is loaded together with a file (the app asks once for access to the folder and remembers it)
* Live tail: "Follow" (shift-command-F) shows new entries as they are written and scrolls along if the table is at the bottom
* Search in messages, plus filter tokens for severity, component and file
* Time range: show a range around an entry (+/- 5 minutes) and "Go to Time"
* Sort by columns (over all loaded entries), column customization, optional "File" column
* Highlighting of `Warning` and `Error` severity and of messages with a `Warning` or `Error` keyword
* Inspector with the full message and an error code lookup for HRESULT and Win32 codes (`0x...`)
* Copy rows (TSV) and export the filtered view as CSV
* Feedback for empty or unreadable files, Touch Bar support, Settings window

# Development

The log parsers are a Swift package in `src/CmTraceParser`, the app is an Xcode project in `src/CmTrace`. Both are opened through `CmTraceWS.xcworkspace`. Plan and status of the SwiftUI rewrite: `docs/swiftui-rewrite-plan.md`.

```sh
# Parser package tests
cd src/CmTraceParser && swift test

# Build and test the app (from the repository root)
xcodebuild -workspace CmTraceWS.xcworkspace -scheme CmTrace -destination 'platform=macOS' test
```

# Contribute

Contributions are welcome.
