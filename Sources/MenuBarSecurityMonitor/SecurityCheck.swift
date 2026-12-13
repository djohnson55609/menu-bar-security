import Foundation
import Darwin

/// Responsible for gathering and parsing security-relevant system information.
///
/// Everything here is blocking and must be called off the main thread.
final class SecurityCheck {

    /// How far back each check looks in the unified log.
    static let logLookback = "1h"

    /// Hard limit on how long any external tool may run.
    static let toolTimeout: TimeInterval = 20

    // MARK: - Public API

    /// Runs all security checks and returns a combined report.
    static func run() -> SecurityReport {
        let auth = runFailedAuthAttempts()
        return SecurityReport(
            date: Date(),
            listeningPorts: runListeningPorts(),
            failedAuthAttempts: auth.attempts,
            logAccessError: auth.error
        )
    }

    // MARK: - Listening ports

    /// Runs `netstat` (which, unlike `lsof`, sees every process's sockets
    /// without root) and parses the listening TCP sockets.
    static func runListeningPorts() -> [ListeningPort] {
        do {
            let result = try runTool("/usr/sbin/netstat", ["-anv", "-p", "tcp"])
            guard result.status == 0 else {
                print("SecurityCheck: netstat exited with status \(result.status)")
                return []
            }
            let output = String(data: result.stdout, encoding: .utf8) ?? ""
            return parseListeningPorts(from: output, processName: processName(for:))
        } catch {
            print("SecurityCheck: netstat failed: \(error.localizedDescription)")
            return []
        }
    }

    // MARK: - Failed auth attempts

    /// Fetches recent sshd log events via `log show` and filters for
    /// authentication failures. Returns an error string when the log
    /// could not be read (e.g. the user is not an administrator).
    static func runFailedAuthAttempts() -> (attempts: [FailedAuthAttempt], error: String?) {
        do {
            let result = try runTool("/usr/bin/log", [
                "show", "--last", logLookback, "--style", "json",
                "--predicate", "process BEGINSWITH \"sshd\"",
            ])
            if result.timedOut {
                return ([], "Reading the system log timed out.")
            }
            guard result.status == 0 else {
                return ([], "Could not read the system log (log exited with status \(result.status)). An administrator account is required.")
            }
            return (parseFailedAuthAttempts(from: result.stdout), nil)
        } catch {
            return ([], "Could not run log: \(error.localizedDescription)")
        }
    }

    // MARK: - Process execution

    struct ToolResult {
        let status: Int32
        let stdout: Data
        let timedOut: Bool
    }

    /// Runs a tool and returns its stdout. stderr is discarded so a chatty
    /// tool can never fill an unread pipe and deadlock, and the process is
    /// terminated if it runs longer than `toolTimeout`.
    static func runTool(_ path: String, _ arguments: [String],
                        timeout: TimeInterval = toolTimeout,
                        environment: [String: String]? = nil) throws -> ToolResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Never pass on whatever the app itself was started with.
        process.environment = environment ?? ScriptRunner.environment()

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice

        try process.run()

