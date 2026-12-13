import Foundation

/// The only way a bundled scanner is started. Whatever runs here inherits the
/// app's Full Disk Access, so nothing about it comes from the caller's session.
enum ScriptRunner {

    /// The real interpreter. `/usr/bin/python3` is a shim that looks up which
    /// program to run in a cache your own account can edit.
    static let python = "/Library/Developer/CommandLineTools/usr/bin/python3"

    static func script(_ tool: String) -> String {
        "\(AppGuard.installedApp)/Contents/Resources/\(tool)/\(tool).py"
    }

    /// From the account database: environment variables can redirect
    /// `NSHomeDirectory()` to a folder of fake, clean-looking files.
    static func accountHome() -> String {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return "/var/empty" }
        return String(cString: directory)
    }

    static func environment(home: String = accountHome()) -> [String: String] {
        ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    static func run(_ tool: String, _ arguments: [String],
                    timeout: TimeInterval) throws -> SecurityCheck.ToolResult {
        // Checked right before the script runs, every time.
        if let reason = AppGuard.currentRefusal() {
            throw StartupScan.Failure(errorDescription: reason)
        }
        guard FileManager.default.isExecutableFile(atPath: python) else {
            throw StartupScan.Failure(errorDescription: "Python was not found. Install Apple's Command Line Tools.")
        }
        return try SecurityCheck.runTool(python, ["-E", "-s", "-B", script(tool)] + arguments,
                                         timeout: timeout, environment: environment())
    }
}
