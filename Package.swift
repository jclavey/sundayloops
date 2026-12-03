// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "SundayLoops",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "SundayLoops", targets: ["SundayLoops"]),
        .executable(name: "looptool", targets: ["looptool"]),
        .executable(name: "sundayloops-mcp", targets: ["sundayloops-mcp"]),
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
        .executableTarget(name: "SundayLoops", dependencies: ["LoopCore", "LoopRender", "LoopExport", "LoopAssistant"]),
        .executableTarget(name: "looptool", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
        // The AI assistant's tools, shared by the MCP server and the app.
        .target(name: "LoopAssistant", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
        .executableTarget(name: "sundayloops-mcp", dependencies: ["LoopAssistant", "LoopCore"]),
        .plugin(name: "MetalLibPlugin", capability: .buildTool()),
        .testTarget(name: "LoopCoreTests", dependencies: ["LoopCore"]),
        .testTarget(name: "LoopRenderTests", dependencies: ["LoopCore", "LoopRender"]),
        .testTarget(name: "LoopExportTests", dependencies: ["LoopCore", "LoopRender", "LoopExport"]),
        .testTarget(name: "LoopAssistantTests", dependencies: ["LoopAssistant", "LoopCore", "LoopRender"]),
    ],
    swiftLanguageModes: [.v5]
)
