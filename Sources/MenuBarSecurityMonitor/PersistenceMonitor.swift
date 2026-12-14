import Foundation

/// Decides what is worth telling you about after each check. No side effects.
struct PersistenceMonitor {

    enum State {
        case noBaseline
        case compared(fingerprint: String, items: [Baseline.Marked], incomplete: String?)
        case unreadable(String)
        case failed(String)
    }

    struct Alert: Equatable {
        let title: String
        let body: String
    }

    /// Items that differ from the baseline at the last check.
    private(set) var outstanding = 0
    private var reported: Set<String> = []
    private var expectedFingerprint: String?
    private var baselineTampered = false
    private var problem: String?
    private var hasNoBaseline = false
    private var listedBefore: Set<String> = []
    /// Files the last comparison raised a difference alert for.
    private var newlyReported: Set<String> = []

    /// True if something is wrong with the checking itself or with the baseline.
    var needsAttention: Bool { baselineTampered || hasNoBaseline || problem != nil }

    /// You saved a new baseline from the app.
    mutating func accepted(fingerprint: String) {
        expectedFingerprint = fingerprint
        baselineTampered = false
        hasNoBaseline = false
        reported = []
        outstanding = 0
    }

    mutating func evaluate(_ state: State) -> [Alert] {
        if case .noBaseline = state { hasNoBaseline = true }
        if case .compared = state { hasNoBaseline = false }
        switch state {
        case .noBaseline:
            problem = nil
            guard expectedFingerprint != nil else { return [] }
            expectedFingerprint = nil
            baselineTampered = true
            return [Alert(title: "Baseline is gone", body: "The app did not remove it. Check your startup items.")]
        case .unreadable(let why):
            return raise("Baseline cannot be read", why)
        case .failed(let why):
            return raise("Startup items could not be checked", why)
        case .compared(let fingerprint, let items, let incomplete):
            var alerts: [Alert] = []
            if let expected = expectedFingerprint, expected != fingerprint {
                baselineTampered = true
                alerts.append(Alert(title: "Baseline changed outside the app",
                                    body: "Something rewrote it. Check your startup items before accepting again."))
            }
            expectedFingerprint = fingerprint
            if let incomplete {
                alerts += raise("Startup check is incomplete", incomplete)
            } else {
                problem = nil
            }
            return alerts + differences(items)
        }
    }

    /// Launch files a folder event named that this check did not list: planted
    /// and removed, or there but unexamined. `listed` is what the check found.
    mutating func fleeting(touched: Set<String>, listed: Set<String>, known: Set<String>,
                           exists: (String) -> Bool) -> [Alert] {
        let unseen = touched.subtracting(listed).subtracting(known).subtracting(listedBefore).sorted()
        listedBefore = listed
        guard !unseen.isEmpty else { return [] }
        let gone = unseen.filter { !exists($0) }
        let title = gone.isEmpty ? "New launch file could not be checked" : "Launch file appeared, then vanished"
        let names = (gone.isEmpty ? unseen : gone)
        let shown = names.prefix(3).map { Self.short(($0 as NSString).lastPathComponent, 60) }.joined(separator: ", ")
        return [Alert(title: title, body: names.count > 3 ? "\(names.count) files, including \(shown)" : shown)]
    }

    /// Shell files an event named that this check has not already alerted on:
    /// changed and put back between checks, which comparing alone cannot see.
    mutating func rewritten(touched: Set<String>, items: [Baseline.Marked],
                            exists: (String) -> Bool) -> [Alert] {
        let written: [(path: String, alert: Alert)] = touched.sorted().compactMap { path in
            let found = items.filter { $0.row.check == "shell" && $0.row.source == path }
            let name = Self.short((path as NSString).lastPathComponent, 60)
            if found.isEmpty {
                return exists(path) ? nil : (path, Alert(title: "Shell file appeared, then vanished", body: name))
            }
            guard !newlyReported.contains(path) else { return nil }
            let state = found.allSatisfy { $0.change == .same }
                ? "matches your baseline" : "still differs from your baseline"
            return (path, Alert(title: "Shell file was written to",
                                body: "\(name) \(state). If you did not just edit it, check what ran."))
        }
        guard written.count > 3 else { return written.map(\.alert) }
        let shown = written.prefix(3).map { Self.short(($0.path as NSString).lastPathComponent, 40) }
        return [Alert(title: "Shell files were written to",
                      body: "\(written.count) files, including \(shown.joined(separator: ", "))")]
    }

    /// Text from a startup item, made safe to show and short.
    private static func short(_ text: String, _ length: Int) -> String {
        let clean = StartupScan.clean(text)
        return clean.count > length ? clean.prefix(length) + "…" : clean
    }

    /// Alerts once while the same problem lasts.
    private mutating func raise(_ title: String, _ body: String) -> [Alert] {
        let text = StartupScan.clean(body)
        defer { problem = title + "\u{0}" + text }
        return problem == title + "\u{0}" + text ? [] : [Alert(title: title, body: text)]
    }

    private mutating func differences(_ items: [Baseline.Marked]) -> [Alert] {
        let different = items.filter { $0.change != .same }
        func key(_ item: Baseline.Marked) -> String {
            [item.change.rawValue, item.row.check, item.row.source, item.row.name,
             item.row.runs, item.row.fingerprint].joined(separator: "\u{0}")
        }
        let fresh = different.filter { !reported.contains(key($0)) }
        // Forget what has gone, so the same thing coming back is news again.
        reported = Set(different.map(key))
        newlyReported = Set(fresh.map(\.row.source))
        outstanding = different.count
        // The name is whatever the item calls itself: keep it short so the file
        // and folder always show.
        func file(_ item: Baseline.Marked) -> String {
            Self.short((item.row.source as NSString).lastPathComponent, 40)
        }
        if fresh.count > 3 {
            return [Alert(title: "Startup items changed",
                          body: "\(different.count) items differ from your baseline, including "
                              + fresh.prefix(3).map(file).joined(separator: ", "))]
        }
        return fresh.map { item in
            let title: String
            switch item.change {
            case .added: title = "New startup item"
            case .changed: title = "Changed startup item"
            default: title = "Startup item removed"
            }
            return Alert(title: title, body: "\(Self.short(item.row.name, 40))\n"
                + "\(file(item)) in \(item.row.location)\n\(Self.short(item.row.runs, 80))")
        }
    }
}
