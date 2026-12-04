//
//  DetailViewController.swift
//  CmTrace
//
//  Created by Markus Bux on 05.12.22.
//

import Foundation
import Cocoa
import CmTraceParser

class DetailViewController: NSViewController {
    
  
    @IBOutlet weak var severityLabel: NSTextField!
    @objc dynamic var logLevel:String = ""
    
    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
    
    public func displayLogItem(_ item: LogItem) {
        self.representedObject = item
        setSeverity(item.logLevel)
    }
    
    private func setSeverity(_ severity: LogItem.LogLevel) {
        if let color = severity.color {
            severityLabel.drawsBackground = true
            severityLabel.backgroundColor = color
        } else {
            severityLabel.drawsBackground = false
        }
        logLevel = severity.description
    }
}
