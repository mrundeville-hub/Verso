import SwiftUI

// Colors and type live in Brackets.swift; this namespace holds them.
enum ListrTheme {}

// A book's cover: its own picture when the file had one, else an iridescent blur whose hues
// are fixed by the book title.
struct ListrCover: View {
    let seed: String
    var imagePath: String? = nil
    var cornerRadius: CGFloat = 6

    var body: some View {
        Group {
            if let image = CoverImages.image(at: imagePath) {
                // Fills whatever frame the caller gives, cropping the overflow.
                Color.clear.overlay {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            } else {
                generated
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private var generated: some View {
        // Stable across launches (String.hashValue is reseeded per process).
        let hash = seed.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 3600 }
        let hue = Double(hash % 360) / 360

        return GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .fill(Color(hue: (hue + 0.10).truncatingRemainder(dividingBy: 1), saturation: 0.40, brightness: 1))
                    .frame(width: side * 0.9)
                    .offset(x: -side * 0.22, y: side * 0.28)
                Circle()
                    .fill(Color(hue: (hue + 0.85).truncatingRemainder(dividingBy: 1), saturation: 0.36, brightness: 1))
                    .frame(width: side * 0.7)
                    .offset(x: side * 0.28, y: -side * 0.20)
                Circle()
                    .fill(.white.opacity(0.85))
                    .frame(width: side * 0.35)
                    .offset(x: side * 0.05, y: side * 0.02)
            }
            .blur(radius: side * 0.14)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(Color(hue: hue, saturation: 0.10, brightness: 0.97)) // unblurred, so the edge stays crisp
        }
        .drawingGroup() // three big blurs: flatten them once instead of per frame (grid hover, Cover Flow)
    }
}

/// Cover files decoded once, at thumbnail size: a library can hold hundreds of them.
@MainActor
private enum CoverImages {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(at path: String?) -> NSImage? {
        guard let path else { return nil }
        if let cached = cache.object(forKey: path as NSString) { return cached }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ]
        guard
            let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        let image = NSImage(cgImage: thumbnail, size: .zero)
        cache.setObject(image, forKey: path as NSString)
        return image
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
