import Foundation

/// One autostart item, ready to show in the results table.
struct StartupRow: Equatable, Codable {
    let name: String
    let runs: String
    let trigger: String
    let runsAs: String
    let signature: String
    let flags: String
    let location: String
    let source: String
    /// pershunt's section key, e.g. "user-launchagents".
    let check: String
    /// Exactly what launchd calls a launch item (`name` is cleaned for display).
    var label = ""
    var signer = ""
    /// pershunt's hash of the files and raw command behind the item.
    var fingerprint = ""
    var isFlagged: Bool { !flags.isEmpty }
}

struct StartupReport {
    let rows: [StartupRow]
    let skipped: [String]
    /// Checks that did not run at all, so the table is missing items.
    var failed: [String] = []
    /// Which of `StartupScan.checks` are missing some or all of their items.
    var missing: Set<String> = []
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
            let key: String
            let title: String
            let skipped: String
            let findings: [Finding]
            let files: [File]?
        }
        struct File: Decodable {
            let path: String
            let fingerprint: String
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
            let signer: String?
            let fingerprint: String?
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

    /// `comparison` is the line about the baseline. INCOMPLETE always comes first.
    static func summary(_ report: StartupReport, time: String, comparison: String? = nil) -> String {
        var lines: [String] = []
        let gaps = report.failed + report.skipped
        if !report.failed.isEmpty || !report.missing.isEmpty {
            lines.append("INCOMPLETE: \(gaps.joined(separator: "; ")). Items are missing from this list.")
        }
        if let comparison { lines.append(comparison) }
        let flagged = report.rows.filter(\.isFlagged).count
        lines.append("\(report.rows.count) items, \(flagged) flagged. Scanned \(time). Flags are hints, not verdicts.")
        lines.append(notChecked)
        if lines.first?.hasPrefix("INCOMPLETE") != true {
            lines += report.skipped.map { "Skipped: \($0)" }
        }
        return lines.joined(separator: "\n")
    }

    static func check(forSection key: String) -> String {
        key.contains("launch") ? "launchd" : key
    }

    static func parse(_ data: Data) throws -> StartupReport {
        let output = try JSONDecoder().decode(Output.self, from: data)
        var rows: [StartupRow] = []
        var skipped: [String] = []
        var missing: Set<String> = []
        for section in output.sections {
            if !section.skipped.isEmpty {
                skipped.append(clean("\(section.title): \(section.skipped)"))
                missing.insert(section.key)
            }
            for file in section.files ?? [] {
                rows.append(StartupRow(
                    name: clean((file.path as NSString).lastPathComponent),
                    runs: "whole file (any change counts)", trigger: "", runsAs: "", signature: "",
                    flags: "", location: clean(section.title), source: clean(file.path),
                    check: section.key, fingerprint: file.fingerprint))
            }
            for finding in section.findings {
                // Show the whole command: "/bin/bash" alone hides the script.
                let command = ([finding.program].compactMap { $0 } + finding.arguments).joined(separator: " ")
                let problems = finding.flags + (finding.error.isEmpty ? [] : [finding.error])
                // pershunt falls back to the file name when a plist cannot be read.
                let fileName = (finding.source as NSString).lastPathComponent
                let label = !finding.error.isEmpty && finding.name == fileName && fileName.hasSuffix(".plist")
                    ? String(fileName.dropLast(6)) : finding.name
                rows.append(StartupRow(
                    name: clean(finding.name),
                    runs: clean(command.isEmpty ? finding.detail : command),
                    trigger: clean(finding.trigger),
                    runsAs: clean(finding.runs_as),
                    signature: clean(finding.signature),
                    flags: clean(problems.joined(separator: "; ")),
                    location: clean(section.title),
                    source: clean(finding.source),
                    check: section.key,
                    label: label,
                    signer: clean(finding.signer ?? ""),
                    fingerprint: finding.fingerprint ?? ""
                ))
            }
        }
        // Flagged items first, otherwise in the order pershunt reported them.
        return StartupReport(rows: rows.filter(\.isFlagged) + rows.filter { !$0.isFlagged }, skipped: skipped,
                             missing: missing)
    }

    static func run() throws -> StartupReport {
        // Refuse up front; the runner checks again before every script.
        if let reason = AppGuard.currentRefusal() {
            throw Failure(errorDescription: reason)
        }
        var rows: [StartupRow] = []
        var skipped: [String] = []
        var failed: [String] = []
        var missing: Set<String> = []
        for check in checks {
            let result = try ScriptRunner.run("pershunt", ["--only", check, "--json"], timeout: timeout)
            guard !result.timedOut, result.status == 0 else {
                missing.insert(check)
                failed.append("\(check): " + (result.timedOut ? "timed out" : "failed (exit \(result.status))"))
                continue
            }
            let report = try parse(result.stdout)
            rows += report.rows
            skipped += report.skipped
            missing.formUnion(report.missing)
        }
        return StartupReport(rows: rows.filter(\.isFlagged) + rows.filter { !$0.isFlagged }, skipped: skipped, failed: failed,
                             missing: missing)
    }
}
