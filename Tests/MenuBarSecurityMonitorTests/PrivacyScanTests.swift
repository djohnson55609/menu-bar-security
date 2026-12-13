import Foundation
import Testing
@testable import MenuBarSecurityMonitor

private let installed = "/Applications/Utilities/MenuBarSecurityMonitor.app"

private func refusal(_ path: String = installed, seal: Bool = true, hardened: Bool = true,
                     changeable: Bool = false) -> String? {
    AppGuard.refusal(bundlePath: path, sealIsValid: seal, isHardened: hardened, isChangeable: changeable)
}

@Test func allowsOnlyTheExactInstalledApp() {
    #expect(refusal() == nil)
    for path in ["/Users/a/l2-lab/copy.app", "/Applications/MenuBarSecurityMonitor.app",
                 "/Applications/Utilities/Other.app",
                 "/Applications/Utilities/../Utilities/MenuBarSecurityMonitor.app"] {
        #expect(refusal(path) != nil)
    }
}

@Test func refusesBrokenSealUnhardenedOrChangeableInstall() {
    #expect(refusal(seal: false) != nil)
    #expect(refusal(hardened: false) != nil)
    #expect(refusal(changeable: true) != nil)
}

@Test func onlyRootOwnedFilesNobodyElseCanWriteAreSafe() {
    #expect(!AppGuard.isChangeable(tree: "/usr/bin/true"))
    let mine = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: mine.path, contents: nil, attributes: [.posixPermissions: 0o444])
    defer { try? FileManager.default.removeItem(at: mine) }
    #expect(AppGuard.isChangeable(tree: mine.path))  // read-only, but its owner can change that
    #expect(AppGuard.isChangeable(tree: "/no/such/file"))
}

private func makeSignedApp(in root: URL, options: [String]) throws -> URL {
    let app = root.appendingPathComponent("T.app")
    let macos = app.appendingPathComponent("Contents/MacOS")
    let resources = app.appendingPathComponent("Contents/Resources")
    try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                                     to: macos.appendingPathComponent("T"))
    try Data("""
    <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>T</string>
    <key>CFBundleIdentifier</key><string>local.test.t</string>
    <key>CFBundlePackageType</key><string>APPL</string></dict></plist>
    """.utf8).write(to: app.appendingPathComponent("Contents/Info.plist"))
    try Data("print(1)\n".utf8).write(to: resources.appendingPathComponent("tool.py"))
    let signed = try SecurityCheck.runTool("/usr/bin/codesign",
                                           ["--force", "--sign", "-"] + options + [app.path])
    #expect(signed.status == 0)
    return app
}

@Test func noticesAnEditedResourceAndAMissingHardenedRuntime() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }

    let plain = try makeSignedApp(in: root.appendingPathComponent("plain"), options: [])
    #expect(!AppGuard.isHardened(at: plain))

    let app = try makeSignedApp(in: root.appendingPathComponent("hard"), options: ["--options", "runtime"])
    #expect(AppGuard.isHardened(at: app))
    #expect(AppGuard.sealIsValid(at: app))
    try Data("print(2)\n".utf8).write(to: app.appendingPathComponent("Contents/Resources/tool.py"))
    #expect(!AppGuard.sealIsValid(at: app))
}

@Test func runsScriptsFromFixedRootOwnedPathsOnly() {
    #expect(ScriptRunner.python == "/Library/Developer/CommandLineTools/usr/bin/python3")  // not the /usr/bin shim
    #expect(ScriptRunner.script("tccaudit") == installed + "/Contents/Resources/tccaudit/tccaudit.py")
}

@Test func takesTheHomeFolderFromTheAccountNotTheEnvironment() {
    setenv("CFFIXED_USER_HOME", "/tmp/fake", 1)
    setenv("HOME", NSHomeDirectory(), 1)
    defer { unsetenv("CFFIXED_USER_HOME") }
    #expect(ScriptRunner.accountHome() != "/tmp/fake")
    #expect(ScriptRunner.accountHome().hasPrefix("/Users/"))
}

private let sample = """
{"sections": [
  {"key": "user", "title": "User database", "explanation": "x", "skipped": "", "notes": ["check this"],
   "grants": [
     {"database": "user", "service": "kTCCServiceCamera", "service_label": "Camera", "risk": "medium",
      "client": "com.example.calm", "allowed": "denied", "signature": "developer-id", "signer": "A",
      "flags": [], "error": "", "client_path": "/Applications/Calm.app", "last_modified": "2026-12-01 10:00",
      "target": "", "requirement_check": "matches"},
     {"database": "user", "service": "kTCCServiceSystemPolicyAllFiles", "service_label": "Full Disk Access",
      "risk": "high", "client": "com.example.odd", "allowed": "allowed", "signature": "unsigned", "signer": "",
      "flags": ["unsigned app holds a high-risk grant"], "error": "", "client_path": "",
      "last_modified": "", "target": "", "requirement_check": ""}]},
  {"key": "system", "title": "System database", "explanation": "x", "skipped": "Full Disk Access needed",
   "notes": [], "grants": []}
]}
"""

@Test func turnsGrantsIntoRows() throws {
    let report = try PrivacyScan.parse(Data(sample.utf8))
    #expect(report.rows.map(\.app) == ["com.example.odd", "com.example.calm"])  // flagged first
    #expect(report.rows[0].permission == "Full Disk Access")
    #expect(report.rows[0].flags == "unsigned app holds a high-risk grant")
    #expect(report.rows[1].allowed == "denied")
    #expect(report.skipped == ["System database: Full Disk Access needed"])
    #expect(report.notes == ["User database: check this"])
}

@Test func neverLetsASkippedDatabaseLookClean() {
    let nothing = PrivacyReport(rows: [], skipped: ["User database: no", "System database: no"], notes: [])
    let text = PrivacyScan.summary(nothing, time: "now")
    #expect(text.hasPrefix("INCOMPLETE:"))
    #expect(text.contains("Full Disk Access"))
}

@Test func remindsYouToSwitchAccessOffAfterACompleteScan() {
    let complete = PrivacyReport(rows: [], skipped: [], notes: [])
    #expect(PrivacyScan.summary(complete, time: "now").contains("switch Full Disk Access off"))
}

@Test func putsARedirectedDatabaseWarningFirst() {
    let report = PrivacyReport(rows: [], skipped: [], notes: ["User database: the TCC folder is a symlink"])
    let text = PrivacyScan.summary(report, time: "now")
    #expect(text.hasPrefix("WARNING:"))
    #expect(!text.contains("Both databases were read"))
}
