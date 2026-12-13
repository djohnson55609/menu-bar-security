import AppKit

/// The two results windows and how each scan fills its table.
extension ScanWindowController {

    private static func timeNow() -> String {
        DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    }

    static func startupItems() -> ScanWindowController {
        ScanWindowController(
            title: "Startup Items",
            columns: [("Status", 70), ("Name", 220), ("Running", 160), ("Runs", 320), ("When", 130),
                      ("As", 50), ("Signature", 80), ("Flags", 260), ("Location", 160)],
            canAccept: true
        ) {
            try startupTable(StartupScan.run())
        }
    }

    private static func startupTable(_ report: StartupReport) -> ScanTable {
        var marked = report.rows.map { Baseline.Marked(change: .same, row: $0) }
        var damaged = false
        let comparison: String
        do {
            if let loaded = try Baseline.load(from: Baseline.file) {
                marked = Baseline.compare(report.rows, to: loaded.baseline, failed: report.missing)
                let count = { (change: Baseline.Change) in marked.filter { $0.change == change }.count }
                let saved = DateFormatter.localizedString(from: loaded.baseline.saved,
                                                          dateStyle: .medium, timeStyle: .short)
                comparison = "\(count(.added)) new, \(count(.changed)) changed, \(count(.removed)) removed "
                    + "since the baseline of \(saved) (fingerprint \(loaded.fingerprint))."
            } else {
                comparison = "No baseline yet. Check each item, then Accept as Baseline."
            }
        } catch is Baseline.Outdated {
            comparison = "The saved baseline is from an older version that compared less. Check each item and accept again."
        } catch {
            damaged = true
            comparison = "WARNING: the baseline file is damaged, so nothing is compared. Something changed it."
        }
        let status = StartupScan.summary(report, time: timeNow(), comparison: comparison)
            + "\nCompared: each plist, program and file argument. Not compared: files those open in turn."

        var table = ScanTable(
            rows: marked.map { entry in
                let row = entry.row
                let running = entry.change == .removed ? "" : LaunchStatus.query(row)
                return [entry.change.rawValue, row.name, running, row.runs, row.trigger, row.runsAs,
                        row.signature, row.flags, row.location]
            },
            details: marked.map { "File: \($0.row.source)" },
            status: status)
        // A partial scan must not become what you compare against.
        if report.missing.isEmpty {
            let replacing = damaged ? " This replaces the damaged file." : ""
            table.accept = (
                question: "\(report.rows.count) items, \(report.rows.filter(\.isFlagged).count) flagged. "
                    + "Anything accepted will no longer show as new.\(replacing)",
                save: {
                    let fingerprint = try Baseline(saved: Date(), rows: report.rows).save(to: Baseline.file)
                    NotificationCenter.default.post(name: .baselineAccepted, object: fingerprint)
                })
        }
        return table
    }

    static func privacyPermissions() -> ScanWindowController {
        ScanWindowController(
            title: "Privacy Permissions",
            columns: [("App", 260), ("Permission", 220), ("Allowed", 70), ("Risk", 60),
                      ("Signature", 90), ("Flags", 300), ("Database", 70)],
            extraButton: ("Open Full Disk Access Settings",
                          URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        ) {
            let report = try PrivacyScan.run()
            return ScanTable(
                rows: report.rows.map { [$0.app, $0.permission, $0.allowed, $0.risk, $0.signature, $0.flags, $0.database] },
                details: report.rows.map(\.detail),
                status: PrivacyScan.summary(report, time: timeNow()))
        }
    }
}
