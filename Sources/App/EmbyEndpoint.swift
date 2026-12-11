import Foundation

enum EmbyEndpoint {
    static func normalize(_ address: String) throws -> URL {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { throw Failure.invalidAddress }
        let provisional = address.contains("://") ? address : "https://\(address)"
        guard var components = URLComponents(string: provisional),
              let rawHost = components.host, !rawHost.isEmpty,
              let scheme = components.scheme?.lowercased(),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { throw Failure.invalidAddress }
        let host = rawHost.lowercased()
        guard scheme == "https" || (scheme == "http" && isLocal(host)) else { throw Failure.requiresHTTPS }
        components.scheme = scheme
        let path = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = path.isEmpty ? "/emby" : "/\(path)"
        guard let url = components.url else { throw Failure.invalidAddress }
        return url
    }

    static func url(_ base: URL, path: [String], query: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw Failure.invalidAddress }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let encoded = try path.map { part -> String in
            guard !part.isEmpty, part != ".", part != "..",
                  let segment = part.addingPercentEncoding(withAllowedCharacters: allowed) else { throw Failure.invalidAddress }
            return segment
        }
        components.percentEncodedPath += "/" + encoded.joined(separator: "/")
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw Failure.invalidAddress }
        return url
    }

    static func sameOrigin(_ first: URL, _ second: URL) -> Bool {
        first.scheme?.lowercased() == second.scheme?.lowercased()
            && first.host?.lowercased() == second.host?.lowercased()
            && (first.port ?? defaultPort(first)) == (second.port ?? defaultPort(second))
    }

    private static func defaultPort(_ url: URL) -> Int {
        url.scheme?.lowercased() == "https" ? 443 : 80
    }

    private static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = parts.compactMap { UInt8($0) }
        guard parts.count == 4, bytes.count == 4 else { return false }
        return bytes[0] == 10 || bytes[0] == 127
            || (bytes[0] == 192 && bytes[1] == 168)
            || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 169 && bytes[1] == 254)
    }

    enum Failure: LocalizedError {
        case invalidAddress, requiresHTTPS

        var errorDescription: String? {
            switch self {
            case .invalidAddress: "请输入有效的 Emby 服务器地址。"
            case .requiresHTTPS: "公网服务器使用 HTTPS。局域网地址可显式使用 HTTP。"
            }
        }
    }
}
