import SwiftUI

struct MediaDetailRoute: Hashable {
    let item: CatalogItem
    let siblings: [CatalogItem]
}

@MainActor
struct MediaDetailView: View {
    let route: MediaDetailRoute
    @ObservedObject var catalog: CatalogStore
    let loadChildren: ((CatalogItem) async throws -> [CatalogItem])?
    let artwork: (CatalogItem) async -> Data?
    let openDetail: (CatalogItem, [CatalogItem]) -> Void
    let onPlay: (CatalogItem, [CatalogItem]) -> Void

    @State private var children: [CatalogItem]?
    @State private var loadError: String?
    @State private var retry = 0

    private var item: CatalogItem { route.item }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                let firstPlayable = children?.first { !$0.kind.isContainer }
                MediaFeatureCard(
                    item: item,
                    artwork: artwork,
                    actionTitle: item.kind.isContainer ? firstPlayable.map { _ in "播放首项" } : "播放",
                    actionIcon: "play.fill"
                ) {
                    if item.kind.isContainer {
                        if let firstPlayable, let children { onPlay(firstPlayable, children) }
                    } else {
                        onPlay(item, route.siblings)
                    }
                }

                if item.kind.isContainer {
                    contents
                } else if let fileName = item.fileName, fileName != item.title {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("文件名")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(fileName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.horizontal, MediaLibraryTheme.sideInset)
            .padding(.top, 8)
            .padding(.bottom, MediaLibraryTheme.bottomInset)
        }
        .background(MediaLibraryTheme.backdrop)
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                MediaFavoriteButton(catalog: catalog, item: item)
                    .labelStyle(.iconOnly)
            }
        }
        .task(id: retry) { await loadContents() }
    }

    @ViewBuilder
    private var contents: some View {
        if let children {
            if children.isEmpty {
                ContentUnavailableView("没有媒体", systemImage: "rectangle.stack")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(contentsTitle)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    LazyVStack(spacing: 0) {
                        ForEach(children) { child in
                            Button {
                                if child.kind.isContainer {
                                    openDetail(child, children)
                                } else {
                                    onPlay(child, children)
                                }
                            } label: {
                                MediaRow(item: child, artwork: artwork, playsDirectly: !child.kind.isContainer)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if !child.kind.isContainer {
                                    Button("查看详情", systemImage: "info.circle") { openDetail(child, children) }
                                }
                                MediaFavoriteButton(catalog: catalog, item: child)
                            }
                        }
                    }
                }
            }
        } else if let loadError {
            ContentUnavailableView {
                Label("加载失败", systemImage: "exclamationmark.circle")
            } description: {
                Text(loadError)
            } actions: {
                Button("重试") {
                    self.loadError = nil
                    retry += 1
                }
                .buttonStyle(.bordered)
            }
        } else if loadChildren == nil {
            ContentUnavailableView("暂时无法打开目录", systemImage: "folder")
        } else {
            ProgressView("正在读取内容…")
                .frame(maxWidth: .infinity, minHeight: 126)
        }
    }

    private var contentsTitle: String {
        switch item.kind {
        case .series: "分季与剧集"
        case .season: "剧集"
        default: "目录内容"
        }
    }

    private func loadContents() async {
        guard item.kind.isContainer, children == nil, let loadChildren else { return }
        do {
            let result = try await loadChildren(item)
            try Task.checkCancellation()
            var seen = Set<String>()
            children = result.filter { $0.id != item.id && seen.insert($0.id).inserted }
            loadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }
}

@MainActor
struct MediaFavoritesView: View {
    @ObservedObject var catalog: CatalogStore
    let artwork: (CatalogItem) async -> Data?
    let openDetail: (CatalogItem, [CatalogItem]) -> Void

    var body: some View {
        Group {
            if catalog.favorites.isEmpty {
                ContentUnavailableView(
                    "还没有收藏",
                    systemImage: "heart",
                    description: Text("打开媒体详情，点心形按钮加入收藏。")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(catalog.favorites) { item in
                            Button {
                                openDetail(item, catalog.siblings(of: item))
                            } label: {
                                MediaRow(item: item, artwork: artwork)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                MediaFavoriteButton(catalog: catalog, item: item)
                            }
                        }
                    }
                    .padding(.horizontal, MediaLibraryTheme.sideInset)
                    .padding(.bottom, MediaLibraryTheme.bottomInset)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MediaLibraryTheme.backdrop)
        .navigationTitle("收藏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

extension CatalogStore {
    func siblings(of item: CatalogItem) -> [CatalogItem] {
        let selectedItems = selectedLibrary.items
        if selectedItems.contains(where: { $0.id == item.id }) { return selectedItems }

        return libraries.first { library in
            library.items.contains { $0.id == item.id }
        }?.items ?? [item]
    }
}
