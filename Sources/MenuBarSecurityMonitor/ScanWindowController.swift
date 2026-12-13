import AppKit

/// The "Startup Items" window: a table of everything set to start by itself.
final class ScanWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {

    private static let columns: [(title: String, width: CGFloat, value: (StartupRow) -> String)] = [
        ("Name", 220, { $0.name }),
        ("Runs", 320, { $0.runs }),
        ("When", 130, { $0.trigger }),
        ("As", 50, { $0.runsAs }),
        ("Signature", 80, { $0.signature }),
        ("Flags", 260, { $0.flags }),
        ("Location", 160, { $0.location }),
    ]

    private var rows: [StartupRow] = []
    private var isScanning = false
    private let table = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Scan Again", target: nil, action: nil)
    private let detail = NSTextView()
    private(set) var window: NSWindow?
    /// Called as the window closes, so the app can leave the Dock if nothing else is open.
    var onClose: ((NSWindow) -> Void)?

    func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let window = self.window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        scan()
    }

    func windowWillClose(_ notification: Notification) {
        if let window { onClose?(window) }
    }

    @objc private func scan() {
        guard !isScanning else { return }
        isScanning = true
        button.isEnabled = false
        status.stringValue = "Scanning…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try StartupScan.run() }
            DispatchQueue.main.async { self.finish(result) }
        }
    }

    private func finish(_ result: Result<StartupReport, Error>) {
        isScanning = false
        button.isEnabled = true
        switch result {
        case .success(let report):
            rows = report.rows
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            status.stringValue = StartupScan.summary(report, time: time)
        case .failure(let error):
            rows = []
            status.stringValue = "Scan failed: \(error.localizedDescription)"
        }
        table.deselectAll(nil)
        table.reloadData()
        showDetail()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 420),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Startup Items"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        for (index, column) in Self.columns.enumerated() {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(index)))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        // The selected row in full, as text that can be copied.
        let detailScroll = NSTextView.scrollableTextView()
        detail.frame = NSRect(origin: .zero, size: detailScroll.contentSize)
        detail.autoresizingMask = [.width]
        detail.isEditable = false
        detail.isRichText = false
        detail.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        detailScroll.documentView = detail

        button.target = self
        button.action = #selector(scan)

        let stack = NSStackView(views: [status, scroll, detailScroll, button])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        detailScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        detailScroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        window.contentView = stack
        showDetail()
        return window
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let index = Int(id) else { return nil }
        let text = Self.columns[index].value(rows[row])
        let label = NSTextField(labelWithString: StartupScan.cellText(text))
        label.lineBreakMode = .byTruncatingMiddle
        // Hovering shows the full text and the file it came from.
        label.toolTip = text + "\n" + rows[row].source
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showDetail()
    }

    private func showDetail() {
        guard rows.indices.contains(table.selectedRow) else {
            detail.string = "Select a row to see it in full."
            return
        }
        let row = rows[table.selectedRow]
        detail.string = (Self.columns.map { "\($0.title): \($0.value(row))" } + ["File: \(row.source)"])
            .joined(separator: "\n")
    }
}
