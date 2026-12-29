import AppKit
import SwiftUI

/// Everything drawn from one cover: the palette, the cover itself and the same cover behind
/// ribbed glass, as on the app icon.
struct BookArt: @unchecked Sendable { // CGImage never changes once made
    struct Source: Hashable, Sendable {
        let title: String
        let coverPath: String?
    }

    let source: Source
    let palette: BookPalette
    /// The cover cropped to the reading panel, and the same crop behind the glass: laid over each
    /// other they match, so uncovering one reads as moving the glass aside.
    let clear: CGImage
    let glass: CGImage
    /// A wide strip for the top of the library.
    let hero: CGImage

    @MainActor private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 8 // about 8 MB each
        return cache
    }()

    private final class Box: Sendable {
        let art: BookArt
        init(_ art: BookArt) { self.art = art }
    }

    @MainActor static func load(_ source: Source) async -> BookArt? {
        let key = "\(source.coverPath ?? "")|\(source.title)" as NSString
        if let cached = cache.object(forKey: key) { return cached.art }
        let art = await Task.detached(priority: .userInitiated) { BookArt(source) }.value
        if let art { cache.setObject(Box(art), forKey: key) }
        return art
    }

    init?(_ source: Source) {
        let cover = CoverFile.image(at: source.coverPath, maxPixels: 1200) ?? CoverFile.generated(title: source.title)
        guard
            let cover,
            let clear = Self.cropped(cover, width: 680, height: 1000),
            let glass = Self.ribbed(cover, width: 680, height: 1000, rib: 68, magnification: 3.6),
            let hero = Self.ribbed(cover, width: 1500, height: 460, rib: 75, magnification: 4.6)
        else { return nil }
        self.source = source
        self.clear = clear
        self.glass = glass
        self.hero = hero
        palette = BookPalette(cover: cover)
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        context?.interpolationQuality = .high
        return context
    }

    /// Fills `width` × `height`, cutting off what sticks out evenly on both sides.
    private static func cropped(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = context(width, height) else { return nil }
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(
            x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
            width: size.width, height: size.height
        ))
        return context.makeImage()
    }

    /// Every rib is a convex lens: it shows a strip of the picture `magnification` times wider than
    /// itself, darker towards its right edge, with a thin glint near the left one.
    private static func ribbed(_ image: CGImage, width: Int, height: Int, rib: Double, magnification: Double) -> CGImage? {
        // Through a quarter of the size and back: the softness of thick glass.
        guard
            let small = cropped(image, width: width / 4, height: height / 4),
            let soft = cropped(small, width: width, height: height),
            let context = context(width, height)
        else { return nil }

        let full = CGRect(x: 0, y: 0, width: width, height: height)
        for column in 0..<width {
            let x = Double(column) + 0.5
            let index = (x / rib).rounded(.down)
            let u = x / rib - index - 0.5 // -0.5...0.5 across the rib
            let bent = (index + 0.5) * rib + tan(u * 2.15) / tan(1.075) * rib * magnification / 2
            let seen = min(max(bent, 0.5), Double(width) - 0.5)
            let strip = CGRect(x: column, y: 0, width: 1, height: height)

            context.saveGState()
            context.clip(to: strip)
            context.draw(soft, in: full.offsetBy(dx: x - seen, dy: 0))
            let shade = 0.30 * pow(min(max((u - 0.18) / 0.32, 0), 1), 1.6) + 0.10 * min(max((-u - 0.34) / 0.16, 0), 1)
            context.setFillColor(CGColor(gray: 0, alpha: shade))
            context.fill(strip)
            context.setFillColor(CGColor(gray: 1, alpha: 0.12 * exp(-pow((u + 0.36) / 0.045, 2))))
            context.fill(strip)
            context.restoreGState()
        }
        return context.makeImage()
    }
}

enum CoverFile {
    static func image(at path: String?, maxPixels: Int) -> CGImage? {
        guard let path, let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, // decode here, not at the first drawing
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func size(at path: String?) -> CGSize? {
        guard
            let path, let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
            width > 0, height > 0
        else { return nil }
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// For a book without a picture: soft blots of light whose hues are fixed by the title.
    static func generated(title: String) -> CGImage? {
        let size = CGSize(width: 400, height: 600)
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        // Stable across launches (String.hashValue is reseeded per process).
        let hash = title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 3600 }
        let hue = Double(hash % 360) / 360
        func color(_ shift: Double, _ saturation: Double, _ brightness: Double) -> NSColor {
            NSColor(hue: (hue + shift).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: 1)
        }
        context.setFillColor(color(0, 0.14, 0.97).cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        func blot(_ color: NSColor, radius: Double, x: Double, y: Double) {
            let center = CGPoint(x: size.width / 2 + x * size.height, y: size.height / 2 + y * size.height)
            let stops = [color.cgColor, color.withAlphaComponent(0.72).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: nil, colors: stops, locations: [0, 0.45, 1]) else { return }
            context.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * size.height, options: []
            )
        }
        blot(color(0.10, 0.48, 1), radius: 0.62, x: -0.22, y: -0.28)
        blot(color(0.85, 0.44, 1), radius: 0.52, x: 0.28, y: 0.20)
        blot(.white, radius: 0.26, x: 0.05, y: -0.02)
        return context.makeImage()
    }
}
