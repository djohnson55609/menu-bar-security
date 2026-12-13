import Foundation

/// A single network endpoint that is listening on the local machine.
struct ListeningPort: Identifiable {
    let id: UUID
    let port: Int
    let pid: Int32
    let processName: String
    let localAddress: String
}
