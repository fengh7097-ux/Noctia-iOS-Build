import Foundation
import NoctiaCore

enum CloudFileKind: String, CaseIterable, Identifiable {
    case video, music, image, subtitle, other

    var id: Self { self }

    var title: String {
        switch self {
        case .video: "视频"
        case .music: "音乐"
        case .image: "图片"
        case .subtitle: "字幕"
        case .other: "其他"
        }
    }

    var symbol: String {
        switch self {
        case .video: "play.rectangle.fill"
        case .music: "music.note"
        case .image: "photo"
        case .subtitle: "captions.bubble"
        case .other: "doc"
        }
    }

    static func classify(_ name: String) -> Self {
        switch (name as NSString).pathExtension.lowercased() {
        case "mkv", "mp4", "mov", "m4v", "m2ts", "ts", "mts", "webm", "avi", "mpeg", "mpg",
             "wmv", "flv", "vob", "3gp", "asf", "rmvb":
            .video
        case "mp3", "m4a", "aac", "flac", "wav", "wave", "aiff", "aif", "ogg", "opus", "alac",
             "ac3", "eac3", "wma", "ape", "dsf", "dff":
            .music
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "avif", "webp", "bmp", "tiff", "tif", "svg", "dng":
            .image
        case "srt", "ass", "ssa", "vtt", "sub", "idx", "sup", "ttml", "smi":
            .subtitle
        default:
            .other
        }
    }
}

extension DriveFile {
    var cloudFileKind: CloudFileKind { CloudFileKind.classify(name) }
    var isCloudVideo: Bool { !isDirectory && cloudFileKind == .video }
}

struct CloudMediaVersion: Codable, Sendable {
    let id: String
    let fileName: String
    let resolution: String?
}

struct CloudMediaGroup: Codable, Sendable {
    let title: String
    let versions: [CloudMediaVersion]
}

enum CloudMediaFilename {
    private static let resolutionSuffix = try? NSRegularExpression(
        pattern: #"(?i)(?:[ ._-]+(4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p)|[ ._-]*(?:\[(4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p)\]|\((4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p)\)|（(4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p)）|【(4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p)】))(?![\s\S])"#
    )

    static func title(for fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? fileName : stem
    }

    static func hasVersionSuffix(_ fileName: String) -> Bool {
        splitVersion(fileName) != nil
    }

    static func versionGroups(in files: [DriveFile]) -> [String: CloudMediaGroup] {
        var byTitle: [String: [(title: String, pixels: Int, version: CloudMediaVersion)]] = [:]
        for file in files where file.isCloudVideo {
            guard let suffix = splitVersion(file.name) else { continue }
            let key = suffix.title.precomposedStringWithCanonicalMapping
                .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            let label: String
            switch suffix.pixels {
            case 4320: label = "8K"
            case 2160: label = "4K"
            default: label = "\(suffix.pixels)P"
            }
            let version = CloudMediaVersion(id: file.id, fileName: file.name, resolution: label)
            byTitle[key, default: []].append((suffix.title, suffix.pixels, version))
        }

        var result: [String: CloudMediaGroup] = [:]
        for candidates in byTitle.values {
            guard candidates.count > 1, Set(candidates.map(\.pixels)).count == candidates.count else { continue }
            let sorted = candidates.sorted { $0.pixels > $1.pixels }
            guard let preferred = sorted.first else { continue }
            let group = CloudMediaGroup(title: preferred.title, versions: sorted.map(\.version))
            for version in group.versions {
                result[version.id] = group
            }
        }
        return result
    }

    private static func splitVersion(_ fileName: String) -> (title: String, pixels: Int)? {
        let stem = title(for: fileName)
        guard let match = resolutionSuffix?.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
              let suffixRange = Range(match.range, in: stem) else { return nil }
        let title = stem[..<suffixRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        for group in 1..<match.numberOfRanges {
            guard let range = Range(match.range(at: group), in: stem) else { continue }
            switch stem[range].lowercased() {
            case "8k": return (title, 4320)
            case "4k": return (title, 2160)
            case let resolution:
                guard let pixels = Int(resolution.dropLast()) else { return nil }
                return (title, pixels)
            }
        }
        return nil
    }
}

enum CloudIndexScope {
    case directory(String)
    case selected(parentID: String, files: [DriveFile])
}

struct CloudIndexResult {
    let entries: [CatalogItem]
    let videoCount: Int
}
