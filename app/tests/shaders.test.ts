// Every layer type's declaration against its kernel, by the Swift app's rules
// (LayerParams.problems, checked by layerTypesMatchTheirShaders): every
// member of the settings struct is a setting, a colours count, or the member
// for the type's motion; every setting reaches the shader (images as
// textures named after the setting); and the scene fills every member. The
// renderer fills the struct by name, so a misspelt member would otherwise
// only show as a wrong picture. Compiling the WGSL needs a GPU: check mode
// does that.

import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { layerTypes, type LayerType, type MotionSpec } from "../src/core/declarations";
import { typeMotions } from "../src/core/content";
import { newLayer, newProject } from "../src/core/project";
import { buildScene } from "../src/core/scene";
import { loopPlan } from "../src/core/solver";
import { pack, settingsLayout } from "../src/render/wgsl";

const shaders = join(__dirname, "..", "public", "shaders");
/** Textures a kernel declares that aren't images from settings: the mip-blend table (common.wgsl). */
const builtInTextures = new Set(["mipBlend"]);

/** The member a motion's speed reaches the shader through. */
function motionMember(m: MotionSpec): string | undefined {
  switch (m.style) {
    case "continuous": return "loopCycles";
    case "wander": return "wanderRadius";
    case "lifetimes": return m.speed;
    default: return undefined;
  }
}

function problems(type: LayerType, code: string): string[] {
  const out: string[] = [];
  const layout = settingsLayout(code);
  const param = (id: string) => type.params.find((p) => p.id === id);
  const used = new Set<string>();
  // A choice can give a type another motion (Sprites' Movement): the kernel serves them all.
  const motions = typeMotions(type);
  const styles = new Set(motions.map((m) => m.style));
  for (const m of layout.members) {
    const spec = param(m.name);
    if (spec) {
      used.add(spec.id);
      if (spec.type.kind === "colors") {
        if (!m.count || m.type !== "vec4f") out.push(`${m.name}: colours need an array of vec4f`);
        else if (m.count < spec.type.max) out.push(`${m.name}: shader has ${m.count} colours, declaration allows ${spec.type.max}`);
      } else if (spec.type.kind === "image") out.push(`${m.name}: images are textures, not struct members`);
      else if (m.count) out.push(`${m.name}: only colours can fill an array`);
    } else if (m.name.endsWith("Count") && param(m.name.slice(0, -5))?.type.kind === "colors") {
      if (m.type !== "u32") out.push(`${m.name} must be u32`);
    } else if (m.name === "loopCycles") {
      if (!styles.has("continuous")) out.push("loopCycles needs continuous motion");
    } else if (m.name === "wanderRadius") {
      if (!styles.has("wander")) out.push("wanderRadius needs wander motion");
    } else out.push(`${m.name}: no setting of that name`);
  }
  for (const [, name] of code.matchAll(/@group\(0\)\s*@binding\(\d+\)\s*var\s+(\w+)\s*:\s*texture_2d<f32>/g)) {
    if (name === "src" || builtInTextures.has(name)) continue;
    const spec = param(name);
    if (!spec) out.push(`${name}: texture with no image setting of that name`);
    else if (spec.type.kind !== "image") out.push(`${name}: texture for a setting that isn't an image`);
    else used.add(spec.id);
  }
  const speed = "speed" in type.motion ? type.motion.speed : undefined;
  for (const m of motions) if (("speed" in m ? m.speed : undefined) !== speed) out.push(`every motion must use the same speed setting (${speed})`);
  for (const p of type.params) if (!used.has(p.id) && p.id !== speed) out.push(`${p.id}: setting doesn't reach the shader`);
  for (const m of motions) {
    const needed = motionMember(m);
    if (speed && needed && !layout.members.some((x) => x.name === needed)) {
      out.push(`${speed}: motion speed doesn't reach the shader (no ${needed})`);
    }
  }
  return out;
}

describe.each(layerTypes.map((t) => [t.id, t] as const))("%s", (id, type) => {
  const code = readFileSync(join(shaders, `layer-${id}.wgsl`), "utf8");

  test("its kernel is the declared shader", () => {
    expect(code).toMatch(new RegExp(`@compute[^\\n]*\\n\\s*fn\\s+${type.shader}\\s*\\(`));
  });

  test("its settings and the kernel's struct match", () => {
    expect(problems(type, code)).toEqual([]);
  });

  test("the scene fills every member", () => {
    // With an image wherever one's needed: a layer without isn't drawn.
    const l = newLayer(type);
    const params = { ...l.content.params };
    for (const p of type.params) if (p.type.kind === "image") params[p.id] = "sample.png";
    const project = newProject("Check", [{ ...l, content: { ...l.content, params } }]);
    const [layer] = buildScene(project, loopPlan(project)).layers;
    expect(pack(settingsLayout(code), layer.values).problems).toEqual([]);
  });
});

test("the check finds a misspelt member and a setting that doesn't reach the shader", () => {
  const type = layerTypes.find((t) => t.id === "snow")!;
  const code = readFileSync(join(shaders, "layer-snow.wgsl"), "utf8").replace(/\bsway: f32/, "swya: f32");
  expect(problems(type, code)).toEqual(["swya: no setting of that name", "sway: setting doesn't reach the shader"]);
});

test("a kernel with Windows line endings reads the same", () => {
  const code = readFileSync(join(shaders, "layer-snow.wgsl"), "utf8").replaceAll("\r\n", "\n");
  expect(settingsLayout(code.replaceAll("\n", "\r\n"))).toEqual(settingsLayout(code));
});
