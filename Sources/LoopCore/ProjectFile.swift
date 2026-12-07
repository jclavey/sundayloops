import Foundation

public enum ProjectFileError: Error, CustomStringConvertible, Equatable {
    case tooNew(Int)
    case notAProject(String)

    public var description: String {
        switch self {
        case .tooNew(let v): "This project was made by a newer version of the app (file version \(v))."
        case .notAProject(let s): s
        }
    }
}

/// The `.sundayloop` project file: a zip archive, so it's one file on every
/// platform (Mac, Windows, iPad, OneDrive, email).
///
///     Advent Glow.sundayloop      a zip, entries stored (not compressed)
///       project.json              version, palette, layers, loop and export settings
///       assets/                   imported images, referred to by file name
///       thumbnail.png
///
/// While a project is open, its images are unpacked into a working folder in
/// Caches (`ImageAssets.folder(forProjectAt:)`), where the renderer reads them
/// and imports go; saving writes them back into the file. Imported images get
/// unique names and never change, so the working folder only ever needs images
/// added: reading a project adds any it lacks.
///
/// Files from older versions of the JSON are upgraded when read. Bare
/// `project.json` files (as in `Examples/`) can be read and written too, with
/// their images in an `assets/` folder beside them. A project zipped by hand
/// (Finder's Compress, with everything in one folder, deflated) opens as well.
public enum ProjectFile {
    public static let fileExtension = "sundayloop"
    public static let typeIdentifier = AppInfo.bundleIdentifier + ".sundayloop"
    static let jsonName = "project.json"
    static let assetsName = "assets"
    static let thumbnailName = "thumbnail.png"

    /// A `.sundayloop` file (rather than bare project JSON).
    public static func isProjectFile(_ url: URL) -> Bool { url.pathExtension.lowercased() == fileExtension }

    /// Where an open project file's images are unpacked: Caches/SundayLoops/Open,
    /// one folder per file path. The system may clear Caches; reading the
    /// project unpacks them again.
    public static func workingFolder(for url: URL) -> URL {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325                    // FNV-1a
        for b in path.utf8 { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 }
        let stem = String(url.deletingPathExtension().lastPathComponent.prefix(40))
        return URL.cachesDirectory.appending(path: AppInfo.name).appending(path: "Open")
            .appending(path: "\(stem)-\(String(hash, radix: 16))")
    }

    public static func load(from url: URL) throws -> Project {
        guard isProjectFile(url) else { return try decode(Data(contentsOf: url)) }
        let zip = try Data(contentsOf: url, options: .alwaysMapped)
        let (items, prefix) = try contents(of: zip, name: url.lastPathComponent)
        guard let json = items.first(where: { $0.name == prefix + jsonName }) else {
            throw ProjectFileError.notAProject("\(url.lastPathComponent) has no project in it")
        }
        let project = try decode(ZipArchive.data(of: json, in: zip))
        try unpackImages(items, prefix: prefix, zip: zip, into: ImageAssets.folder(forProjectAt: url))
        return project
    }

    /// The thumbnail saved in a project file, if it has one.
    public static func thumbnail(forProjectAt url: URL) -> Data? {
        guard isProjectFile(url), let zip = try? Data(contentsOf: url, options: .alwaysMapped),
              let (items, prefix) = try? contents(of: zip, name: url.lastPathComponent),
              let item = items.first(where: { $0.name == prefix + thumbnailName }) else { return nil }
        return try? ZipArchive.data(of: item, in: zip)
    }