        let lock = NSLock()
        var timedOut = false
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                lock.lock(); timedOut = true; lock.unlock()
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        lock.lock(); let didTimeOut = timedOut; lock.unlock()
        return ToolResult(status: process.terminationStatus, stdout: stdoutData, timedOut: didTimeOut)
    }

    // MARK: - Parsing: listening ports

    /// Parses `netstat -anv -p tcp` output into listening-port findings.
    ///
    /// Example line (columns after `(state)` are rxbytes txbytes rhiwat shiwat pid …):
    /// `tcp4  0  0  127.0.0.1.11434  *.*  LISTEN  0  0  131072  131072  734  0 …`
    static func parseListeningPorts(
        from output: String,
        processName: (Int32) -> String = { "pid \($0)" }
    ) -> [ListeningPort] {
        var findings: [ListeningPort] = []
        var seen = Set<String>()

        for rawLine in output.components(separatedBy: .newlines) {
            let fields = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 4, fields[0].hasPrefix("tcp") else { continue }
            guard let stateIndex = fields.firstIndex(of: "LISTEN"), stateIndex >= 2 else { continue }

            // pid is 5 columns after the state column.
            let pidIndex = stateIndex + 5
            guard pidIndex < fields.count, let pid = Int32(fields[pidIndex]) else { continue }

            let endpoint = fields[stateIndex - 2] // local address
            guard let (address, port) = splitEndpoint(endpoint) else { continue }

            // The same process listening on IPv4 and IPv6 shows up twice;
            // keep one entry per port+pid.
            let key = "\(port)-\(pid)"
            guard seen.insert(key).inserted else { continue }

            findings.append(
                ListeningPort(
                    id: UUID(),
                    port: port,
                    pid: pid,
                    processName: processName(pid),
                    localAddress: address
                )
            )
        }

        return findings.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// Splits a netstat endpoint (`127.0.0.1.8080`, `*.5000`, `::1.631`,
    /// `fe80::1%lo0.123`) into address and port. The port follows the last dot.
    static func splitEndpoint(_ endpoint: String) -> (address: String, port: Int)? {
        guard let dot = endpoint.lastIndex(of: ".") else { return nil }
        guard let port = Int(endpoint[endpoint.index(after: dot)...]) else { return nil }
        return (String(endpoint[..<dot]), port)
    }

    /// Resolves a PID to a process name. `proc_name` fails for some root
    /// processes, so fall back to the executable path.
    static func processName(for pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
            return String(cString: buffer)
        }
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            return (String(cString: buffer) as NSString).lastPathComponent
        }
        return "pid \(pid)"
    }

    // MARK: - Parsing: failed auth

    /// sshd messages that indicate a real authentication failure. Matching
    /// any "failed"/"invalid" text flags harmless messages, so be specific.
    /// On macOS, password failures are reported through PAM
    /// ("error: PAM: authentication error for alice from …" for real users,
    /// "error: PAM: unknown user for illegal user bob from …" for unknown ones),
    /// not OpenSSH's usual "Failed password" line.
    static let authFailurePatterns = [
        "pam: authentication error",
        "pam: unknown user",
        "illegal user",
        "failed password",
        "invalid user",
        "authentication failure",
        "failed keyboard-interactive",
        "maximum authentication attempts exceeded",
    ]

    /// Parses `log show --style json` output into failed auth attempts.
    static func parseFailedAuthAttempts(from data: Data) -> [FailedAuthAttempt] {
        // Be tolerant of any non-JSON preamble before the array.
        var payload = data
        if let start = data.firstIndex(of: UInt8(ascii: "[")) {
            payload = data[start...]
        }
        guard let events = (try? JSONSerialization.jsonObject(with: payload)) as? [[String: Any]] else {
            return []
        }

        let formatter = logDateFormatter()
        var attempts: [FailedAuthAttempt] = []
        for event in events {
            guard let message = event["eventMessage"] as? String else { continue }
            let processPath = event["processImagePath"] as? String ?? ""
            let processName = (processPath as NSString).lastPathComponent

            guard processName.lowercased().hasPrefix("sshd") else { continue }
            let messageLower = message.lowercased()
            guard authFailurePatterns.contains(where: { messageLower.contains($0) }) else { continue }

            let timestampString = event["timestamp"] as? String ?? ""
            attempts.append(
                FailedAuthAttempt(
                    id: UUID(),
                    timestamp: formatter.date(from: timestampString) ?? Date(),
                    process: processName,
                    message: message,
                    eventKey: "\(timestampString)|\(event["processID"] ?? "")|\(message)"
                )
            )
        }

        return attempts
    }

    /// Parses log timestamps like `2026-12-04 00:12:49.910141-0800`,
    /// including their timezone offset.
    static func logDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return formatter
    }
}
