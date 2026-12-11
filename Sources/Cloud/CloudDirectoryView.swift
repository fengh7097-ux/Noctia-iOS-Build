import Foundation
import NoctiaCore
import SwiftUI

struct CloudFolder: Hashable {
    static let root = CloudFolder(id: "", title: "光鸭云盘")
    let id: String
    let title: String
}

@MainActor
struct CloudDirectoryView: View {
    private enum Layout: String {
        case list, grid
    }

    private struct PageFailure {
        let page: Int
        let message: String
    }

    private struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private struct IndexRequest: Identifiable {
        let id = UUID()
        let scope: CloudIndexScope
        let libraryID: UUID
        let libraryName: String
        let usesPreparedSelection: Bool
    }

    let folder: CloudFolder
    @ObservedObject var model: FileSourcesModel
    @ObservedObject var catalog: CatalogStore
    let onPlay: (CloudVideo) -> Void
    let openDirectory: (CloudFolder) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @AppStorage("Noctia.guangya.directory-layout") private var layout: Layout = .list
    @State private var files: [DriveFile] = []
    @State private var nextPage: Int? = 0
    @State private var isLoadingPage = false
    @State private var pageFailure: PageFailure?
    @State private var filter: CloudFileKind?
    @State private var isSelecting = false
    @State private var selection = Set<String>()
    @State private var preparedSelection: [DriveFile] = []
    @State private var selectAllRequest: UUID?
    @State private var playbackRequest: DriveFile?
    @State private var indexRequest: IndexRequest?
    @State private var notice: Notice?

    init(folder: CloudFolder, model: FileSourcesModel, catalog: CatalogStore,
         onPlay: @escaping (CloudVideo) -> Void, openDirectory: @escaping (CloudFolder) -> Void) {
        self.folder = folder
        self.model = model
        self.catalog = catalog
        self.onPlay = onPlay
        self.openDirectory = openDirectory
    }

    private var visibleFiles: [DriveFile] { files.filter(accepts) }

