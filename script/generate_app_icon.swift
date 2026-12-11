import AppKit
import CoreImage
import Foundation

// Verso's icon: a white ring and a bold V whose right arm curls over like a page being turned,
// on a black tile, seen through frosted glass — the mark softened, a faint grain, a sheen from
// the top left and a thin bright rim.
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources/AppIcon.iconset")
let iconOutput = URL(fileURLWithPath: CommandLine.arguments.dropFirst().dropFirst().first ?? "Resources/AppIcon.icns")

let fileManager = FileManager.default
try? fileManager.removeItem(at: outputDirectory)
try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let iconFiles: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func bitmap(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixels, height: pixels)
    return rep
}

/// The mark alone, white on transparent.
func mark(_ pixels: Int) -> CGImage {
    let size = CGFloat(pixels)
    let rep = bitmap(pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: size * x, y: size * y) }

    NSColor.white.setStroke()
    let ring = NSBezierPath(ovalIn: NSRect(x: size * 0.18, y: size * 0.18, width: size * 0.64, height: size * 0.64))
    ring.lineWidth = size * 0.034
    ring.stroke()

    let v = NSBezierPath()
    v.lineWidth = size * 0.105
    v.lineCapStyle = .round
    v.lineJoinStyle = .round
    v.move(to: point(0.36, 0.63))
    v.line(to: point(0.485, 0.345))
    v.line(to: point(0.595, 0.59))
    v.curve(to: point(0.505, 0.655), controlPoint1: point(0.64, 0.69), controlPoint2: point(0.56, 0.70))
    v.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

func drawIcon(pixels: Int, to url: URL) throws {
    let size = CGFloat(pixels)

    // Through the glass: the mark a little soft, with a faint halo.
    let sharp = CIImage(cgImage: mark(pixels))
    let soft = sharp.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size * 0.007]).cropped(to: sharp.extent)
    let halo = sharp.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size * 0.05]).cropped(to: sharp.extent)
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.16)])
    let frosted = CIContext().createCGImage(soft.composited(over: halo), from: sharp.extent)!

    let rep = bitmap(pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()

    // Apple's macOS grid: an 824 pt tile on a 1024 pt canvas, with a soft drop shadow.
    let tile = NSRect(x: size * 100 / 1024, y: size * 100 / 1024, width: size * 824 / 1024, height: size * 824 / 1024)
    let shape = NSBezierPath(roundedRect: tile, xRadius: size * 185 / 1024, yRadius: size * 185 / 1024)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = size * 0.03
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.012)
    shadow.set()
    NSColor(srgbRed: 0.055, green: 0.055, blue: 0.06, alpha: 1).setFill()
    shape.fill()
    NSShadow().set()
    shape.setClip()

    NSGraphicsContext.current!.cgContext.draw(frosted, in: CGRect(x: 0, y: 0, width: size, height: size))

    // The pane: milky, a sheen from the top left, a fine grain (fixed seed: same icon every build).
    NSColor(white: 1, alpha: 0.035).setFill()
    tile.fill()
    NSGradient(colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 1, alpha: 0)])!.draw(in: tile, angle: -50)
    var seed: UInt64 = 0x5EED
    func random() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31)
    }
    let grain = max(1, size / 512)
    for _ in 0..<Int(size * size / 90) {
        NSColor(white: random() < 0.5 ? 1 : 0, alpha: 0.05).setFill()
        NSRect(x: tile.minX + random() * tile.width, y: tile.minY + random() * tile.height, width: grain, height: grain).fill()
    }

    NSColor(white: 1, alpha: 0.22).setStroke()
    let rim = NSBezierPath(roundedRect: tile.insetBy(dx: size * 0.002, dy: size * 0.002), xRadius: size * 184 / 1024, yRadius: size * 184 / 1024)
    rim.lineWidth = max(1, size * 0.003)
    rim.stroke()

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGeneration", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"])
    }
    try data.write(to: url)
}

for iconFile in iconFiles {
    try drawIcon(pixels: iconFile.pixels, to: outputDirectory.appendingPathComponent(iconFile.name))
}

try? fileManager.removeItem(at: iconOutput)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", outputDirectory.path, "-o", iconOutput.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    throw NSError(domain: "IconGeneration", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed"])
}

print("Generated \(iconOutput.path)")
