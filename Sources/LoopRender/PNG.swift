import CoreGraphics
import LoopCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PNG {
    /// Encodes RGBA float pixels (display-encoded sRGB, rows from the top) as an 8-bit PNG.
    public static func data(_ pixels: [SIMD4<Float>], width: Int, height: Int, dither: Bool = true) -> Data? {
        image(pixels, width: width, height: height, dither: dither).flatMap { data($0) }
    }

    /// RGBA float pixels (display-encoded sRGB, rows from the top) as an 8-bit image.
    ///
    /// Dithered by default, as exports are: rounded straight to 8 bits, dark
    /// gradients show contour bands (on the sides of a radial gradient they
    /// look like faint vertical stripes) that the exported video doesn't have.
    /// The dither is triangular, one code either way, and fixed per pixel.
    public static func image(_ pixels: [SIMD4<Float>], width: Int, height: Int, dither: Bool = true) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for (i, p) in pixels.enumerated() {
            let x = UInt32(i % width), y = UInt32(i / width)
            for c in 0..<3 {
                var d: Float = 0
                if dither {
                    let h1 = LoopHash.hash(x, y, 0x5711, UInt32(c))
                    let h2 = LoopHash.mix(h1 ^ 0x9E37_79B9)
                    d = Float(LoopHash.unit(h1) + LoopHash.unit(h2) - 1)
                }
                bytes[i * 4 + c] = UInt8(min(max((p[c] * 255 + d).rounded(), 0), 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return image
    }

    public static func data(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

extension Renderer {
    /// A small PNG of phase 0, for the project package's thumbnail.
    public func thumbnailPNG(_ project: Project, width: Int = 320, height: Int = 180) -> Data? {
        let px = renderPixels(project, phase: 0, plan: project.loopPlan(), width: width, height: height)
        return PNG.data(px, width: width, height: height)
    }
}
