import CoreGraphics
import Foundation
import ImageIO
import LoopCore
import Metal

/// GPU textures for the images layers use, loaded from the project's assets
/// folder by file name. Any layer type can use images: each image setting is
/// bound to the kernel's texture argument of the same name.
///
/// Textures are display-encoded RGBA8 (the working space is display-encoded
/// sRGB) with premultiplied alpha, and fully mipmapped so kernels can sample
/// large images small, or blurred, without shimmer. Premultiplied colour is
/// the image over black, which is what a kernel that ignores alpha (the image
/// background) shows; a kernel that keeps transparency divides by alpha.
/// Assets never change once imported (each import gets a new name), so a
/// texture is cached by its path for the renderer's lifetime.
final class ImageTextures: @unchecked Sendable {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var cache: [String: MTLTexture] = [:]
    /// Paths that failed to load, so a missing file isn't retried every frame.
    private var failed: Set<String> = []
    /// Bound when a layer has no image, or its file is missing: dark grey.
    let placeholder: MTLTexture

    init(device: MTLDevice, queue: MTLCommandQueue) {
        self.device = device
        self.queue = queue
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        let t = device.makeTexture(descriptor: d)!
        var px: [UInt8] = [24, 24, 24, 255]
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        placeholder = t
    }

    /// The texture for `name` in `folder`, or nil if there's no such image.
    func texture(_ name: String, in folder: URL?) -> MTLTexture? {
        guard let folder else { return nil }
        let path = folder.appending(path: name).path
        lock.lock()
        if let t = cache[path] { lock.unlock(); return t }
        if failed.contains(path) { lock.unlock(); return nil }
        lock.unlock()
        let t = load(URL(fileURLWithPath: path))
        lock.withLock {
            if let t { cache[path] = t } else { failed.insert(path) }
        }
        return t
    }

    /// Forget failed loads, e.g. after the assets folder changes.
    func forgetFailures() { lock.withLock { failed.removeAll() } }

    private func load(_ url: URL) -> MTLTexture? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        // Honour EXIF orientation by drawing through a thumbnail at full size.
        let oriented = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(img.width, img.height),
        ] as CFDictionary) ?? img
        let w = min(oriented.width, 8192), h = min(oriented.height, 8192)
        guard w > 0, h > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(oriented, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        d.storageMode = .private
        let staging = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        staging.storageMode = .managed
        guard let tex = device.makeTexture(descriptor: d), let up = device.makeTexture(descriptor: staging),
              let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return nil }
        up.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        blit.copy(from: up, sourceSlice: 0, sourceLevel: 0, to: tex, destinationSlice: 0, destinationLevel: 0,
                  sliceCount: 1, levelCount: 1)
        blit.generateMipmaps(for: tex)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        return cb.status == .completed ? tex : nil
    }
}
