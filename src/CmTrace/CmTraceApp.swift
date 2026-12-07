//
//  CmTraceApp.swift
//  CmTrace
//

import SwiftUI

@main
struct CmTraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The value is the id of an `OpenRequest`: windows opened for files carry it, plain new windows have none
        WindowGroup(id: "log", for: OpenRequest.ID.self) { $requestID in
            LogWindow(requestID: requestID)
        }
        // Opened files are routed by `OpenRequestRouter`; SwiftUI must not open a window of its own for them
        .handlesExternalEvents(matching: ["*"])
        .commands { LogCommands() }

        Settings { SettingsView() }
    }
}
