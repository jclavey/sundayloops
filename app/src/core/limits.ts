// Limits for changes made by the AI assistant's tools and by Randomise
// (LoopCore/Limits.swift). They don't apply to the user's own edits or to
// values already in a file: those are kept as they are (`conform`).
//
// These are the checks that need no rendering: each setting within its
// declared range and shape, layers in a valid place in the stack, the loop
// length, and speeds after the loop solver has fitted them. Brightness and
// flashing are measured on rendered frames (`checks/comfort.ts`).
//
// Every problem says what's wrong and what's allowed, so whoever asked can
// correct the request. The messages are Swift's, word for word.

import { number, scaledMotion } from "./content";
import data from "./data/declarations.json";
import { canBeBackground, canBeOverlay, layerTypes, param, type LayerType, type ParamSpec, type Value } from "./declarations";
import { cformat, swiftDouble } from "./format";
import { paletteCount } from "./palettes";
import type { Layer, Project } from "./project";
import { loopPlan, maxDurationLimit, minDuration, tolerance } from "./solver";

const decl = data as unknown as {
  gradeSettings: { id: string; label: string; min: number; max: number; format: string; default?: number }[];
  limits: { maxOverlays: number; motionIntensityMin: number; motionIntensityMax: number };
};

export type GradeNumber = "brightness" | "contrast" | "saturation" | "tintAmount" | "vignette" | "bloom" | "bloomSize";
/** The grade's number settings, for the panel, the tools and the limits. `default` is their neutral value (0 when absent). */
export const gradeSettings = decl.gradeSettings as readonly { id: GradeNumber; label: string; min: number; max: number; format: string; default?: number }[];
/** Layers above the background. More still work, but the preview may drop frames. */
export const maxOverlays = decl.limits.maxOverlays;
export const motionIntensityRange = { min: decl.limits.motionIntensityMin, max: decl.limits.motionIntensityMax };

/** Something a change isn't allowed to do, with the reason. */
export interface LimitProblem {
  /** Where: "layer 2 (Snow) › speed", "loop › lockedDuration". */
  path: string;
  message: string;
  /** The layer it's about, if any, so a problem keeps its identity when the layer moves. */
  layer?: string;
}

export const describeProblem = (p: LimitProblem) => `${p.path}: ${p.message}`;

/** Identity for comparing before and after a change: the layer, the part of it (the path after the layer) and the message. */
function key(p: LimitProblem): string {
  const part = p.path.split(" › ").slice(p.layer === undefined ? 0 : 1).join(" › ");
  return `${p.layer ?? "-"}|${part}|${p.message}`;
}

const show = cformat;

export function expected(spec: ParamSpec): string {
  switch (spec.type.kind) {
    case "number": case "signedSpeed": return "a number";
    case "choice": return "one of its choices (a string)";
    case "colors": return 'a list of colours such as ["#0E1A2B", "#CEA753"], or "palette" to follow the project palette';
    case "toggle": return "true or false";
    case "image": return "an image file name in the project's assets";
  }
}

/** Why `value` isn't allowed for this setting, or undefined if it is. Unlike
 *  `clamp`, nothing is adjusted: a value outside the range is refused. */
export function settingProblem(spec: ParamSpec, value: Value): string | undefined {
  const t = spec.type;
  const isPalette = value === "palette";
  if ((t.kind === "number" || t.kind === "signedSpeed") && typeof value === "number") {
    if (!Number.isFinite(value)) return "must be a number";
    if (t.kind === "number" && !(value >= t.min && value <= t.max)) {
      return `must be from ${show(t.format, t.min)} to ${show(t.format, t.max)}; got ${show(t.format, value)}`;
    }
    if (t.kind === "signedSpeed" && value !== 0 && !(Math.abs(value) >= t.min && Math.abs(value) <= t.max)) {
      const [pos, neg] = t.directions.map((d) => d.toLowerCase());
      return `must be 0 (still), or from ${show(t.format, t.min)} to ${show(t.format, t.max)} either way (positive is ${pos}, negative ${neg}); got ${show(t.format, value)}`;
    }
    return undefined;
  }
  if (t.kind === "choice" && typeof value === "string" && !isPalette) {
    return t.choices.some((c) => c.id === value) ? undefined : `must be one of ${t.choices.map((c) => `"${c.id}"`).join(", ")}; got "${value}"`;
  }
  if (t.kind === "colors" && Array.isArray(value)) {
    if (value.length >= t.min && value.length <= t.max) return undefined;
    const want = t.min === t.max ? `exactly ${t.min}` : `${t.min} to ${t.max}`;
    return `needs ${want} colour${t.max === 1 ? "" : "s"}; got ${value.length}`;
  }
  if (t.kind === "toggle" && typeof value === "boolean") return undefined;
  if (t.kind === "colors" && isPalette) return undefined;
  // Whether an image exists in the project's assets is checked where the assets are known.
  if (t.kind === "image" && typeof value === "string" && !isPalette) return undefined;
  return `must be ${expected(spec)}`;
}

/** Why this setting value isn't allowed on a layer of `type`, or undefined if it is. */
export function problem(type: LayerType, setting: string, value: Value): string | undefined {
  const spec = param(type, setting);
  if (!spec) return `isn't a setting of ${type.name} (${type.id}); its settings are ${type.params.map((p) => p.id).join(", ")}`;
  return settingProblem(spec, value);
}

