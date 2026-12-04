//
//  LogWindow.swift
//  CmTrace
//

import SwiftUI

/// The content of one log viewer window.
struct LogWindow: View {
    @State private var model = LogViewerModel()

    var body: some View {
        ContentUnavailableView("No files loaded", systemImage: "doc.text.magnifyingglass")
            .frame(minWidth: 480, minHeight: 320)
    }
}

#Preview {
    LogWindow()
}
