import Foundation
import Security
import SwiftUI

struct EmbyServer: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let baseURL: URL
    let userID: String
}

@MainActor
final class EmbySources: ObservableObject {
    @Published private(set) var servers: [EmbyServer]

    private let defaultsKey = "Noctia.embyServers"
    private let deviceID: String
    private let session: URLSession

    init() {
        let defaults = UserDefaults.standard
        let stored = defaults.data(forKey: defaultsKey)
        servers = stored.flatMap { try? JSONDecoder().decode([EmbyServer].self, from: $0) } ?? []
        let key = "Noctia.embyDeviceID"
        let identifier = defaults.string(forKey: key) ?? UUID().uuidString
        defaults.set(identifier, forKey: key)
        deviceID = identifier
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 45
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: EmbyRedirectDelegate(), delegateQueue: nil)
    }

    func connect(name: String, address: String, username: String, password: String) async throws
        -> (server: EmbyServer, libraries: [RemoteMediaLibrary]) {
        let url = try EmbyEndpoint.normalize(address)
        let loginBody = EmbyLoginBody(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        guard !loginBody.username.isEmpty else { throw EmbyFailure.username }
        let payload = try JSONEncoder().encode(loginBody)
        let login: EmbyLogin = try await decode(url, path: ["Users", "AuthenticateByName"], body: payload)
        guard !login.accessToken.isEmpty, login.accessToken.utf8.count <= 8192,
              login.accessToken.rangeOfCharacter(from: .controlCharacters) == nil else { throw EmbyFailure.response }

        let existing = servers.first { $0.baseURL == url && $0.userID == login.user.id }
        let proposedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let server = EmbyServer(id: existing?.id ?? UUID(),
                                name: proposedName.isEmpty ? (existing?.name ?? url.host ?? "Emby") : proposedName,
                                baseURL: url, userID: login.user.id)
        let libraryList = try await libraries(for: server, token: login.accessToken)
        try Task.checkCancellation()
        try EmbyCredentials.save(login.accessToken, for: server.id)
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            servers[index] = server
        } else {
            servers.append(server)
        }
        persist()
        return (server, libraryList)
    }

    func libraries(for serverID: UUID) async throws -> [RemoteMediaLibrary] {
        let (server, token) = try connection(for: serverID)
        return try await libraries(for: server, token: token)
    }

    func items(in library: CatalogLibrary) async throws -> [CatalogItem] {
        guard let serverID = library.serverID, let remoteID = library.remoteID else { return library.items }
        return try await items(serverID: serverID, parent: remoteID)
    }

    func children(of item: CatalogItem) async throws -> [CatalogItem] {
        guard case .emby(let serverID) = item.source else { return [] }
        return try await items(serverID: serverID, parent: item.remoteID)
    }

    func artwork(for item: CatalogItem) async -> Data? {
        guard item.hasArtwork, case .emby(let serverID) = item.source,
              let (server, token) = try? connection(for: serverID) else { return nil }
        let options = [URLQueryItem(name: "maxWidth", value: "400"), URLQueryItem(name: "quality", value: "85")]
        return try? await data(server.baseURL, path: ["Items", item.remoteID, "Images", "Primary"], query: options, token: token)
    }

    func playback(for item: CatalogItem) async throws -> CloudVideo {
        guard case .emby(let serverID) = item.source, !item.kind.isContainer else { throw EmbyFailure.response }
        let (server, token) = try connection(for: serverID)
        let query = [URLQueryItem(name: "UserId", value: server.userID)]
        let info: EmbyPlaybackInfo
        do {
            info = try await decode(server.baseURL, path: ["Items", item.remoteID, "PlaybackInfo"], query: query, token: token)
        } catch EmbyFailure.status(let code) where code == 404 {
            info = EmbyPlaybackInfo(mediaSources: nil)
        }

        let headers = authenticationHeaders(token: token)
        var seen = Set<String>()
        let versions = try (info.mediaSources ?? []).compactMap { source -> PlaybackVersion? in
            guard let id = source.id, !id.isEmpty, seen.insert(id).inserted else { return nil }
            let address = try streamURL(server.baseURL, itemID: item.remoteID, sourceID: id)
            return PlaybackVersion(id: id, title: source.label(fallback: item.title)) {
                (address, headers)
            }
        }
        if let initial = versions.first {
            return CloudVideo(title: item.title, versions: versions, selectedVersionID: initial.id)
        }
        let address = try streamURL(server.baseURL, itemID: item.remoteID, sourceID: nil)
        return CloudVideo(title: item.title) { (address, headers) }
    }

    func remove(_ server: EmbyServer) {
        EmbyCredentials.remove(for: server.id)
        servers.removeAll { $0.id == server.id }
        persist()
    }

    private func libraries(for server: EmbyServer, token: String) async throws -> [RemoteMediaLibrary] {
        let list: EmbyItems = try await decode(server.baseURL, path: ["Users", server.userID, "Views"], token: token)
        return list.items.compactMap { item in
            guard !item.id.isEmpty, !item.name.isEmpty else { return nil }
            return RemoteMediaLibrary(id: item.id, name: item.name)
        }
    }

    private func items(serverID: UUID, parent: String) async throws -> [CatalogItem] {
        let (server, token) = try connection(for: serverID)
        var result: [CatalogItem] = []
        var seen = Set<String>()
        var start = 0
        let limit = 100
        while true {
            let query = [
                URLQueryItem(name: "ParentId", value: parent),
                URLQueryItem(name: "StartIndex", value: String(start)),
                URLQueryItem(name: "Limit", value: String(limit)),
                URLQueryItem(name: "EnableImages", value: "true"),
            ]
            let page: EmbyItems = try await decode(server.baseURL, path: ["Users", server.userID, "Items"], query: query, token: token)
            let newRows = page.items.filter { seen.insert($0.id).inserted }
            result.append(contentsOf: newRows.compactMap { $0.catalogItem(serverID: serverID) })
            start += page.items.count
            let hasMore = page.totalRecordCount.map { start < $0 } ?? (page.items.count == limit)
            guard !newRows.isEmpty, hasMore else { return result }
            try Task.checkCancellation()
        }
    }

    private func streamURL(_ base: URL, itemID: String, sourceID: String?) throws -> URL {
        var query = [URLQueryItem(name: "Static", value: "true")]
        if let sourceID { query.append(URLQueryItem(name: "MediaSourceId", value: sourceID)) }
        return try EmbyEndpoint.url(base, path: ["Videos", itemID, "stream"], query: query)
    }

    private func connection(for id: UUID) throws -> (EmbyServer, String) {
        guard let server = servers.first(where: { $0.id == id }),
              let token = EmbyCredentials.load(for: id) else { throw EmbyFailure.unauthorized }
        return (server, token)
    }

    private func decode<Value: Decodable>(_ base: URL, path: [String], query: [URLQueryItem] = [],
                                          token: String? = nil, body: Data? = nil) async throws -> Value {
        let received = try await data(base, path: path, query: query, token: token, body: body)
        do {
            return try JSONDecoder().decode(Value.self, from: received)
        } catch {
            throw EmbyFailure.response
        }
    }

    private func data(_ base: URL, path: [String], query: [URLQueryItem] = [],
                      token: String? = nil, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: try EmbyEndpoint.url(base, path: path, query: query))
        request.allHTTPHeaderFields = authenticationHeaders(token: token)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (received, response): (Data, URLResponse)
        do {
            (received, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw EmbyFailure.connection
        }
        guard let http = response as? HTTPURLResponse else { throw EmbyFailure.response }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw EmbyFailure.unauthorized }
            throw EmbyFailure.status(http.statusCode)
        }
        guard received.count <= 16 * 1024 * 1024 else { throw EmbyFailure.response }
        return received
    }

    private func authenticationHeaders(token: String?) -> [String: String] {
        var headers = ["X-Emby-Authorization": "Emby Client=\"Noctia\", Device=\"iPhone\", DeviceId=\"\(deviceID)\", Version=\"0.2.0\""]
        if let token { headers["X-Emby-Token"] = token }
        return headers
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(servers) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

private final class EmbyRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url, let redirect = request.url,
              EmbyEndpoint.sameOrigin(original, redirect) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private struct EmbyLoginBody: Encodable {
    let username: String
    let password: String

    enum CodingKeys: String, CodingKey {
        case username = "Username"
        case password = "Pw"
    }
}

private struct EmbyLogin: Decodable {
    struct User: Decodable {
        let id: String
        enum CodingKeys: String, CodingKey { case id = "Id" }
    }

    let user: User
    let accessToken: String

    enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
    }
}

