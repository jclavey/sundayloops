import CoreGraphics
import Foundation
import ImageIO

// The project palette: 3 to 5 colours, by convention from dark to light.
// A layer's colours setting can follow it (stored as "palette") instead of
// having its own colours, so changing the palette recolours the design. Each
// colours setting declares which palette colours it takes (`PalettePick`):
// a background takes the darkest, particles and light the lightest.

/// Which project palette colours a colours setting takes when it follows the palette.
public enum PalettePick: Equatable, Sendable {
    /// All of them, in palette order (as many as the setting allows).
    case all
    /// The `n` darkest, lightest first.
    case darkest(Int)
    /// The `n` lightest, lightest first.
    case lightest(Int)
    /// The darkest, then the lightest (duotone shadows and highlights).
    case darkAndLight
    /// The most colourful (a tint).
    case accent

    /// The colours this pick takes from `palette`, fitted to `min...max`.
    public func colors(from palette: [RGB], min lo: Int, max hi: Int) -> [RGB] {
        guard !palette.isEmpty else { return [] }
        let byLightness = palette.sorted { Oklab.fromRGB($0).x < Oklab.fromRGB($1).x }
        var out: [RGB]
        switch self {
        case .all: out = Array(palette.prefix(hi))
        case .darkest(let n): out = Array(byLightness.prefix(n).reversed())
        case .lightest(let n): out = Array(byLightness.suffix(n).reversed())
        case .darkAndLight: out = [byLightness.first!, byLightness.last!]
        case .accent:
            func chroma(_ c: RGB) -> Double { let l = Oklab.fromRGB(c); return (l.y * l.y + l.z * l.z).squareRoot() }
            out = [palette.max { chroma($0) < chroma($1) }!]
        }
        out = Array(out.prefix(hi))
        while out.count < lo { out.append(out.last!) }
        return out
    }

    public var description: String {
        switch self {
        case .all: "all, in palette order"
        case .darkest(let n): n == 1 ? "the darkest" : "the \(n) darkest"
        case .lightest(let n): n == 1 ? "the lightest" : "the \(n) lightest"
        case .darkAndLight: "the darkest and the lightest"
        case .accent: "the most colourful"
        }
    }
}

public struct NamedPalette: Sendable, Identifiable {
    public var id: String
    public var name: String
    public var group: String
    public var colors: [RGB]

    init(_ id: String, _ name: String, _ group: String, _ hex: [String]) {
        self.id = id; self.name = name; self.group = group
        colors = hex.map { RGB(hex: $0)! }
    }

    public init(id: String, name: String, group: String, colors: [RGB]) {
        self.id = id; self.name = name; self.group = group; self.colors = colors
    }
}

public enum Palettes {
    public static let count = 3...5

    /// Built-in palettes, each from dark to light, with a dark end that
    /// keeps lyrics readable.
    public static let builtIn: [NamedPalette] = [
        NamedPalette("midnight-gold", "Midnight gold", "General", ["#08111F", "#1C2B44", "#355979", "#A3824C", "#F7E3B1"]),
        NamedPalette("deep-ocean", "Deep ocean", "General", ["#04121C", "#0B2E40", "#145A6E", "#3FA7B5", "#CDEFF0"]),
        NamedPalette("ember", "Ember", "General", ["#120604", "#3A1208", "#7A2A10", "#D2691E", "#FFD08A"]),
        NamedPalette("forest", "Forest", "General", ["#050F0A", "#12301F", "#2E5E3A", "#7FA65A", "#E6E8B8"]),
        NamedPalette("dusk", "Dusk", "General", ["#0D0818", "#2A1840", "#5B2E6E", "#C0607A", "#F5C6A0"]),
        NamedPalette("silver", "Silver", "General", ["#0A0B0E", "#1E2229", "#3C4552", "#8A95A5", "#E8ECF2"]),
        NamedPalette("advent", "Advent", "Church seasons", ["#0A0820", "#1E1A4A", "#3E327A", "#7A6BB8", "#E8C872"]),
        NamedPalette("christmas", "Christmas", "Church seasons", ["#0A1410", "#3A0A10", "#7A1420", "#C8A040", "#FFF4D6"]),
        NamedPalette("epiphany", "Epiphany", "Church seasons", ["#0B0F1E", "#23305A", "#4A5F9A", "#C9A227", "#F8EBC0"]),
        NamedPalette("lent", "Lent", "Church seasons", ["#0E0A14", "#2A1E36", "#4B3760", "#8A7A9E", "#CFC6D8"]),
        NamedPalette("easter", "Easter", "Church seasons", ["#0F1418", "#2E3A40", "#6E7F86", "#D8B65A", "#FFF8E6"]),
        NamedPalette("pentecost", "Pentecost", "Church seasons", ["#140404", "#4A0C08", "#A01E10", "#E8601C", "#FFC060"]),
        NamedPalette("ordinary", "Ordinary Time", "Church seasons", ["#06120A", "#143A22", "#2F6B3E", "#8DBF6A", "#E8F0C8"]),
    ]

