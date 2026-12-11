import Foundation
import NoctiaCore

@main
struct CloudMediaTests {
    static func main() throws {
        let samples = try files([
            ("dolby", "同一部电影 [2160p] [DV P5].mkv"),
            ("hdr", "同一部电影.4k.HDR10.mkv"),
            ("hd", "同一部电影 (1080p).mkv"),
            ("different", "同一部电影导演版.1080p.mkv"),
        ])
        let group = CloudMediaFilename.versionGroups(in: samples)["dolby"]
        guard group?.title == "同一部电影",
              group?.versions.map(\.id) == ["dolby", "hdr", "hd"],
              group?.versions.map(\.resolution) == ["4K · 杜比 P5", "4K · HDR10", "1080P"] else {
            fatalError("精确同名且分辨率或范围不同的版本应合并")
        }
        guard CloudMediaFilename.versionGroups(in: try files([
            ("one", "影片-4K.HDR10.mp4"), ("two", "影片 [2160p] [HDR10].mkv"),
        ])).isEmpty else {
            fatalError("两个相同的规格不能用命名规则猜测为同片")
        }
        guard !CloudMediaFilename.hasVersionSuffix("片名HDR10.mkv") else {
            fatalError("不应剥掉普通片名中没有分隔的字样")
        }
        print("光鸭同片版本用例通过")
    }

    private static func files(_ items: [(String, String)]) throws -> [DriveFile] {
        let rows = items.map { id, name in ["fileId": id, "fileName": name, "resType": "1"] }
        let data = try JSONSerialization.data(withJSONObject: ["data": ["list": rows, "hasMore": false]])
        return try DrivePage.parse(data, page: 0, pageSize: 50).files
    }
}
