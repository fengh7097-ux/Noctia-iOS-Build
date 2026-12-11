import CryptoKit
import Foundation
import NoctiaCore

enum CloudDownloadState {
    case requestingAddress
    case transferring
    case finished(URL)
    case failed(String)

    var isActive: Bool {
        switch self {
        case .requestingAddress, .transferring: true
        case .finished, .failed: false
        }
    }

    var message: String {
        switch self {
        case .requestingAddress: "正在获取下载地址"
        case .transferring: "正在下载…"
        case .finished: "已保存到此 iPhone"
        case .failed: "下载失败"
        }
    }
}

enum CloudDownloadFailure: LocalizedError {
    case network(Int)
    case response(Int)
    case incomplete
    case storage(Int)

    var errorDescription: String? {
        switch self {
        case .network(let code): "下载原文件时连接中断或无法完成请求（错误码 \(code)）"
        case .response(let status): "下载服务器返回 HTTP \(status)"
        case .incomplete: "下载的字节数与原文件不符，请重试"
        case .storage(let code): "无法保存文件到此 iPhone（错误码 \(code)）"
        }
    }
}

enum CloudDownloadedFiles {
    static func existing(account: String, file: DriveFile) -> URL? {
        guard let location = try? destination(account: account, file: file),
              let values = try? location.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              file.size == 0 || values.fileSize.map(Int64.init) == file.size else { return nil }
        return location
    }

    static func fetch(_ ticket: DownloadTicket, account: String, file: DriveFile) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: CloudDownloadRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: ticket.url)
        for (field, value) in ticket.headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let temporary: URL
        let response: URLResponse
        do {
            (temporary, response) = try await session.download(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw CloudDownloadFailure.network((error as NSError).code)
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw CloudDownloadFailure.incomplete }
        guard http.statusCode == 200 else { throw CloudDownloadFailure.response(http.statusCode) }

        let size = try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let expected = file.size > 0 ? file.size : response.expectedContentLength
        if expected >= 0, size.map(Int64.init) != expected {
            throw CloudDownloadFailure.incomplete
        }
        return try save(temporary, account: account, file: file)
    }

    private static func save(_ temporary: URL, account: String, file: DriveFile) throws -> URL {
        do {
            let target = try destination(account: account, file: file)
            let parent = target.deletingLastPathComponent()
            var root = parent.deletingLastPathComponent()
            let manager = FileManager.default
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            if manager.fileExists(atPath: target.path) {
                _ = try manager.replaceItemAt(target, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: target)
            }
            return target
        } catch {
            throw CloudDownloadFailure.storage((error as NSError).code)
        }
    }

    private static func destination(account: String, file: DriveFile) throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        let identity = Data("\(account.utf8.count):\(account)\(file.id)".utf8)
        let key = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        return appSupport
            .appendingPathComponent("Noctia Downloads", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
            .appendingPathComponent(safeName(file.name), isDirectory: false)
    }

    private static func safeName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\").union(.controlCharacters)
        let name = name.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != ".." else { return "下载文件" }
        if name.utf8.count <= 240 { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 32 ? "" : ".\(ext)"
        let stem = (name as NSString).deletingPathExtension
        var prefix = ""
        var available = 240 - suffix.utf8.count
        for character in stem {
            let bytes = String(character).utf8.count
            guard bytes <= available else { break }
            prefix.append(character)
            available -= bytes
        }
        return (prefix.isEmpty ? "下载文件" : prefix) + suffix
    }
}

private final class CloudDownloadRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let from = response.url, let to = request.url,
              to.scheme == "https", to.host != nil, to.user == nil, to.password == nil else {
            completionHandler(nil)
            return
        }
        if from.host?.lowercased() == to.host?.lowercased(), (from.port ?? 443) == (to.port ?? 443) {
            completionHandler(request)
        } else {
            var redirected = URLRequest(url: to)
            redirected.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            completionHandler(redirected)
        }
    }
}
