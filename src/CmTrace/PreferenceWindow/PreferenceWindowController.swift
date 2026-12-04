//
//  PreferenceWindowController.swift
//  CmTrace2
//
//  Created by Markus Bux on 17.12.20.
//

import Cocoa

class PreferenceWindowController: NSWindowController, NSWindowDelegate {

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        
        // Hide the window instead of closing
        self.window?.orderOut(sender)
        return false
    }
}
