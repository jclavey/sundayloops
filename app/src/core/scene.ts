// What the renderer needs for one frame: each visible layer's shader values
// by name, as LoopRender's ParamLayout.pack fills them (and `looptool scene`
// writes them for the WebGPU spike). Kept separate from the renderer, so it
// can be tested against Swift without a GPU.

import { oklab, parseHex, pickColors, srgbToLinear } from "./color";
import { choice, image, imageNeeded, isVisible, layerMotion, number, signedCycles, toggle, colors as contentColors } from "./content";
import { blendIndex } from "./declarations";
import { renderContent, type Grade, type Project } from "./project";
import type { LoopPlan } from "./solver";

export type ShaderValue = number | string | number[][];

export interface SceneLayer {
  type: string;
  shader: string;
  name: string;
  opacity: number;
  blendMode: number;
  seed: number;
  isBackground: number;
  values: Record<string, ShaderValue>;
}

/** The grade pass's values, as Renderer.encode fills GradeUniforms; null when the grade changes nothing. */
export interface SceneGrade {
  tint: number[];            // Oklab, w unused
  vignetteColor: number[];   // linear sRGB, w unused
  brightness: number;
  contrast: number;
  saturation: number;
  tintAmount: number;
  vignette: number;
  textSafeAmount: number;
  textSafeArea: number;      // 0 off, 1 centre, 2 lower third
  /** Only when bloom is on (so grades match Swift's values exactly otherwise): gain on the bloom image, and its blur in frame heights. */
  bloom?: number;
  bloomSigma?: number;
}

export interface Scene { duration: number; fps: number; frameCount: number; layers: SceneLayer[]; grade: SceneGrade | null }

const dimsText = (g: Grade) => g.textSafe !== "off" && g.textSafeAmount > 0;

export function isNeutral(g: Grade): boolean {
  return g.brightness === 0 && g.contrast === 0 && g.saturation === 0 && g.tintAmount === 0 && g.vignette === 0 && g.bloom === 0 && !dimsText(g);
}

/** Bloom's gain for an amount of 0 to 1, and its blur in frame heights for a size of 0 to 1. */
export const bloomGain = (amount: number) => 2.5 * Math.min(Math.max(amount, 0), 1);
export const bloomSigma = (size: number) => 0.008 + 0.06 * Math.min(Math.max(size, 0), 1);

export function sceneGrade(g: Grade, palette: readonly string[]): SceneGrade | null {
  if (isNeutral(g)) return null;
  // The palette's darkest (Grade.vignetteRGB).
  const vc = g.vignetteColor === "palette" ? (pickColors({ pick: "darkest", n: 1 }, [...palette], 1, 1)[0] ?? "#000000") : g.vignetteColor;
  const v = parseHex(vc) ?? { r: 0, g: 0, b: 0 };
  return {
    tint: [...oklab(parseHex(g.tint) ?? { r: 0, g: 0, b: 0 }), 0],
    vignetteColor: [srgbToLinear(v.r), srgbToLinear(v.g), srgbToLinear(v.b), 0],
    brightness: g.brightness, contrast: g.contrast, saturation: g.saturation, tintAmount: g.tintAmount, vignette: g.vignette,
    textSafeAmount: dimsText(g) ? g.textSafeAmount : 0,
    textSafeArea: { off: 0, centre: 1, lowerThird: 2 }[g.textSafe],
    ...(g.bloom > 0 ? { bloom: bloomGain(g.bloom), bloomSigma: bloomSigma(g.bloomSize) } : {}),
  };
}

export function buildScene(p: Project, plan: LoopPlan): Scene {
  // A layer with no image chosen where it needs one isn't drawn, as if hidden (it was a grey stand-in).
  const layers = p.layers.filter((l) => l.isVisible && !imageNeeded(l.content)).map((layer, index): SceneLayer => {
    const c = renderContent(p, layer);
    const values: Record<string, ShaderValue> = {};
    for (const spec of c.type.params) {
      const t = spec.type;
      switch (t.kind) {
        case "number": case "signedSpeed": values[spec.id] = number(c, spec.id); break;
        case "choice": values[spec.id] = Math.max(0, t.choices.findIndex((x) => x.id === choice(c, spec.id))); break;
        case "toggle": values[spec.id] = toggle(c, spec.id) ? 1 : 0; break;
        case "colors": {
          // At least two, so lookups always have a pair.
          let cs = contentColors(c, spec.id, [...p.palette]);
          if (cs.length === 0) cs = ["#000000"];
          if (cs.length === 1) cs = [cs[0], cs[0]];
          values[spec.id] = cs.map((h) => [...oklab(parseHex(h)!), 0]);
          values[spec.id + "Count"] = cs.length;
          break;
        }
        // Only the images it shows: one a choice hides is never drawn (the renderer skips a layer whose image won't load).
        case "image": { const name = image(c, spec.id); if (name && isVisible(c, spec)) values[spec.id] = name; break; }
      }
    }
    values.loopCycles = signedCycles(c, plan.cycles[layer.id] ?? 0);
    const m = layerMotion(c);
    if (m.style === "wander") values.wanderRadius = (number(c, m.speed) * plan.duration) / (2 * Math.PI);
    return {
      type: c.type.id, shader: c.type.shader, name: layer.name, opacity: Math.min(Math.max(layer.opacity, 0), 1),
      blendMode: blendIndex(layer.blendMode), seed: layer.seed, isBackground: index === 0 ? 1 : 0, values,
    };
  });
  return { duration: plan.duration, fps: plan.fps, frameCount: plan.frameCount, layers, grade: sceneGrade(p.grade, p.palette) };
}
