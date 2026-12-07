//
//  SettingsView.swift
//  CmTrace
//

import SwiftUI

/// The content of the Settings window.
///
/// The highlight options are the initial values of every new window. Changing them in a window does not write back.
struct SettingsView: View {
    @AppStorage(PreferenceKey.highlightWarningMessages) private var highlightWarnings = false
    @AppStorage(PreferenceKey.highlightErrorMessages) private var highlightErrors = false
    @AppStorage(PreferenceKey.presentOpenFileDialogOnLoad) private var presentOpenDialog = false

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                Form {
                    Section("New Windows") {
                        Toggle("Highlight error messages", isOn: $highlightErrors)
                        Toggle("Highlight warning messages", isOn: $highlightWarnings)
                    }
                    Section {
                        Toggle("Show the Open dialog for a new empty window", isOn: $presentOpenDialog)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 440, height: 240)
    }
}

#Preview {
    SettingsView()
}
