import Foundation

/// Whether a launch agent or daemon is running now, from `launchctl print`.
/// Apple does not promise that output format, so anything unexpected is "unknown".
enum LaunchStatus {

    /// Where launchd might know the job. Agents can live in either user domain.
    static func targets(for row: StartupRow, uid: uid_t) -> [String] {
        let domains: [String]
        switch row.check {
        case "user-launchagents", "system-launchagents": domains = ["gui/\(uid)", "user/\(uid)"]
        case "system-launchdaemons": domains = ["system"]
        default: return []
        }
        // A "/" would point the question at a different job.
        guard !row.label.isEmpty, !row.label.contains("/") else { return [] }
        return domains.map { "\($0)/\(row.label)" }
    }

    static func describe(_ output: String, source: String) -> String {
        var values: [String: String] = [:]
        // Only the job's own fields, one tab deep.
        for line in output.components(separatedBy: "\n") where line.hasPrefix("\t") && !line.hasPrefix("\t\t") {
            let parts = line.dropFirst().components(separatedBy: " = ")
            guard parts.count == 2, ["path", "state", "pid", "runs"].contains(parts[0]) else { continue }
            // A repeat means a value in the job's settings is posing as a field.
            guard values[parts[0]] == nil else { return "unknown" }
            values[parts[0]] = parts[1]
        }
        guard let path = values["path"], let state = values["state"] else { return "unknown" }
        guard path == source else { return "not loaded (label used by another file)" }
        if state == "running" {
            return values["pid"].map { "running (pid \($0))" } ?? "running"
        }
        return values["runs"].map { "\(state), ran \($0)×" } ?? state
    }

    static func launchctl(_ target: String) -> (status: Int32, output: String) {
        guard let result = try? SecurityCheck.runTool("/bin/launchctl", ["print", target], timeout: 5),
              !result.timedOut else { return (-1, "") }
        return (result.status, String(decoding: result.stdout, as: UTF8.self))
    }

    static func query(_ row: StartupRow,
                      run: (String) -> (status: Int32, output: String) = launchctl) -> String {
        let targets = targets(for: row, uid: getuid())
        guard !targets.isEmpty else { return "" }
        for target in targets {
            let result = run(target)
            if result.status == 0 { return describe(result.output, source: row.source) }
            // 113 is "no such service"; anything else tells us nothing.
            if result.status != 113 { return "unknown" }
        }
        return "not loaded"
    }
}
