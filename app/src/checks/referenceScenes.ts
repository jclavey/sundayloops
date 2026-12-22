// The reference scenes (milestone 5, part 0): the scenes the app's own
// renderer is recorded on (`SUNDAYLOOPS_RUN=record`, src/checks/record.ts) and
// checked against afterwards (`match`, `loops` and `checks` with
// scenes=checks/references). Made from the declarations, as Swift's
// `looptool check-scenes` made the Metal corpus (CheckScenes.swift at the tag
// swift-final), so a new layer type or setting gets its scenes with no more work:
//
//   preset-<id>          every built-in preset            phases 0, 0.37, 0.81
//   example-<name>       every example project (Examples/) phases 0, 0.37, 0.81
//   type-<id>-<variant>  per layer type: default, each other choice and toggle
//                        value, another seed, fastest, reversed, still   0.37
//   blend-<mode>         rays over morphing colour, each blend mode       0.37
//   grade-<name>         the grade, one setting at a time                 0.37
//   combo-<name>         settings that only show together (dashed rings
//                        turning, nested shapes filled and breathing,
//                        a flat grid, triangles shifting)                0.37
//
// Unlike Swift's corpus, a type scene's loop length and frame rate are chosen
// from its name rather than in turn, so adding a scene never changes another
// one's (and so its recorded frames).

import { findType, layerTypes, blendModes, type LayerType, type Value } from "../core/declarations";
import { makeContent, speedParam, withSetting, type LayerContent } from "../core/content";
import { decodeProject } from "../core/file";
import { neutralGrade, newId, newProject, type Grade, type Layer, type Project } from "../core/project";
import { builtInPresets, projectFrom } from "../core/presets";

export interface ReferenceScene { name: string; project: Project; phases: number[] }

/** Loop lengths and frame rates the type and blend scenes are spread over: Swift's corpus's, but
 *  12.5 s for its 5.5 s, under the 10 s shortest loop since milestone 5. */
export const timings: readonly [number, number][] = [[10, 30], [17.3, 60], [12.5, 24], [60, 25], [20, 50]];

/** The test images each scene may use (scripts/record-references.sh makes them from checks/windows/filecheck). */
export const testImages = { photo: "photo.png", alpha: "alpha.png" };

const full = [0, 0.37, 0.81], one = [0.37];

/** FNV-1a, for choosing a scene's timing from its name. */
function nameHash(s: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0;
  return h;
}

/** `p` with the loop locked to the timing its name chooses. */
export function timed(name: string, p: Project): Project {
  const [duration, fps] = timings[nameHash(name) % timings.length];
  return { ...p, loop: { variety: "balanced", motionIntensity: 1, lockedDuration: duration }, export: { ...p.export, fps } };
}

function layer(name: string, content: LayerContent, o: { seed?: number; opacity?: number; blendMode?: Layer["blendMode"] } = {}): Layer {
  return { id: newId(), name, isVisible: true, opacity: o.opacity ?? 1, blendMode: o.blendMode ?? "normal",
           seed: o.seed ?? 1, isLocked: false, content };
}

/** A type's defaults, with a test image in each image setting (the image type gets the opaque photo). */
export function base(type: LayerType): LayerContent {
  let c = makeContent(type);
  for (const spec of type.params) {
    if (spec.type.kind === "image") c = withSetting(c, spec.id, type.id === "image" ? testImages.photo : testImages.alpha);
  }
  return c;
}

/** On its own if it can be a background, else over near-black at its own blend mode. */
export function alone(content: LayerContent, seed: number): Project {
  const type = content.type;
  if (type.role === "background") return newProject(type.name, [layer(type.name, content, { seed })]);
  const black = makeContent(type0("solid"), { colors: ["#0A0C14"] });
  return newProject(type.name, [layer("Black", black), layer(type.name, content, { seed, blendMode: type.defaultBlend })]);
}

function type0(id: string): LayerType {
  const t = findType(id);
  if (!t) throw new Error(`no layer type ${id}`);
  return t;
}

