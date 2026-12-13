import AppKit

/// The two results windows and how each scan fills its table.
extension ScanWindowController {

    private static func timeNow() -> String {
        DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    }

    static func startupItems() -> ScanWindowController {
        ScanWindowController(
            title: "Startup Items",
            columns: [("Name", 220), ("Runs", 320), ("When", 130), ("As", 50),
                      ("Signature", 80), ("Flags", 260), ("Location", 160)]
        ) {
            let report = try StartupScan.run()
            return ScanTable(
                rows: report.rows.map { [$0.name, $0.runs, $0.trigger, $0.runsAs, $0.signature, $0.flags, $0.location] },
                details: report.rows.map { "File: \($0.source)" },
                status: StartupScan.summary(report, time: timeNow()))
        }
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
