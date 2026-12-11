import NoctiaCore
import SwiftUI

@main
@MainActor
struct NoctiaApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var log = PlaybackLog()
    @StateObject private var catalog = CatalogStore()
    @StateObject private var sources = FileSourcesModel()
    @StateObject private var servers = EmbySources()
    @State private var tab = NoctiaTab.home
    @State private var bottomCollapsed = false
    @State private var video: CloudVideo?
    @State private var playbackRequest: Task<Void, Never>?
    @State private var playbackError: String?

    var body: some Scene {
        WindowGroup {
            root
                .task { await sources.restoreSession() }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    sources.setForeground(phase == .active)
                }
                .fullScreenCover(item: $video) { selectedVideo in
                    PlaybackView(video: selectedVideo, log: log)
                }
                .alert("无法打开片源", isPresented: playbackErrorIsPresented) {
                    Button("好", role: .cancel) { playbackError = nil }
                } message: {
                    Text(playbackError ?? "")
                }
        }
    }

    private var root: some View {
        ZStack(alignment: .bottom) {
            tabs
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: 54).accessibilityHidden(true).allowsHitTesting(false)
                }

            NoctiaTabBar(tab: tab, collapsed: tab == .home && bottomCollapsed, select: select)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .overlay {
            if playbackRequest != nil {
                ProgressView("正在准备片源…")
                    .padding(16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            home
                .tabItem { Label(NoctiaTab.home.title, systemImage: NoctiaTab.home.icon) }
                .tag(NoctiaTab.home)
            fileSources
                .tabItem { Label(NoctiaTab.sources.title, systemImage: NoctiaTab.sources.icon) }
                .tag(NoctiaTab.sources)
            television
                .tabItem { Label(NoctiaTab.television.title, systemImage: NoctiaTab.television.icon) }
                .tag(NoctiaTab.television)
            SettingsView(log: log)
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label(NoctiaTab.settings.title, systemImage: NoctiaTab.settings.icon) }
                .tag(NoctiaTab.settings)
            search
                .tabItem { Label(NoctiaTab.search.title, systemImage: NoctiaTab.search.icon) }
                .tag(NoctiaTab.search)
        }
    }

    private var home: some View {
        HomeView(catalog: catalog, bottomCollapsed: $bottomCollapsed,
                 loadLibrary: { try await servers.items(in: $0) },
                 loadChildren: loadChildren, artwork: loadArtwork, onPlay: play,
                 openSources: { select(.sources) })
            .toolbar(.hidden, for: .tabBar)
    }

    private var fileSources: some View {
        FileSourcesView(model: sources, catalog: catalog, servers: servers,
                        onLibrarySelected: { select(.home) }, onPlay: present)
            .toolbar(.hidden, for: .tabBar)
    }

    private var television: some View {
        NavigationStack {
            ContentUnavailableView("暂无电视源", systemImage: "tv")
                .navigationTitle("TV")
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private var search: some View {
        Group {
            if tab == .search {
                MediaSearchView(catalog: catalog, artwork: loadArtwork, onPlay: play,
                                loadChildren: loadChildren)
            } else {
                Color.clear
            }
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private var playbackErrorIsPresented: Binding<Bool> {
        Binding(
            get: { playbackError != nil },
            set: { if !$0 { playbackError = nil } }
        )
    }

    private func select(_ destination: NoctiaTab) {
        if destination != tab { cancelPlaybackRequest() }
        bottomCollapsed = false
        tab = destination
    }

    private func loadChildren(_ entry: CatalogItem) async throws -> [CatalogItem] {
        switch entry.source {
        case .guangya:
            try checkCloudAccount(for: entry)
            let files = try await sources.items(inFolder: entry.remoteID)
            try checkCloudAccount(for: entry)
            return sources.catalogItems(from: files, parentID: entry.remoteID)
        case .emby:
            return try await servers.children(of: entry)
        }
    }

    private func loadArtwork(_ entry: CatalogItem) async -> Data? {
        await servers.artwork(for: entry)
    }

    private func play(_ entry: CatalogItem, _: [CatalogItem]) {
        guard playbackRequest == nil else { return }
        switch entry.source {
        case .guangya:
            do {
                try checkCloudAccount(for: entry)
                if entry.kind.isContainer {
                    sources.browseFolder(id: entry.remoteID, title: entry.title)
                    select(.sources)
                } else {
                    present(sources.playback(for: entry))
                }
            } catch {
                playbackError = error.localizedDescription
            }
        case .emby:
            guard !entry.kind.isContainer else { return }
            playbackRequest = Task {
                defer { if !Task.isCancelled { playbackRequest = nil } }
                do {
                    let selection = try await servers.playback(for: entry)
                    try Task.checkCancellation()
                    video = selection
                } catch is CancellationError {
                    return
                } catch {
                    if !Task.isCancelled { playbackError = error.localizedDescription }
                }
            }
        }
    }

    private func present(_ selection: CloudVideo) {
        cancelPlaybackRequest()
        video = selection
    }

    private func cancelPlaybackRequest() {
        playbackRequest?.cancel()
        playbackRequest = nil
    }

    private func checkCloudAccount(for entry: CatalogItem) throws {
        if let accountID = entry.accountID, sources.accountSubject != accountID {
            throw ProbeError.invalid("请在文件源连接收录此项目时使用的光鸭账号。")
        }
    }
}
