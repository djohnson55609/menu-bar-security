import Foundation

/// One autostart item, ready to show in the results table.
struct StartupRow: Equatable {
    let name: String
    let runs: String
    let trigger: String
    let runsAs: String
    let signature: String
    let flags: String
    let location: String
    let source: String
    var isFlagged: Bool { !flags.isEmpty }
}

struct StartupReport {
    let rows: [StartupRow]
    let skipped: [String]
    /// Checks that did not run at all, so the table is missing items.
    var failed: [String] = []
}

/// Runs the bundled `pershunt` and turns its JSON into table rows.
/// Everything here is blocking and must be called off the main thread.
enum StartupScan {

    /// Login Items ("btm") is left out: without root `sfltool` stalls and may
    /// ask for a password.
    static let checks = ["launchd", "shell", "cron"]
    static let notChecked = "Login Items were not checked (that needs root)."
    static let timeout: TimeInterval = 90

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private struct Output: Decodable {
        struct Section: Decodable {
            let title: String
            let skipped: String
            let findings: [Finding]
        }
        struct Finding: Decodable {
            let source: String
            let name: String
            let program: String?
            let arguments: [String]
            let trigger: String
            let runs_as: String
            let signature: String
            let flags: [String]
            let error: String
            let detail: String
        }
        let sections: [Section]
    }

    /// Longest command shown in a table cell without a length marker.
    static let longText = 80

    /// Characters that take no visible space but are not control characters.
    private static let fillers: Set<UInt32> = [0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0]

    /// Names and commands come from files anyone may have written, so strip
    /// whatever could disguise them: control and text-direction characters,
    /// invisible fillers, and padding.
    static func clean(_ text: String) -> String {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            if fillers.contains(scalar.value) { return " " }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return " "
            default: return scalar
            }
        }))
        return visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A cell shows only the ends of a long value, so say that there is more.
    static func cellText(_ text: String) -> String {
        text.count > longText ? "[\(text.count) chars] \(text)" : text
    }

    /// The scanner finds tools on PATH and `python3` honours DEVELOPER_DIR, so
    /// it gets a fixed environment instead of whatever the app inherited.
    static func environment(home: String = NSHomeDirectory()) -> [String: String] {
        ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    static func summary(_ report: StartupReport, time: String) -> String {
        var lines: [String] = []
        if !report.failed.isEmpty {
            lines.append("INCOMPLETE: \(report.failed.joined(separator: "; ")). Items are missing from this list.")
        }
        let flagged = report.rows.filter(\.isFlagged).count
        lines.append("\(report.rows.count) items, \(flagged) flagged. Scanned \(time). Flags are hints, not verdicts.")
        lines.append(notChecked)
        lines += report.skipped.map { "Skipped: \($0)" }
        return lines.joined(separator: "\n")
    }

    static func parse(_ data: Data) throws -> StartupReport {
        let output = try JSONDecoder().decode(Output.self, from: data)
        var rows: [StartupRow] = []
        var skipped: [String] = []
        for section in output.sections {
            if !section.skipped.isEmpty {
                skipped.append(clean("\(section.title): \(section.skipped)"))
            }
            for finding in section.findings {
                // Show the whole command: "/bin/bash" alone hides the script.
                let command = ([finding.program].compactMap { $0 } + finding.arguments).joined(separator: " ")
                let problems = finding.flags + (finding.error.isEmpty ? [] : [finding.error])
                rows.append(StartupRow(
                    name: clean(finding.name),
                    runs: clean(command.isEmpty ? finding.detail : command),
                    trigger: clean(finding.trigger),
                    runsAs: clean(finding.runs_as),
                    signature: clean(finding.signature),
                    flags: clean(problems.joined(separator: "; ")),
                    location: clean(section.title),
                    source: clean(finding.source)
                ))
            }
        }
        // Flagged items first, otherwise in the order pershunt reported them.
        return StartupReport(rows: rows.filter(\.isFlagged) + rows.filter { !$0.isFlagged }, skipped: skipped)
    }

    static func run() throws -> StartupReport {
        guard let script = Bundle.main.resourceURL?.appendingPathComponent("pershunt/pershunt.py"),
              FileManager.default.fileExists(atPath: script.path) else {
            throw Failure(errorDescription: "pershunt is not inside the app. Build it with scripts/make-app.sh.")
        }
        var rows: [StartupRow] = []
        var skipped: [String] = []
        var failed: [String] = []
        for check in checks {
            let result = try SecurityCheck.runTool(
                "/usr/bin/python3",
                ["-E", "-s", "-B", script.path, "--only", check, "--json"],
                timeout: timeout,
                environment: environment())
            guard !result.timedOut, result.status == 0 else {
                failed.append("\(check): " + (result.timedOut ? "timed out" : "failed (exit \(result.status))"))
                continue
            }
            let report = try parse(result.stdout)
            rows += report.rows
            skipped += report.skipped
        }
        return StartupReport(rows: rows.filter(\.isFlagged) + rows.filter { !$0.isFlagged }, skipped: skipped, failed: failed)
    }
}