/** A type's variants: [label, content, seed]. */
export function variants(type: LayerType): [string, LayerContent, number][] {
  const out: [string, LayerContent, number][] = [["default", base(type), 1]];
  const set = (id: string, v: Value) => withSetting(base(type), id, v);
  for (const spec of type.params) {
    if (spec.type.kind === "choice") {
      for (const c of spec.type.choices) if (c.id !== spec.default) out.push([`${spec.id}-${c.id}`, set(spec.id, c.id), 1]);
    } else if (spec.type.kind === "toggle") {
      out.push([`${spec.id}-flipped`, set(spec.id, spec.default !== true), 1]);
    }
  }
  out.push(["seed", base(type), 4242]);
  const speed = speedParam(type);
  const spec = speed ? type.params.find((p) => p.id === speed) : undefined;
  if (speed && spec && (spec.type.kind === "number" || spec.type.kind === "signedSpeed")) {
    const { min, max } = spec.type;
    out.push(["fastest", set(speed, max), 7]);
    if (spec.type.kind === "signedSpeed") out.push(["reversed", set(speed, min), 9]);
    if (min <= 0 && 0 <= max) out.push(["still", set(speed, 0), 11]);
  }
  return out;
}

/** The starter's layers (Project.milestoneSample), which the grade scenes are graded over. */
function sample(): Project {
  const morph = type0("morph");
  return newProject("Sample", [
    layer("Background", makeContent(type0("gradient"))),
    layer("Morphing colour", makeContent(morph, { colors: ["#000000", "#355979", "#CEA753"] }), { seed: 7, opacity: 0.55, blendMode: "screen" }),
  ]);
}

export const gradeScenes: [string, Partial<Grade>][] = [
  ["brightness-up", { brightness: 0.6 }],
  ["brightness-down", { brightness: -0.8 }],
  ["contrast-up", { contrast: 0.4 }],
  ["contrast-down", { contrast: -0.4 }],
  ["saturation-up", { saturation: 0.8 }],
  ["greyscale", { saturation: -1 }],
  ["tint", { tintAmount: 0.6 }],
  ["vignette", { vignette: 0.8 }],
  ["vignette-palette", { vignette: 1, vignetteColor: "palette" }],
  ["vignette-colour", { vignette: 0.7, vignetteColor: "#3A1020" }],
  ["text-safe-centre", { textSafe: "centre", textSafeAmount: 0.8 }],
  ["text-safe-lower-third", { textSafe: "lowerThird", textSafeAmount: 1 }],
  ["everything", { brightness: 0.2, contrast: 0.15, saturation: -0.3, tintAmount: 0.3, vignette: 0.5, textSafe: "centre", textSafeAmount: 0.5 }],
];

/** Settings whose effect only shows together, which the one-at-a-time type scenes miss: [name, type, settings, seed]. */
export const comboScenes: [string, string, Record<string, Value>, number][] = [
  ["rings-dashed-turn", "rings", { pattern: "dashed", movement: "turn", segments: 8, dashLength: 0.35 }, 3],
  ["rings-dashed-inward", "rings", { pattern: "dashed", movement: "inward", speed: 12 }, 5],
  ["shapes-copies-fill-breathe", "shapes", { copies: 4, spacing: 0.06, fill: 0.6, movement: "breathe", colorMode: "inTurn" }, 2],
  ["shapes-copies-trace", "shapes", { shape: "triangle", copies: 3, spacing: 0.07, movement: "trace", speed: -6 }, 6],
  ["shapes-cross-flow", "shapes", { shape: "cross", movement: "flow", colors: ["#FFD27A", "#FF4FA3", "#4FD8FF"] }, 8],
  ["lines-grid-flat", "lines", { arrangement: "grid", gridView: "flat", angle: 20, pulses: 0.6 }, 3],
  ["lines-grid-pulses", "lines", { arrangement: "grid", pulses: 1, horizon: 0.6, speed: 8 }, 5],
  ["lines-waves-steep", "lines", { amplitude: 0.2, wavelength: 0.5, twist: 0.3, angle: 30, count: 24 }, 2],
  ["beams-above-crossing", "beams", { source: "top", pattern: "crossing", count: 8, softness: 0.6, haze: 1 }, 2],
  ["facets-triangles-shift", "facets", { pattern: "triangles", movement: "shift", leading: 0.006, angle: 15 }, 4],
  ["facets-shards-light", "facets", { pattern: "shards", angle: 30, size: 0.08, lightSize: 1.2 }, 6],
  ["halftone-ripple-off-centre", "halftone", { pattern: "ripple", x: 0.2, y: 0.3, spacing: 0.015, angle: 0, contrast: 1 }, 3],
  // Sprites on Drift (22 December 2026), beyond type-sprites-movement-drift: the top speed and still, with spin and
  // sway, spread over all five timings by their names (fastest-spin 20 s, short-lives and still 60 s, spin-sway 17.3 s,
  // tinted-twinkle 10 s, slow-crowded 12.5 s).
  ["sprites-drift-fastest-spin", "sprites", { movement: "drift", speed: 0.3, lifetime: 30, spin: 6, sway: 0.08 }, 3],
  ["sprites-drift-short-lives", "sprites", { movement: "drift", speed: 0.3, lifetime: 3, spin: 10, turn: 1 }, 5],
  ["sprites-drift-still", "sprites", { movement: "drift", speed: 0, spin: 2, sway: 0.04 }, 7],
  ["sprites-drift-spin-sway", "sprites", { movement: "drift", speed: 0, spin: 10, sway: 0.08, lifetime: 30 }, 9],
  ["sprites-drift-tinted-twinkle", "sprites", { movement: "drift", speed: 0.3, coloring: "tint", twinkle: 0.6, angle: 90 }, 11],
  ["sprites-drift-slow-crowded", "sprites", { movement: "drift", speed: 0.01, density: 200, size: 0.015, lifetime: 20 }, 13],
];

