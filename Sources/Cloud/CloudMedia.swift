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
    private enum Range: Int, Hashable {
        case hdr10, hdr10Plus, dolby, dolbyP5

        var label: String {
            switch self {
            case .hdr10: "HDR10"
            case .hdr10Plus: "HDR10+"
            case .dolby: "杜比视界"
            case .dolbyP5: "杜比 P5"
            }
        }
    }

    private struct Quality: Hashable {
        var pixels: Int?
        var range: Range?

        var label: String {
            let resolution: String? = switch pixels {
            case 4320?: "8K"
            case 2160?: "4K"
            case let value?: "\(value)P"
            case nil: nil
            }
            return [resolution, range?.label].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private static let suffix = {
        let word = #"4320p|8k|2160p|4k|1440p|1080p|720p|576p|480p|hdr10\+?|(?:dolby[ ._-]+vision|dv)(?:[ ._-]*p5)?"#
        return try? NSRegularExpression(
            pattern: #"(?i)(?:[ ._-]+(\#(word))|[ ._-]*\[(\#(word))\]|[ ._-]*\((\#(word))\)|[ ._-]*（(\#(word))）|[ ._-]*【(\#(word))】)\z"#
        )
    }()

    static func title(for fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? fileName : stem
    }

    static func hasVersionSuffix(_ fileName: String) -> Bool {
        splitVersion(fileName) != nil
    }

    static func versionGroups(in files: [DriveFile]) -> [String: CloudMediaGroup] {
        var byTitle: [String: [(title: String, quality: Quality, version: CloudMediaVersion)]] = [:]
        for file in files where file.isCloudVideo {
            guard let parsed = splitVersion(file.name) else { continue }
            let key = parsed.title.precomposedStringWithCanonicalMapping
                .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            let version = CloudMediaVersion(id: file.id, fileName: file.name, resolution: parsed.quality.label)
            byTitle[key, default: []].append((parsed.title, parsed.quality, version))
        }

        var result: [String: CloudMediaGroup] = [:]
        for candidates in byTitle.values {
            guard candidates.count > 1, Set(candidates.map(\.quality)).count == candidates.count else { continue }
            let sorted = candidates.sorted {
                let left = $0.quality
                let right = $1.quality
                if left.pixels != right.pixels { return (left.pixels ?? 0) > (right.pixels ?? 0) }
                return (left.range?.rawValue ?? -1) > (right.range?.rawValue ?? -1)
            }
            guard let preferred = sorted.first else { continue }
            let group = CloudMediaGroup(title: preferred.title, versions: sorted.map(\.version))
            for version in group.versions {
                result[version.id] = group
            }
        }
        return result
    }

    private static func splitVersion(_ fileName: String) -> (title: String, quality: Quality)? {
        var stem = title(for: fileName)
        var quality = Quality()
        for _ in 0..<2 {
            guard let match = suffix?.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
                  let tail = Swift.Range(match.range, in: stem) else { break }
            let capture = (1..<match.numberOfRanges).compactMap { Swift.Range(match.range(at: $0), in: stem) }.first
            guard let capture else { break }
            let token = stem[capture].lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }
            if let pixels = resolution(token) {
                guard quality.pixels == nil else { return nil }
                quality.pixels = pixels
            } else if let range = colorRange(token) {
                guard quality.range == nil else { return nil }
                quality.range = range
            }
            stem = stem[..<tail.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !stem.isEmpty, quality.pixels != nil || quality.range != nil else { return nil }
        return (stem, quality)
    }

    private static func resolution(_ token: String) -> Int? {
        switch token {
        case "8k": 4320
        case "4k": 2160
        default: token.hasSuffix("p") ? Int(token.dropLast()) : nil
        }
    }

    private static func colorRange(_ token: String) -> Range? {
        switch token {
        case "hdr10": .hdr10
        case "hdr10+": .hdr10Plus
        case "dv", "dolbyvision": .dolby
        case "dvp5", "dolbyvisionp5": .dolbyP5
        default: nil
        }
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
