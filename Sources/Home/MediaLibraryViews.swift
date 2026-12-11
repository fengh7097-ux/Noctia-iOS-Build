import ImageIO
import SwiftUI
import UIKit

enum MediaLibraryTheme {
    static let sideInset: CGFloat = 20
    static let bottomInset: CGFloat = 18
    static let accent = Color(red: 0.82, green: 0.91, blue: 0.56)
    static let featureBackground = Color(red: 0.06, green: 0.09, blue: 0.10)

    static let tint = adaptive(
        light: UIColor(red: 0.19, green: 0.37, blue: 0.19, alpha: 1),
        dark: UIColor(red: 0.80, green: 0.90, blue: 0.56, alpha: 1)
    )
    static let surface = adaptive(
        light: UIColor(red: 0.92, green: 0.94, blue: 0.90, alpha: 1),
        dark: UIColor(red: 0.13, green: 0.16, blue: 0.16, alpha: 1)
    )
    private static let wash = adaptive(
        light: UIColor(red: 0.97, green: 0.97, blue: 0.94, alpha: 1),
        dark: UIColor(red: 0.09, green: 0.13, blue: 0.13, alpha: 1)
    )

    static var backdrop: some View {
        LinearGradient(
            colors: [wash, Color(uiColor: .systemBackground)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

extension View {
    @ViewBuilder
    func mediaGlass<S: InsettableShape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension CatalogKind {
    var mediaLabel: String {
        switch self {
        case .video: "视频"
        case .movie: "电影"
        case .series: "电视剧"
        case .season: "季"
        case .episode: "单集"
        case .animation: "动漫"
        case .folder: "文件夹"
        }
    }

    var mediaSymbol: String {
        switch self {
        case .video: "play.rectangle"
        case .movie: "film"
        case .series: "tv"
        case .season: "rectangle.stack"
        case .episode: "play.rectangle"
        case .animation: "sparkles"
        case .folder: "folder"
        }
    }
}

extension CatalogItem {
    var mediaSummary: String {
        guard let year else { return kind.mediaLabel }
        return "\(kind.mediaLabel) · \(year)"
    }
}

@MainActor
struct MediaArtwork: View {
    let item: CatalogItem
    let artwork: (CatalogItem) async -> Data?
    let symbolSize: CGFloat
    @State private var loadedImage: (id: String, image: UIImage)?

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 * 1_024 * 1_024
        return cache
    }()

    var body: some View {
        GeometryReader { geometry in
            if let loadedImage, item.hasArtwork, loadedImage.id == item.id {
                Image(uiImage: loadedImage.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.19, green: 0.28, blue: 0.26),
                        Color(red: 0.09, green: 0.14, blue: 0.16)
                    ],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
                .overlay {
                    Image(systemName: item.kind.mediaSymbol)
                        .font(.system(size: symbolSize, weight: .medium))
                        .foregroundStyle(MediaLibraryTheme.accent.opacity(0.75))
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: item.hasArtwork ? item.id : nil) {
            loadedImage = nil
            guard item.hasArtwork else { return }
            let key = item.id as NSString
            if let cached = Self.cache.object(forKey: key) {
                loadedImage = (item.id, cached)
                return
            }

            guard let data = await artwork(item), !Task.isCancelled,
                  let image = Self.thumbnail(data) else { return }
            let cost = Int(image.size.width * image.size.height * 4)
            Self.cache.setObject(image, forKey: key, cost: cost)
            loadedImage = (item.id, image)
        }
    }

    private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 700,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct MediaFeatureCard: View {
    let item: CatalogItem
    let artwork: (CatalogItem) async -> Data?
    let actionTitle: String?
    let actionIcon: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.mediaSummary)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MediaLibraryTheme.accent)
            Text(item.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let actionTitle {
                Button(action: action) {
                    Label(actionTitle, systemImage: actionIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MediaLibraryTheme.featureBackground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .background(MediaLibraryTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: 240, alignment: .leading)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 222, alignment: .leading)
        .background {
            GeometryReader { geometry in
                MediaLibraryTheme.featureBackground
                MediaArtwork(item: item, artwork: artwork, symbolSize: 42)
                    .frame(width: geometry.size.width * 0.55, height: geometry.size.height)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                LinearGradient(
                    stops: [
                        .init(color: MediaLibraryTheme.featureBackground, location: 0.40),
                        .init(color: MediaLibraryTheme.featureBackground.opacity(0.96), location: 0.51),
                        .init(color: MediaLibraryTheme.featureBackground.opacity(0.56), location: 0.68),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

struct MediaPosterCard: View {
    let item: CatalogItem
    let artwork: (CatalogItem) async -> Data?

    private let width: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            MediaArtwork(item: item, artwork: artwork, symbolSize: 26)
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let year = item.year {
                Text(String(year))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MediaRow: View {
    let item: CatalogItem
    let artwork: (CatalogItem) async -> Data?
    var subtitle: String? = nil
    var playsDirectly = false

    var body: some View {
        HStack(spacing: 12) {
            MediaArtwork(item: item, artwork: artwork, symbolSize: 16)
                .frame(width: 42, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                Text(subtitle ?? item.mediaSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)

            Image(systemName: playsDirectly ? "play.circle" : "chevron.right")
                .font(playsDirectly ? .title2 : .footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
struct MediaFavoriteButton: View {
    @ObservedObject var catalog: CatalogStore
    let item: CatalogItem

    var body: some View {
        let isFavorite = catalog.isFavorite(item)
        Button(isFavorite ? "取消收藏" : "加入收藏", systemImage: isFavorite ? "heart.fill" : "heart") {
            catalog.toggleFavorite(item)
        }
    }
}
