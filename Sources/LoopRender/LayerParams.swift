import Foundation
import LoopCore
import Metal

/// The layout of a layer kernel's settings struct (`[[buffer(1)]]`), read
/// from Metal's reflection data. Settings are written into it by name, so
/// there's no Swift copy of each shader struct to keep in step.
///
/// Members are filled like this:
/// - a setting with the member's name: numbers as `float` (or `int`/`uint`),
///   choices as `uint` (index in the declared list), toggles as `uint`;
/// - a colours setting: `float4 <id>[n]` in Oklab, and `uint <id>Count`;
/// - `float loopCycles`: whole cycles per loop, signed (continuous motion);
/// - `float wanderRadius`: the wander circle's radius (wander motion).
///
/// Lifetimes motion has no extra member: its speed is a setting like any other.
///
/// Image settings aren't in the struct: each is a texture argument of the
/// kernel named after the setting, at index 2 or above (see `textures`).
struct ParamLayout {
    enum Scalar { case float, int, uint }

    enum Slot {
        case scalar(Scalar)
        case float4Array(Int)
    }

    struct Member {
        var name: String
        var offset: Int
        var slot: Slot
    }

    var size: Int
    var members: [Member]
    /// Texture arguments at index 2 and above, by name: one per image setting.
    var textures: [(name: String, index: Int)] = []

    init(size: Int, members: [Member], textures: [(name: String, index: Int)] = []) {
        self.size = size
        self.members = members
        self.textures = textures
    }

    /// Reads the struct bound at buffer index 1 from a pipeline's reflection.
    init?(reflection: MTLComputePipelineReflection) throws {
        guard let binding = reflection.bindings.first(where: { $0.index == 1 && $0.type == .buffer }) as? MTLBufferBinding,
              let st = binding.bufferStructType else { return nil }
        size = binding.bufferDataSize
        textures = reflection.bindings.filter { $0.type == .texture && $0.index >= 2 }.map { ($0.name, $0.index) }
        members = try st.members.map { m in
            let slot: Slot
            switch m.dataType {
            case .float: slot = .scalar(.float)
            case .int: slot = .scalar(.int)
            case .uint: slot = .scalar(.uint)
            case .array:
                guard let a = m.arrayType(), a.elementType == .float4 else {
                    throw RenderError.setup("Layer parameter \(m.name): only float4 arrays are supported")
                }
                slot = .float4Array(a.arrayLength)
            default:
                throw RenderError.setup("Layer parameter \(m.name): unsupported type \(m.dataType.rawValue)")
            }
            return Member(name: m.name, offset: m.offset, slot: slot)
        }
    }

    // MARK: - Checks

    /// Mismatches between a layer type's declaration and its kernel's struct.
    /// Empty when every member is filled and every setting reaches the shader.
    func problems(for type: LayerType) -> [String] {
        var out: [String] = []
        var used = Set<String>()
        for m in members {
            if let spec = type.param(m.name) {
                used.insert(spec.id)
                switch (spec.kind, m.slot) {
                case (.colors(_, let max), .float4Array(let n)):
                    if n < max { out.append("\(m.name): shader has \(n) colours, declaration allows \(max)") }
                case (.colors, _): out.append("\(m.name): colours need a float4 array")
                case (_, .float4Array): out.append("\(m.name): only colours can fill an array")
                default: break
                }
            } else if m.name.hasSuffix("Count"), let spec = type.param(String(m.name.dropLast(5))),
                      case .colors = spec.kind {
                guard case .scalar(.uint) = m.slot else { out.append("\(m.name) must be uint"); continue }
            } else if m.name == "loopCycles" {
                guard case .continuous = type.motion else { out.append("loopCycles needs continuous motion"); continue }
            } else if m.name == "wanderRadius" {
                guard case .wander = type.motion else { out.append("wanderRadius needs wander motion"); continue }
            } else {
                out.append("\(m.name): no setting of that name")
            }
        }
        for t in textures {
            if let spec = type.param(t.name) {
                if spec.kind == .image { used.insert(spec.id) } else { out.append("\(t.name): texture for a setting that isn't an image") }
            } else {
                out.append("\(t.name): texture with no image setting of that name")
            }
        }
        for m in members where type.param(m.name)?.kind == .image {
            out.append("\(m.name): images are texture arguments, not struct members")
        }
        let motionParam = type.motion.speedParamID
        for p in type.params where !used.contains(p.id) && p.id != motionParam {
            out.append("\(p.id): setting doesn't reach the shader")
        }
        // The speed reaches the shader through the member for its motion.
        let needed: String? = {
            switch type.motion {
            case .none: nil
            case .continuous: "loopCycles"
            case .wander: "wanderRadius"
            case .lifetimes(let speed): speed
            }
        }()
        if let s = motionParam, let needed, !members.contains(where: { $0.name == needed }) {
            out.append("\(s): motion speed doesn't reach the shader (no \(needed))")
        }
        return out
    }

    // MARK: - Packing

    func pack(_ content: LayerContent, cycles: Int, duration: Double) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(size, 16))
        func put<T>(_ value: T, at offset: Int) {
            withUnsafeBytes(of: value) { src in
                for (i, b) in src.enumerated() where offset + i < bytes.count { bytes[offset + i] = b }
            }
        }
        func putScalar(_ v: Double, _ s: Scalar, at offset: Int) {
            switch s {
            case .float: put(Float(v), at: offset)
            case .int: put(Int32(v.rounded()), at: offset)
            case .uint: put(UInt32(max(0, v.rounded())), at: offset)
            }
        }
        let type = content.type
        for m in members {
            switch m.slot {
            case .float4Array(let n):
                let cs = Self.oklab(content.colors(m.name))
                for (i, c) in cs.prefix(n).enumerated() { put(c, at: m.offset + i * 16) }
            case .scalar(let s):
                if let spec = type.param(m.name) {
                    switch spec.kind {
                    case .number, .signedSpeed: putScalar(content.number(m.name), s, at: m.offset)
                    case .choice(let choices):
                        let i = choices.firstIndex { $0.id == content.choice(m.name) } ?? 0
                        putScalar(Double(i), s, at: m.offset)
                    case .toggle: putScalar(content.toggle(m.name) ? 1 : 0, s, at: m.offset)
                    case .colors, .image: break
                    }
                } else if m.name.hasSuffix("Count") {
                    // As many as are written: at least two (see `oklab`).
                    putScalar(Double(Self.oklab(content.colors(String(m.name.dropLast(5)))).count), s, at: m.offset)
                } else if m.name == "loopCycles" {
                    putScalar(Double(content.signedCycles(cycles)), s, at: m.offset)
                } else if m.name == "wanderRadius", case .wander(let speed) = type.motion {
                    putScalar(Wander.radius(speed: content.number(speed), duration: duration), s, at: m.offset)
                }
            }
        }
        return bytes
    }

    /// Palette colours in Oklab (w unused). At least two, so lookups always have a pair.
    static func oklab(_ colors: [RGB]) -> [SIMD4<Float>] {
        var cs = colors.isEmpty ? [RGB(0, 0, 0)] : colors
        if cs.count == 1 { cs.append(cs[0]) }
        return cs.map { c in
            let l = Oklab.fromRGB(c)
            return SIMD4(Float(l.x), Float(l.y), Float(l.z), 0)
        }
    }
}