    /// The archive's entries, and the folder they're in: none normally, or
    /// one folder when a project folder was zipped by hand.
    static func contents(of zip: Data, name: String) throws -> ([ZipArchive.Item], String) {
        let items: [ZipArchive.Item]
        do { items = try ZipArchive.items(in: zip) } catch ZipError.notAZip {
            throw ProjectFileError.notAProject("\(name) isn't a \(AppInfo.name) project")
        }
        let real = items.filter { !$0.name.hasPrefix("__MACOSX/") && !($0.name.split(separator: "/").last ?? "").hasPrefix("._") }
        if real.contains(where: { $0.name == jsonName }) { return (real, "") }
        let nested = real.filter { $0.name.hasSuffix("/" + jsonName) && $0.name.split(separator: "/").count == 2 }
        guard nested.count == 1 else { throw ProjectFileError.notAProject("\(name) has no project in it") }
        return (real, String(nested[0].name.dropLast(jsonName.count)))
    }

    /// Writes the images in the archive that `folder` doesn't have yet.
    static func unpackImages(_ items: [ZipArchive.Item], prefix: String, zip: Data, into folder: URL) throws {
        let fm = FileManager.default
        let assets = prefix + assetsName + "/"
        var made = false
        for item in items where item.name.hasPrefix(assets) && !item.isFolder {
            let name = String(item.name.dropFirst(assets.count))
            guard !name.contains("/"), !name.hasPrefix("."), !name.isEmpty else { continue }
            let dst = folder.appending(path: name)
            if fm.fileExists(atPath: dst.path) { continue }
            if !made { try fm.createDirectory(at: folder, withIntermediateDirectories: true); made = true }
            try ZipArchive.data(of: item, in: zip).write(to: dst, options: .atomic)
        }
    }

