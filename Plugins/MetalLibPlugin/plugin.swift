import Foundation
import PackagePlugin

/// Compiles every `.metal` file in the target's `Shaders` folder into one
/// `LoopShaders.metallib` at build time, so shader errors fail the build.
/// The output is bundled as a resource of the target.
@main
struct MetalLibPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let shaderDir = target.directoryURL.appending(path: "Shaders")
        let files = try FileManager.default.contentsOfDirectory(at: shaderDir, includingPropertiesForKeys: nil)
        let sources = files.filter { $0.pathExtension == "metal" }.sorted { $0.path < $1.path }
        let headers = files.filter { $0.pathExtension == "h" }
        guard !sources.isEmpty else { return [] }

        let work = context.pluginWorkDirectoryURL
        let output = work.appending(path: "LoopShaders.metallib")
        var args = [
            "metal",
            "-std=metal3.1",
            "-mmacosx-version-min=15.0",
            "-Werror",
            "-I", shaderDir.path,
            "-fmodules-cache-path=\(work.appending(path: "ModuleCache").path)",
            "-o", output.path,
        ]
        args += sources.map(\.path)

        return [
            .buildCommand(
                displayName: "Compiling Metal shaders for \(target.name)",
                executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: args,
                environment: ["TMPDIR": work.path],
                inputFiles: sources + headers,
                outputFiles: [output]
            )
        ]
    }
}
