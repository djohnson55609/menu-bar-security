import AppKit
import ServiceManagement

/// The heart of the app: creates the menu bar status item, runs security
/// checks in the background, and manages the dashboard window.
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    // The menu bar item that hosts our menu.
    private var statusItem: NSStatusItem?

    // The dashboard window. Kept for the app's lifetime (not released on close).
    private var dashboardWindow: NSWindow?

    // The text view inside the dashboard window (so we can update it later).
    private var dashboardTextView: NSTextView?

    // Auto-refresh timer for real-time monitoring.
    private var statusTimer: Timer?

    private let startupItems = ScanWindowController.startupItems()
    private let privacy = ScanWindowController.privacyPermissions()
    private let startupWatch = StartupWatch()

    // Security checks run serially on this queue, never on the main thread.
    private let checkQueue = DispatchQueue(label: "security-check", qos: .utility)
    private var isChecking = false

    // Failed auth attempts accumulated across checks (main thread only).
    private var alerts = AlertTracker()

    // The most recent report (main thread only).
    private var lastReport: SecurityReport?

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        for controller in [startupItems, privacy] {
            controller.onClose = { [weak self] window in self?.leaveDockIfNothingOpen(closing: window) }
        }
        buildStatusItem()
        startStatusTimer()
        startupWatch.onUpdate = { [weak self] in self?.updateStatusItem() }
        startupWatch.onOpen = { [weak self] in self?.startupItems.show() }
        startupWatch.start()
        runCheck(showDashboard: false)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { leaveDockIfNothingOpen(closing: window) }
    }

    /// Back to a menu-bar-only app (no Dock icon) once the last window closes.
    private func leaveDockIfNothingOpen(closing: NSWindow) {
        let stillOpen = [dashboardWindow, startupItems.window, privacy.window].compactMap { $0 }
            .contains { $0 !== closing && ($0.isVisible || $0.isMiniaturized) }
        if !stillOpen {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Status bar item

    private func buildStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        statusItem.button?.image = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: "Security Monitor")
        statusItem.button?.toolTip = "Menu Bar Security Monitor"

        let menu = NSMenu()
        let runItem = NSMenuItem(title: "Run Security Check…", action: #selector(runSecurityCheck), keyEquivalent: "")
        runItem.target = self
        menu.addItem(runItem)

        let openDashboardItem = NSMenuItem(title: "Open Dashboard", action: #selector(openDashboard), keyEquivalent: "")
        openDashboardItem.target = self
        menu.addItem(openDashboardItem)

        let startupItem = NSMenuItem(title: "Scan Startup Items…", action: #selector(scanStartupItems), keyEquivalent: "")
        startupItem.target = self
        menu.addItem(startupItem)

        let privacyItem = NSMenuItem(title: "Scan Privacy Permissions…", action: #selector(scanPrivacy), keyEquivalent: "")
        privacyItem.target = self
        menu.addItem(privacyItem)

        let clearItem = NSMenuItem(title: "Clear Alerts", action: #selector(clearAlerts), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        // Launch at Login needs a real .app bundle (see scripts/make-app.sh)
        // and macOS 13+; hidden when running via `swift run`.
        if #available(macOS 13.0, *), Bundle.main.bundleURL.pathExtension == "app" {
            menu.addItem(NSMenuItem.separator())
            let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
            loginItem.target = self
            loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(loginItem)
        }

        menu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        self.statusItem = statusItem
    }

    private func startStatusTimer() {
        // Real-time monitoring: re-run the check every 30 seconds. Added in
        // .common mode so it also fires while the menu is open.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.runCheck(showDashboard: false)
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    // MARK: - Menu actions

    @objc func runSecurityCheck() {
        runCheck(showDashboard: true)
    }

    @objc func openDashboard() {
        // Show immediately with whatever we have, then refresh.
        presentDashboard()
        runCheck(showDashboard: false)
    }

    @objc func scanStartupItems() {
        startupItems.show()
    }

    @objc func scanPrivacy() {
        privacy.show()
    }

    @objc func clearAlerts() {
        alerts.clear()
        refreshUI()
    }

    @available(macOS 13.0, *)
    @objc func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        sender.state = service.status == .enabled ? .on : .off
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc func quit() {
        statusTimer?.invalidate()
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Security check flow

    /// Runs a check on the background queue and applies the result on the
    /// main thread. Overlapping requests are coalesced.
    private func runCheck(showDashboard: Bool) {
        if showDashboard {
            presentDashboard()
        }
        guard !isChecking else { return }
        isChecking = true
        refreshUI()

        checkQueue.async { [weak self] in
            let report = SecurityCheck.run()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false
                self.lastReport = report
                self.alerts.merge(report.failedAuthAttempts, now: report.date)
                self.refreshUI()
            }
        }
    }

    /// Updates the status item, and the dashboard text if the window is open.
    private func refreshUI() {
        updateStatusItem()
        if dashboardWindow?.isVisible == true {
            dashboardTextView?.string = dashboardText()
        }
    }

    // MARK: - Status item update

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let alertCount = alerts.count
        let total = alertCount + startupWatch.count
        let hasAlerts = total > 0 || startupWatch.needsAttention
        button.image = NSImage(
            systemSymbolName: hasAlerts ? "exclamationmark.triangle.fill" : "shield.fill",
            accessibilityDescription: hasAlerts ? "Security alerts" : "Security Monitor"
        )
        button.title = total > 0 ? " \(total)" : ""

        var tip = "Menu Bar Security Monitor"
        if let report = lastReport {
            tip += "\nListening ports: \(report.listeningPorts.count)"
            tip += "\nFailed auth attempts (last hour): \(alertCount)"
            if report.logAccessError != nil { tip += "\n⚠︎ System log unavailable" }
        }
        button.toolTip = tip + "\n" + startupWatch.statusLines
    }

    // MARK: - Dashboard

    private func presentDashboard() {
        let window = dashboardWindow ?? makeDashboardWindow()
        dashboardTextView?.string = dashboardText()

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeDashboardWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Security Dashboard"
        // We keep a strong reference and reuse the window; letting AppKit
        // release it on close would leave us with a dangling window.
        window.isReleasedWhenClosed = false
        window.center()

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 420))

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 48, width: 560, height: 372))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder

        let textView = NSTextView(frame: scrollView.contentView.bounds)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        scrollView.documentView = textView
        container.addSubview(scrollView)
        dashboardTextView = textView

        let runButton = NSButton(frame: NSRect(x: 200, y: 8, width: 160, height: 32))
        runButton.title = "Run Security Check"
        runButton.bezelStyle = .rounded
        runButton.autoresizingMask = [.minXMargin, .maxXMargin]
        runButton.target = self
        runButton.action = #selector(runSecurityCheck)
        container.addSubview(runButton)

        window.contentView = container
        window.delegate = self
        dashboardWindow = window
        return window
    }

    private func dashboardText() -> String {
        guard let report = lastReport else {
            return "Running first security check…"
        }

        var lines: [String] = []
        let time = DateFormatter.localizedString(from: report.date, dateStyle: .none, timeStyle: .medium)
        lines.append(isChecking ? "Last checked \(time) — checking now…" : "Last checked \(time)")
        lines.append("")

        if report.listeningPorts.isEmpty {
            lines.append("No listening ports found.")
        } else {
            lines.append("Listening ports (\(report.listeningPorts.count)):")
            for port in report.listeningPorts {
                lines.append("• \(port.processName) (PID \(port.pid)) — port \(port.port) on \(port.localAddress)")
            }
        }
        lines.append("")

        if let error = report.logAccessError {
            lines.append("⚠︎ Failed authentication attempts: unavailable")
            lines.append("  \(error)")
        } else if alerts.count == 0 {
            lines.append("No failed authentication attempts in the last hour.")
        } else {
            lines.append("Failed authentication attempts, last hour (\(alerts.count)):")
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .medium
            for attempt in alerts.sorted {
                lines.append("• \(formatter.string(from: attempt.timestamp)) \(attempt.process) — \(attempt.message)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
