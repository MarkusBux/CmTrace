//
//  CmTraceApp.swift
//  CmTrace
//

import SwiftUI

@main
struct CmTraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            LogWindow()
        }

        Settings { }
    }
}
