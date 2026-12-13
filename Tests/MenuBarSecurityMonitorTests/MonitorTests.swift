import Foundation
import Testing
@testable import MenuBarSecurityMonitor

private func marked(_ change: Baseline.Change, _ name: String, fingerprint: String = "1") -> Baseline.Marked {
    Baseline.Marked(change: change, row: StartupRow(
        name: name, runs: "/x", trigger: "", runsAs: "user", signature: "", flags: "",
        location: "User LaunchAgents", source: "/a/\(name).plist", check: "user-launchagents",
        fingerprint: fingerprint))
}

private func compared(_ items: [Baseline.Marked], fingerprint: String = "base",
                      incomplete: String? = nil) -> PersistenceMonitor.State {
    .compared(fingerprint: fingerprint, items: items, incomplete: incomplete)
}

@Test func alertsOnceForEachDifference() {
    var monitor = PersistenceMonitor()
    #expect(monitor.evaluate(compared([marked(.same, "calm")])).isEmpty)
    let first = monitor.evaluate(compared([marked(.added, "evil")]))
    #expect(first.map(\.title) == ["New startup item"])
    #expect(first[0].body.contains("evil"))
    #expect(monitor.outstanding == 1)
    #expect(monitor.evaluate(compared([marked(.added, "evil")])).isEmpty)
    // Rewritten again, or removed and planted again, is news again.
    #expect(monitor.evaluate(compared([marked(.added, "evil", fingerprint: "2")])).count == 1)
    #expect(monitor.evaluate(compared([])).isEmpty)
    #expect(monitor.outstanding == 0)
    #expect(monitor.evaluate(compared([marked(.added, "evil", fingerprint: "2")])).count == 1)
}

@Test func sumsUpAFloodInOneAlert() {
    var monitor = PersistenceMonitor()
    let alerts = monitor.evaluate(compared((1...10).map { marked(.added, "n\($0)") }))
    #expect(alerts.count == 1)
    #expect(alerts[0].body.contains("10"))
}

@Test func alertsWhenTheBaselineChangesWithoutYou() {
    var monitor = PersistenceMonitor()
    _ = monitor.evaluate(compared([], fingerprint: "one"))
    #expect(monitor.evaluate(compared([], fingerprint: "two")).map(\.title) == ["Baseline changed outside the app"])
    monitor.accepted(fingerprint: "three")
    #expect(monitor.evaluate(compared([], fingerprint: "three")).isEmpty)
    #expect(monitor.evaluate(.noBaseline).map(\.title) == ["Baseline is gone"])
}

@Test func saysNothingOnAFirstRunWithoutABaseline() {
    var monitor = PersistenceMonitor()
    #expect(monitor.evaluate(.noBaseline).isEmpty)
}

@Test func treatsNotBeingAbleToCheckAsAProblem() {
    var monitor = PersistenceMonitor()
    #expect(monitor.evaluate(.failed("no python")).map(\.title) == ["Startup items could not be checked"])
    #expect(monitor.evaluate(.failed("no python")).isEmpty)
    #expect(monitor.needsAttention)
    #expect(monitor.evaluate(compared([], incomplete: "cron: timed out")).count == 1)
    #expect(monitor.needsAttention)
    _ = monitor.evaluate(compared([]))
    #expect(!monitor.needsAttention)
}

@Test func watcherSeesNewFilesAndEditsInPlace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("LaunchAgents")  // does not exist yet
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let changed = DispatchSemaphore(value: 0)
    let watcher = FolderWatcher(paths: [folder.path], latency: 0.1) { paths in
        if paths.contains(folder.appendingPathComponent("a.plist").path) { changed.signal() }
    }
    #expect(watcher.start())
    defer { watcher.stop() }

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("a.plist")
    try Data("one".utf8).write(to: file)
    #expect(changed.wait(timeout: .now() + 10) == .success)

    Thread.sleep(forTimeInterval: 1)
    while changed.wait(timeout: .now()) == .success {}
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("\n".utf8))  // the edit a folder's time misses
    try handle.close()
    #expect(changed.wait(timeout: .now() + 10) == .success)
}

@Test func reportsALaunchFileThatCameAndWentBetweenChecks() {
    var monitor = PersistenceMonitor()
    _ = monitor.evaluate(compared([]))
    let gone = monitor.fleeting(touched: ["/a/ghost.plist"], listed: [], known: ["/a/mine.plist"], exists: { _ in false })
    #expect(gone.map(\.title) == ["Launch file appeared, then vanished"])
    #expect(gone[0].body.contains("ghost.plist"))
    // Still there but the check could not list it.
    let unread = monitor.fleeting(touched: ["/a/stuck.plist"], listed: [], known: [], exists: { _ in true })
    #expect(unread.map(\.title) == ["New launch file could not be checked"])
}

@Test func doesNotCallARemovalOfAnAlreadyReportedFileFleeting() {
    var monitor = PersistenceMonitor()
    #expect(monitor.fleeting(touched: ["/a/seen.plist", "/a/mine.plist"], listed: ["/a/seen.plist"],
                             known: ["/a/mine.plist"], exists: { _ in true }).isEmpty)
    #expect(monitor.fleeting(touched: ["/a/seen.plist"], listed: [], known: [], exists: { _ in false }).isEmpty)
    // Gone for a whole check, so planting it again is news.
    #expect(monitor.fleeting(touched: ["/a/seen.plist"], listed: [], known: [], exists: { _ in false }).count == 1)
}

@Test func saysWhenTheReasonForAProblemChanges() {
    var monitor = PersistenceMonitor()
    #expect(monitor.evaluate(.failed("one")).count == 1)
    #expect(monitor.evaluate(.failed("two")).count == 1)
}

@Test func warnsWhileThereIsNoBaseline() {
    var monitor = PersistenceMonitor()
    _ = monitor.evaluate(.noBaseline)
    #expect(monitor.needsAttention)
}

@Test func aLongNameCannotPushTheFileOutOfTheNotification() {
    var monitor = PersistenceMonitor()
    let alerts = monitor.evaluate(compared([marked(.added, String(repeating: "safe ", count: 100))]))
    #expect(alerts[0].body.count < 220)
    #expect(alerts[0].body.contains("User LaunchAgents"))
    #expect(alerts[0].body.contains("/x"))
}

@Test func savingABaselineReturnsTheFingerprintOfWhatWasWritten() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let written = try Baseline(saved: Date(), rows: []).save(to: url)
    #expect(try Baseline.load(from: url)?.fingerprint == written)
}

@Test func watcherNamesAFileRemovedBeforeTheEventArrives() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("ghost.plist")
    let named = DispatchSemaphore(value: 0)
    let watcher = FolderWatcher(paths: [folder.path], latency: 1) { paths in
        if paths.contains(file.path) { named.signal() }
    }
    #expect(watcher.start())
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.5)
    try Data("x".utf8).write(to: file)
    try FileManager.default.removeItem(at: file)
    #expect(named.wait(timeout: .now() + 10) == .success)
}