/** Bloom, from milestone 5 on (FutureEffects.md): over the sample with neon outlines on top; the first is without bloom, to compare. */
export const bloomScenes: [string, Partial<Grade>][] = [
  ["bloom-off", {}],
  ["bloom", { bloom: 0.7 }],
  ["bloom-wide", { bloom: 1, bloomSize: 1 }],
];

/**
 * Every reference scene, in a fixed order. `examples` are the example
 * projects (Examples/*.json at the top of the repository) as file name and
 * text; the page can't read that folder itself.
 */
export function referenceScenes(examples: { file: string; text: string }[] = []): ReferenceScene[] {
  const out: ReferenceScene[] = [];
  for (const preset of builtInPresets) out.push({ name: `preset-${preset.id}`, project: projectFrom(preset), phases: full });
  for (const { file, text } of [...examples].sort((a, b) => a.file.localeCompare(b.file))) {
    out.push({ name: `example-${file.replace(/\.json$/, "")}`, project: decodeProject(text), phases: full });
  }
  for (const type of layerTypes) {
    for (const [label, content, seed] of variants(type)) {
      const name = `type-${type.id}-${label}`;
      out.push({ name, project: timed(name, alone(content, seed)), phases: one });
    }
  }
  for (const [name, typeId, settings, seed] of comboScenes) {
    let c = base(type0(typeId));
    for (const [id, v] of Object.entries(settings)) c = withSetting(c, id, v);
    out.push({ name: `combo-${name}`, project: timed(`combo-${name}`, alone(c, seed)), phases: one });
  }
  for (const { id } of blendModes) {
    const name = `blend-${id}`;
    const p = newProject(`Blend ${id}`, [
      layer("Morph", makeContent(type0("morph")), { seed: 3 }),
      layer("Rays", makeContent(type0("rays")), { seed: 5, opacity: 0.7, blendMode: id }),
    ]);
    out.push({ name, project: timed(name, p), phases: one });
  }
  for (const [name, change] of gradeScenes) {
    out.push({ name: `grade-${name}`, project: { ...sample(), grade: { ...neutralGrade, ...change } }, phases: one });
  }
  // Bloom only lights bright parts, which the sample hasn't: graded over neon outlines on the sample.
  for (const [name, change] of bloomScenes) {
    const p = sample();
    const lines = layer("Shapes", makeContent(type0("shapes"), { copies: 3, spacing: 0.08 }), { seed: 2, opacity: 1, blendMode: "screen" });
    out.push({ name: `grade-${name}`, project: { ...p, layers: [...p.layers, lines], grade: { ...neutralGrade, ...change } }, phases: one });
  }
  return out;
}
