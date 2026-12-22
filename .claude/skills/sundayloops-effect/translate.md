# From GLSL/ShaderToy to a SundayLoops kernel

The technique files and most shaders online are GLSL fragment shaders run by `iTime`. A SundayLoops kernel is a WGSL compute shader run by `phase`. Treat the GLSL as maths to understand, then write the kernel in the style of the existing ones. Don't paste. The code in the app is public, and pasted snippets carry someone else's copyright (see the README for licences).

| GLSL / ShaderToy | SundayLoops WGSL |
|---|---|
| `void mainImage(out vec4 fragColor, in vec2 fragCoord)` | `@compute @workgroup_size(16, 16) fn layer_<id>(@builtin(global_invocation_id) id: vec3u)`, then `if (outside(gid)) { return; }` |
| `uv = (2.0*fragCoord - iResolution.xy) / iResolution.y` (−1..1 vertically) | `p = frame_pos(gid, u.size)`: frame heights, centre origin, y up, so −0.5..0.5 vertically. **Half the GLSL scale**: multiply GLSL lengths by 0.5 |
| `fragCoord / iResolution.xy` (0..1) | `vec2f(p.x * u.size.y / u.size.x + 0.5, p.y + 0.5)`, or work in frame heights |
| A user position | settings `x`, `y` and `setting_pos(m.x, m.y, u.size)` |
| `iTime` | **Nothing directly.** `fract(m.loopCycles * u.phase)` (continuous) or `wander_circle(m.wanderRadius, u.phase)` in noise (wander). See `loops.md` |
| `sin(iTime * k)` | `sin_turns(fract(k * loopCycles * phase))` with whole `k` |
| `fract(sin(dot(p, …)) * 43758.5453)`, any `sin` hash | `hunit(hash3(bitcast<u32>(i.x), bitcast<u32>(i.y), u.seed))` on integer cell coordinates `let i = vec2i(floor(q));` |
| `hash22(p)` (two randoms) | `vec2f(hunit(hash3(x, y, u.seed)), hunit(hash3(x, y, u.seed ^ 0x9e3779b9u)))`: one hash call per value, each with a different last input |
| `noise(vec3(p, iTime))`, `fbm(p + iTime)` | `noise4(vec4f(p, circle), seed)` / `fbm4(…)` with `circle = wander_circle(r, phase)` |
| `texture(iChannel0, …)` noise texture | Procedural noise (no texture inputs except image settings) |
| `iChannel` as a feedback buffer, `iFrame` | **Not possible.** No state between frames. Find a stateless form or drop the effect |
| `iMouse` | A setting (position, angle) |
| `smoothstep(a, b, x)` with `a > b` | `sstep(a, b, x)` (WGSL's is undefined then) |
| `mod(x, y)` (floored) | `x - y * floor(x / y)`. WGSL `%` truncates for floats and ints |
| `atan(y, x)` | `atan2(y, x)` |
| `mix`, `clamp`, `fract`, `length`, `dot` | Same names. `saturate(x)` for `clamp(x, 0, 1)` |
| `vec3 x = vec3(1.0)` | `let x = vec3f(1.0);` (`var` if reassigned) |
| `mat2(c, -s, s, c)` | `mat2x2f(c, -s, s, c)`: same argument order (both column-major) |
| `#define N 8` / `const` | `const N: u32 = 8u;` |
| Sampling a texture between pixels in a modifier | Bilinear by hand from four `textureLoad(src, …)` (`rgba32float` isn't filterable everywhere) |
| Colours as RGB literals | The palette setting: Oklab array, `palette_oklab`, `oklab_to_srgb`. Output to `composite` is display-encoded sRGB |
| Tone mapping, gamma at the end | None. The grade and output passes do that. Keep values 0..1 |
| Bloom | The grade has bloom. Don't fake halos for it, though a type may have its own glow |
| Ray marching 128 steps, 6-octave FBM | Too slow for 1080p on the Intel GPU and for export. Aim for ≤ 4 octaves and ≤ 16–32 steps, and measure with `bench` |

## Reading a technique file

1. Find the core idea (the distance function, the warp, the cell search) and note the constants that matter.
2. Decide where time enters and turn it into a cycle or the wander circle.
3. Replace every random function with the integer hash and seed.
4. Rescale lengths into frame heights and make the user-facing sizes settings.
5. Write it like the existing kernels: short comments about what it draws and how it loops.
