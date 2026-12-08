// What the renderer needs for one frame: each visible layer's shader values
// by name, as LoopRender's ParamLayout.pack fills them (and `looptool scene`
// writes them for the WebGPU spike). Kept separate from the renderer, so it
// can be tested against Swift without a GPU.

import { oklab, parseHex } from "./color";
import { choice, image, number, signedCycles, toggle, colors as contentColors } from "./content";
import { blendIndex } from "./declarations";
import { renderContent, type Project } from "./project";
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

export interface Scene { duration: number; fps: number; frameCount: number; layers: SceneLayer[] }

export function buildScene(p: Project, plan: LoopPlan): Scene {
  const layers = p.layers.filter((l) => l.isVisible).map((layer, index): SceneLayer => {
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
        case "image": { const name = image(c, spec.id); if (name) values[spec.id] = name; break; }
      }
    }
    values.loopCycles = signedCycles(c, plan.cycles[layer.id] ?? 0);
    if (c.type.motion.style === "wander") {
      values.wanderRadius = (number(c, c.type.motion.speed) * plan.duration) / (2 * Math.PI);
    }
    return {
      type: c.type.id, shader: c.type.shader, name: layer.name, opacity: Math.min(Math.max(layer.opacity, 0), 1),
      blendMode: blendIndex(layer.blendMode), seed: layer.seed, isBackground: index === 0 ? 1 : 0, values,
    };
  });
  return { duration: plan.duration, fps: plan.fps, frameCount: plan.frameCount, layers };
}
