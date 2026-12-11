import Foundation

@main
struct EmbyEndpointTests {
    static func main() throws {
        let address = try EmbyEndpoint.normalize(" 192.168.1.20:8096 ")
        expect(address.absoluteString == "https://192.168.1.20:8096/emby", "默认连接使用 HTTPS")
        let local = try EmbyEndpoint.normalize("http://192.168.1.20:8096")
        expect(local.absoluteString == "http://192.168.1.20:8096/emby", "接受显式的局域网 HTTP")
        let reverseProxy = try EmbyEndpoint.normalize("https://media.example.net/library/")
        expect(reverseProxy.absoluteString == "https://media.example.net/library", "保留反向代理路径")
        expect((try? EmbyEndpoint.normalize("http://media.example.net")) == nil,
               "远程服务器不用明文提交凭据")
        expect((try? EmbyEndpoint.normalize("https://name:password@media.example.net")) == nil,
               "不把凭据作为持久化服务器地址的一部分")

        let item = try EmbyEndpoint.url(reverseProxy, path: ["Videos", "片/段", "stream"],
                                        query: [URLQueryItem(name: "MediaSourceId", value: "a&b")])
        expect(item.absoluteString.hasSuffix("/Videos/%E7%89%87%2F%E6%AE%B5/stream?MediaSourceId=a%26b"),
               "条目标识与版本标识分别转义")
        expect((try? EmbyEndpoint.url(reverseProxy, path: [".."])) == nil, "拒绝路径跳转")
        expect(EmbyEndpoint.sameOrigin(reverseProxy, item), "同一个服务器可携带凭据")
        expect(!EmbyEndpoint.sameOrigin(reverseProxy, URL(string: "https://other.example.net")!),
               "跨地址不能携带凭据")
        print("Emby 地址用例通过")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
}
