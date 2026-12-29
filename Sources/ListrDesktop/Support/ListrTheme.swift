import SwiftUI

// A book's cover: its own picture when the file had one, else a blur whose hues are fixed by
// the book title.
struct ListrCover: View {
    let seed: String
    var imagePath: String? = nil
    var cornerRadius: CGFloat = 4

    var body: some View {
        // Fills whatever frame the caller gives, cropping the overflow.
        Color.clear
            .overlay {
                if let image = CoverImages.image(seed: seed, path: imagePath) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                // Holds the edge of a white cover on a light page.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.black.opacity(0.18), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// Covers decoded once, at thumbnail size: a library can hold hundreds of them.
@MainActor
enum CoverImages {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(seed: String, path: String?) -> NSImage? {
        let key = (path ?? "title:" + seed) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let picture = CoverFile.image(at: path, maxPixels: 640) ?? CoverFile.generated(title: seed) else { return nil }
        let image = NSImage(cgImage: picture, size: .zero)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Width over height, so that a cover standing on its own is shown whole.
    static func aspectRatio(seed: String, path: String?) -> CGFloat {
        guard let size = image(seed: seed, path: path)?.size, size.height > 0 else { return 2 / 3 }
        return min(max(size.width / size.height, 0.5), 1.1)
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
