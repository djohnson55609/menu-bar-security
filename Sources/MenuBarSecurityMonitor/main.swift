import AppKit

// MenuBarSecurityMonitor entry point.
//
// This file intentionally contains only top-level code because an SPM
// executable may only contain top-level statements in `main.swift`.

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let delegate = AppDelegate()
app.delegate = delegate

app.run()