private struct EmbyItems: Decodable {
    let items: [EmbyItem]
    let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

private struct EmbyItem: Decodable {
    let id: String
    let name: String
    let type: String?
    let mediaType: String?
    let isFolder: Bool?
    let productionYear: Int?
    let imageTags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case type = "Type"
        case mediaType = "MediaType"
        case isFolder = "IsFolder"
        case productionYear = "ProductionYear"
        case imageTags = "ImageTags"
    }

    func catalogItem(serverID: UUID) -> CatalogItem? {
        guard !id.isEmpty, !name.isEmpty else { return nil }
        let kind: CatalogKind
        switch type {
        case "Movie": kind = .movie
        case "Series": kind = .series
        case "Season": kind = .season
        case "Episode": kind = .episode
        default:
            if isFolder == true {
                kind = .folder
            } else if mediaType == "Video" {
                kind = .video
            } else {
                return nil
            }
        }
        return CatalogItem(source: .emby(serverID), remoteID: id, title: name, kind: kind,
                           year: productionYear, hasArtwork: imageTags?["Primary"] != nil)
    }
}

private struct EmbyPlaybackInfo: Decodable {
    let mediaSources: [EmbyMediaSource]?

    enum CodingKeys: String, CodingKey { case mediaSources = "MediaSources" }
}

