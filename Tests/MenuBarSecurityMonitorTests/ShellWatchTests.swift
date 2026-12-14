import Foundation
import Testing
@testable import MenuBarSecurityMonitor

private func shell(_ source: String, _ change: Baseline.Change = .same) -> Baseline.Marked {
    Baseline.Marked(change: change, row: StartupRow(
        name: "rc", runs: "whole file", trigger: "", runsAs: "", signature: "", flags: "",
        location: "Shell startup files", source: source, check: "shell", fingerprint: "1"))
}

@Test func saysWhenAShellFileWasWrittenButMatchesAgain() {
    var monitor = PersistenceMonitor()
    let alerts = monitor.rewritten(touched: ["/h/.zshrc"], items: [shell("/h/.zshrc")], exists: { _ in true })
    #expect(alerts.map(\.title) == ["Shell file was written to"])
    #expect(alerts[0].body.contains(".zshrc"))
}

@Test func doesNotAlertTwiceForOneDifference() {
    for change in [Baseline.Change.added, .changed] {
        var monitor = PersistenceMonitor()
        let items = [shell("/h/.zshrc", change)]
        _ = monitor.evaluate(.compared(fingerprint: "b", items: items, incomplete: nil))
        #expect(monitor.rewritten(touched: ["/h/.zshrc"], items: items, exists: { _ in true }).isEmpty)
    }
    var monitor = PersistenceMonitor()
    #expect(monitor.rewritten(touched: [], items: [shell("/h/.zshrc")], exists: { _ in true }).isEmpty)
}

@Test func saysWhenAShellFileCameAndWentBetweenChecks() {
    var monitor = PersistenceMonitor()
    let alerts = monitor.rewritten(touched: ["/h/.zlogin"], items: [], exists: { _ in false })
    #expect(alerts.map(\.title) == ["Shell file appeared, then vanished"])
}

@Test func watchesStartupFilesAndWhatTheyLoad() {
    let names = ShellFiles.watched(home: "/nowhere", rows: [shell("/nowhere/extra.zsh").row])
    #expect(names["/nowhere/.zshrc"] == ["/nowhere/.zshrc"])
    #expect(names["/nowhere/extra.zsh"] == ["/nowhere/extra.zsh"])
    #expect(names["/private/etc/zshrc"] == ["/etc/zshrc"])
    #expect(ShellFiles.folders(names).contains("/nowhere"))
}

@Test func watchesWhereALinkedShellFileReallyLives() throws {
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let dotfiles = home.appendingPathComponent("dotfiles")
    try manager.createDirectory(at: dotfiles, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: home) }
    let target = dotfiles.appendingPathComponent("zshrc")
    try Data("true\n".utf8).write(to: target)
    let link = home.appendingPathComponent(".zshrc")
    try manager.createSymbolicLink(at: link, withDestinationURL: target)

    let names = ShellFiles.watched(home: home.path, rows: [])
    let real = FolderWatcher.realPath(target.path)
    #expect(names[real] == [link.path])

    let seen = DispatchSemaphore(value: 0)
    let watcher = FolderWatcher(paths: ShellFiles.folders(names), latency: 0.1) { paths in
        if paths.contains(where: { names[$0] == [link.path] }) { seen.signal() }
    }
    #expect(watcher.start())
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.5)
    let handle = try FileHandle(forWritingTo: target)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("\n".utf8))
    try handle.close()
    #expect(seen.wait(timeout: .now() + 10) == .success)
}

@Test func saysWhenAFileThatAlreadyDiffersIsWrittenAgain() {
    var monitor = PersistenceMonitor()
    let items = [shell("/h/.zshrc", .changed)]
    let state = PersistenceMonitor.State.compared(fingerprint: "b", items: items, incomplete: nil)
    _ = monitor.evaluate(state)
    // The first check already said it changed.
    #expect(monitor.rewritten(touched: ["/h/.zshrc"], items: items, exists: { _ in true }).isEmpty)
    _ = monitor.evaluate(state)
    let again = monitor.rewritten(touched: ["/h/.zshrc"], items: items, exists: { _ in true })
    #expect(again.map(\.title) == ["Shell file was written to"])
    #expect(again[0].body.contains("still differs"))
}

@Test func sumsUpManyWrittenShellFiles() {
    var monitor = PersistenceMonitor()
    let paths = (1...10).map { "/h/\($0)" }
    let alerts = monitor.rewritten(touched: Set(paths), items: paths.map { shell($0) }, exists: { _ in true })
    #expect(alerts.count == 1)
    #expect(alerts[0].body.contains("10"))
}

@Test func noticesAParentFolderSwappedAndPutBack() throws {
    let manager = FileManager.default
    let root = URL(fileURLWithPath: FolderWatcher.realPath(manager.temporaryDirectory.path))
        .appendingPathComponent(UUID().uuidString)
    let home = root.appendingPathComponent("home")
    let bin = home.appendingPathComponent("tools/bin")
    try manager.createDirectory(at: bin, withIntermediateDirectories: true)
    try manager.createDirectory(at: root.appendingPathComponent("evil"), withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let file = bin.appendingPathComponent("env")
    try Data("true\n".utf8).write(to: file)

    let names = ShellFiles.watched(home: home.path, rows: [shell(file.path).row])
    let seen = DispatchSemaphore(value: 0)
    let watcher = FolderWatcher(paths: ShellFiles.folders(names), latency: 0.1) { paths in
        if paths.contains(where: { names[$0]?.contains(file.path) == true }) { seen.signal() }
    }
    #expect(watcher.start())
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 1)
    while seen.wait(timeout: .now()) == .success {}
    try manager.moveItem(at: bin, to: root.appendingPathComponent("real"))
    try manager.moveItem(at: root.appendingPathComponent("evil"), to: bin)
    try manager.moveItem(at: bin, to: root.appendingPathComponent("evil"))
    try manager.moveItem(at: root.appendingPathComponent("real"), to: bin)
    #expect(seen.wait(timeout: .now() + 10) == .success)
}

@Test func watchesEveryLinkInAChain() throws {
    let manager = FileManager.default
    let home = URL(fileURLWithPath: FolderWatcher.realPath(manager.temporaryDirectory.path))
        .appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: home) }
    try Data("true\n".utf8).write(to: home.appendingPathComponent("real"))
    try manager.createSymbolicLink(atPath: home.appendingPathComponent("mid").path, withDestinationPath: "real")
    try manager.createSymbolicLink(atPath: home.appendingPathComponent(".zshrc").path, withDestinationPath: "mid")
    let names = ShellFiles.watched(home: home.path, rows: [])
    #expect(names[home.appendingPathComponent("mid").path] == [home.appendingPathComponent(".zshrc").path])
}
