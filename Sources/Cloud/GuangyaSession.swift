// Adapted from DVProbe (MIT). See Resources/Licenses/DVProbe-Guangya.txt.

import Foundation
import NoctiaCore
import Security

struct GuangyaKeychain: SessionStorage {
    private let service = (Bundle.main.bundleIdentifier ?? "Noctia") + ".guangya"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "device-session"
        ]
    }

    func load() throws -> TokenGrant? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        do {
            return try JSONDecoder().decode(TokenGrant.self, from: data)
        } catch {
            throw ProbeError.invalid("光鸭登录记录无法读取，请重新授权")
        }
    }

    func save(_ grant: TokenGrant) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(grant),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private func failure(_ code: OSStatus) -> ProbeError {
        .invalid("手机 Keychain 读写失败（\(code)）")
    }
}

final class GuangyaTransport: HTTPTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 45
        session = URLSession(configuration: configuration, delegate: GuangyaRedirectDelegate(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 8 * 1024 * 1024 else {
            throw ProbeError.invalid("光鸭响应无效或过大")
        }
        return (data, http.statusCode)
    }
}

private final class GuangyaRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let origin = task.originalRequest?.url,
              let destination = request.url,
              destination.scheme == "https",
              destination.host == origin.host,
              destination.port == origin.port else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
