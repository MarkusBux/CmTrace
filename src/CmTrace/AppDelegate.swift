//
//  AppDelegate.swift
//  CmTrace2
//
//  Created by Markus Bux on 11.12.20.
//

import Cocoa
import os
import UniformTypeIdentifiers


@main
class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger.appDelegate
    
    @IBOutlet weak var highlightErrorMenuItem: NSMenuItem!
    @IBOutlet weak var highlightWarningMenuItem: NSMenuItem!
    @IBOutlet weak var detailViewMenuItem: NSMenuItem!
    
    
    private var preferencesController:NSWindowController?
    
    /// Created and active `WindowController`s
    private var windowControllers:[WindowController] = []
    
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
    
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
    
    @IBAction func showPreferences(_ sender: Any) {
        if preferencesController == nil {
            let storyboard = NSStoryboard(name: NSStoryboard.Name("Preferences"), bundle: nil)
            preferencesController = storyboard.instantiateInitialController() as? NSWindowController
        }
        
        preferencesController?.showWindow(self)
    }
    
    @IBAction func newDocument(_ sender:Any?) {
        if let mainWindowController = NSStoryboard.main?.instantiateInitialController() as? WindowController {
            windowControllers.append(mainWindowController)
            mainWindowController.showWindow(self)
        }
    }
    
    @IBAction func openDocument(_ sender:Any?) {
        let p = NSOpenPanel.logFilePanel
        let handleResult = { (result: NSApplication.ModalResponse) in
            guard result == NSApplication.ModalResponse.OK else { return }
            
            for url in p.urls {
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            }
            self.openFilesWithMainWindow(p.urls)
        }
        
        if let window = NSApp.mainWindow {
            p.beginSheetModal(for: window, completionHandler: handleResult)
        } else {
            handleResult(p.runModal())
        }
    }
    
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        logger.debug("Try to open: '\(filenames)'")
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        guard urls.count > 0 else {
            logger.error("Could not convert any filename to a valid URL!")
            return
        }
        openFilesWithMainWindow(urls)
    }
    
    private func openFilesWithMainWindow(_ files:[URL]) {
        guard let splitController = NSApp.mainWindow?.contentViewController as? NSSplitViewController else { return }
        guard let contentController = splitController.children[0] as? TableViewController else { return }
        contentController.loadFiles(files)
    }
    
    func removeWindowController(_ controller: WindowController) {
        windowControllers.removeAll { $0 === controller}
    }
    
}


extension NSOpenPanel {
    /// Shared preconfigured NSOpenPanel
    static var logFilePanel: NSOpenPanel {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.canChooseFiles = true
        // `.lo_` is used by CM for rolled-over log files
        p.allowedContentTypes = [.log] + (UTType(filenameExtension: "lo_").map { [$0] } ?? [])
        return p
    }
}
