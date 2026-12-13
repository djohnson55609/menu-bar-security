import Foundation

/// The combined result of a single security check run.
struct SecurityReport {
    let date: Date
    let listeningPorts: [ListeningPort]
    let failedAuthAttempts: [FailedAuthAttempt]
    /// Set when the system log could not be read, so "no failures" is not
    /// reported when the app simply could not look.
    let logAccessError: String?
}