    /// Decodes project JSON of any known version.
    public static func decode(_ data: Data) throws -> Project {
        guard var dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProjectFileError.notAProject("Not a project file")
        }
        let version = dict["version"] as? Int ?? 1
        if version > Project.currentVersion { throw ProjectFileError.tooNew(version) }
        if version < 2 { dict = upgrade1to2(dict) }
        if version < 3 { dict = upgrade2to3(dict) }
        if version < 4 { dict = upgrade3to4(dict) }
        let upgraded = try JSONSerialization.data(withJSONObject: dict)
        return try JSONDecoder().decode(Project.self, from: upgraded)
    }

    /// Writes a project file (or bare JSON if `url` doesn't end in
    /// `.sundayloop`), replacing any file there in one step, so a failed save
    /// never leaves half a project. Images come from `assetsFrom`, the file the
    /// project was loaded from, which may be `url` itself: all of them from a
    /// project file, since undo may bring back a layer that used one (unused
    /// ones are removed by `ImageAssets.removeUnused` when there's no undo
    /// history), and only the ones it uses from a bare JSON file's `assets/`
    /// folder, which may be shared.
    public static func save(_ project: Project, to url: URL, thumbnailPNG: Data? = nil, assetsFrom: URL? = nil) throws {
        var folder: URL?, names: Set<String>?
        if let assetsFrom {
            folder = ImageAssets.folder(forProjectAt: assetsFrom)
            if isProjectFile(assetsFrom) {
                // Unpacked already if it was read in this session; if not, now.
                if FileManager.default.fileExists(atPath: assetsFrom.path), assetsFrom != url { _ = try load(from: assetsFrom) }
            } else {
                names = Set(project.images)
            }
        }
        try save(project, to: url, thumbnailPNG: thumbnailPNG, images: folder, only: names)
    }

    /// Writes a project file with the images in `folder` (those in `only`, or all).
    public static func save(_ project: Project, to url: URL, thumbnailPNG: Data?, images folder: URL?, only names: Set<String>?) throws {
        let json = try project.jsonData()
        guard isProjectFile(url) else {
            try json.write(to: url, options: .atomic)
            return
        }
        let fm = FileManager.default
        var entries = [ZipArchive.Entry(name: jsonName, data: json)]
        let working = ImageAssets.folder(forProjectAt: url)
        if let folder, let all = try? fm.contentsOfDirectory(atPath: folder.path) {
            let chosen = all.filter { !$0.hasPrefix(".") && (names?.contains($0) ?? true) }.sorted()
            for name in chosen {
                let file = folder.appending(path: name)
                entries.append(.init(name: "\(assetsName)/\(name)", data: try Data(contentsOf: file, options: .alwaysMapped)))
            }
            // The saved file's working folder has them too, so it renders as saved.
            if folder.standardizedFileURL != working.standardizedFileURL, !chosen.isEmpty {
                try fm.createDirectory(at: working, withIntermediateDirectories: true)
                try ImageAssets.share(Set(chosen), from: folder, to: working)
            }
        }
        if let thumbnailPNG { entries.append(.init(name: thumbnailName, data: thumbnailPNG)) }
        try ZipArchive.write(entries).write(to: url, options: .atomic)
    }

    // MARK: - Upgrades

    /// Version 4 gives every layer type the same position system as pictures:
    /// `x` 0 to 1 across from the left, `y` 0 to 1 up from the bottom.
    /// Before, gradients, rays and flares placed points in frame heights from
    /// the middle (`centerX`/`centerY`, `originX`/`originY`), and silk and
    /// aurora had `position`, frame heights up from the middle. Values are
    /// converted for a 16:9 frame, so the look is the same, and kept within
    /// the new ranges.
    static func upgrade3to4(_ old: [String: Any]) -> [String: Any] {
        var d = old
        d["version"] = 4
        let renames: [String: (x: String?, y: String)] = [
            "gradient": ("centerX", "centerY"), "rays": ("originX", "originY"),
            "flare": ("originX", "originY"), "aurora": (nil, "position"),
        ]
        let layers = old["layers"] as? [[String: Any]] ?? []
        d["layers"] = layers.map { layer -> [String: Any] in
            guard var content = layer["content"] as? [String: Any], let type = content["type"] as? String,
                  let keys = renames[type], var settings = content["settings"] as? [String: Any] else { return layer }
            func clamped(_ v: Double, _ id: String) -> Double {
                guard let spec = LayerTypes.find(type)?.param(id), case .number(let range, _) = spec.kind else { return v }
                return min(max(v, range.lowerBound), range.upperBound)
            }
            if let xKey = keys.x, let v = settings.removeValue(forKey: xKey) as? Double {
                settings["x"] = clamped(0.5 + v * 9 / 16, "x")
            }
            if let v = settings.removeValue(forKey: keys.y) as? Double {
                settings["y"] = clamped(0.5 + v, "y")
            }
            content["settings"] = settings
            var l = layer
            l["content"] = content
            return l
        }
        return d
    }

    /// Version 3 adds the project palette and final grade. Older layers keep
    /// their own colours and the grade is neutral, so they look the same.
    static func upgrade2to3(_ old: [String: Any]) -> [String: Any] {
        var d = old
        d["palette"] = Palettes.standard.colors.map(\.hex)
        d["grade"] = [String: Any]()
        d["version"] = 3
        return d
    }

    /// Version 1 (milestone 1) had a fixed `duration` and gradient `turns` per
    /// loop. Version 2 keeps the same look: the length is locked to the old
    /// duration and turns become a rotation speed that fits it exactly.
    static func upgrade1to2(_ old: [String: Any]) -> [String: Any] {
        var d = old
        let duration = old["duration"] as? Double ?? 20
        d.removeValue(forKey: "duration")
        d["loop"] = ["variety": Variety.balanced.rawValue, "lockedDuration": duration]
        d["version"] = 2
        let layers = old["layers"] as? [[String: Any]] ?? []
        d["layers"] = layers.map { layer -> [String: Any] in
            var l = layer
            l["isLocked"] = false
            // Swift's synthesized enum coding: {"gradient": {"_0": {...}}}.
            if let content = layer["content"] as? [String: Any], let (type, wrapped) = content.first,
               var settings = (wrapped as? [String: Any])?["_0"] as? [String: Any] {
                if type == "gradient" {
                    let turns = settings.removeValue(forKey: "turns") as? Int ?? 0
                    settings["rotationSpeed"] = Double(turns) * 360 / duration
                }
                l["content"] = ["type": type, "settings": settings]
            }
            return l
        }
        return d
    }
}
