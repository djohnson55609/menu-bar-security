import Foundation

/// An authentication event that looks like a failed login attempt.
struct FailedAuthAttempt: Identifiable {
    let id: UUID
    let timestamp: Date
    let process: String
    let message: String
    /// Stable identity of the underlying log event, used to avoid counting
    /// the same event twice across overlapping checks.
    let eventKey: String
}
