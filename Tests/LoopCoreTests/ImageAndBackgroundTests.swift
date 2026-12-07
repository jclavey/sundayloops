import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LoopCore

/// A `w`×`h` image file of the given type, filled with one colour.
func makeImageFile(_ url: URL, width w: Int, height h: Int, type: UTType = .png, alpha: Bool = false) throws {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    ctx.setFillColor(CGColor(red: 0.8, green: 0.6, blue: 0.3, alpha: alpha ? 0.5 : 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(dest))
}

func imageTempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appending(path: "LoopCoreTests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

func pixelSize(_ url: URL) -> (Int, Int)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return (w, h)
}

@Suite struct BackgroundTypeTests {
    @Test func everyBackgroundTypeIsOffered() {
        let backgrounds = LayerTypes.all.filter(\.canBeBackground).map(\.id)
        #expect(Set(backgrounds) == ["solid", "gradient", "mesh", "image"])
    }

    @Test func changingTypeKeepsSharedSettings() {
        var g = LayerContent(.gradient)
        let five = [RGB(1, 0, 0), RGB(0, 1, 0), RGB(0, 0, 1), RGB(1, 1, 0)]
        g.set("colors", five)
        let mesh = g.converted(to: .mesh)
        #expect(mesh.colors("colors") == five)
        #expect(mesh.number("points") == LayerContent(.mesh).number("points"))
        // A solid keeps the first colour.
        #expect(g.converted(to: .solid).colors("colors") == [RGB(1, 0, 0)])
        // And back to a gradient: at least two colours again.
        #expect(g.converted(to: .solid).converted(to: .gradient).colors("colors").count == 2)
        // Nothing shared: defaults.
        #expect(g.converted(to: .image) == LayerContent(.image))
    }

    @Test func meshAndImageMotion() {
        var m = LayerContent(.mesh)
        #expect(m.motion == .wander)
        m.set("speed", 0)
        #expect(m.motion == .still)
        var i = LayerContent(.image)
        #expect(i.motion == .cyclic(period: 20))  // 3 a minute
        i.set("speed", -2)
        #expect(i.motion == .cyclic(period: 30))
        #expect(i.signedCycles(1) == -1)
        #expect(LayerContent(.solid).motion == .still)
    }
}

@Suite struct ImageSettingTests {
    @Test func imageSettingRoundTripsAsAFileName() throws {
        var c = LayerContent(.image)
        #expect(c.image("image") == nil)
        #expect(c.images.isEmpty)
        c.set("image", "Window-1a2b3c4d.jpg")
        #expect(c.image("image") == "Window-1a2b3c4d.jpg")
        #expect(c.images == ["Window-1a2b3c4d.jpg"])
        let back = try JSONDecoder().decode(LayerContent.self, from: JSONEncoder().encode(c))
        #expect(back == c)
        let json = String(decoding: try JSONEncoder().encode(c), as: UTF8.self)
        #expect(json.contains(#""image":"Window-1a2b3c4d.jpg""#))
    }

    @Test func wrongKindForAnImageFallsBack() throws {
        let c = try JSONDecoder().decode(LayerContent.self, from: Data(#"{"type": "image", "settings": {"image": 3}}"#.utf8))
        #expect(c.image("image") == nil)
    }

    @Test func displayNameDropsTheImportTag() {
        #expect(ImageAssets.displayName("Sunrise over hills-1a2b3c4d.jpg") == "Sunrise over hills.jpg")
        #expect(ImageAssets.displayName("plain.png") == "plain.png")
    }
}

@Suite struct ImageImportTests {
    @Test func smallImagesAreCopiedUnchanged() throws {
        let dir = imageTempDir()
        let src = dir.appending(path: "Stained glass.png")
        try makeImageFile(src, width: 300, height: 200)
        let folder = dir.appending(path: "assets")
        let name = try ImageAssets.importImage(from: src, into: folder)
        #expect(name.hasPrefix("Stained glass-") && name.hasSuffix(".png"))
        #expect(try Data(contentsOf: folder.appending(path: name)) == Data(contentsOf: src))
        // Importing again gives a new name: assets never change once imported.
        #expect(try ImageAssets.importImage(from: src, into: folder) != name)
    }

    @Test(arguments: [false, true])
    func largeImagesAreScaledDown(alpha: Bool) throws {
        let dir = imageTempDir()
        let src = dir.appending(path: "big.png")
        try makeImageFile(src, width: 5000, height: 1000, alpha: alpha)
        let name = try ImageAssets.importImage(from: src, into: dir.appending(path: "assets"))
        #expect(name.hasSuffix(alpha ? ".png" : ".jpg"))
        let size = try #require(pixelSize(dir.appending(path: "assets").appending(path: name)))
        #expect(size.0 == ImageAssets.maxPixels && (819...820).contains(size.1), "\(size)")
    }

    @Test func unreadableFilesAreRefused() throws {
        let dir = imageTempDir()
        let src = dir.appending(path: "notes.png")
        try Data("not an image".utf8).write(to: src)
        #expect(throws: ImageAssetError.self) { try ImageAssets.importImage(from: src, into: dir.appending(path: "assets")) }
    }

    @Test func rasterizerHandlesOtherFormats() throws {
        let dir = imageTempDir()
        let src = dir.appending(path: "mark.svg")
        try Data("<svg/>".utf8).write(to: src)
        var asked = false
        let name = try ImageAssets.importImage(from: src, into: dir.appending(path: "assets")) { _, maxPixels in
            asked = true
            #expect(maxPixels == ImageAssets.maxPixels)
            let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return ctx.makeImage()
        }
        // ImageIO may read SVG itself on newer systems; either way the result is a usable image.
        #expect(pixelSize(dir.appending(path: "assets").appending(path: name)) != nil || !asked)
    }

    @Test func assetFolderOfProjectFileOrJSON() {
        let a = ImageAssets.folder(forProjectAt: URL(fileURLWithPath: "/a/P.sundayloop"))
        #expect(a.path.hasPrefix(URL.cachesDirectory.appending(path: "SundayLoops/Open").path) && a.lastPathComponent == "assets")
        #expect(a == ImageAssets.folder(forProjectAt: URL(fileURLWithPath: "/a/./P.sundayloop")), "the same file, the same folder")
        #expect(a != ImageAssets.folder(forProjectAt: URL(fileURLWithPath: "/b/P.sundayloop")), "another file, another folder")
        #expect(ImageAssets.folder(forProjectAt: URL(fileURLWithPath: "/a/p.json")).path == "/a/assets")
    }

    @Test func savingJSONAsAPackageCarriesItsImages() throws {
        let dir = imageTempDir()
        let json = dir.appending(path: "p.json")
        var c = LayerContent(.image)
        c.set("image", "a.png")
        let p = Project(name: "P", layers: [Layer(name: "Background", content: c)])
        try ProjectFile.save(p, to: json)
        try FileManager.default.createDirectory(at: dir.appending(path: "assets"), withIntermediateDirectories: true)
        try Data("img".utf8).write(to: dir.appending(path: "assets/a.png"))
        let file = dir.appending(path: "P.sundayloop")
        try ProjectFile.save(try ProjectFile.load(from: json), to: file, assetsFrom: json)
        #expect(try archived(file).contains("assets/a.png"))
        // Reading it unpacks the images again if the working folder was cleared.
        let working = ImageAssets.folder(forProjectAt: file)
        try FileManager.default.removeItem(at: working)
        #expect(try ProjectFile.load(from: file) == p)
        #expect(try Data(contentsOf: working.appending(path: "a.png")) == Data("img".utf8))
    }
}

@Suite struct AssetLifecycleTests {
    /// A project whose background uses `image`.
    func project(using image: String) -> Project {
        Project(name: "P", layers: [Layer(name: "Background", content: LayerContent(.image, ["image": .choice(image)]))])
    }

    func inode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    func names(_ folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    @Test func saveAsCarriesImagesAndLinksTheWorkingCopies() throws {
        let dir = imageTempDir()
        let a = dir.appending(path: "A.sundayloop"), b = dir.appending(path: "B.sundayloop")
        let p = project(using: "photo.jpg")
        try ProjectFile.save(p, to: a)
        let wa = ImageAssets.folder(forProjectAt: a), wb = ImageAssets.folder(forProjectAt: b)
        try FileManager.default.createDirectory(at: wa, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 100_000).write(to: wa.appending(path: "photo.jpg"))
        // Autosave, then Save As beside it: both files hold the image; the copy's working folder links it.
        try ProjectFile.save(p, to: a, assetsFrom: a)
        try ProjectFile.save(p, to: b, assetsFrom: a)
        for f in [a, b] { #expect(try archived(f).contains("assets/photo.jpg")) }
        #expect(inode(wb.appending(path: "photo.jpg")) == inode(wa.appending(path: "photo.jpg")))
        try FileManager.default.removeItem(at: wb)
        _ = try ProjectFile.load(from: b)
        #expect(try Data(contentsOf: wb.appending(path: "photo.jpg")).count == 100_000)
    }

    @Test func projectFilesKeepUnusedImagesForUndo() throws {
        // A save never drops an image: undo could bring back the layer that used it.
        let dir = imageTempDir()
        let a = dir.appending(path: "A.sundayloop")
        try ProjectFile.save(project(using: "new.png"), to: a)
        let w = ImageAssets.folder(forProjectAt: a)
        try FileManager.default.createDirectory(at: w, withIntermediateDirectories: true)
        for n in ["new.png", "old.png"] { try Data(n.utf8).write(to: w.appending(path: n)) }
        try ProjectFile.save(project(using: "new.png"), to: a, assetsFrom: a)
        #expect(try archived(a) == ["project.json", "assets/new.png", "assets/old.png"])
    }

    @Test func savingFromJSONTakesOnlyItsOwnImages() throws {
        // Examples share one assets folder: a package gets only the images its project uses.
        let dir = imageTempDir()
        let json = dir.appending(path: "one.json")
        let p = project(using: "mine.png")
        try ProjectFile.save(p, to: json)
        try FileManager.default.createDirectory(at: dir.appending(path: "assets"), withIntermediateDirectories: true)
        for n in ["mine.png", "someone-elses.png", ".DS_Store"] { try Data(n.utf8).write(to: dir.appending(path: "assets/\(n)")) }
        let file = dir.appending(path: "One.sundayloop")
        try ProjectFile.save(p, to: file, assetsFrom: json)
        #expect(try archived(file) == ["project.json", "assets/mine.png"])
    }

    @Test func bringImagesCopiesWhatTheProjectUses() throws {
        let dir = imageTempDir()
        let from = dir.appending(path: "assets"), to = dir.appending(path: "U/assets")
        try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
        for n in ["mine.png", "other.png"] { try Data(n.utf8).write(to: from.appending(path: n)) }
        try ImageAssets.bringImages(of: project(using: "mine.png"), from: from, to: to)
        #expect(names(to) == ["mine.png"])
        // Already there: left alone. Missing from the source: skipped, no error.
        try Data("kept".utf8).write(to: to.appending(path: "mine.png"))
        try ImageAssets.bringImages(of: project(using: "mine.png"), from: from, to: to)
        try ImageAssets.bringImages(of: project(using: "gone.png"), from: from, to: to)
        #expect(try Data(contentsOf: to.appending(path: "mine.png")) == Data("kept".utf8))
        #expect(names(to) == ["mine.png"])
        // Nothing to bring: the folder isn't even created.
        try ImageAssets.bringImages(of: Project.milestoneSample(), from: from, to: dir.appending(path: "V/assets"))
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "V").path))
    }

    @Test func removeUnusedKeepsOnlyWhatLayersUse() throws {
        let dir = imageTempDir()
        let folder = dir.appending(path: "assets")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in ["used.png", "replaced.png", "undone.jpg", ".DS_Store"] { try Data(n.utf8).write(to: folder.appending(path: n)) }
        var p = project(using: "used.png")
        var overlay = Layer(.solid)
        overlay.name = "Tint"
        p.addLayer(overlay)
        let removed = ImageAssets.removeUnused(in: folder, keeping: p)
        #expect(Set(removed) == ["replaced.png", "undone.jpg"])
        #expect(names(folder) == ["used.png", ".DS_Store"])
        // No folder: nothing to do.
        #expect(ImageAssets.removeUnused(in: dir.appending(path: "none"), keeping: p).isEmpty)
    }

    @Test func projectListsImagesFromEveryLayer() {
        var p = project(using: "a.png")
        p.addLayer(Layer(name: "Second", content: LayerContent(.image, ["image": .choice("b.png")])))
        p.addLayer(Layer(name: "Empty", content: LayerContent(.image)))
        #expect(p.images == ["a.png", "b.png"])
    }
}

/// The entries in a project file.
func archived(_ url: URL) throws -> Set<String> {
    Set(try ZipArchive.items(in: Data(contentsOf: url)).map(\.name))
}
