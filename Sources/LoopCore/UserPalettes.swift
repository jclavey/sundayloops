import Foundation

/// The user's own named palettes ("CCD Christmas 2026"), one small JSON file
/// each in Application Support/SundayLoops/Palettes, shared by the app and
/// the MCP server; and the palette new projects start with.
public struct UserPalettes: Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    public static var standard: UserPalettes {
        UserPalettes(folder: URL.applicationSupportDirectory.appending(path: AppInfo.name).appending(path: "Palettes"))
    }

    public static let group = "Yours"
    static let idPrefix = "user/"
    static let newProjectsFile = "new-projects.json"

    private struct Stored: Codable {
        var name: String
        var colors: [RGB]
    }

    /// Saved palettes, by name. Files that can't be read, or have the wrong
    /// number of colours, are skipped.
    public func list() -> [NamedPalette] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != Self.newProjectsFile }
            .compactMap { url -> NamedPalette? in
                guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Stored.self, from: data),
                      Palettes.count.contains(s.colors.count) else { return nil }
                let name = url.deletingPathExtension().lastPathComponent
                return NamedPalette(id: Self.idPrefix + name, name: name, group: Self.group, colors: s.colors)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Every palette: built-in, then the user's.
    public func all() -> [NamedPalette] { Palettes.builtIn + list() }

    /// A palette by id, or by name (case ignored), built-in or saved.
    public func find(_ key: String) -> NamedPalette? {
        let everything = all()
        return everything.first { $0.id == key }
            ?? everything.first { $0.name.compare(key, options: [.caseInsensitive]) == .orderedSame }
    }

    /// Saves a palette under a name. Refuses to replace one with the same
    /// name unless `replace`, and refuses a built-in palette's name.
    @discardableResult
    public func save(name: String, colors: [RGB], replace: Bool = false) throws -> NamedPalette {
        let clean = UserPresets.fileName(name)
        guard !clean.isEmpty else { throw PresetError("A palette needs a name") }
        guard Palettes.count.contains(colors.count) else {
            throw PresetError("A palette has \(Palettes.count.lowerBound) to \(Palettes.count.upperBound) colours; got \(colors.count)")
        }
        if let b = Palettes.builtIn.first(where: { $0.name.compare(clean, options: [.caseInsensitive]) == .orderedSame }) {
            throw PresetError("“\(b.name)” is a built-in palette; choose another name")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(clean).json")
        if FileManager.default.fileExists(atPath: url.path) && !replace {
            throw PresetError("There's already a palette called “\(clean)”")
        }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(Stored(name: clean, colors: colors)).write(to: url, options: .atomic)
        return NamedPalette(id: Self.idPrefix + clean, name: clean, group: Self.group, colors: colors)
    }

    /// Moves a saved palette to the Trash, so it can be put back.
    public func delete(_ palette: NamedPalette) throws {
        guard palette.id.hasPrefix(Self.idPrefix) else { throw PresetError("Built-in palettes can't be deleted") }
        let url = folder.appending(path: "\(palette.name).json")
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    // MARK: New projects

    private struct NewProjects: Codable { var palette: String }

    /// The id of the palette new projects start with, if one is chosen.
    public var newProjectPaletteID: String? {
        guard let data = try? Data(contentsOf: folder.appending(path: Self.newProjectsFile)) else { return nil }
        return (try? JSONDecoder().decode(NewProjects.self, from: data))?.palette
    }

    /// Chooses the palette new projects start with (an id), or nil for the standard one.
    public func setNewProjectPalette(_ id: String?) throws {
        let url = folder.appending(path: Self.newProjectsFile)
        guard let id else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(NewProjects(palette: id)).write(to: url, options: .atomic)
    }

    /// The palette new projects start with: the chosen one, if it still
    /// exists; otherwise nil (the standard palette).
    public var newProjectPalette: NamedPalette? {
        newProjectPaletteID.flatMap { id in all().first { $0.id == id } }
    }
}
