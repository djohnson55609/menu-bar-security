import Foundation

/// One privacy permission, ready to show in the results table.
struct PrivacyRow: Equatable {
    let app: String
    let permission: String
    let allowed: String
    let risk: String
    let signature: String
    let flags: String
    let database: String
    let detail: String
    var isFlagged: Bool { !flags.isEmpty }
}

struct PrivacyReport {
    let rows: [PrivacyRow]
    let skipped: [String]
    let notes: [String]
}

/// Runs the bundled `tccaudit` and turns its JSON into table rows.
/// Everything here is blocking and must be called off the main thread.
enum PrivacyScan {

    static let timeout: TimeInterval = 180

    private struct Output: Decodable {
        struct Section: Decodable {
            let title: String
            let skipped: String
            let notes: [String]
            let grants: [Grant]
        }
        struct Grant: Decodable {
            let database: String
            let service: String
            let service_label: String
            let risk: String
            let client: String
            let allowed: String
            let signature: String
            let signer: String
            let flags: [String]
            let error: String
            let client_path: String
            let last_modified: String
            let target: String
            let requirement_check: String
        }
        let sections: [Section]
    }

    static func parse(_ data: Data) throws -> PrivacyReport {
        let output = try JSONDecoder().decode(Output.self, from: data)
        let clean = StartupScan.clean
        var rows: [PrivacyRow] = []
        var skipped: [String] = []
        var notes: [String] = []
        for section in output.sections {
            if !section.skipped.isEmpty {
                skipped.append(clean("\(section.title): \(section.skipped)"))
            }
            notes += section.notes.map { clean("\(section.title): \($0)") }
            for grant in section.grants {
                let problems = grant.flags + (grant.error.isEmpty ? [] : [grant.error])
                var permission = grant.service_label.isEmpty ? grant.service : grant.service_label
                if !grant.target.isEmpty { permission += " → \(grant.target)" }
                let detail = [
                    ("Service", grant.service), ("Path", grant.client_path), ("Signed by", grant.signer),
                    ("Requirement", grant.requirement_check), ("Changed", grant.last_modified),
                ].filter { !$0.1.isEmpty }.map { "\($0.0): \(clean($0.1))" }.joined(separator: "\n")
                rows.append(PrivacyRow(
                    app: clean(grant.client), permission: clean(permission), allowed: clean(grant.allowed),
                    risk: clean(grant.risk), signature: clean(grant.signature),
                    flags: clean(problems.joined(separator: "; ")), database: clean(grant.database),
                    detail: detail))
            }
        }
        return PrivacyReport(rows: rows.filter(\.isFlagged) + rows.filter { !$0.isFlagged },
                             skipped: skipped, notes: notes)
    }

    static func summary(_ report: PrivacyReport, time: String) -> String {
        var lines: [String] = []
        // A redirected database means the results may not be the real ones.
        lines += report.notes.map { "WARNING: \($0)" }
        if !report.skipped.isEmpty {
            lines.append("INCOMPLETE: not everything was read. To read it, give this app Full Disk Access (button below), then quit and reopen it.")
        }
        let flagged = report.rows.filter(\.isFlagged).count
        lines.append("\(report.rows.count) permissions, \(flagged) flagged. Scanned \(time). Flags are hints, not verdicts.")
        if report.skipped.isEmpty && report.notes.isEmpty {
            lines.append("Both databases were read. When you are done, switch Full Disk Access off.")
        }
        lines += report.skipped.map { "Skipped: \($0)" }
        return lines.joined(separator: "\n")
    }

    static func run() throws -> PrivacyReport {
        let result = try ScriptRunner.run("tccaudit", ["--json"], timeout: timeout)
        guard !result.timedOut, result.status == 0 else {
            throw StartupScan.Failure(errorDescription: result.timedOut
                ? "tccaudit timed out." : "tccaudit failed (exit \(result.status)).")
        }
        return try parse(result.stdout)
    }
}