    private var allVisibleSelected: Bool {
        nextPage == nil && !visibleFiles.isEmpty && visibleFiles.allSatisfy { selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 14) {
                    if let filter {
                        activeFilter(filter)
                    }
                    if !visibleFiles.isEmpty {
                        directoryItems
                    } else if !isLoadingPage && pageFailure == nil {
                        emptyDirectory
                    }
                    pageControls
                }
                .padding(.horizontal, 15)
                .padding(.top, 7)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                if !isSelecting && preparedSelection.isEmpty && indexRequest == nil { await load(page: 0) }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !preparedSelection.isEmpty && !isSelecting {
                batchBar
            }
        }
        .task {
            if nextPage == 0 && pageFailure == nil { await load(page: 0) }
        }
        .task(id: selectAllRequest) {
            if let request = selectAllRequest { await selectAll(request: request) }
        }
        .task(id: playbackRequest?.id) {
            if let file = playbackRequest { await preparePlayback(file) }
        }
        .task(id: indexRequest?.id) {
            if let request = indexRequest { await index(request) }
        }
        .onDisappear {
            isSelecting = false
            selection.removeAll()
            preparedSelection.removeAll()
            selectAllRequest = nil
            playbackRequest = nil
            indexRequest = nil
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text("好")))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                CloudRoundGlyph(symbol: "chevron.left")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            if isSelecting {
                Text("已选 \(selection.count) 项")
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(allVisibleSelected ? "取消全选" : "全选", action: toggleSelectAll)
                    .font(.subheadline)
                    .disabled(isLoadingPage || selectAllRequest != nil || (visibleFiles.isEmpty && nextPage == nil))
                Button("完成", action: finishSelection)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .cloudGlass(in: Capsule())
                    .disabled(selectAllRequest != nil)
            } else {
                Text(folder.title)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                directoryMenu
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }

    private var directoryMenu: some View {
        Menu {
            Button("选择", systemImage: "checkmark.circle", action: beginSelection)
            Button("刮削", systemImage: "sparkles") {
                if preparedSelection.isEmpty {
                    startIndex(.directory(folder.id))
                } else {
                    indexPreparedSelection()
                }
            }
            Divider()
            Picker("显示方式", selection: $layout) {
                Label("列表", systemImage: "list.bullet").tag(Layout.list)
                Label("网格", systemImage: "square.grid.2x2").tag(Layout.grid)
            }
            Menu {
                Picker("文件类型", selection: $filter) {
                    Text("全部").tag(Optional<CloudFileKind>.none)
                    ForEach(CloudFileKind.allCases) { kind in
                        Label(kind.title, systemImage: kind.symbol).tag(Optional(kind))
                    }
                }
            } label: {
                Label("类型筛选", systemImage: "line.3.horizontal.decrease")
            }
        } label: {
            CloudRoundGlyph(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .disabled(indexRequest != nil || playbackRequest != nil)
        .accessibilityLabel("目录操作")
    }

    private func activeFilter(_ filter: CloudFileKind) -> some View {
        HStack {
            Label(filter.title, systemImage: filter.symbol)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            if !isSelecting {
                Button {
                    self.filter = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除目录筛选")
            }
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var directoryItems: some View {
        if layout == .grid {
            let width: CGFloat = dynamicType.isAccessibilitySize ? 240 : 142
            LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 12)], spacing: 12) {
                ForEach(visibleFiles) { file in
                    item(file)
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(visibleFiles) { file in
                    item(file)
                    Divider().padding(.leading, 55)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyDirectory: some View {
        if files.isEmpty && nextPage == nil {
            ContentUnavailableView("此文件夹为空", systemImage: "folder")
        } else if filter != nil && nextPage != 0 {
            ContentUnavailableView("暂无此类型文件", systemImage: "line.3.horizontal.decrease")
        }
    }

    @ViewBuilder
    private var pageControls: some View {
        if selectAllRequest != nil {
            ProgressView("正在读取全部条目…")
        } else if playbackRequest != nil {
            ProgressView("正在检查同片版本…")
        } else if isLoadingPage {
            ProgressView("正在读取目录…")
        } else if let pageFailure {
            VStack(spacing: 8) {
                Text(pageFailure.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await load(page: pageFailure.page) } }
                    .buttonStyle(.bordered)
            }
        } else if let nextPage, nextPage > 0 {
            Button("加载更多") { Task { await load(page: nextPage) } }
                .buttonStyle(.bordered)
        } else if indexRequest != nil && preparedSelection.isEmpty {
            ProgressView("正在整理本地索引…")
        }
    }

    private var batchBar: some View {
        HStack(spacing: 6) {
            Text("\(preparedSelection.count) 项")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)

            if indexRequest != nil {
                ProgressView()
                    .accessibilityLabel("正在整理本地索引")
                    .frame(minHeight: 50)
            } else {
                Button(action: indexPreparedSelection) {
                    Label("刮削", systemImage: "sparkles")
                        .font(.headline)
                        .frame(minHeight: 50)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.plain)
            }

            Button {
                preparedSelection.removeAll()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除本次选择")
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(indexRequest == nil ? 1 : 0)
            .disabled(indexRequest != nil)
        }
        .padding(.horizontal, 14)
        .cloudGlass(in: Capsule())
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func item(_ file: DriveFile) -> some View {
        let download = file.isDirectory ? nil : model.downloadState(for: file)
        if isSelecting || file.isDirectory || file.isCloudVideo {
            Button {
                activate(file)
            } label: {
                itemLabel(file, download: download)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection.contains(file.id) ? .isSelected : [])
            .contextMenu { itemActions(file, download: download) }
        } else {
            itemLabel(file, download: download)
                .contextMenu { itemActions(file, download: download) }
        }
    }

    @ViewBuilder
    private func itemLabel(_ file: DriveFile, download: CloudDownloadState?) -> some View {
        let tint: Color = file.isDirectory ? .orange : .accentColor
        let symbol = file.isDirectory ? "folder.fill" : file.cloudFileKind.symbol

        if layout == .grid {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    fileIcon(symbol, tint: tint, size: 39)
                    Spacer(minLength: 2)
                    selectionIndicator(file)
                }
                fileDetails(file, download: download)
                Spacer(minLength: 0)
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 17))
            .contentShape(RoundedRectangle(cornerRadius: 17))
        } else {
            HStack(spacing: 11) {
                fileIcon(symbol, tint: tint, size: 42)
                fileDetails(file, download: download)
                Spacer(minLength: 3)
                if isSelecting {
                    selectionIndicator(file)
                } else if file.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(minHeight: 57)
            .contentShape(Rectangle())
        }
    }

    private func fileIcon(_ symbol: String, tint: Color, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }

    private func fileDetails(_ file: DriveFile, download: CloudDownloadState?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(file.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(layout == .grid ? 2 : 3)
            if let download {
                Text(download.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !file.isDirectory && file.size > 0 {
                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func selectionIndicator(_ file: DriveFile) -> some View {
        if isSelecting {
            let isSelected = selection.contains(file.id)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func itemActions(_ file: DriveFile, download: CloudDownloadState?) -> some View {
        if !isSelecting {
            if file.isDirectory || file.isCloudVideo {
                Button("海报刮削", systemImage: "sparkles") {
                    startIndex(.selected(parentID: folder.id, files: [file]))
                }
                .disabled(indexRequest != nil)

                let favorite = model.catalogItem(for: file)
                let isFavorite = catalog.isFavorite(favorite)
                Button(isFavorite ? "从收藏文件夹移除" : "添加到收藏文件夹",
                       systemImage: isFavorite ? "heart.slash" : "heart") {
                    catalog.toggleFavorite(favorite)
                }
            }

            if !file.isDirectory {
                switch download {
                case .finished(let location):
                    ShareLink(item: location) {
                        Label("分享已下载文件", systemImage: "square.and.arrow.up")
                    }
                case .failed(let message):
                    Button("重试下载", systemImage: "arrow.clockwise") { model.download(file) }
                    Button("查看下载错误", systemImage: "info.circle") {
                        notice = Notice(title: "下载失败", message: message)
                    }
                case .requestingAddress, .transferring:
                    Button("正在下载", systemImage: "arrow.down.circle") {}.disabled(true)
                case nil:
                    Button("下载", systemImage: "arrow.down.circle") { model.download(file) }
                }
            }
        }
    }

    private func accepts(_ file: DriveFile) -> Bool {
        file.isDirectory || filter == nil || file.cloudFileKind == filter
    }

    private func activate(_ file: DriveFile) {
        if isSelecting {
            if !selection.insert(file.id).inserted { selection.remove(file.id) }
        } else if file.isDirectory {
            openFolder(file)
        } else if file.isCloudVideo && playbackRequest == nil {
            if nextPage != nil && CloudMediaFilename.hasVersionSuffix(file.name) {
                playbackRequest = file
            } else {
                onPlay(model.playback(for: file, among: files))
            }
        }
    }

    private func openFolder(_ file: DriveFile) {
        // The folder route lives in the file-sources navigation stack.
        openDirectory(CloudFolder(id: file.id, title: file.name))
    }

    private func beginSelection() {
        preparedSelection.removeAll()
        selection.removeAll()
        isSelecting = true
    }

    private func toggleSelectAll() {
        if allVisibleSelected {
            selection.removeAll()
        } else if nextPage == nil {
            selection.formUnion(visibleFiles.map(\.id))
        } else {
            selectAllRequest = UUID()
        }
    }

    private func selectAll(request: UUID) async {
        defer { if selectAllRequest == request { selectAllRequest = nil } }
        do {
            let complete = try await model.items(inFolder: folder.id)
            try Task.checkCancellation()
            guard selectAllRequest == request && isSelecting else { return }
            files = complete
            nextPage = nil
            pageFailure = nil
            selection = Set(visibleFiles.map(\.id))
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            notice = Notice(title: "无法全选", message: error.localizedDescription)
        }
    }

    private func finishSelection() {
        preparedSelection = files.filter { selection.contains($0.id) }
        selection.removeAll()
        isSelecting = false
    }

    private func preparePlayback(_ file: DriveFile) async {
        defer { if playbackRequest?.id == file.id { playbackRequest = nil } }
        let siblings: [DriveFile]
        do {
            siblings = try await model.items(inFolder: folder.id)
        } catch is CancellationError {
            return
        } catch {
            siblings = files
        }
        guard !Task.isCancelled, playbackRequest?.id == file.id else { return }
        onPlay(model.playback(for: file, among: siblings))
    }

    private func indexPreparedSelection() {
        startIndex(.selected(parentID: folder.id, files: preparedSelection), prepared: true)
    }

    private func startIndex(_ scope: CloudIndexScope, prepared: Bool = false) {
        guard indexRequest == nil else { return }
        let selected = catalog.selectedLibrary
        guard let library = selected.serverID == nil ? selected : catalog.libraries.first(where: { $0.serverID == nil }) else {
            return
        }
        indexRequest = IndexRequest(scope: scope, libraryID: library.id, libraryName: library.name,
                                    usesPreparedSelection: prepared)
    }

    private func index(_ request: IndexRequest) async {
        defer { if indexRequest?.id == request.id { indexRequest = nil } }
        do {
            let result = try await model.index(request.scope)
            try Task.checkCancellation()
            guard indexRequest?.id == request.id else { return }
            if result.entries.isEmpty {
                notice = Notice(title: "没有可整理的视频", message: "本次范围内未找到可加入本地媒体库的视频文件。")
            } else {
                catalog.add(result.entries, to: request.libraryID)
                notice = Notice(title: "本地整理完成",
                                message: "找到 \(result.videoCount) 个视频文件，已用文件名更新「\(request.libraryName)」的本地索引。")
            }
            if request.usesPreparedSelection { preparedSelection.removeAll() }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            notice = Notice(title: "本地整理失败", message: error.localizedDescription)
        }
    }

    private func load(page: Int) async {
        guard !isLoadingPage, selectAllRequest == nil else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        do {
            let result = try await model.client.list(parent: folder.id, page: page)
            try Task.checkCancellation()
            var previous = page == 0 ? [] : files
            var seen = Set(previous.map(\.id))
            let unique = result.files.filter { seen.insert($0.id).inserted }
            if result.hasMore && unique.isEmpty {
                pageFailure = PageFailure(page: page, message: "光鸭返回了重复目录页，请刷新后重试。")
                return
            }
            previous.append(contentsOf: unique)
            files = previous
            nextPage = result.hasMore ? page + 1 : nil
            pageFailure = nil
        } catch is CancellationError {
            // A hidden directory no longer needs its initial request.
        } catch {
            pageFailure = PageFailure(page: page, message: error.localizedDescription)
        }
    }
}