const path = (i: number, l: Layer) => (i === 0 ? `layer 0 (background, ${l.name})` : `layer ${i} (${l.name})`);
const names = (ts: readonly LayerType[]) => ts.map((t) => t.id).join(", ");
const within = (v: number, lo: number, hi: number) => Number.isFinite(v) && v >= lo && v <= hi;

/** Every problem in a project, checked as a whole: settings, the stack, the
 *  loop length, and speeds after the loop solver has fitted them.
 *
 *  Changes are judged by the problems they add (`newProblems`), so a project
 *  that already breaks a limit through the user's own edits can still be
 *  changed in other ways. */
export function problems(p: Project): LimitProblem[] {
  if (p.layers.length === 0) return [{ path: "layers", message: "a project needs a background layer" }];
  const out: LimitProblem[] = [];
  if (p.layers.length - 1 > maxOverlays) {
    out.push({ path: "layers", message: `at most ${maxOverlays} layers above the background (the preview drops frames with more)` });
  }
  p.layers.forEach((layer, i) => {
    const at = path(i, layer), type = layer.content.type, id = layer.id;
    if (i === 0 && !canBeBackground(type)) {
      out.push({ path: at, message: `${type.name} can't be the background; backgrounds are ${names(layerTypes.filter(canBeBackground))}`, layer: id });
    }
    if (i > 0 && !canBeOverlay(type)) {
      out.push({ path: at, message: `${type.name} can only be the background; layers above it are ${names(layerTypes.filter(canBeOverlay))}`, layer: id });
    }
    if (!within(layer.opacity, 0, 1)) out.push({ path: at + " › opacity", message: `must be from 0 to 1; got ${swiftDouble(layer.opacity)}`, layer: id });
    for (const spec of type.params) {
      const v = layer.content.params[spec.id];
      const m = v === undefined ? undefined : settingProblem(spec, v);
      if (m) out.push({ path: at + " › " + spec.id, message: m, layer: id });
    }
  });
  if (!(p.palette.length >= paletteCount.min && p.palette.length <= paletteCount.max)) {
    out.push({ path: "palette", message: `needs ${paletteCount.min} to ${paletteCount.max} colours; got ${p.palette.length}` });
  }
  for (const s of gradeSettings) {
    const v = p.grade[s.id];
    if (!within(v, s.min, s.max)) out.push({ path: "grade › " + s.id, message: `must be from ${show("%g", s.min)} to ${show("%g", s.max)}; got ${show("%g", v)}` });
  }
  const dim = p.grade.textSafeAmount;
  if (!within(dim, 0, 1)) out.push({ path: "grade › textSafeAmount", message: `must be from 0 to 1; got ${show("%g", dim)}` });
  const k = p.loop.motionIntensity, kr = motionIntensityRange;
  if (!within(k, kr.min, kr.max)) {
    out.push({ path: "loop › motionIntensity", message: `must be from ${show("%g", kr.min)} to ${show("%g", kr.max)}; got ${show("%g", k)}` });
    return out; // no loop plan to check speeds against
  }
  for (const [name, v] of [["maxDuration", p.loop.maxDuration], ["lockedDuration", p.loop.lockedDuration]] as const) {
    if (v !== undefined && !within(v, minDuration, maxDurationLimit)) {
      out.push({ path: "loop › " + name, message: `must be from ${minDuration} to ${maxDurationLimit} seconds; got ${swiftDouble(v)}` });
      return out;
    }
  }
  return [...out, ...speedProblems(p)];
}

/** Problems in `after` that weren't in `before`. A change is allowed when this is empty. */
export function newProblems(before: Project, after: Project): LimitProblem[] {
  const old = new Set(problems(before).map(key));
  return problems(after).filter((x) => !old.has(key(x)));
}

/** Cyclic layers whose speed the loop solver had to raise past the top of the
 *  setting's range (by more than its 5% tolerance) to fit the loop. Slowing
 *  down is never a problem. */
function speedProblems(p: Project): LimitProblem[] {
  const plan = loopPlan(p);
  const out: LimitProblem[] = [];
  p.layers.forEach((layer, i) => {
    const m = layer.content.type.motion;
    if (m.style !== "continuous") return;
    const spec = param(layer.content.type, m.speed);
    const ratio = plan.speedRatios[layer.id];
    const v = layer.content.params[m.speed];
    if (!spec || (spec.type.kind !== "number" && spec.type.kind !== "signedSpeed") || ratio === undefined || v === undefined
        || settingProblem(spec, v) !== undefined) return; // else already reported
    const top = spec.type.max, fmt = spec.type.format;
    // As it renders: the motion intensity applied.
    const actual = Math.abs(number(scaledMotion(layer.content, p.loop.motionIntensity), m.speed)) * ratio;
    if (actual <= top * (1 + tolerance) + 1e-9) return;
    out.push({ path: path(i, layer) + " › " + m.speed, layer: layer.id,
      message: `the ${cformat("%.1f", plan.duration)}s loop speeds it up to ${show(fmt, actual)}, past the fastest allowed (${show(fmt, top)}). Lower the speed, or change the loop length or variety` });
  });
  return out;
}
