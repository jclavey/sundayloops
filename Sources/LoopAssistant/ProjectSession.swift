import Foundation
import LoopCore

/// The project the assistant's tools work on. With the app closed it's a
/// file (`FileSession`); with the app running it will be the app's open
/// document, so changes show in the preview and undo as one step.
public protocol ProjectSession: AnyObject {
    /// The project file, if it has one.
    var fileURL: URL? { get }
    /// The project's images, for rendering and checking image settings.
    var assetFolder: URL? { get }
    /// The project as it is now.
    func current() throws -> Project
    /// Replaces `before` (as `current()` gave it) with a checked change, as
    /// one step named `action` for undo ("Add Snow"). Refused if the project
    /// has changed since `before` was read, so an edit made meanwhile, in the
    /// app or by hand, is never lost.
    func commit(_ project: Project, replacing before: Project?, action: String) throws
    /// Copies an image into the project's assets and returns its file name.
    func importImage(_ url: URL) throws -> String
}

/// A `.sundayloop` project file (or bare project JSON) on disk, edited with the app
/// closed. The file is read afresh for each request, so edits made in
/// between (by hand, or by the app) aren't lost, and written after each change.
public final class FileSession: ProjectSession {
    public let url: URL
    /// Renders the thumbnail stored in a project file.
    let thumbnail: (Project) -> Data?

    public var fileURL: URL? { url }
    public var assetFolder: URL? { ImageAssets.folder(forProjectAt: url) }

    public init(url: URL, thumbnail: @escaping (Project) -> Data? = { _ in nil }) {
        self.url = url; self.thumbnail = thumbnail
    }

    public func current() throws -> Project { try Project.load(from: url) }

    public func commit(_ project: Project, replacing before: Project?, action: String) throws {
        if let before, (try? current()) != before { throw ToolError.changedMeanwhile }
        let thumb = ProjectFile.isProjectFile(url) ? thumbnail(project) : nil
        let exists = FileManager.default.fileExists(atPath: url.path)
        try ProjectFile.save(project, to: url, thumbnailPNG: thumb, assetsFrom: exists ? url : nil)
    }

    public func importImage(_ source: URL) throws -> String {
        guard let folder = assetFolder else { throw ToolError("This project has no assets folder") }
        return try ImageAssets.importImage(from: source, into: folder)
    }
}

/// A tool request that can't be done, with the reason.
public struct ToolError: Error, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }

    public static let changedMeanwhile = ToolError("Not changed: the project changed while this was being checked (edited in the app, or the file by something else). Use get_project to see it as it is now, then try again.")
}
