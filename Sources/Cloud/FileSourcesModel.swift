// Adapted from DVProbe (MIT). See Resources/Licenses/DVProbe-Guangya.txt.

import Foundation
import NoctiaCore
import SwiftUI

@MainActor
final class FileSourcesModel: ObservableObject {
    enum Connection {
        case checking
        case disconnected
        case connected
        case failure(String)
    }

    enum Authorization {
        case preparing
        case waiting(DeviceAuthorization, LoginProgress?)
        case failure(String)
    }

    private struct DownloadFlight {
        let id: UUID
        let task: Task<Void, Never>
    }

    @Published private(set) var connection = Connection.checking
    @Published private(set) var authorization = Authorization.preparing
    @Published private(set) var showsAuthorization = false
    @Published private(set) var accountSubject: String?
    @Published private(set) var requestedFolder: CloudFolder?
    @Published private(set) var downloads: [String: CloudDownloadState] = [:]

    let client: GuangyaClient
    private let storage: GuangyaKeychain
    private var loginTask: Task<Void, Never>?
    private var loginAttempt: UUID?
    private var downloadFlights: [String: DownloadFlight] = [:]
    private var sceneRevision = 0

    init() {
        let key = "Noctia.guangya.device-id"
        let defaults = UserDefaults.standard
        let deviceID = defaults.string(forKey: key) ?? UUID().uuidString
        defaults.set(deviceID, forKey: key)

        let storage = GuangyaKeychain()
        self.storage = storage
        client = GuangyaClient(deviceID: deviceID, storage: storage, transport: GuangyaTransport())
    }

    var accountName: String {
        guard let accountSubject else { return "光鸭账号" }
        return "光鸭账号 · \(accountSubject.suffix(4))"
    }

    func restoreSession() async {
        connection = .checking
        do {
            if try await client.hasSession(), let grant = try storage.load() {
                useAccount(grant.subject)
                connection = .connected
            } else {
                useAccount(nil)
                connection = .disconnected
            }
        } catch {
            connection = .failure(error.localizedDescription)
        }
    }

    func showLogin() {
        startLogin()
        showsAuthorization = true
    }

