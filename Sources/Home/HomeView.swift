import SwiftUI

@MainActor
struct HomeView: View {
    @ObservedObject var catalog: CatalogStore
    @Binding var bottomCollapsed: Bool
    let loadLibrary: (CatalogLibrary) async throws -> [CatalogItem]
    let loadChildren: (CatalogItem) async throws -> [CatalogItem]
    let artwork: (CatalogItem) async -> Data?
    let onPlay: (CatalogItem, [CatalogItem]) -> Void
    let openSources: () -> Void

    @State private var path: [Destination] = []
    @State private var restoresHeaderOnReturn = false
    @State private var position = ScrollPosition(idType: String.self)
    @State private var dragOrigin: CGFloat?
    @State private var revision = 0
    @State private var activeRequest: LibraryRequest?
    @State private var failure: LibraryFailure?

    var body: some View {
        let library = catalog.selectedLibrary
        let request = LibraryRequest(libraryID: library.id, revision: revision)
        NavigationStack(path: $path) {
            libraryPage(library)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Destination.self) { destination in
                    switch destination {
                    case .detail(let route):
                        MediaDetailView(
                            route: route,
                            catalog: catalog,
                            loadChildren: loadChildren,
                            artwork: artwork,
                            openDetail: openDetail,
                            onPlay: onPlay
                        )
                    case .favorites:
                        MediaFavoritesView(catalog: catalog, artwork: artwork, openDetail: openDetail)
                    case .manage:
                        MediaManagementView(catalog: catalog)
                    }
                }
        }
        .tint(MediaLibraryTheme.tint)
        .task(id: request) { await refresh(library, request: request) }
        .onChange(of: library.id) { _, _ in
            path.removeAll()
            restoreHeader()
        }
        .onChange(of: path.isEmpty) { _, isAtHome in
            if isAtHome, restoresHeaderOnReturn {
                restoreHeader()
            }
        }
    }

    private func libraryPage(_ library: CatalogLibrary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                headerControls
                    .padding(.horizontal, MediaLibraryTheme.sideInset)

                libraryHeading(library)
                    .padding(.horizontal, MediaLibraryTheme.sideInset)

                if library.items.isEmpty {
                    emptyLibrary(library)
                        .padding(.horizontal, MediaLibraryTheme.sideInset)
                } else {
                    if let failure, failure.libraryID == library.id {
                        loadError(failure.message)
                            .padding(.horizontal, MediaLibraryTheme.sideInset)
                    }

                    let featured = library.items.first { $0.hasArtwork && $0.kind != .folder }
                        ?? library.items.first { $0.kind != .folder }
                        ?? library.items[0]
                    MediaFeatureCard(
                        item: featured,
                        artwork: artwork,
                        actionTitle: featured.kind.isContainer ? "查看详情" : "播放",
                        actionIcon: featured.kind.isContainer ? "arrow.right" : "play.fill"
                    ) {
                        if featured.kind.isContainer {
                            openDetail(featured, library.items)
                        } else {
                            onPlay(featured, library.items)
                        }
                    }
                    .padding(.horizontal, MediaLibraryTheme.sideInset)
                    .contextMenu {
                        Button("查看详情", systemImage: "info.circle") {
                            openDetail(featured, library.items)
                        }
                        MediaFavoriteButton(catalog: catalog, item: featured)
                    }

                    ForEach(MediaShelf.allCases) { shelf in
                        let items = library.items.filter { shelf.contains($0.kind) }
                        if !items.isEmpty {
                            shelfView(shelf, items: items, siblings: library.items)
                        }
                    }
                }
            }
            .padding(.bottom, MediaLibraryTheme.bottomInset)
        }
        .background(MediaLibraryTheme.backdrop)
        .scrollPosition($position)
        .onScrollPhaseChange { _, phase, context in
            dragOrigin = phase == .interacting ? Self.scrollY(context.geometry) : nil
        }
        .onScrollGeometryChange(for: CGFloat.self, of: Self.scrollY) { _, offset in
            guard path.isEmpty, !bottomCollapsed, let origin = dragOrigin else { return }
            if offset < origin {
                dragOrigin = offset
            } else if offset - origin >= 12 {
                bottomCollapsed = true
            }
        }
        .accessibilityIdentifier("home.mediaLibrary")
    }

    private var headerControls: some View {
        HStack {
            Menu {
                Button("刷新首页", systemImage: "arrow.clockwise") { revision += 1 }
                Button("媒体管理", systemImage: "rectangle.stack") { path.append(.manage) }
                Button("文件源管理", systemImage: "externaldrive", action: openSources)
                Divider()

                Picker("媒体库", selection: Binding(
                    get: { catalog.selectedLibrary.id },
                    set: { catalog.select($0) }
                )) {
                    ForEach(catalog.libraries, id: \.id) { library in
                        Text(library.name).tag(library.id)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text("文件源")
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: 107, height: 44)
                    .contentShape(Capsule())
                    .mediaGlass(in: Capsule())
            }
            .menuOrder(.fixed)
            .menuIndicator(.hidden)
            .accessibilityIdentifier("home.sourcesMenu")

            Spacer()

            Button {
                path.append(.favorites)
            } label: {
                Image(systemName: "heart")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .mediaGlass(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收藏")
            .accessibilityIdentifier("home.favorites")
        }
        .tint(.primary)
    }

    private func libraryHeading(_ library: CatalogLibrary) -> some View {
        HStack(alignment: .center) {
            Text(library.name)
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if activeRequest?.libraryID == library.id, !library.items.isEmpty {
                ProgressView()
                    .accessibilityLabel("正在刷新")
            }
        }
    }

    private func shelfView(_ shelf: MediaShelf, items: [CatalogItem], siblings: [CatalogItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, MediaLibraryTheme.sideInset)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        Button {
                            openDetail(item, siblings)
                        } label: {
                            MediaPosterCard(item: item, artwork: artwork)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开详情")
                        .contextMenu {
                            if !item.kind.isContainer {
                                Button("播放", systemImage: "play.fill") { onPlay(item, siblings) }
                            }
                            MediaFavoriteButton(catalog: catalog, item: item)
                        }
                    }
                }
                .padding(.horizontal, MediaLibraryTheme.sideInset)
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func emptyLibrary(_ library: CatalogLibrary) -> some View {
        if activeRequest?.libraryID == library.id {
            ProgressView("正在加载媒体库…")
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            ContentUnavailableView {
                Label(
                    failure?.libraryID == library.id ? "媒体库加载失败" : "媒体库为空",
                    systemImage: failure?.libraryID == library.id ? "wifi.exclamationmark" : "rectangle.stack"
                )
            } description: {
                if let failure, failure.libraryID == library.id {
                    Text(failure.message)
                } else {
                    Text("添加文件源或将视频加入当前媒体库。")
                }
            } actions: {
                if failure?.libraryID == library.id {
                    Button("重试") { revision += 1 }
                        .buttonStyle(.borderedProminent)
                }
                Button("前往文件源", action: openSources)
                    .buttonStyle(.bordered)
                Button("媒体管理") { path.append(.manage) }
                    .buttonStyle(.bordered)
            }
            .frame(minHeight: 270)
            .background(MediaLibraryTheme.surface, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    private func loadError(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("刷新失败，当前显示已加载的媒体", systemImage: "wifi.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("重试") { revision += 1 }
                .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(MediaLibraryTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func openDetail(_ item: CatalogItem, _ siblings: [CatalogItem]) {
        switch item.kind {
        case .series, .season, .episode, .animation:
            restoresHeaderOnReturn = true
        case .video, .movie, .folder:
            break
        }
        path.append(.detail(MediaDetailRoute(item: item, siblings: siblings)))
    }

    private func restoreHeader() {
        restoresHeaderOnReturn = false
        dragOrigin = nil
        position.scrollTo(edge: .top)
        bottomCollapsed = false
    }

    private func refresh(_ library: CatalogLibrary, request: LibraryRequest) async {
        activeRequest = request
        failure = nil
        defer {
            if activeRequest == request { activeRequest = nil }
        }
        do {
            let items = try await loadLibrary(library)
            try Task.checkCancellation()
            guard activeRequest == request, catalog.selectedLibrary.id == library.id else { return }
            if library.serverID != nil {
                catalog.updateRemoteItems(items, for: library.id)
            }
        } catch {
            guard !Task.isCancelled, activeRequest == request, catalog.selectedLibrary.id == library.id else { return }
            failure = LibraryFailure(libraryID: library.id, message: error.localizedDescription)
        }
    }

    private nonisolated static func scrollY(_ geometry: ScrollGeometry) -> CGFloat {
        let start = -geometry.contentInsets.top
        let end = max(start, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height)
        return max(0, min(geometry.contentOffset.y, end) - start)
    }

    private enum Destination: Hashable {
        case detail(MediaDetailRoute)
        case favorites
        case manage
    }

    private struct LibraryRequest: Equatable {
        let libraryID: UUID
        let revision: Int
    }

    private struct LibraryFailure {
        let libraryID: UUID
        let message: String
    }
}

private enum MediaShelf: String, CaseIterable, Identifiable {
    case movies = "电影"
    case series = "电视剧"
    case animation = "动漫"
    case videos = "视频"
    case folders = "文件夹"

    var id: Self { self }
    var title: String { rawValue }

    func contains(_ kind: CatalogKind) -> Bool {
        switch kind {
        case .movie: self == .movies
        case .series, .season, .episode: self == .series
        case .animation: self == .animation
        case .video: self == .videos
        case .folder: self == .folders
        }
    }
}
