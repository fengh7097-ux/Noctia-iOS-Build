import Foundation
import SwiftUI

@MainActor
final class CatalogStore: ObservableObject {
    @Published private var state: CatalogState
    private let key = "Noctia.mediaCatalog"

    init() {
        let saved = UserDefaults.standard.data(forKey: key)
        if let saved, let decoded = try? JSONDecoder().decode(CatalogState.self, from: saved),
           decoded.hasLocalLibrary {
            state = decoded
        } else {
            state = CatalogState()
        }
    }

    var libraries: [CatalogLibrary] { state.libraries }
    var selectedLibrary: CatalogLibrary { state.selectedLibrary }
    var favorites: [CatalogItem] { state.favorites }

    func select(_ id: UUID) {
        change { $0.select(id) }
    }

    @discardableResult
    func selectServer(_ serverID: UUID) -> Bool {
        change { $0.selectServer(serverID) }
    }

    func registerServer(_ serverID: UUID, libraries: [RemoteMediaLibrary]) {
        change { $0.registerServer(serverID, libraries: libraries) }
    }

    func removeServer(_ serverID: UUID) {
        change { $0.removeServer(serverID) }
    }

    @discardableResult
    func createLibrary(named name: String) -> UUID? {
        change { $0.createLibrary(named: name) }
    }

    func renameLibrary(_ id: UUID, to name: String) {
        change { $0.renameLibrary(id, to: name) }
    }

    func removeLibrary(_ id: UUID) {
        change { $0.removeLibrary(id) }
    }

    func add(_ items: [CatalogItem], to libraryID: UUID? = nil) {
        change { $0.add(items, to: libraryID) }
    }

    func updateRemoteItems(_ items: [CatalogItem], for libraryID: UUID) {
        change { $0.updateRemoteItems(items, for: libraryID) }
    }

    func isFavorite(_ item: CatalogItem) -> Bool {
        state.favorites.contains { $0.id == item.id }
    }

    func toggleFavorite(_ item: CatalogItem) {
        change { $0.toggleFavorite(item) }
    }

    private func change<Result>(_ update: (inout CatalogState) -> Result) -> Result {
        var next = state
        let result = update(&next)
        guard next != state else { return result }
        state = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return result
    }
}
