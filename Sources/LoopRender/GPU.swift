import Foundation
import Metal

public enum GPU {
    /// The discrete GPU if there is one. On the Intel MacBook Pro this is
    /// the AMD Radeon; the Intel GPU is about 7x slower. Apple Silicon Macs
    /// have one GPU, which is never "low power".
    public static func preferredDevice() -> MTLDevice? {
        let all = MTLCopyAllDevices()
        return all.first { !$0.isLowPower && !$0.isHeadless && !$0.isRemovable }
            ?? all.first { !$0.isLowPower }
            ?? MTLCreateSystemDefaultDevice()
    }

    /// True when only a low-power (integrated) GPU is available on a Mac that
    /// normally has a faster one. The app warns when this happens.
    public static func isSlowGPU(_ device: MTLDevice) -> Bool {
        device.isLowPower
    }
}

enum ShaderLibrary {
    static let bundleName = "SundayLoops_LoopRender.bundle"
    static let fileName = "LoopShaders.metallib"

    /// Looks inside the app's Resources folder first (a resource bundle in the
    /// root of a .app breaks code signing), then next to the executable, then
    /// SwiftPM's own accessor (tests).
    static func url() -> URL? {
        var dirs: [URL] = []
        if let r = Bundle.main.resourceURL { dirs.append(r) }
        dirs.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL { dirs.append(exe.deletingLastPathComponent()) }
        for d in dirs {
            let u = d.appending(path: bundleName).appending(path: fileName)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return Bundle.module.url(forResource: "LoopShaders", withExtension: "metallib")
    }
}
