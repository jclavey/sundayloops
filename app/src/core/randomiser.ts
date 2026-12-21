// Randomise (LoopCore/Randomiser.swift): new variations of the open design,
// from its layers' declared settings, so new layer types and settings need no
// changes here. The same project, seed, strength and scope always give the
// same result, and the same as the Swift app's. Locked layers are left alone,
// and layers are never added or removed.
//
// This is the pure part. `checks/safeRandomiser.ts` filters the results
// through the limits and the brightness and flash checks, which need rendering.

import { speedParam } from "./content";
import type { ParamSpec, Value } from "./declarations";
import { hash, Rng } from "./hash";
import { randomPalette, turnHues } from "./palettes";
import type { Layer, Project } from "./project";

export type Strength = "subtle" | "balanced" | "bold";
export const strengths: readonly Strength[] = ["subtle", "balanced", "bold"];

/** The whole project, or one layer (by id). */
export type Scope = { layer: string } | "project";

/** How far a number may move from its current value, as a fraction of its range, and speeds as a factor either way. */
const reach: Record<Strength, number> = { subtle: 0.12, balanced: 0.3, bold: 0.6 };
/** Hue turn for colours (degrees, either way); bold takes a new palette instead. */
const hueTurn: Record<Strength, number> = { subtle: 0, balanced: 25, bold: 0 };
/** Bold numbers stay inside the middle of each setting's range, away from the declared ends. */
const boldMargin = 0.1;

/** Swift's .rounded(): halves away from zero. */
const rounded = (x: number) => Math.sign(x) * Math.round(Math.abs(x));
const clampTo = (x: number, lo: number, hi: number) => Math.min(Math.max(x, lo), hi);

/** A variation of `project`. Every unlocked layer in scope gets a new seed and
 *  settings moved from their current values by up to the strength's reach;
 *  bold may also change choices and toggles. For the whole project, balanced
 *  turns the palette's hues a little and bold takes a new random palette.
 *  Images, blend modes, the grade, the loop and export settings are kept. */
export function variation(project: Project, seed: number, strength: Strength, scope: Scope = "project"): Project {
  const rng = new Rng(seed);
  const layers = project.layers.map((layer, i) => {
    if (layer.isLocked || (scope !== "project" && scope.layer !== layer.id)) return layer;
    // Each layer draws from its own stream, so randomising one layer gives it
    // the same result as it gets in the whole project.
    return vary(layer, i === 0, strength, new Rng(hash(seed, hash(layerKey(layer.id), 0x5eed))));
  });
  let palette = project.palette;
  if (scope === "project") {
    if (strength === "balanced") palette = turnHues(palette, rng.signed() * hueTurn.balanced);
    if (strength === "bold") palette = randomPalette(rng.next());
  }
  return { ...project, layers, palette };
}

function vary(layer: Layer, isBackground: boolean, strength: Strength, rng: Rng): Layer {
  const seed = Math.max(1, rng.next());
  const type = layer.content.type;
  const speedID = speedParam(type);
  const params: Record<string, Value> = { ...layer.content.params };
  for (const spec of type.params) {
    const v = params[spec.id], t = spec.type;
    if (v === undefined || spec.randomise === false) continue;
    if (t.kind === "number" && typeof v === "number" && spec.id === speedID) {
      params[spec.id] = varySpeed(v, t.min, t.max, strength, rng);
    } else if (t.kind === "signedSpeed" && typeof v === "number") {
      // Still stays still and the direction is kept: those are choices, not looks.
      if (v === 0) continue;
      const m = varySpeed(Math.abs(v), t.min, t.max, strength, rng);
      params[spec.id] = v < 0 ? -m : m;
    } else if (t.kind === "number" && typeof v === "number") {
      params[spec.id] = varyNumber(v, t.min, t.max, strength, isWhole(spec), rng);
    } else if (t.kind === "choice" && typeof v === "string" && v !== "palette") {
      // A choice that shows or hides an image is a source, not a look:
      // changing it would show an empty image or drop one. Checked before
      // drawing, so other settings draw as before.
      if (type.params.some((p) => p.type.kind === "image" && p.visibleWhen?.param === spec.id)) continue;
      if (strength !== "bold" || t.choices.length < 2 || !(rng.unit() < 0.3)) continue;
      params[spec.id] = t.choices[Math.trunc(rng.unit() * t.choices.length)].id;
    } else if (t.kind === "toggle" && typeof v === "boolean") {
      if (strength !== "bold" || !(rng.unit() < 0.3)) continue;
      params[spec.id] = !v;
    } else if (t.kind === "colors" && Array.isArray(v)) {
      // A layer's own colours turn with the palette; palette-following ones follow it.
      if (strength === "subtle") continue;
      const turn = strength === "bold" ? rng.signed() * 60 : rng.signed() * hueTurn[strength];
      params[spec.id] = turnHues(v, turn);
    }
    // Images, and colours following the palette, are kept.
  }
  const opacity = isBackground ? layer.opacity : clampTo(layer.opacity + rng.signed() * reach[strength] * 0.5, 0.25, 1);
  return { ...layer, seed, opacity, content: { type, params } };
}

function varyNumber(d: number, min: number, max: number, strength: Strength, whole: boolean, rng: Rng): number {
  const span = max - min;
  let lo = min, hi = max;
  if (strength === "bold") { lo += span * boldMargin; hi -= span * boldMargin; }
  // Values already outside the middle (the user's own) may stay where they are.
  const current = clampTo(d, min, max);
  lo = Math.min(lo, current); hi = Math.max(hi, current);
  let v = clampTo(current + rng.signed() * reach[strength] * span, lo, hi);
  if (whole) v = rounded(v);
  return v;
}

/** Speeds scale rather than shift, so slow layers stay slow and still stays still. */
function varySpeed(d: number, min: number, max: number, strength: Strength, rng: Rng): number {
  if (!(d > 0)) return d;
  return clampTo(d * Math.exp(rng.signed() * reach[strength] * 1.2), min, max);
}

/** A count (shown with no decimals) stays a whole number. */
const isWhole = (spec: ParamSpec) => spec.type.kind === "number" && spec.type.format.includes(".0f");

/** FNV-style key from a layer id's 16 bytes. */
function layerKey(id: string): number {
  const hex = id.replace(/-/g, "");
  let h = 0x811c9dc5;
  for (let i = 0; i < 32; i += 2) h = hash(h, parseInt(hex.slice(i, i + 2), 16));
  return h;
}
