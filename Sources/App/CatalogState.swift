import Foundation

enum CatalogSource: Codable, Hashable, Sendable {
    case guangya
    case emby(UUID)

    var identifier: String {
        switch self {
        case .guangya: "guangya"
        case .emby(let serverID): "emby-\(serverID.uuidString)"
        }
    }
}

enum CatalogKind: String, Codable, Hashable, Sendable {
    case video, movie, series, season, episode, animation, folder

    var isContainer: Bool {
        switch self {
        case .series, .season, .folder: true
        case .video, .movie, .episode, .animation: false
        }
    }
}

struct CatalogItem: Codable, Hashable, Identifiable, Sendable {
    let source: CatalogSource
    let remoteID: String
    let title: String
    let kind: CatalogKind
    let year: Int?
    let fileName: String?
    let hasArtwork: Bool
    let accountID: String?
    let parentID: String?

    var id: String {
        if let accountID {
            return "\(source.identifier)/\(accountID.utf8.count):\(accountID)/\(remoteID)"
        }
        return "\(source.identifier)/\(remoteID)"
    }

    init(source: CatalogSource, remoteID: String, title: String, kind: CatalogKind,
         year: Int? = nil, fileName: String? = nil, hasArtwork: Bool = false,
         accountID: String? = nil, parentID: String? = nil) {
        self.source = source
        self.remoteID = remoteID
        self.title = title
        self.kind = kind
        self.year = year
        self.fileName = fileName
        self.hasArtwork = hasArtwork
        self.accountID = accountID
        self.parentID = parentID
    }
}

struct CatalogLibrary: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    let serverID: UUID?
    let remoteID: String?
    var items: [CatalogItem]

    init(id: UUID = UUID(), name: String, serverID: UUID? = nil, remoteID: String? = nil,
         items: [CatalogItem] = []) {
        self.id = id
        self.name = name
        self.serverID = serverID
        self.remoteID = remoteID
        self.items = items
    }
}

struct RemoteMediaLibrary: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

struct CatalogState: Codable, Equatable {
    private(set) var libraries: [CatalogLibrary]
    private(set) var favorites: [CatalogItem] = []
    private var selectedID: UUID
    private var lastSelectionByServer: [UUID: UUID] = [:]

    init() {
        let library = CatalogLibrary(name: "媒体库")
        libraries = [library]
        selectedID = library.id
    }

    var selectedLibrary: CatalogLibrary {
        libraries.first { $0.id == selectedID } ?? libraries[0]
    }

    var hasLocalLibrary: Bool { libraries.contains { $0.serverID == nil } }

    mutating func select(_ id: UUID) {
        guard let library = libraries.first(where: { $0.id == id }) else { return }
        selectedID = library.id
        if let serverID = library.serverID {
            lastSelectionByServer[serverID] = library.id
        }
    }

    @discardableResult
    mutating func selectServer(_ serverID: UUID) -> Bool {
        let candidates = libraries.filter { $0.serverID == serverID }
        let previous = lastSelectionByServer[serverID]
        guard let library = candidates.first(where: { $0.id == previous }) ?? candidates.first else { return false }
        select(library.id)
        return true
    }

    mutating func registerServer(_ serverID: UUID, libraries remote: [RemoteMediaLibrary]) {
        let replacedSelection = selectedLibrary.serverID == serverID
        let current = libraries.filter { $0.serverID == serverID }
        var seen = Set<String>()
        let replacement = remote.compactMap { entry -> CatalogLibrary? in
            guard !entry.id.isEmpty, seen.insert(entry.id).inserted else { return nil }
            if var previous = current.first(where: { $0.remoteID == entry.id }) {
                previous.name = entry.name
                return previous
            }
            return CatalogLibrary(name: entry.name, serverID: serverID, remoteID: entry.id)
        }
        libraries.removeAll { $0.serverID == serverID }
        libraries.append(contentsOf: replacement)
        if replacedSelection && !libraries.contains(where: { $0.id == selectedID }) {
            if !selectServer(serverID) { selectFirstLocalLibrary() }
        }
    }

    mutating func removeServer(_ serverID: UUID) {
        let selectedServer = selectedLibrary.serverID == serverID
        libraries.removeAll { $0.serverID == serverID }
        favorites.removeAll { $0.source == .emby(serverID) }
        lastSelectionByServer.removeValue(forKey: serverID)
        if selectedServer { selectFirstLocalLibrary() }
    }

    @discardableResult
    mutating func createLibrary(named name: String) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let library = CatalogLibrary(name: name)
        libraries.append(library)
        return library.id
    }

    mutating func renameLibrary(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = libraries.firstIndex(where: { $0.id == id && $0.serverID == nil }) else { return }
        libraries[index].name = name
    }

    mutating func removeLibrary(_ id: UUID) {
        guard libraries.filter({ $0.serverID == nil }).count > 1,
              let index = libraries.firstIndex(where: { $0.id == id && $0.serverID == nil }) else { return }
        libraries.remove(at: index)
        if selectedID == id { selectFirstLocalLibrary() }
    }

    mutating func add(_ items: [CatalogItem], to libraryID: UUID? = nil) {
        let requested = libraryID ?? selectedID
        guard let index = libraries.firstIndex(where: { $0.id == requested && $0.serverID == nil })
                ?? libraries.firstIndex(where: { $0.serverID == nil }) else { return }
        var seen = Set(libraries[index].items.map(\.id))
        libraries[index].items.append(contentsOf: items.filter { seen.insert($0.id).inserted })
    }

    mutating func updateRemoteItems(_ items: [CatalogItem], for libraryID: UUID) {
        guard let index = libraries.firstIndex(where: { $0.id == libraryID && $0.serverID != nil }) else { return }
        var seen = Set<String>()
        libraries[index].items = items.filter { seen.insert($0.id).inserted }
    }

    mutating func toggleFavorite(_ item: CatalogItem) {
        if let index = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(item, at: 0)
        }
    }

    private mutating func selectFirstLocalLibrary() {
        if let library = libraries.first(where: { $0.serverID == nil }) {
            select(library.id)
        }
    }
}
