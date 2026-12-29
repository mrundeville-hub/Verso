import AppKit
import SwiftUI

/// The colours of the window, taken from one book: neutrals carry a trace of the cover's hue,
/// the accent marks progress and nothing else.
struct BookPalette: Equatable, Sendable {
    /// What a cover contributes. Nil: a black-and-white cover, everything stays grey.
    var hue: Double?

    static let neutral = BookPalette(hue: nil)

    /// Lightness and strength of one role, in OKLCH, for each appearance. Lightness alone decides
    /// contrast there, so text stays readable whatever the hue; BookPaletteTests checks it.
    struct Role: Sendable {
        let light: (l: Double, c: Double)
        let dark: (l: Double, c: Double)

        static let ground = Role(light: (0.975, 0.003), dark: (0.18, 0.010))
        static let raised = Role(light: (1, 0), dark: (0.225, 0.013))
        static let text = Role(light: (0.20, 0.010), dark: (0.965, 0.003))
        static let secondary = Role(light: (0.44, 0.018), dark: (0.75, 0.018))
        static let faint = Role(light: (0.52, 0.018), dark: (0.62, 0.018))
        static let accent = Role(light: (0.50, 0.16), dark: (0.70, 0.15))
        static let greyAccent = Role(light: (0.35, 0), dark: (0.87, 0))
    }

    var ground: Color { color(.ground) }
    /// Player, cards: one step above the ground.
    var raised: Color { color(.raised) }
    var text: Color { color(.text) }
    var secondary: Color { color(.secondary) }
    /// The quietest text that still reads: what was already heard, counts.
    var faint: Color { color(.faint) }
    var accent: Color { color(hue == nil ? .greyAccent : .accent) }
    var rule: Color { text.opacity(0.11) }
    var hover: Color { text.opacity(0.07) }

    private func color(_ role: Role) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = components(role, dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        })
    }

    /// sRGB of a role, 0...1.
    func components(_ role: Role, dark: Bool) -> (r: Double, g: Double, b: Double) {
        let (l, c) = dark ? role.dark : role.light
        let chroma = hue == nil ? 0 : c
        let angle = (hue ?? 0) * 2 * .pi
        return OKLab(l: l, a: chroma * cos(angle), b: chroma * sin(angle)).sRGB
    }
}

/// Björn Ottosson's OKLab: equal steps of `l` look equally light in every hue.
struct OKLab {
    var l, a, b: Double

    init(l: Double, a: Double, b: Double) {
        (self.l, self.a, self.b) = (l, a, b)
    }

    init(r: Double, g: Double, b: Double) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(r), linear(g), linear(b))
        let long = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let medium = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let short = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        self.init(
            l: 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
            a: 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
            b: 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
        )
    }

    var sRGB: (r: Double, g: Double, b: Double) {
        func cube(_ v: Double) -> Double { v * v * v }
        func encoded(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let long = cube(l + 0.3963377774 * a + 0.2158037573 * b)
        let medium = cube(l - 0.1055613458 * a - 0.0638541728 * b)
        let short = cube(l - 0.0894841775 * a - 1.2914855480 * b)
        return (
            encoded(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
            encoded(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
            encoded(-0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short)
        )
    }
}

extension BookPalette {
    /// The hue that covers most of the picture, vivid pixels counting for more.
    init(cover: CGImage) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.interpolationQuality = .medium
            context?.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
        }

        let bins = 24
        var sums = [(weight: Double, a: Double, b: Double)](repeating: (0, 0, 0), count: bins)
        var colourful = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let lab = OKLab(r: Double(pixels[index]) / 255, g: Double(pixels[index + 1]) / 255, b: Double(pixels[index + 2]) / 255)
            let chroma = hypot(lab.a, lab.b)
            guard chroma > 0.04 else { continue }
            colourful += 1
            let turn = (atan2(lab.b, lab.a) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
            let bin = min(Int(turn * Double(bins)), bins - 1)
            sums[bin].weight += chroma
            sums[bin].a += lab.a
            sums[bin].b += lab.b
        }
        // A stray stamp or a yellowed scan does not make a cover colourful.
        guard colourful * 20 > side * side, let best = sums.max(by: { $0.weight < $1.weight }) else {
            self = .neutral
            return
        }
        hue = (atan2(best.b, best.a) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
    }
}

extension EnvironmentValues {
    @Entry var palette = BookPalette.neutral
}
