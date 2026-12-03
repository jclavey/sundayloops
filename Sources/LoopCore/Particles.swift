import Foundation

// Settings shared by the particle layer types. Each type picks the ones it
// uses, with its own defaults (and ranges, where they differ), and its kernel
// passes them to the particle core (`Shaders/Particles.h`) along with any it
// fixes itself. The ids here are the shader struct member names.
//
// How particles loop (see `Particles.h` for the detail):
// - Flow (continuous motion): the field travels and wraps, whole cycles per loop.
// - Lifetimes (lifetimes motion): particles drift while they live, then fade
//   and come back somewhere else; a whole number of lifetimes per loop.
// - A type with continuous motion can also give its particles lifetimes,
//   which hides the repeat in a field that travels only a short way per loop.
// - Sway and twinkle run a whole number of cycles per loop.

public enum ParticleSettings {
    /// Following the palette, particles take its lightest colours.
    public static func colors(_ hex: [String], max: Int = 4, label: String = "Colours", palette: PalettePick = .lightest(2)) -> ParamSpec {
        ParamSpec("colors", label, .colors(min: 1, max: max), default: .colors(hex.map { RGB(hex: $0)! }),
                  group: "Colours", palette: palette)
    }

    /// Particles per square frame height, counting every depth. A 16:9 frame
    /// is 1.78 square frame heights.
    public static func density(_ value: Double, range: ClosedRange<Double> = 5...400) -> ParamSpec {
        ParamSpec("density", "Density", .number(range: range, format: "%.0f"), default: .number(value),
                  group: "Particles")
    }

    /// Average radius of the nearest particles, in frame heights.
    public static func size(_ value: Double, range: ClosedRange<Double> = 0.002...0.03) -> ParamSpec {
        ParamSpec("size", "Size", .number(range: range, format: "%.3f"), default: .number(value), group: "Particles")
    }

    /// 0: all the same size; 1: from a fifth of the size to nearly twice it.
    public static func sizeVariety(_ value: Double) -> ParamSpec {
        ParamSpec("sizeVariety", "Size variety", .number(range: 0...1, format: "%.2f"), default: .number(value),
                  group: "Particles")
    }

    /// 0: flat; 1: far particles are a third the size, slower and dimmer.
    public static func depth(_ value: Double) -> ParamSpec {
        ParamSpec("depth", "Depth", .number(range: 0...1, format: "%.2f"), default: .number(value),
                  group: "Particles")
    }

    /// Direction of travel in degrees; 0 runs left to right, 90 upwards.
    public static func direction(_ value: Double) -> ParamSpec {
        ParamSpec("angle", "Direction", .number(range: 0...360, format: "%.0f°"), default: .number(value),
                  group: "Particles")
    }

    /// Side-to-side drift, in frame heights, for the nearest particles.
    public static func sway(_ value: Double, range: ClosedRange<Double> = 0...0.08) -> ParamSpec {
        ParamSpec("sway", "Sway", .number(range: range, format: "%.3f"), default: .number(value), group: "Particles")
    }

    /// How much brightness flickers: 0 steady, 1 down to nothing.
    public static func twinkle(_ value: Double, label: String = "Twinkle") -> ParamSpec {
        ParamSpec("twinkle", label, .number(range: 0...1, format: "%.2f"), default: .number(value),
                  group: "Particles")
    }

    /// Average lifetime in seconds. Each particle lives a whole number of
    /// lifetimes per loop, so the actual lifetime varies a little with the length.
    public static func lifetime(_ value: Double, range: ClosedRange<Double> = 1...10, group: String) -> ParamSpec {
        ParamSpec("lifetime", "Lifetime", .number(range: range, format: "%.1fs"), default: .number(value),
                  group: group)
    }
}
