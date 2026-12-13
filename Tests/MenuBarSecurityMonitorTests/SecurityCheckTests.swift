import Foundation
import Testing
@testable import MenuBarSecurityMonitor

// MARK: - Listening ports (netstat)

private let netstatSample = """
Active Internet connections (including servers)
Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat    pid   epid state  options           gencnt    flags   flags1 usecnt rtncnt fltrs
tcp4       0      0  192.0.2.10.50509       203.0.113.5.443         ESTABLISHED        18490        38981  131072  131768   3780      0 00102 00000008 00000000000076ca 00000081 04000900      2      0 000000
tcp4       0      0  127.0.0.1.50497        *.*                    LISTEN                 0            0  131072  131072   3780      0 00100 00000006 000000000000756d 00000001 00000900      1      0 000000
tcp6       0      0  *.7000                 *.*                    LISTEN                 0            0  131072  131072    424      0 00100 00000006 0000000000000941 00000001 00000800      1      0 000000
tcp4       0      0  *.7000                 *.*                    LISTEN                 0            0  131072  131072    424      0 00100 00000006 0000000000000940 00000001 00000900      1      0 000000
tcp6       0      0  ::1.631                *.*                    LISTEN                 0            0  131072  131072    999      0 00100 00000006 0000000000000940 00000001 00000900      1      0 000000
"""

@Test func parsesListeningPortsAndDeduplicatesIPv4IPv6() {
    let ports = SecurityCheck.parseListeningPorts(from: netstatSample) { "proc\($0)" }

    // ESTABLISHED is ignored; IPv4/IPv6 for the same port+pid collapse to one.
    #expect(ports.count == 3)
    #expect(ports.map(\.port) == [631, 7000, 50497])
    #expect(ports[0].localAddress == "::1")
    #expect(ports[1].pid == 424)
    #expect(ports[1].processName == "proc424")
    #expect(ports[2].localAddress == "127.0.0.1")
}

@Test func ignoresHeaderAndNonListeningLines() {
    let output = """
    Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)
    tcp4       0      0  10.0.0.2.50509         1.2.3.4.443            ESTABLISHED   1 2 3 4 55 0
    """
    #expect(SecurityCheck.parseListeningPorts(from: output).isEmpty)
}

@Test(arguments: [
    ("127.0.0.1.8080", "127.0.0.1", 8080),
    ("*.5000", "*", 5000),
    ("fe80::1%lo0.123", "fe80::1%lo0", 123),
])
func splitsEndpoints(endpoint: String, address: String, port: Int) {
    let result = SecurityCheck.splitEndpoint(endpoint)
    #expect(result?.address == address)
    #expect(result?.port == port)
}

@Test func endpointWithoutPortIsRejected() {
    #expect(SecurityCheck.splitEndpoint("*.*") == nil)
}

// MARK: - Failed auth (log show JSON)

private func logEvent(_ message: String, process: String = "/usr/libexec/sshd-session",
                      time: String = "2026-12-04 18:12:37.856076-0800") -> String {
    """
    {"eventMessage": "\(message)", "processImagePath": "\(process)", "timestamp": "\(time)", "processID": 42}
    """
}

@Test func parsesFailedAuthAttempts() {
    let json = "[" + [
        logEvent("Failed password for baduser from 127.0.0.1 port 5555 ssh2"),
        logEvent("Invalid user admin from 10.0.0.9 port 1234", process: "/usr/sbin/sshd"),
        logEvent("Accepted publickey for me from 127.0.0.1"),               // success
        logEvent("Failed password for x", process: "/usr/bin/sudo"),        // not sshd
        logEvent("Connection closed: failed to negotiate"),                  // benign "failed"
    ].joined(separator: ",") + "]"

    let attempts = SecurityCheck.parseFailedAuthAttempts(from: Data(json.utf8))

    #expect(attempts.count == 2)
    #expect(attempts[0].process == "sshd-session")
    #expect(attempts[1].process == "sshd")
    // Timezone offset is honoured: 18:12:37 -0800 == 02:12:37 UTC next day.
    #expect(abs(attempts[0].timestamp.timeIntervalSince1970 - 1_796_436_757.856) < 0.01)
}

/// Real lines captured from macOS 15 during a failed `ssh baduser@localhost`.
@Test func parsesMacOSPAMFailures() {
    let json = "[" + [
        logEvent("error: PAM: unknown user for illegal user baduser from ::1", time: "2026-12-04 18:22:58.414000-0800"),
        logEvent("error: PAM: authentication error for alice from ::1", time: "2026-12-04 18:23:00.000000-0800"),
        logEvent("error: maximum authentication attempts exceeded for invalid user baduser from ::1 port 50527 ssh2 [preauth]",
                 time: "2026-12-04 18:23:22.471000-0800"),
        // Noise that sshd logs on every connection.
        logEvent("send failed: Invalid argument", process: "/usr/sbin/sshd"),
        logEvent("in od_record_create(): failed: 13"),
        logEvent("in pam_sm_authenticate(): Failed to determine Kerberos principal name."),
    ].joined(separator: ",") + "]"

    let attempts = SecurityCheck.parseFailedAuthAttempts(from: Data(json.utf8))
    #expect(attempts.count == 3)
}

@Test func toleratesPreambleAndGarbage() {
    let withPreamble = "Some warning\n[" + logEvent("Failed password for a") + "]"
    #expect(SecurityCheck.parseFailedAuthAttempts(from: Data(withPreamble.utf8)).count == 1)
    #expect(SecurityCheck.parseFailedAuthAttempts(from: Data("not json".utf8)).isEmpty)
    #expect(SecurityCheck.parseFailedAuthAttempts(from: Data()).isEmpty)
}

// MARK: - Alert tracking

private func attempt(_ key: String, at date: Date) -> FailedAuthAttempt {
    FailedAuthAttempt(id: UUID(), timestamp: date, process: "sshd", message: key, eventKey: key)
}

@Test func alertTrackerDeduplicatesAcrossChecks() {
    let now = Date()
    var tracker = AlertTracker()
    #expect(tracker.merge([attempt("a", at: now), attempt("b", at: now)], now: now) == 2)
    #expect(tracker.merge([attempt("a", at: now), attempt("c", at: now)], now: now) == 1)
    #expect(tracker.count == 3)
}

@Test func alertTrackerExpiresOldAlerts() {
    let now = Date()
    var tracker = AlertTracker()
    tracker.merge([attempt("old", at: now.addingTimeInterval(-2 * 3600)),
                   attempt("new", at: now.addingTimeInterval(-60))], now: now)
    #expect(tracker.sorted.map(\.eventKey) == ["new"])
}

@Test func alertTrackerClearIgnoresEarlierEvents() {
    let now = Date()
    var tracker = AlertTracker()
    tracker.merge([attempt("a", at: now.addingTimeInterval(-10))], now: now)
    tracker.clear(now: now)
    #expect(tracker.count == 0)
    // The same (older) event shows up again in the next log query: stays cleared.
    tracker.merge([attempt("a", at: now.addingTimeInterval(-10))], now: now)
    #expect(tracker.count == 0)
    // A genuinely new event after clearing is tracked.
    tracker.merge([attempt("b", at: now.addingTimeInterval(5))], now: now.addingTimeInterval(5))
    #expect(tracker.count == 1)
}
