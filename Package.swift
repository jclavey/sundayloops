// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "SundayLoops",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "SundayLoops", targets: ["SundayLoops"]),
        .executable(name: "looptool", targets: ["looptool"]),
    ],
    targets: [
        .target(name: "LoopCore"),
        .target(
            name: "LoopRender",
            dependencies: ["LoopCore"],
            exclude: ["Shaders"],
            plugins: ["MetalLibPlugin"]
        ),
        .target(name: "LoopExport", dependencies: ["LoopCore", "LoopRender"]),
        .executableTarget(name: "SundayLoops", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
        .executableTarget(name: "looptool", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
        .plugin(name: "MetalLibPlugin", capability: .buildTool()),
        .testTarget(name: "LoopCoreTests", dependencies: ["LoopCore"]),
        .testTarget(name: "LoopRenderTests", dependencies: ["LoopCore", "LoopRender"]),
        .testTarget(name: "LoopExportTests", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
    ],
    swiftLanguageModes: [.v5]
)
