import SwiftUI

@MainActor
struct MediaSearchView: View {
    @ObservedObject private var catalog: CatalogStore
    private let artwork: (CatalogItem) async -> Data?
    private let onPlay: (CatalogItem, [CatalogItem]) -> Void
    private let loadChildren: ((CatalogItem) async throws -> [CatalogItem])?

    @State private var query = ""
    @State private var presentsSearch = true
    @FocusState private var searchFocused: Bool
    @State private var path: [MediaDetailRoute] = []

    init(
        catalog: CatalogStore,
        artwork: @escaping (CatalogItem) async -> Data?,
        onPlay: @escaping (CatalogItem, [CatalogItem]) -> Void,
        loadChildren: ((CatalogItem) async throws -> [CatalogItem])? = nil
    ) {
        self.catalog = catalog
        self.artwork = artwork
        self.onPlay = onPlay
        self.loadChildren = loadChildren
    }

    var body: some View {
        NavigationStack(path: $path) {
            results
                .navigationTitle("搜索")
                .navigationBarTitleDisplayMode(.inline)
                .searchFocused($searchFocused)
                .searchable(
                    text: $query,
                    isPresented: $presentsSearch,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "片名或文件名"
                )
                .navigationDestination(for: MediaDetailRoute.self) { route in
                    MediaDetailView(
                        route: route,
                        catalog: catalog,
                        loadChildren: loadChildren,
                        artwork: artwork,
                        openDetail: openDetail,
                        onPlay: onPlay
                    )
                }
        }
        .tint(MediaLibraryTheme.tint)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchedItems: [CatalogItem] {
        let keyword = trimmedQuery
        if keyword.isEmpty { return catalog.favorites }

        var seen = Set<String>()
        return (catalog.libraries.flatMap(\.items) + catalog.favorites).filter { item in
            guard seen.insert(item.id).inserted else { return false }
            return item.title.localizedStandardContains(keyword)
                || item.fileName?.localizedStandardContains(keyword) == true
        }
    }

    private var results: some View {
        let matches = matchedItems
        return Group {
            if matches.isEmpty {
                if trimmedQuery.isEmpty {
                    ContentUnavailableView("搜索媒体库和收藏", systemImage: "magnifyingglass")
                } else {
                    ContentUnavailableView(
                        "没有匹配的媒体",
                        systemImage: "magnifyingglass",
                        description: Text("没有找到与「\(trimmedQuery)」匹配的媒体。")
                    )
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if trimmedQuery.isEmpty {
                            Text("收藏")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.bottom, 8)
                        }

                        ForEach(matches) { item in
                            Button {
                                let siblings = catalog.siblings(of: item)
                                searchFocused = false
                                if item.kind.isContainer {
                                    openDetail(item, siblings)
                                } else {
                                    onPlay(item, siblings)
                                }
                            } label: {
                                MediaRow(
                                    item: item, artwork: artwork, subtitle: subtitle(for: item),
                                    playsDirectly: !item.kind.isContainer
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if !item.kind.isContainer {
                                    Button("查看详情", systemImage: "info.circle") {
                                        searchFocused = false
                                        openDetail(item, catalog.siblings(of: item))
                                    }
                                }
                                MediaFavoriteButton(catalog: catalog, item: item)
                            }
                        }
                    }
                    .padding(.horizontal, MediaLibraryTheme.sideInset)
                    .padding(.top, 8)
                    .padding(.bottom, MediaLibraryTheme.bottomInset)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MediaLibraryTheme.backdrop)
        .accessibilityIdentifier("search.mediaResults")
    }

    private func openDetail(_ item: CatalogItem, _ siblings: [CatalogItem]) {
        path.append(MediaDetailRoute(item: item, siblings: siblings))
    }

    private func subtitle(for item: CatalogItem) -> String {
        let keyword = trimmedQuery
        if !keyword.isEmpty, !item.title.localizedStandardContains(keyword),
           let fileName = item.fileName, fileName.localizedStandardContains(keyword) {
            return fileName
        }

        let source: String
        switch item.source {
        case .guangya: source = "光鸭云盘"
        case .emby: source = "Emby"
        }
        return "\(item.mediaSummary) · \(source)"
    }
}
