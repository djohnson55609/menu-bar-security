import CryptoKit
import Foundation

/// The startup items you have looked at and accepted.
///
/// The file is yours to write, so a program running as you could add itself to
/// it. The app shows when it was saved and a fingerprint so a change can be seen.
struct Baseline: Codable {

    enum Change: String {
        case added = "New", changed = "Changed", removed = "Removed", same = ""
    }

    struct Marked: Equatable {
        let change: Change
        let row: StartupRow
    }

    /// Raised when what is compared changes, so older files are not trusted.
    static let currentVersion = 2

    struct Outdated: Error {}

    private struct Header: Decodable { let version: Int? }

    var version = currentVersion
    let saved: Date
    let rows: [StartupRow]

    init(saved: Date, rows: [StartupRow]) {
        self.saved = saved
        self.rows = rows
    }

    static var file: URL {
        URL(fileURLWithPath: ScriptRunner.accountHome())
            .appendingPathComponent("Library/Application Support/MenuBarSecurityMonitor/startup-baseline.json")
    }

    /// Nil if none has been saved; an error if there is one that cannot be read.
    static func load(from url: URL) throws -> (baseline: Baseline, fingerprint: String)? {
        // lstat, so a dangling link or an unreadable folder is not "no baseline".
        var info = stat()
        if lstat(url.path, &info) != 0 && errno == ENOENT { return nil }
        let data = try Data(contentsOf: url)
        guard try JSONDecoder().decode(Header.self, from: data).version == currentVersion else { throw Outdated() }
        return (try JSONDecoder().decode(Baseline.self, from: data), fingerprint(data))
    }

    private static func fingerprint(_ data: Data) -> String {
        String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(12))
    }

    /// Returns the fingerprint of what was written. Reading the file back would
    /// trust whatever replaced it in between.
    @discardableResult
    func save(to url: URL) throws -> String {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return Self.fingerprint(data)
    }

    /// New, changed and removed items first, then the rest in the order given.
    /// Items from a check that did not run are never reported as removed.
    static func compare(_ rows: [StartupRow], to baseline: Baseline, failed: Set<String>) -> [Marked] {
        // cron and shell names carry line numbers, so match those on their text.
        func identity(_ row: StartupRow) -> [String] {
            let lineBased = (row.check == "cron" || row.check == "shell") && !row.name.isEmpty
                && row.name.last?.isNumber == true && row.name.contains(":")
            return [row.check, row.source, lineBased ? row.runs : row.name]
        }
        func material(_ row: StartupRow) -> [String] {
            [row.runs, row.trigger, row.runsAs, row.signature, row.flags, row.signer, row.fingerprint]
        }
        var remaining = baseline.rows
        var changes = [Change](repeating: .added, count: rows.count)
        // Exact matches first, so a second item with the same name cannot hide.
        for (index, row) in rows.enumerated() {
            if let match = remaining.firstIndex(where: { identity($0) == identity(row) && material($0) == material(row) }) {
                changes[index] = .same
                remaining.remove(at: match)
            }
        }
        for (index, row) in rows.enumerated() where changes[index] == .added {
            if let match = remaining.firstIndex(where: { identity($0) == identity(row) }) {
                changes[index] = .changed
                remaining.remove(at: match)
            }
        }
        let current = zip(changes, rows).map { Marked(change: $0, row: $1) }
        let removed = remaining.filter { !failed.contains($0.check) && !failed.contains(StartupScan.check(forSection: $0.check)) }
            .map { Marked(change: .removed, row: $0) }
        return current.filter { $0.change == .added } + current.filter { $0.change == .changed }
            + removed + current.filter { $0.change == .same }
    }
}
