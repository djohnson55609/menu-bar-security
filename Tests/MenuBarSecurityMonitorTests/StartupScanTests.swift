import Foundation
import Testing
@testable import MenuBarSecurityMonitor

private let sample = """
{"sections": [
  {"key": "user-launchagents", "title": "User LaunchAgents", "explanation": "x", "skipped": "",
   "findings": [{"location": "user-launchagents", "source": "/Users/a/Library/LaunchAgents/b.plist",
     "name": "com.example.backup", "program": "/bin/bash", "arguments": ["/Users/a/backup.sh"],
     "trigger": "on a schedule", "runs_as": "user", "signature": "apple", "signer": "Software Signing",
     "flags": [], "error": "", "detail": ""}]},
  {"key": "system-launchdaemons", "title": "System LaunchDaemons", "explanation": "x", "skipped": "",
   "findings": [{"location": "system-launchdaemons", "source": "/Library/LaunchDaemons/v.plist",
     "name": "v.plist", "program": null, "arguments": [], "trigger": "", "runs_as": "root",
     "signature": "", "signer": "", "flags": ["unreadable plist"],
     "error": "cannot read file: Permission denied", "detail": ""}]},
  {"key": "cron", "title": "cron", "explanation": "x", "skipped": "no access", "findings": []}
]}
"""

@Test func turnsFindingsIntoRows() throws {
    let report = try StartupScan.parse(Data(sample.utf8))
    #expect(report.rows.map(\.name) == ["v.plist", "com.example.backup"])  // flagged first
    #expect(report.rows[1].runs == "/bin/bash /Users/a/backup.sh")  // the script, not just bash
    #expect(report.rows[1].signature == "apple")
    #expect(report.rows[1].location == "User LaunchAgents")
    #expect(report.rows[0].flags == "unreadable plist; cannot read file: Permission denied")
    #expect(report.rows[0].isFlagged)
    #expect(report.skipped == ["cron: no access"])
}

@Test func rejectsOutputThatIsNotAScan() {
    #expect(throws: (any Error).self) { try StartupScan.parse(Data("Traceback".utf8)) }
}

@Test func cleansTextThatCouldDisguiseItself() {
    #expect(StartupScan.clean("a\nb\u{1B}[31m\u{202E}c") == "a b [31m c")
}

@Test func leavesLoginItemsOutAndSaysSo() {
    #expect(StartupScan.checks == ["launchd", "shell", "cron"])
    #expect(StartupScan.notChecked.contains("Login Items"))
}

@Test func collapsesPaddingAndInvisibleFillers() {
    #expect(StartupScan.clean("sh   -c \u{3164}\u{2800}\u{115F}  evil") == "sh -c evil")
}

@Test func marksLongCommandsSoNothingHidesInTheMiddle() {
    #expect(StartupScan.cellText("short") == "short")
    let long = String(repeating: "a", count: 100)
    #expect(StartupScan.cellText(long) == "[100 chars] " + long)
}

@Test func givesTheScannerAFixedEnvironment() {
    #expect(ScriptRunner.environment(home: "/Users/a")
            == ["HOME": "/Users/a", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
}

@Test func toolSeesOnlyTheEnvironmentItIsGiven() throws {
    let result = try SecurityCheck.runTool("/usr/bin/env", [], environment: ["ONLY": "this"])
    #expect(String(data: result.stdout, encoding: .utf8) == "ONLY=this\n")
}

@Test func saysFirstWhenACheckDidNotRun() {
    let broken = StartupReport(rows: [], skipped: [], failed: ["launchd: failed (exit 1)"])
    #expect(StartupScan.summary(broken, time: "now").hasPrefix("INCOMPLETE: launchd: failed (exit 1)"))
    let fine = StartupReport(rows: [], skipped: [], failed: [])
    #expect(StartupScan.summary(fine, time: "now").hasPrefix("0 items, 0 flagged."))
}

private let files = """
{"sections": [{"key": "shell", "title": "Shell startup files", "explanation": "x", "skipped": "",
  "findings": [], "files": [{"path": "/Users/a/.zshrc", "fingerprint": "abc"}]},
 {"key": "user-launchagents", "title": "User LaunchAgents", "explanation": "x", "skipped": "",
  "findings": [{"source": "/a/com.x.plist", "name": "com.x.plist", "program": "/x", "arguments": [],
   "trigger": "", "runs_as": "user", "signature": "", "signer": "S", "flags": [], "error": "",
   "detail": "", "fingerprint": "f1"}]}]}
"""

@Test func listsWholeStartupFilesAndKeepsWhatComparisonNeeds() throws {
    let rows = try StartupScan.parse(Data(files.utf8)).rows
    #expect(rows.map(\.name) == [".zshrc", "com.x.plist"])
    #expect(rows[0].fingerprint == "abc")
    #expect(rows[0].check == "shell")
    #expect(rows[1].fingerprint == "f1")
    #expect(rows[1].signer == "S")
    #expect(rows[1].label == "com.x.plist")  // a real label may end in .plist
}

@Test func saysIncompleteWhenASectionWasNotRead() {
    var report = StartupReport(rows: [], skipped: ["User LaunchAgents: denied"])
    report.missing = ["user-launchagents"]
    let text = StartupScan.summary(report, time: "now", comparison: "0 new")
    #expect(text.hasPrefix("INCOMPLETE: User LaunchAgents: denied"))
    #expect(text.split(separator: "\n")[1] == "0 new")
}
