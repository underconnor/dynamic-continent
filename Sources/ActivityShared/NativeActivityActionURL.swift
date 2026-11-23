import Foundation

enum NativeActivityActionURL {
    enum Action: String, Sendable {
        case open
        case share
        case close
    }

    static func make(sessionID: UUID, revision: Int, action: Action) -> URL {
        // The route uses only fixed ASCII strings, a UUID, and an integer.
        URL(string: "dynamiccontinent://session/\(sessionID.uuidString)?action=\(action.rawValue)&revision=\(revision)")!
    }
}
