import AppKit

/// What one scan puts in a results window.
struct ScanTable {
    let rows: [[String]]
    /// Extra text for each row, shown with its cells when the row is selected.
    let details: [String]
    let status: String
    /// Set only when this result is complete enough to save as the baseline.
    var accept: (question: String, save: () throws -> Void)? = nil
}

/// A results window: a status line, a table, the selected row in full, buttons.
final class ScanWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {

    private let title: String
    private let columns: [(title: String, width: CGFloat)]
    private let perform: () throws -> ScanTable
    private let extraButton: (title: String, open: URL)?
    private let canAccept: Bool
    private let acceptButton = NSButton(title: "Accept as Baseline…", target: nil, action: nil)

    private var result = ScanTable(rows: [], details: [], status: "")
    private var isScanning = false
    private let table = NSTableView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "Scan Again", target: nil, action: nil)
    private let detail = NSTextView()
    private(set) var window: NSWindow?
    /// Called as the window closes, so the app can leave the Dock if nothing else is open.
    var onClose: ((NSWindow) -> Void)?

    init(title: String, columns: [(title: String, width: CGFloat)],
         extraButton: (title: String, open: URL)? = nil,
         canAccept: Bool = false,
         perform: @escaping () throws -> ScanTable) {
        self.title = title
        self.columns = columns
        self.extraButton = extraButton
        self.canAccept = canAccept
        self.perform = perform
    }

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
        acceptButton.isEnabled = false
        status.stringValue = "Scanning…"
        let perform = self.perform
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try perform() }
            DispatchQueue.main.async { self.finish(outcome) }
        }
    }

    private func finish(_ outcome: Result<ScanTable, Error>) {
        isScanning = false
        button.isEnabled = true
        switch outcome {
        case .success(let table):
            result = table
        case .failure(let error):
            result = ScanTable(rows: [], details: [], status: "Scan failed: \(error.localizedDescription)")
        }
        status.stringValue = result.status
        acceptButton.isEnabled = result.accept != nil
        table.deselectAll(nil)
        table.reloadData()
        showDetail()
    }

    /// Saves exactly what is on screen, after you confirm.
    @objc private func acceptBaseline() {
        guard let accept = result.accept else { return }
        let alert = NSAlert()
        alert.messageText = "Accept these as the baseline?"
        alert.informativeText = accept.question
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Accept")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try accept.save()
            scan()
        } catch {
            status.stringValue = "Could not save the baseline: \(error.localizedDescription)"
        }
    }

    @objc private func openExtra() {
        if let url = extraButton?.open { NSWorkspace.shared.open(url) }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 480),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        for (index, column) in columns.enumerated() {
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
        var buttons = [button]
        if canAccept {
            acceptButton.target = self
            acceptButton.action = #selector(acceptBaseline)
            buttons.append(acceptButton)
        }
        if let extraButton {
            buttons.append(NSButton(title: extraButton.title, target: self, action: #selector(openExtra)))
        }

        let stack = NSStackView(views: [status, scroll, detailScroll, NSStackView(views: buttons)])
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

    func numberOfRows(in tableView: NSTableView) -> Int { result.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let index = Int(id) else { return nil }
        let text = result.rows[row][index]
        let label = NSTextField(labelWithString: StartupScan.cellText(text))
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = text
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        showDetail()
    }

    private func showDetail() {
        let row = table.selectedRow
        guard result.rows.indices.contains(row) else {
            detail.string = "Select a row to see it in full."
            return
        }
        let cells = zip(columns, result.rows[row]).map { "\($0.title): \($1)" }
        detail.string = (cells + [result.details[row]]).joined(separator: "\n")
    }
}
