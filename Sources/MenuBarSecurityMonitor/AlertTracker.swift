import Foundation

/// Accumulates failed auth attempts across checks, de-duplicated by log
/// event, so alerts persist for the retention window instead of vanishing
/// on the next check.
struct AlertTracker {
    /// How long an alert stays visible.
    var retention: TimeInterval = 60 * 60

    private(set) var attempts: [String: FailedAuthAttempt] = [:]
    private var clearedBefore: Date = .distantPast

    /// Merges a new batch and drops anything older than the retention window
    /// or from before the last "Clear Alerts". Returns how many were new.
    @discardableResult
    mutating func merge(_ batch: [FailedAuthAttempt], now: Date = Date()) -> Int {
        var added = 0
        for attempt in batch where attempt.timestamp > clearedBefore {
            if attempts[attempt.eventKey] == nil {
                attempts[attempt.eventKey] = attempt
                added += 1
            }
        }
        let cutoff = now.addingTimeInterval(-retention)
        attempts = attempts.filter { $0.value.timestamp >= cutoff }
        return added
    }

    mutating func clear(now: Date = Date()) {
        attempts.removeAll()
        clearedBefore = now
    }

    /// Current alerts, newest first.
    var sorted: [FailedAuthAttempt] {
        attempts.values.sorted { $0.timestamp > $1.timestamp }
    }

    var count: Int { attempts.count }
}