    func startLogin() {
        loginTask?.cancel()
        let attempt = UUID()
        loginAttempt = attempt
        authorization = .preparing

        loginTask = Task { [weak self, client] in
            do {
                let device = try await client.beginLogin()
                try Task.checkCancellation()
                guard self?.loginAttempt == attempt else { return }
                self?.authorization = .waiting(device, nil)
                try await client.waitForLogin(device) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard self?.loginAttempt == attempt else { return }
                        self?.authorization = .waiting(device, progress)
                    }
                }
                self?.finishLogin(attempt)
            } catch is CancellationError {
                // Closing the sheet cancels the polling task and discards the code.
            } catch {
                self?.failLogin(attempt, error: error)
            }
        }
    }

    func cancelLogin() {
        loginAttempt = nil
        loginTask?.cancel()
        loginTask = nil
        showsAuthorization = false
        authorization = .preparing
    }

    func setForeground(_ active: Bool) {
        sceneRevision += 1
        let revision = sceneRevision
        Task {
            await client.setLoginForeground(active, revision: revision)
        }
    }

    func browseFolder(id: String, title: String) {
        requestedFolder = CloudFolder(id: id, title: title)
    }

    func takeRequestedFolder() -> CloudFolder? {
        defer { requestedFolder = nil }
        return requestedFolder
    }

    func items(inFolder folderID: String) async throws -> [DriveFile] {
        var files: [DriveFile] = []
        var seen = Set<String>()
        var page = 0
        while true {
            try Task.checkCancellation()
            let result = try await client.list(parent: folderID, page: page)
            let unique = result.files.filter { seen.insert($0.id).inserted }
            files.append(contentsOf: unique)
            if !result.hasMore { return files }
            guard !unique.isEmpty else {
                throw ProbeError.invalid("光鸭返回了重复目录页，请刷新后重试")
            }
            page += 1
        }
    }

    func playback(for file: DriveFile, among siblings: [DriveFile], inFolder folderID: String? = nil) -> CloudVideo {
        let group = CloudMediaFilename.versionGroups(in: siblings)[file.id]
        let original = CloudMediaVersion(id: file.id, fileName: file.name, resolution: nil)
        return playback(title: group?.title ?? CloudMediaFilename.title(for: file.name),
                        versions: group?.versions ?? [original], selectedID: file.id, owner: accountSubject,
                        loadOtherVersions: versionLookup(fileID: file.id, fileName: file.name,
                                                         folderID: folderID, owner: accountSubject))
    }

    func playback(for item: CatalogItem) -> CloudVideo {
        let owner = item.accountID ?? accountSubject
        let fileName = item.fileName ?? item.title
        let original = CloudMediaVersion(id: item.remoteID, fileName: fileName, resolution: nil)
        return playback(title: item.title, versions: [original], selectedID: item.remoteID, owner: owner,
                        loadOtherVersions: versionLookup(fileID: item.remoteID, fileName: fileName,
                                                         folderID: item.parentID, owner: owner))
    }

    func catalogItem(for file: DriveFile, parentID: String) -> CatalogItem {
        CatalogItem(source: .guangya, remoteID: file.id,
                    title: file.isDirectory ? file.name : CloudMediaFilename.title(for: file.name),
                    kind: file.isDirectory ? .folder : .video,
                    fileName: file.isDirectory ? nil : file.name, accountID: accountSubject, parentID: parentID)
    }

    func catalogItems(from files: [DriveFile], parentID: String) -> [CatalogItem] {
        let groups = CloudMediaFilename.versionGroups(in: files)
        return files.compactMap { file in
            guard file.isDirectory || file.isCloudVideo else { return nil }
            guard let group = groups[file.id], let preferred = group.versions.first else {
                return catalogItem(for: file, parentID: parentID)
            }
            guard file.id == preferred.id else { return nil }
            return CatalogItem(source: .guangya, remoteID: preferred.id, title: group.title,
                               kind: .video, fileName: preferred.fileName, accountID: accountSubject, parentID: parentID)
        }
    }

    func index(_ scope: CloudIndexScope) async throws -> CloudIndexResult {
        guard let owner = accountSubject else { throw ProbeError.invalid("请先扫码登录光鸭") }
        var folders: [String] = []
        var visitedFolders = Set<String>()
        var seenVideos = Set<String>()
        var entries: [CatalogItem] = []
        func collect(_ files: [DriveFile], parentID: String) {
            folders.append(contentsOf: files.filter(\.isDirectory).map(\.id))
            let videos = files.filter { $0.isCloudVideo && seenVideos.insert($0.id).inserted }
            entries.append(contentsOf: catalogItems(from: videos, parentID: parentID))
        }

        switch scope {
        case .directory(let folderID):
            folders.append(folderID)
        case .selected(let parentID, let files):
            visitedFolders.insert(parentID)
            collect(files, parentID: parentID)
        }
        while let folderID = folders.popLast() {
            try Task.checkCancellation()
            guard accountSubject == owner else { throw CancellationError() }
            guard visitedFolders.insert(folderID).inserted else { continue }
            let files = try await items(inFolder: folderID)
            guard accountSubject == owner else { throw CancellationError() }
            collect(files, parentID: folderID)
        }

        try Task.checkCancellation()
        return CloudIndexResult(entries: entries, videoCount: seenVideos.count)
    }

    func downloadState(for file: DriveFile) -> CloudDownloadState? {
        if let state = downloads[file.id] { return state }
        guard let accountSubject, let saved = CloudDownloadedFiles.existing(account: accountSubject, file: file) else {
            return nil
        }
        return .finished(saved)
    }

    func download(_ file: DriveFile) {
        guard !file.isDirectory, let owner = accountSubject, downloadFlights[file.id] == nil else { return }
        if let saved = CloudDownloadedFiles.existing(account: owner, file: file) {
            downloads[file.id] = .finished(saved)
            return
        }
        let id = UUID()
        downloads[file.id] = .requestingAddress
        let task = Task { [weak self, client] in
            defer {
                if self?.downloadFlights[file.id]?.id == id {
                    self?.downloadFlights[file.id] = nil
                }
            }
            let ticket: DownloadTicket
            do {
                ticket = try await client.download(fileID: file.id)
                try Task.checkCancellation()
            } catch is CancellationError {
                return
            } catch {
                guard self?.downloadFlights[file.id]?.id == id else { return }
                self?.downloads[file.id] = .failed("获取原文件地址失败。\(error.localizedDescription)")
                return
            }
            guard self?.downloadFlights[file.id]?.id == id else { return }
            self?.downloads[file.id] = .transferring
            do {
                let saved = try await CloudDownloadedFiles.fetch(ticket, account: owner, file: file)
                guard self?.downloadFlights[file.id]?.id == id else { return }
                self?.downloads[file.id] = .finished(saved)
            } catch is CancellationError {
                return
            } catch {
                guard self?.downloadFlights[file.id]?.id == id else { return }
                self?.downloads[file.id] = .failed(error.localizedDescription)
            }
        }
        downloadFlights[file.id] = DownloadFlight(id: id, task: task)
    }

    private func playback(title: String, versions: [CloudMediaVersion], selectedID: String, owner: String?,
                          loadOtherVersions: CloudVideo.VersionLookup? = nil) -> CloudVideo {
        let versions = versions.map { version in
            PlaybackVersion(id: version.id, title: version.resolution ?? version.fileName) { [client, storage] in
                if let owner, try storage.load()?.subject != owner {
                    throw ProbeError.invalid("请切换至这个文件所属的光鸭账号")
                }
                let ticket = try await client.download(fileID: version.id)
                return (ticket.url, ticket.headers)
            }
        }
        return CloudVideo(title: title, versions: versions, selectedVersionID: selectedID,
                          loadOtherVersions: loadOtherVersions)
    }

    private func versionLookup(fileID: String, fileName: String, folderID: String?,
                               owner: String?) -> CloudVideo.VersionLookup? {
        guard let folderID, let owner, CloudMediaFilename.hasVersionSuffix(fileName) else { return nil }
        return { [weak self] in
            guard let self, self.accountSubject == owner else { throw CancellationError() }
            let complete = try await items(inFolder: folderID)
            try Task.checkCancellation()
            guard self.accountSubject == owner else { throw CancellationError() }
            guard let file = complete.first(where: { $0.id == fileID && $0.isCloudVideo }) else {
                throw ProbeError.invalid("原文件已不在此目录")
            }
            return playback(for: file, among: complete).versions
        }
    }

    private func useAccount(_ owner: String?) {
        guard accountSubject != owner else { return }
        for flight in downloadFlights.values { flight.task.cancel() }
        downloadFlights.removeAll()
        downloads.removeAll()
        requestedFolder = nil
        accountSubject = owner
    }

    private func finishLogin(_ attempt: UUID) {
        // If cancellation arrived after the Keychain write, show the committed session.
        do {
            guard let grant = try storage.load() else { throw ProbeError.invalid("未找到已保存的光鸭账号") }
            useAccount(grant.subject)
            connection = .connected
            if loginAttempt == attempt { cancelLogin() }
        } catch {
            failLogin(attempt, error: error)
        }
    }

    private func failLogin(_ attempt: UUID, error: Error) {
        guard loginAttempt == attempt else { return }
        loginTask = nil
        loginAttempt = nil
        authorization = .failure(error.localizedDescription)
    }
}