private struct EmbyMediaSource: Decodable {
    struct Stream: Decodable {
        let type: String?
        let width: Int?
        let height: Int?

        enum CodingKeys: String, CodingKey {
            case type = "Type"
            case width = "Width"
            case height = "Height"
        }
    }

    let id: String?
    let name: String?
    let mediaStreams: [Stream]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case mediaStreams = "MediaStreams"
    }

    func label(fallback: String) -> String {
        let base = name.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        guard let video = mediaStreams?.first(where: { $0.type == "Video" }) else { return base }
        if (video.width ?? 0) >= 3800 || (video.height ?? 0) >= 2100 { return "4K · \(base)" }
        if let height = video.height, height > 0 { return "\(height)P · \(base)" }
        return base
    }
}

private enum EmbyFailure: LocalizedError {
    case username, connection, unauthorized, response, status(Int), credentials

    var errorDescription: String? {
        switch self {
        case .username: "请输入 Emby 用户名。"
        case .connection: "无法连接 Emby，请检查服务器地址和网络。"
        case .unauthorized: "Emby 登录信息无效或已过期，请重新连接。"
        case .response: "Emby 返回了无法读取的数据。"
        case .status(let code): "Emby 返回 HTTP \(code)。"
        case .credentials: "手机无法保存 Emby 登录记录。"
        }
    }
}

private enum EmbyCredentials {
    static func load(for id: UUID) -> String? {
        var request = query(id)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String, for id: UUID) throws {
        let request = query(id)
        let value = [kSecValueData as String: Data(token.utf8)]
        let status = SecItemUpdate(request as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = request
            item[kSecValueData as String] = Data(token.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw EmbyFailure.credentials }
        } else if status != errSecSuccess {
            throw EmbyFailure.credentials
        }
    }

    static func remove(for id: UUID) {
        SecItemDelete(query(id) as CFDictionary)
    }

    private static func query(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Noctia") + ".emby",
            kSecAttrAccount as String: id.uuidString,
        ]
    }
}
