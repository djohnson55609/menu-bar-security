import Foundation
import Testing
@testable import MenuBarSecurityMonitor

private func row(_ name: String, runs: String = "/usr/bin/true", check: String = "user-launchagents",
                 source: String? = nil) -> StartupRow {
    StartupRow(name: name, runs: runs, trigger: "at load (login)", runsAs: "user", signature: "apple",
               flags: "", location: "User LaunchAgents", source: source ?? "/a/\(name).plist", check: check)
}

@Test func marksNewChangedAndRemovedItems() {
    let before = Baseline(saved: Date(), rows: [row("kept"), row("edited"), row("gone")])
    let now = [row("kept"), row("edited", runs: "/bin/sh -c evil"), row("added")]
    let marked = Baseline.compare(now, to: before, failed: [])
    #expect(marked.map { "\($0.change.rawValue):\($0.row.name)" }
            == ["New:added", "Changed:edited", "Removed:gone", ":kept"])
}

@Test func doesNotCallItemsRemovedWhenTheirCheckFailed() {
    let before = Baseline(saved: Date(), rows: [row("a"), row("job", check: "cron")])
    let marked = Baseline.compare([row("a")], to: before, failed: ["cron"])
    #expect(marked.map(\.row.name) == ["a"])
}

@Test func keepsBothWhenTwoItemsShareAnIdentity() {
    let before = Baseline(saved: Date(), rows: [row("x")])
    let marked = Baseline.compare([row("x"), row("x", runs: "/tmp/evil")], to: before, failed: [])
    #expect(marked.filter { $0.change != .same }.count == 1)
}

@Test func savesLoadsAndFingerprintsTheBaseline() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("b.json")
    #expect(try Baseline.load(from: file) == nil)
    try Baseline(saved: Date(), rows: [row("a")]).save(to: file)
    let first = try #require(try Baseline.load(from: file))
    #expect(first.baseline.rows == [row("a")])
    #expect(first.fingerprint.count == 12)
    try Baseline(saved: Date(), rows: [row("a"), row("sneaked-in")]).save(to: file)
    #expect(try #require(try Baseline.load(from: file)).fingerprint != first.fingerprint)
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
}

@Test func aDamagedBaselineIsAnErrorNotAMissingOne() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data("junk".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(throws: (any Error).self) { try Baseline.load(from: file) }
}

private func item(_ label: String, check: String = "user-launchagents") -> StartupRow {
    var result = row(label, check: check)
    result.label = label
    return result
}

private let running = "gui/501/com.a = {\n\tactive count = 1\n\tpath = /a/com.a.plist\n\ttype = LaunchAgent\n\tstate = running\n\truns = 1\n\tpid = 232\n}"
private let finished = "gui/501/com.a = {\n\tpath = /a/com.a.plist\n\tstate = not running\n\truns = 5\n\tlast exit code = 0\n}"

@Test func describesWhetherALaunchItemIsRunning() {
    #expect(LaunchStatus.describe(running, source: "/a/com.a.plist") == "running (pid 232)")
    #expect(LaunchStatus.describe(finished, source: "/a/com.a.plist") == "not running, ran 5×")
}

@Test func doesNotBorrowTheStatusOfAnotherJobWithTheSameLabel() {
    #expect(LaunchStatus.describe(running, source: "/a/impostor.plist") == "not loaded (label used by another file)")
}

@Test func distrustsOutputWithARepeatedField() {
    let forged = finished.replacingOccurrences(of: "\tstate = not running", with: "\truns = 0\n\tstate = not running")
    #expect(LaunchStatus.describe(forged, source: "/a/com.a.plist") == "unknown")
}

@Test func asksLaunchdOnlyAboutLaunchItemsWithSafeLabels() {
    #expect(LaunchStatus.targets(for: item("com.a"), uid: 501) == ["gui/501/com.a", "user/501/com.a"])
    #expect(LaunchStatus.targets(for: item("v", check: "system-launchdaemons"), uid: 501) == ["system/v"])
    #expect(LaunchStatus.targets(for: item("x/../y"), uid: 501).isEmpty)
    #expect(LaunchStatus.targets(for: item("job", check: "cron"), uid: 501).isEmpty)
}

@Test func onlyNoSuchServiceMeansNotLoaded() {
    let found = LaunchStatus.query(item("com.a")) { $0.hasPrefix("user/") ? (0, running) : (113, "") }
    #expect(found == "running (pid 232)")
    #expect(LaunchStatus.query(item("com.a")) { _ in (113, "") } == "not loaded")
    #expect(LaunchStatus.query(item("com.a")) { _ in (1, "") } == "unknown")
}

@Test func noticesAChangedFileOrSignerBehindTheSameCommand() {
    var signed = row("a"), swapped = row("a"), edited = row("a")
    signed.signer = "Developer A"
    signed.fingerprint = "1"
    swapped.signer = "Developer B"
    swapped.fingerprint = "1"
    edited.signer = "Developer A"
    edited.fingerprint = "2"
    let before = Baseline(saved: Date(), rows: [signed])
    #expect(Baseline.compare([swapped], to: before, failed: [])[0].change == .changed)
    #expect(Baseline.compare([edited], to: before, failed: [])[0].change == .changed)
}

@Test func matchesCronAndShellLinesByTextNotLineNumber() {
    let old = row("zshrc:1", runs: "nohup x &", check: "shell", source: "/h/.zshrc")
    let moved = row("zshrc:2", runs: "nohup x &", check: "shell", source: "/h/.zshrc")
    let marked = Baseline.compare([moved], to: Baseline(saved: Date(), rows: [old]), failed: [])
    #expect(marked.map(\.change) == [.same])
}

@Test func suppressesRemovedOnlyForTheSectionThatWasNotRead() {
    let before = Baseline(saved: Date(), rows: [row("u"), row("s", check: "system-launchdaemons")])
    let marked = Baseline.compare([], to: before, failed: ["user-launchagents"])
    #expect(marked.map(\.row.name) == ["s"])
}

@Test func anOldOrDanglingBaselineIsAnErrorNotAMissingOne() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let old = folder.appendingPathComponent("old.json")
    try Data(#"{"saved": 0, "rows": []}"#.utf8).write(to: old)
    #expect(throws: Baseline.Outdated.self) { try Baseline.load(from: old) }
    let dangling = folder.appendingPathComponent("link.json")
    try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/no/such/file")
    #expect(throws: (any Error).self) { try Baseline.load(from: dangling) }
}
