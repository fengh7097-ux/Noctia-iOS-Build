import SwiftUI

@MainActor
struct FileSourcesView: View {
    @ObservedObject var model: FileSourcesModel
    @ObservedObject var catalog: CatalogStore
    @ObservedObject var servers: EmbySources
    let onLibrarySelected: () -> Void
    let onPlay: (CloudVideo) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicType
    @FocusState private var isSearchFocused: Bool
    @State private var folders: [CloudFolder] = []
    @State private var query = ""
    @State private var scrollDistance: CGFloat = 0
    @State private var showsEmbyConnect = false
    @State private var pendingServer: EmbyServer?
    @State private var serverToRemove: EmbyServer?
    @State private var failure: String?

    private enum ScrollTarget { case top }

    private var hasGuangyaAccount: Bool {
        if case .connected = model.connection { return true }
        return false
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var collapse: CGFloat { min(1, max(0, (scrollDistance - 8) / 40)) }

    private var sourceColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 15), count: dynamicType.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        NavigationStack(path: $folders) {
            sourcePage
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: CloudFolder.self) { folder in
                    CloudDirectoryView(folder: folder, model: model, catalog: catalog, onPlay: onPlay) {
                        folders.append($0)
                    }
                }
                .task(id: pendingServer?.id) {
                    if let server = pendingServer { await openServer(server) }
                }
        }
        .onChange(of: model.accountSubject) { _, _ in folders.removeAll() }
        .onChange(of: model.requestedFolder, initial: true) { _, _ in
            guard let folder = model.takeRequestedFolder(), hasGuangyaAccount else { return }
            folders = folder.id.isEmpty ? [.root] : [.root, folder]
        }
        .sheet(isPresented: Binding(
            get: { model.showsAuthorization },
            set: { if !$0 { model.cancelLogin() } }
        )) {
            GuangyaLoginView(model: model)
        }
        .sheet(isPresented: $showsEmbyConnect) {
            EmbyConnectView(servers: servers, catalog: catalog)
        }
        .alert("无法打开 Emby 媒体库", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .alert("移除媒体服务器？", isPresented: Binding(
            get: { serverToRemove != nil },
            set: { if !$0 { serverToRemove = nil } }
        ), presenting: serverToRemove) { server in
            Button("移除", role: .destructive) {
                servers.remove(server)
                catalog.removeServer(server.id)
            }
            Button("取消", role: .cancel) {}
        } message: { server in
            Text("将从文件源和首页移除「\(server.name)」。")
        }
    }

    private var sourcePage: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                topBar {
                    withAnimation(.easeOut(duration: 0.2)) {
                        reader.scrollTo(ScrollTarget.top, anchor: .top)
                    }
                    isSearchFocused = true
                }
                GeometryReader { viewport in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            pageHeading
                            searchField
                                .padding(.horizontal, 20)
                            sources
                                .frame(maxWidth: .infinity, minHeight: max(0, viewport.size.height - 16), alignment: .top)
                                .padding(.horizontal, 15)
                        }
                        .padding(.bottom, 16)
                        .id(ScrollTarget.top)
                    }
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                    } action: { _, distance in
                        scrollDistance = distance
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var pageHeading: some View {
        Text("文件源")
            .font(.largeTitle.bold())
            .opacity(1 - collapse)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHidden(collapse > 0.5)
            .padding(.horizontal, 20)
    }

    private func topBar(onSearch: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text("文件源")
                .font(.headline)
                .opacity(collapse)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(collapse <= 0.5)
            Spacer(minLength: 0)
            Button(action: onSearch) {
                CloudRoundGlyph(symbol: "magnifyingglass", size: 44)
            }
            .buttonStyle(.plain)
            .opacity(collapse)
            .allowsHitTesting(collapse > 0.5)
            .accessibilityHidden(collapse <= 0.5)
            .accessibilityLabel("搜索文件源")

            addMenu
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) {
            Divider().opacity(collapse)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索文件源", text: $query)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { isSearchFocused = false }
            if !query.isEmpty {
                Button {
                    query = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .background(Color(uiColor: .secondarySystemFill), in: Capsule())
        .opacity(isSearchFocused ? 1 : 1 - min(1, scrollDistance / 80))
        .allowsHitTesting(isSearchFocused || scrollDistance < 68)
        .accessibilityHidden(!isSearchFocused && scrollDistance >= 68)
    }

    private var addMenu: some View {
        Menu {
            Section("文件协议") {
                unavailable("WebDAV", symbol: "server.rack")
                unavailable("SMB", symbol: "network")
                unavailable("FTP", symbol: "arrow.up.arrow.down")
            }
            Section("媒体服务器") {
                Button("Emby", systemImage: "play.tv") { showsEmbyConnect = true }
                unavailable("Jellyfin", symbol: "play.tv")
                unavailable("Plex", symbol: "play.tv")
                unavailable("绿联云", symbol: "externaldrive.connected.to.line.below")
                unavailable("飞牛影视", symbol: "film")
            }
            Section("云盘") {
                unavailable("115 网盘", symbol: "cloud")
                unavailable("123 云盘", symbol: "cloud")
                Button("光鸭云盘", systemImage: "cloud.fill", action: model.showLogin)
                unavailable("百度网盘", symbol: "cloud")
                unavailable("阿里云盘", symbol: "cloud")
                unavailable("OneDrive", symbol: "cloud")
                unavailable("Dropbox", symbol: "cloud")
            }
        } label: {
            CloudRoundGlyph(symbol: "plus")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("添加文件源")
    }

    private func unavailable(_ title: String, symbol: String) -> some View {
        Button("\(title)（未接入）", systemImage: symbol) {}
            .disabled(true)
    }

    @ViewBuilder
    private var sources: some View {
        let showsGuangya = hasGuangyaAccount && matches(model.accountName, "光鸭云盘")
        let matchingServers = servers.servers.filter { matches($0.name, "Emby 媒体服务器") }

        VStack(spacing: 16) {
            if showsGuangya || !matchingServers.isEmpty {
                LazyVGrid(columns: sourceColumns, spacing: 15) {
                    if showsGuangya {
                        Button {
                            isSearchFocused = false
                            folders.append(.root)
                        } label: {
                            CloudSourceCard(title: model.accountName, service: "光鸭云盘", symbol: "cloud.fill",
                                            tint: .orange)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(matchingServers) { server in
                        serverCard(server)
                    }
                }
            } else if !searchTerm.isEmpty {
                ContentUnavailableView("未找到文件源", systemImage: "magnifyingglass",
                                       description: Text("试试已添加的账号、服务器或服务名称。"))
                    .padding(.top, 18)
            } else if case .checking = model.connection {
                ProgressView("正在读取光鸭账号…")
                    .padding(.vertical, 40)
            } else if case .disconnected = model.connection {
                ContentUnavailableView("未添加文件源", systemImage: "externaldrive",
                                       description: Text("点右上角的「＋」连接来源。"))
                    .padding(.top, 18)
            }

            if case .failure(let message) = model.connection, searchTerm.isEmpty {
                ContentUnavailableView {
                    Label("无法读取光鸭账号", systemImage: "exclamationmark.circle")
                } description: {
                    Text(message)
                } actions: {
                    Button("重试") { Task { await model.restoreSession() } }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 12)
            }
        }
    }

    private func serverCard(_ server: EmbyServer) -> some View {
        Button {
            isSearchFocused = false
            if catalog.selectServer(server.id) {
                onLibrarySelected()
            } else {
                pendingServer = server
            }
        } label: {
            CloudSourceCard(title: server.name, service: "Emby 媒体服务器", symbol: "play.tv.fill",
                            tint: .mint, isOpening: pendingServer?.id == server.id)
        }
        .buttonStyle(.plain)
        .disabled(pendingServer != nil)
        .contextMenu {
            Button("移除服务器", systemImage: "trash", role: .destructive) { serverToRemove = server }
        }
    }

    private func openServer(_ server: EmbyServer) async {
        defer { if pendingServer?.id == server.id { pendingServer = nil } }
        do {
            let libraries = try await servers.libraries(for: server.id)
            try Task.checkCancellation()
            guard servers.servers.contains(where: { $0.id == server.id }) else { return }
            catalog.registerServer(server.id, libraries: libraries)
            if catalog.selectServer(server.id) {
                onLibrarySelected()
            } else {
                failure = "这台服务器没有可访问的媒体库。"
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
    }

    private func matches(_ values: String...) -> Bool {
        searchTerm.isEmpty || values.contains { $0.localizedStandardContains(searchTerm) }
    }
}

private struct CloudSourceCard: View {
    let title: String
    let service: String
    let symbol: String
    let tint: Color
    var isOpening = false

    private let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(service)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if isOpening {
                    ProgressView().controlSize(.mini)
                        .accessibilityLabel("正在读取媒体库")
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 115, alignment: .leading)
        .background {
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            shape.fill(.linearGradient(colors: [tint.opacity(0.03), tint.opacity(0.18)],
                                       startPoint: .bottomLeading, endPoint: .topTrailing))
        }
        .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 1))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

struct CloudRoundGlyph: View {
    let symbol: String
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .cloudGlass(in: Circle())
            .contentShape(Circle())
    }
}

extension View {
    @ViewBuilder
    func cloudGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.09), lineWidth: 1))
        }
    }
}
