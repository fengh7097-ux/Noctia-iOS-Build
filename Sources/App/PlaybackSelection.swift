import Foundation

struct PlaybackVersion: Identifiable, Sendable {
    let id: String
    let title: String
    let resolve: @Sendable () async throws -> (url: URL, headers: [String: String])
}

struct CloudVideo: Identifiable, Sendable {
    typealias VersionLookup = @MainActor @Sendable () async throws -> [PlaybackVersion]

    let id = UUID()
    let title: String
    let versions: [PlaybackVersion]
    let selectedVersionID: String
    let loadOtherVersions: VersionLookup?

    init(title: String, versions: [PlaybackVersion], selectedVersionID: String,
         loadOtherVersions: VersionLookup? = nil) {
        self.title = title
        self.versions = versions
        self.selectedVersionID = selectedVersionID
        self.loadOtherVersions = loadOtherVersions
    }

    init(title: String, resolve: @escaping @Sendable () async throws -> (url: URL, headers: [String: String])) {
        let version = PlaybackVersion(id: UUID().uuidString, title: title, resolve: resolve)
        self.init(title: title, versions: [version], selectedVersionID: version.id)
    }
}
