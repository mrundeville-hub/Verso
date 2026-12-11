import AppKit
import CoreImage
import Foundation

// Verso's icon: the name in bold Helvetica Neue, white on black, set VER / SO and left-aligned;
// its left side seen through ribbed glass, so those letters bend, swell and go soft.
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

let lines = ["VER", "SO"]
let fontName = "HelveticaNeue-Bold"
let textWidth: CGFloat = 0.64                                       // widest line, of the tile
let glassBand = CGRect(x: 0.16, y: 0.10, width: 0.27, height: 0.80) // fractions of the tile
let flutes: CGFloat = 3
let bend: CGFloat = 0.016                                           // sideways pull, of the tile

func bitmap(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixels, height: pixels)
    return rep
}

/// The words, white on black, filling a square of `pixels`.
func words(_ pixels: Int) -> CGImage {
    let size = CGFloat(pixels)
    let rep = bitmap(pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()

    let probe = NSFont(name: fontName, size: 100)!
    let widest = lines.map { NSAttributedString(string: $0, attributes: [.font: probe]).size().width }.max()!
    let font = NSFont(name: fontName, size: 100 * size * textWidth / widest)!
    let lineHeight = font.capHeight * 1.32
    let block = lineHeight * CGFloat(lines.count - 1) + font.capHeight
    var baseline = size / 2 + block / 2 - font.capHeight
    for line in lines {
        let text = NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: -size * 0.004])
        text.draw(at: NSPoint(x: (size - size * textWidth) / 2, y: baseline + font.descender))
        baseline -= lineHeight
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

/// Ribbed glass over `glassBand`: each vertical flute is a small cylinder lens that pulls what is
/// behind it sideways; the letters under the glass also swell a little and go soft.
func throughGlass(_ image: CGImage) -> CGImage {
    let width = image.width, height = image.height
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    var source = [UInt8](repeating: 0, count: width * height * 4)
    CGContext(data: &source, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: info)!
        .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var bent = source

    let x0 = Int(glassBand.minX * CGFloat(width)), x1 = Int(glassBand.maxX * CGFloat(width))
    let y0 = Int((1 - glassBand.maxY) * CGFloat(height)), y1 = Int((1 - glassBand.minY) * CGFloat(height)) // rows run top-down
    let period = CGFloat(x1 - x0) / flutes
    let amplitude = bend * CGFloat(width)
    for y in max(0, y0)..<min(height, y1) {
        for x in max(0, x0)..<min(width, x1) {
            let phase = CGFloat(x - x0).truncatingRemainder(dividingBy: period) / period
            let sourceX = min(max(Int(CGFloat(x) + amplitude * sin((phase - 0.5) * .pi)), 0), width - 1)
            let to = (y * width + x) * 4, from = (y * width + sourceX) * 4
            bent[to] = source[from]; bent[to + 1] = source[from + 1]; bent[to + 2] = source[from + 2]; bent[to + 3] = source[from + 3]
        }
    }

    let original = CIImage(cgImage: image)
    let extent = original.extent
    let refracted = CIImage(cgImage: CGContext(data: &bent, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: info)!.makeImage()!)
        .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: extent.width * 0.007]).cropped(to: extent)
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: extent.width * 0.006]).cropped(to: extent)
    let band = CGRect(x: glassBand.minX * extent.width, y: glassBand.minY * extent.height, width: glassBand.width * extent.width, height: glassBand.height * extent.height)
    let mask = CIImage(color: .white).cropped(to: band).composited(over: CIImage(color: .black).cropped(to: extent))
    let result = refracted.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: mask])
    return CIContext().createCGImage(result, from: extent)!
}

func drawIcon(pixels: Int, to url: URL) throws {
    let size = CGFloat(pixels)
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
    NSColor.black.setFill()
    shape.fill()
    NSShadow().set()
    shape.setClip()

    let artPixels = max(Int(tile.width.rounded()), 16)
    NSGraphicsContext.current!.cgContext.draw(throughGlass(words(artPixels)), in: tile)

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
