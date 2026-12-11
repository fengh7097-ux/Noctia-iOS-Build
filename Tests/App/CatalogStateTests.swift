import Foundation

@main
struct CatalogStateTests {
    static func main() {
        serverSelectionSurvivesRefreshAndReturn()
        localMediaCannotReplaceServerContent()
        favoritesDistinguishAccountsAndAreClearedWhenTheirServerIsRemoved()
        print("媒体库状态用例通过")
    }

    static func serverSelectionSurvivesRefreshAndReturn() {
        let server = UUID()
        var state = CatalogState()
        let local = state.selectedLibrary.id
        state.registerServer(server, libraries: [
            RemoteMediaLibrary(id: "film", name: "电影"),
            RemoteMediaLibrary(id: "series", name: "电视剧"),
        ])
        expect(state.selectedLibrary.id == local, "添加服务器后保留当前库")
        expect(state.selectServer(server), "已有服务器库可以从卡片选中")
        expect(state.selectedLibrary.remoteID == "film", "首次按服务器给出的顺序选库")
        let series = state.libraries.first { $0.remoteID == "series" }!
        state.select(series.id)
        state.select(local)
        state.registerServer(server, libraries: [
            RemoteMediaLibrary(id: "series", name: "剧集"),
            RemoteMediaLibrary(id: "film", name: "电影"),
        ])
        expect(state.selectServer(server), "刷新服务器库后仍可切换")
        expect(state.selectedLibrary.id == series.id && state.selectedLibrary.name == "剧集",
               "远端标题变化后，仍保留已关联的库标识和上一次选库")
        state.removeServer(server)
        expect(state.selectedLibrary.id == local, "移除当前服务器后回到本地库")
    }

    static func localMediaCannotReplaceServerContent() {
        let server = UUID()
        var state = CatalogState()
        let video = CatalogItem(source: .guangya, remoteID: "1", title: "本地整理的影片", kind: .movie)
        state.registerServer(server, libraries: [RemoteMediaLibrary(id: "1", name: "远端电影")])
        expect(state.selectServer(server), "服务器库已可选")
        state.add([video, video])
        expect(state.selectedLibrary.items.isEmpty, "整理的光鸭文件不写入服务器库")
        expect(state.libraries.first?.items == [video], "本地库接收选中媒体并按来源与编号去重")
    }

    static func favoritesDistinguishAccountsAndAreClearedWhenTheirServerIsRemoved() {
        let server = UUID()
        var state = CatalogState()
        let cloud = CatalogItem(source: .guangya, remoteID: "1", title: "光鸭影片", kind: .video)
        let remote = CatalogItem(source: .emby(server), remoteID: "1", title: "服务器影片", kind: .video)
        state.toggleFavorite(cloud)
        state.toggleFavorite(remote)
        expect(state.favorites.count == 2, "同号文件按来源独立收藏")
        state.removeServer(server)
        expect(state.favorites == [cloud], "移除服务器时清理它的收藏")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
}
