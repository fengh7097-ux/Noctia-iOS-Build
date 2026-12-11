import Foundation

struct PlaybackVersion: Identifiable, Sendable {
    let id: String
    let title: String
    let resolve: @Sendable () async throws -> (url: URL, headers: [String: String])
}

struct CloudVideo: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let versions: [PlaybackVersion]
    let selectedVersionID: String

    init(title: String, versions: [PlaybackVersion], selectedVersionID: String) {
        self.title = title
        self.versions = versions
        self.selectedVersionID = selectedVersionID
    }

    init(title: String, resolve: @escaping @Sendable () async throws -> (url: URL, headers: [String: String])) {
        let version = PlaybackVersion(id: UUID().uuidString, title: title, resolve: resolve)
        self.init(title: title, versions: [version], selectedVersionID: version.id)
    }
}