    /// New projects start with this.
    public static var standard: NamedPalette { builtIn[0] }

    public static func find(_ id: String) -> NamedPalette? { builtIn.first { $0.id == id } }

    // MARK: - Random

    public enum Scheme: String, CaseIterable, Sendable {
        case analogous, complementary, triadic, monochrome
    }

    /// A harmonious palette from a seed: five colours from near-black to a
    /// light accent, with little colour in the darks, built in Oklch. The
    /// same seed and scheme always give the same palette.
    public static func random(seed: UInt32, scheme: Scheme? = nil) -> [RGB] {
        let h = { (i: UInt32) in LoopHash.unit(LoopHash.hash(seed, 0x9A1E_77E5, i)) }
        let scheme = scheme ?? Scheme.allCases[Int(h(0) * Double(Scheme.allCases.count))]
        let base = h(1) * 360
        let accent: Double
        switch scheme {
        case .analogous: accent = base + (h(2) < 0.5 ? -1 : 1) * (25 + 20 * h(3))
        case .complementary: accent = base + 180
        case .triadic: accent = base + (h(2) < 0.5 ? 120 : 240)
        case .monochrome: accent = base
        }
        // Lightness from near-black up; chroma grows towards the lighter colours.
        let steps: [(l: Double, c: Double, hue: Double)] = [
            (0.13 + 0.03 * h(4), 0.025 + 0.02 * h(5), base),
            (0.22 + 0.05 * h(6), 0.04 + 0.03 * h(7), base),
            (0.36 + 0.08 * h(8), 0.06 + 0.04 * h(9), scheme == .triadic ? base + (accent - base) / 2 : base),
            (0.62 + 0.1 * h(10), 0.09 + 0.05 * h(11), accent),
            (0.88 + 0.06 * h(12), 0.04 + 0.04 * h(13), accent),
        ]
        return steps.map { oklch($0.l, $0.c, $0.hue) }
    }

    /// An Oklch colour, with chroma reduced until it's inside sRGB.
    public static func oklch(_ l: Double, _ c: Double, _ hueDegrees: Double) -> RGB {
        let a = hueDegrees * .pi / 180
        var chroma = c
        while true {
            let lab = SIMD3(l, chroma * cos(a), chroma * sin(a))
            let lin = Oklab.toLinear(lab)
            if (lin.x >= -1e-4 && lin.x <= 1.0001 && lin.y >= -1e-4 && lin.y <= 1.0001 && lin.z >= -1e-4 && lin.z <= 1.0001) || chroma <= 0 {
                return Oklab.toRGB(lab)
            }
            chroma -= 0.005
        }
    }

    // MARK: - From an image

    /// The image's main colours, from dark to light: k-means in Oklab on a
    /// small copy of the image, started from evenly spaced lightnesses so the
    /// result is always the same for the same image.
    public static func extract(from url: URL, count k: Int = 5) throws -> [RGB] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 64,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else {
            throw ImageAssetError.unreadable(url.lastPathComponent)
        }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ImageAssetError.unreadable(url.lastPathComponent)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var points: [SIMD3<Double>] = []
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 128 {
            let a = Double(px[i + 3]) / 255
            points.append(Oklab.fromRGB(RGB(Double(px[i]) / 255 / a, Double(px[i + 1]) / 255 / a, Double(px[i + 2]) / 255 / a)))
        }
        guard points.count >= k else { throw ImageAssetError.unreadable(url.lastPathComponent) }
        return kMeans(points, k: k).map { Oklab.toRGB($0) }
    }

    /// Cluster centres, sorted by lightness.
    static func kMeans(_ points: [SIMD3<Double>], k: Int, iterations: Int = 12) -> [SIMD3<Double>] {
        let sorted = points.sorted { $0.x < $1.x }
        var centres = (0..<k).map { sorted[min(sorted.count - 1, ($0 * 2 + 1) * sorted.count / (2 * k))] }
        for _ in 0..<iterations {
            var sums = [SIMD3<Double>](repeating: .zero, count: k)
            var counts = [Int](repeating: 0, count: k)
            for p in points {
                var best = 0, bestD = Double.infinity
                for (j, c) in centres.enumerated() {
                    let d = p - c
                    let dd = (d * d).sum()
                    if dd < bestD { bestD = dd; best = j }
                }
                sums[best] += p
                counts[best] += 1
            }
            for j in 0..<k where counts[j] > 0 { centres[j] = sums[j] / Double(counts[j]) }
        }
        return centres.sorted { $0.x < $1.x }
    }
}

extension Oklab {
    /// Oklab to linear sRGB, unclamped (for gamut checks).
    public static func toLinear(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let l = pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3)
        let m = pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3)
        let s = pow(lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z, 3)
        return SIMD3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                     -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                     -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }
}
