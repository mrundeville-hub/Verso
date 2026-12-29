import SwiftUI

// A book's cover: its own picture when the file had one, else a blur whose hues are fixed by
// the book title.
struct ListrCover: View {
    let seed: String
    var imagePath: String? = nil
    var cornerRadius: CGFloat = 4

    @Environment(\.palette) private var palette
    @State private var loaded: NSImage?

    var body: some View {
        // Fills whatever frame the caller gives, cropping the overflow.
        palette.raised
            .overlay {
                if let image = loaded ?? CoverImages.cached(seed: seed, path: imagePath) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                // Holds the edge of a black cover on a dark page.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
            .task(id: imagePath ?? seed) { loaded = await CoverImages.load(seed: seed, path: imagePath) }
    }
}

/// Covers decoded once, at thumbnail size, and never on the main thread: a row of them takes long
/// enough to stop the shelf in the middle of a scroll.
@MainActor
enum CoverImages {
    private static let cache = NSCache<NSString, NSImage>()
    private static var ratios: [String: CGFloat] = [:]

    private static func key(_ seed: String, _ path: String?) -> String { path ?? "title:" + seed }

    static func cached(seed: String, path: String?) -> NSImage? {
        cache.object(forKey: key(seed, path) as NSString)
    }

    static func load(seed: String, path: String?) async -> NSImage? {
        if let cached = cached(seed: seed, path: path) { return cached }
        let picture = await Task.detached(priority: .userInitiated) {
            Decoded(image: CoverFile.image(at: path, maxPixels: 560) ?? CoverFile.generated(title: seed))
        }.value.image
        guard let picture else { return nil }
        let image = NSImage(cgImage: picture, size: .zero)
        cache.setObject(image, forKey: key(seed, path) as NSString)
        return image
    }

    private struct Decoded: @unchecked Sendable { let image: CGImage? } // CGImage never changes once made

    /// Width over height, so that a cover standing on its own is shown whole. Reads the file's
    /// header, not the picture.
    static func aspectRatio(seed: String, path: String?) -> CGFloat {
        let key = key(seed, path)
        if let known = ratios[key] { return known }
        let size = CoverFile.size(at: path) ?? CGSize(width: 2, height: 3)
        let ratio = min(max(size.width / size.height, 0.5), 1.1)
        ratios[key] = ratio
        return ratio
    }
}

extension View {
    /// Makes the word links of `highlightedPage` seek instead of opening a browser.
    func listrSeeksOnWordClick(_ playbackStore: PlaybackStore) -> some View {
        environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "listr-seek", let time = Double(url.absoluteString.dropFirst("listr-seek:".count)) else {
                return .systemAction
            }
            playbackStore.seek(toTime: time)
            return .handled
        })
    }
}
