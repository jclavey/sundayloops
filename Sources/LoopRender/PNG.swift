import CoreGraphics
import LoopCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PNG {
    /// Encodes RGBA float pixels (display-encoded sRGB, rows from the top) as an 8-bit PNG.
    public static func data(_ pixels: [SIMD4<Float>], width: Int, height: Int) -> Data? {
        image(pixels, width: width, height: height).flatMap { data($0) }
    }

    /// RGBA float pixels (display-encoded sRGB, rows from the top) as an 8-bit image.
    public static func image(_ pixels: [SIMD4<Float>], width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for (i, p) in pixels.enumerated() {
            bytes[i * 4] = UInt8((min(max(p.x, 0), 1) * 255).rounded())
            bytes[i * 4 + 1] = UInt8((min(max(p.y, 0), 1) * 255).rounded())
            bytes[i * 4 + 2] = UInt8((min(max(p.z, 0), 1) * 255).rounded())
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
