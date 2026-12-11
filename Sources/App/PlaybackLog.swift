import SwiftUI

@MainActor
final class PlaybackLog: ObservableObject {
    struct Entry: Identifiable, Codable {
        var id = UUID()
        var date = Date()
        let message: String
    }

    @Published private(set) var entries: [Entry]

    private let key = "Noctia.playbackLog"
    private let limit = 300

    init() {
        let data = UserDefaults.standard.data(forKey: key)
        entries = data.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func record(_ message: String) {
        entries.insert(Entry(message: message), at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
