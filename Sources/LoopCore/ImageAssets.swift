import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageAssetError: Error, CustomStringConvertible {
    case unreadable(String)
    case write(String)

    public var description: String {
        switch self {
        case .unreadable(let name): "\(name) isn't an image this app can read (PNG, JPEG, WebP, HEIC, TIFF or SVG)."
        case .write(let s): s
        }
    }
}

/// Images copied into a project's `assets/` folder. Layers refer to them by
/// file name, so a package can move between Macs.
public enum ImageAssets {
    /// Longest side kept on import. Larger images are scaled down: 4096 still
    /// leaves room to pan and zoom at 1080p.
    public static let maxPixels = 4096

    /// Where a project's images are while it's open: the working folder of a
    /// `.sundayloop` file (see `ProjectFile`), or the `assets/` folder beside a bare JSON file.
    public static func folder(forProjectAt url: URL) -> URL {
        ProjectFile.isProjectFile(url)
            ? ProjectFile.workingFolder(for: url).appending(path: ProjectFile.assetsName)
            : url.deletingLastPathComponent().appending(path: ProjectFile.assetsName)
    }

    /// Copies an image into `folder` and returns its new file name. Images
    /// ImageIO reads at a usable size are copied unchanged; larger ones are
    /// scaled down and saved as PNG (with transparency) or JPEG. `rasterized`
    /// supplies pixels for formats ImageIO can't read (SVG, drawn by AppKit in the app).
    public static func importImage(
        from source: URL, into folder: URL, rasterized: ((URL, Int) -> CGImage?)? = nil
    ) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = sanitized(source.deletingPathExtension().lastPathComponent)
        let tag = String(UUID().uuidString.prefix(8)).lowercased()

        if let src = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(src) > 0,
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            if max(w, h) <= maxPixels {
                let name = "\(base)-\(tag).\(source.pathExtension.lowercased())"
                try fm.copyItem(at: source, to: folder.appending(path: name))
                return name
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                throw ImageAssetError.unreadable(source.lastPathComponent)
            }
            return try write(img, base: base, tag: tag, into: folder)
        }
        if let img = rasterized?(source, maxPixels) {
            return try write(img, base: base, tag: tag, into: folder)
        }
        throw ImageAssetError.unreadable(source.lastPathComponent)
    }

    private static func write(_ img: CGImage, base: String, tag: String, into folder: URL) throws -> String {
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(img.alphaInfo)
        let type: UTType = alpha ? .png : .jpeg
        let name = "\(base)-\(tag).\(alpha ? "png" : "jpg")"
        let url = folder.appending(path: name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageAssetError.write("Couldn't write \(name)")
        }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageAssetError.write("Couldn't write \(name)") }
        return name
    }

    /// Puts images from one assets folder into another: `names`, or every
    /// file if nil. Hard links where the disk allows (no data copied, and
    /// safe because images never change once imported), otherwise copies.
    /// Names that aren't in `from`, or are already in `to`, are skipped.
    public static func share(_ names: Set<String>?, from: URL, to: URL) throws {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(atPath: from.path) else { return }
        for name in all where !name.hasPrefix(".") && names?.contains(name) ?? true {
            let src = from.appending(path: name), dst = to.appending(path: name)
            guard !fm.fileExists(atPath: dst.path) else { continue }
            do { try fm.linkItem(at: src, to: dst) } catch { try fm.copyItem(at: src, to: dst) }
        }
    }

    /// Copies the images `project` uses from `from` into `to` (creating it),
    /// skipping any already there. For bringing a bare JSON project's images
    /// into the project file it will be saved as.
    public static func bringImages(of project: Project, from: URL, to: URL) throws {
        let names = Set(project.images)
        guard !names.isEmpty else { return }
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        try share(names, from: from, to: to)
    }

    /// Deletes files in `folder` that `project` doesn't use. Only call this
    /// when there's no undo history that could bring back a layer using them
    /// (after opening a project, or at launch). Returns the names removed.
    @discardableResult
    public static func removeUnused(in folder: URL, keeping project: Project) -> [String] {
        let fm = FileManager.default
        let keep = Set(project.images)
        guard let all = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        var removed: [String] = []
        for name in all where !name.hasPrefix(".") && !keep.contains(name) {
            if (try? fm.removeItem(at: folder.appending(path: name))) != nil { removed.append(name) }
        }
        return removed
    }

    /// The original file name without the tag added on import, for display.
    public static func displayName(_ fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        var stem = (fileName as NSString).deletingPathExtension
        if let dash = stem.lastIndex(of: "-"), stem.distance(from: dash, to: stem.endIndex) == 9 {
            stem = String(stem[..<dash])
        }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    private static func sanitized(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-()"))
        let cleaned = String(s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.prefix(60))
        return cleaned.isEmpty ? "image" : cleaned
    }
}
