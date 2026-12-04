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

/// The `.mbg` project package: a folder that macOS shows as one file.
///
///     Advent Glow.mbg/
///       project.json     version, palette, layers, loop and export settings
///       assets/          copies of imported images and sprites
///       thumbnail.png
///
/// Files from older versions are upgraded when read. Bare `project.json`
/// files (as in `Examples/`) can be read and written too.
public enum ProjectFile {
    public static let fileExtension = "mbg"
    public static let typeIdentifier = AppInfo.bundleIdentifier + ".project"
    static let jsonName = "project.json"
    static let assetsName = "assets"
    static let thumbnailName = "thumbnail.png"

    public static func isPackage(_ url: URL) -> Bool { url.pathExtension.lowercased() == fileExtension }

    /// Where a package keeps its thumbnail (written on save; may be missing).
    public static func thumbnailURL(forProjectAt url: URL) -> URL? {
        isPackage(url) ? url.appending(path: thumbnailName) : nil
    }

    public static func load(from url: URL) throws -> Project {
        let jsonURL = isPackage(url) ? url.appending(path: jsonName) : url
        return try decode(Data(contentsOf: jsonURL))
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

    /// Writes a package (or bare JSON if `url` doesn't end in `.mbg`).
    /// The package is built beside the destination and then swapped in, so a
    /// failed save never leaves a half-written project. Images are hard-linked
    /// rather than copied where the disk allows, so saving costs no more with
    /// large images (they never change once imported). Assets are carried over
    /// from `assetsFrom`, the project the project was loaded from, which may be
    /// `url` itself (for a bare JSON file, the `assets/` folder beside it).
    public static func save(_ project: Project, to url: URL, thumbnailPNG: Data? = nil, assetsFrom: URL? = nil) throws {
        let fm = FileManager.default
        let json = try project.jsonData()
        guard isPackage(url) else {
            try json.write(to: url, options: .atomic)
            return
        }
        let parent = url.deletingLastPathComponent()
        let staging = parent.appending(path: ".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).\(fileExtension)")
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        try json.write(to: staging.appending(path: jsonName))
        let assets = staging.appending(path: assetsName)
        try fm.createDirectory(at: assets, withIntermediateDirectories: false)
        if let assetsFrom {
            // From a package: all its images, since undo may bring back a layer
            // that used one (unused ones are removed by `ImageAssets.removeUnused`
            // when there's no undo history). From a bare JSON file: only the
            // images it uses, since its assets folder may be shared.
            let names = isPackage(assetsFrom) ? nil : Set(project.images)
            try ImageAssets.share(names, from: ImageAssets.folder(forProjectAt: assetsFrom), to: assets)
        }
        if let thumbnailPNG { try thumbnailPNG.write(to: staging.appending(path: thumbnailName)) }

        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: url)
        }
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
