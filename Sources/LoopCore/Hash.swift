/// Integer hashing used for all randomness. The shaders use the same
/// functions (`Shaders/Common.h`); a test checks that GPU and CPU agree.
/// Never use `sin()`-based hashes: they differ between GPUs.
public enum LoopHash {
    @inline(__always)
    public static func mix(_ v: UInt32) -> UInt32 {
        // "lowbias32" by Chris Wellons.
        var x = v
        x ^= x >> 16
        x = x &* 0x7FEB_352D
        x ^= x >> 15
        x = x &* 0x846C_A68B
        x ^= x >> 16
        return x
    }

    public static func hash(_ a: UInt32, _ b: UInt32) -> UInt32 {
        mix(mix(a) ^ b)
    }

    public static func hash(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt32 {
        mix(hash(a, b) ^ c)
    }

    public static func hash(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) -> UInt32 {
        mix(hash(a, b, c) ^ d)
    }

    /// Uniform value in [0, 1).
    public static func unit(_ h: UInt32) -> Double {
        Double(h >> 8) / 16_777_216.0
    }
}
