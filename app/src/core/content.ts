// A layer's type and settings (LoopCore/LayerContent.swift). Settings are
// stored by name; missing ones take the type's defaults. Content is treated
// as immutable: every change returns a new object.

import { normaliseHex, pickColors } from "./color";
import { NewerFileError } from "./errors";
import { findType, param, type LayerType, type MotionSpec, type ParamSpec, type Value } from "./declarations";

export interface LayerContent {
  readonly type: LayerType;
  readonly params: Readonly<Record<string, Value>>;
}

export function defaults(type: LayerType): Record<string, Value> {
  return Object.fromEntries(type.params.map((p) => [p.id, p.default]));
}

/** The settings a layer added in the app or by the assistant starts with: the defaults, but a setting's `start`
 *  where it has one (new Sprites drift). Never for a file: a setting missing there means its default. */
export function startingValues(type: LayerType): Record<string, Value> {
  return Object.fromEntries(type.params.map((p) => [p.id, p.start ?? p.default]));
}

const isColorList = (v: Value): v is string[] => Array.isArray(v);

/** Checks a stored value has the right shape without clamping numbers, so
 *  files keep their values even outside the ranges offered in the app.
 *  Values of the wrong kind take the default. */
export function conform(spec: ParamSpec, v: Value): Value {
  const k = spec.type.kind;
  if ((k === "number" || k === "signedSpeed") && typeof v === "number") return v;
  if (k === "toggle" && typeof v === "boolean") return v;
  if (k === "image" && typeof v === "string" && v !== "palette") return v;
  if (k === "colors" && v === "palette") return v;
  if ((k === "choice" && typeof v === "string" && v !== "palette") || (k === "colors" && isColorList(v))) return clamp(spec, v);
  return spec.default;
}

/** Clamps a value into the setting's range and shape. */
export function clamp(spec: ParamSpec, v: Value): Value {
  const t = spec.type;
  switch (t.kind) {
    case "number":
      if (typeof v === "number") return Math.min(Math.max(v, t.min), t.max);
      break;
    case "signedSpeed":
      if (typeof v === "number") return v === 0 ? 0 : Math.sign(v) * Math.min(Math.max(Math.abs(v), t.min), t.max);
      break;
    case "choice":
      if (typeof v === "string") return t.choices.some((c) => c.id === v) ? v : spec.default;
      break;
    case "colors":
      if (v === "palette") return v;
      if (isColorList(v)) {
        const c = v.slice(0, t.max).map(normaliseHex);
        while (c.length < t.min) c.push(c[c.length - 1] ?? "#000000");
        return c;
      }
      break;
    case "toggle":
      if (typeof v === "boolean") return v;
      break;
    case "image":
      if (typeof v === "string" && v !== "palette") return v;
      break;
  }
  return spec.default;
}

/** A layer of `type` with its defaults, then `settings` on top (conformed). */
export function makeContent(type: LayerType, settings: Record<string, Value> = {}): LayerContent {
  const params = defaults(type);
  for (const [k, v] of Object.entries(settings)) {
    const spec = param(type, k);
    if (spec) params[k] = conform(spec, v);
  }
  return { type, params };
}

/** A new layer of `type` with its starting values (see `startingValues`). */
export const newContent = (type: LayerType): LayerContent => ({ type, params: startingValues(type) });

/** A new layer of `type` with its starting values and its colours following the palette. */
export function linkedContent(type: LayerType): LayerContent {
  const params = startingValues(type);
  for (const p of type.params) if (p.type.kind === "colors") params[p.id] = "palette";
  return { type, params };
}

/** One setting changed (conformed, not clamped: inputs clamp for themselves). */
export function withSetting(c: LayerContent, id: string, v: Value): LayerContent {
  const spec = param(c.type, id);
  if (!spec) return c;
  return { type: c.type, params: { ...c.params, [id]: conform(spec, v) } };
}

export const number = (c: LayerContent, id: string) => (typeof c.params[id] === "number" ? (c.params[id] as number) : 0);
export const choice = (c: LayerContent, id: string) =>
  typeof c.params[id] === "string" && c.params[id] !== "palette" ? (c.params[id] as string) : "";
export const toggle = (c: LayerContent, id: string) => c.params[id] === true;
export const isLinked = (c: LayerContent, id: string) => c.params[id] === "palette";

/** A colours setting's colours, taken from `palette` if it follows it. */
export function colors(c: LayerContent, id: string, palette: string[]): string[] {
  const spec = param(c.type, id);
  if (isLinked(c, id) && spec && spec.type.kind === "colors") {
    return pickColors(spec.palette ?? { pick: "all" }, palette, spec.type.min, spec.type.max);
  }
  const v = c.params[id];
  return isColorList(v) ? v : [];
}

/** Makes a colours setting follow the palette, or (off) keep the palette's
 *  colours as its own, so it looks the same until changed. */
export function link(c: LayerContent, id: string, on: boolean, palette: string[]): LayerContent {
  if (on) return withSetting(c, id, "palette");
  return isLinked(c, id) ? withSetting(c, id, colors(c, id, palette)) : c;
}

/** Every palette-following setting given the palette's colours, for rendering. */
export function resolved(c: LayerContent, palette: string[]): LayerContent {
  const params = { ...c.params };
  for (const spec of c.type.params) if (isLinked(c, spec.id)) params[spec.id] = colors(c, spec.id, palette);
  return { type: c.type, params };
}

/** An image setting's file name, or undefined if none is chosen. */
export function image(c: LayerContent, id: string): string | undefined {
  const v = c.params[id];
  return param(c.type, id)?.type.kind === "image" && typeof v === "string" && v !== "" ? v : undefined;
}

/** The image setting a layer needs and hasn't got: shown (given its choices) and empty. Such a layer isn't drawn
 *  (buildScene leaves it out, as if hidden), and the layer list says to choose one. */
export function imageNeeded(c: LayerContent): ParamSpec | undefined {
  return c.type.params.find((p) => p.type.kind === "image" && isVisible(c, p) && !image(c, p.id));
}

/** The images a layer draws: its image settings that are shown and chosen. */
export const shownImages = (c: LayerContent) => c.type.params.flatMap((p) => (p.type.kind === "image" && isVisible(c, p) ? (image(c, p.id) ?? []) : []));

export const images = (c: LayerContent) => c.type.params.flatMap((p) => (p.type.kind === "image" ? (image(c, p.id) ?? []) : []));

/** Shown, given the current values of the choices it depends on. */
export function isVisible(c: LayerContent, spec: ParamSpec): boolean {
  const w = spec.visibleWhen;
  return !w || w.values.includes(choice(c, w.param));
}

export type LayerMotion = { kind: "still" } | { kind: "cyclic"; period: number } | { kind: "wander" } | { kind: "lifetimes" };

/** The chosen value of each choice setting that sets the motion (Sprites' Movement), if any. */
function motionChoice(c: LayerContent) {
  for (const spec of c.type.params) {
    if (spec.type.kind !== "choice") continue;
    const chosen = spec.type.choices.find((x) => x.id === choice(c, spec.id));
    if (chosen?.motion) return chosen;
  }
  return undefined;
}

/** How a layer moves and loops, given its settings: the type's motion, or a chosen value's (Sprites on Drift
 *  have lifetimes, on Travel the type's continuous motion). Everything that asks how a layer loops asks this. */
export function layerMotion(c: LayerContent): MotionSpec {
  return motionChoice(c)?.motion ?? c.type.motion;
}

/** What the layer's motion does, in a sentence or two, for the inspector and the assistant. */
export function motionNote(c: LayerContent): string {
  return motionChoice(c)?.motionNote ?? c.type.motionNote;
}

/** Every motion a type can have: its own, then any its choices give. */
export function typeMotions(t: LayerType): MotionSpec[] {
  const out = [t.motion];
  for (const spec of t.params) if (spec.type.kind === "choice") for (const x of spec.type.choices) if (x.motion) out.push(x.motion);
  return out;
}

export function motion(c: LayerContent): LayerMotion {
  const m = layerMotion(c);
  switch (m.style) {
    case "none": return { kind: "still" };
    case "continuous": { const v = number(c, m.speed); return v === 0 ? { kind: "still" } : { kind: "cyclic", period: m.perCycle / Math.abs(v) }; }
    case "wander": return number(c, m.speed) === 0 ? { kind: "still" } : { kind: "wander" };
    case "lifetimes": return { kind: "lifetimes" };
  }
}

/** The speed setting. Every motion a type can have uses the same one (a test checks), so the type decides it. */
export function speedParam(t: LayerType): string | undefined {
  return t.motion.style === "none" ? undefined : t.motion.speed;
}

/** The speed scaled by a motion intensity, within the setting's range. */
export function scaledMotion(c: LayerContent, intensity: number): LayerContent {
  const id = speedParam(c.type);
  const spec = id ? param(c.type, id) : undefined;
  const v = id ? c.params[id] : undefined;
  if (intensity === 1 || !id || !spec || typeof v !== "number") return c;
  return { type: c.type, params: { ...c.params, [id]: clamp(spec, v * intensity) } };
}

/** Whole cycles per loop as the shader uses them: signed like the speed. */
export function signedCycles(c: LayerContent, cycles: number): number {
  const m = layerMotion(c);
  if (m.style !== "continuous") return 0;
  const v = number(c, m.speed);
  return v === 0 ? 0 : v > 0 ? cycles : -cycles;
}

/** The same layer as another type, keeping settings both have with the same
 *  id and shape, within the new type's limits (changing the background's type).
 *  The rest start as a new layer's would. */
export function converted(c: LayerContent, to: LayerType): LayerContent {
  const params = startingValues(to);
  // The same kind exactly (same range or choices), or the same shape: numbers, speeds or colours.
  const sameShape = (a: ParamSpec, b: ParamSpec) => a.type.kind === b.type.kind && ["number", "signedSpeed", "colors"].includes(a.type.kind);
  for (const spec of to.params) {
    const old = param(c.type, spec.id);
    const v = c.params[spec.id];
    if (!old || v === undefined) continue;
    if (JSON.stringify(old.type) === JSON.stringify(spec.type) || sameShape(old, spec)) params[spec.id] = clamp(spec, v);
  }
  return { type: to, params };
}

// Stored as {"type": "gradient", "settings": {...}}.
export function decodeContent(raw: { type: string; settings?: Record<string, Value> }): LayerContent {
  const type = findType(raw.type);
  if (!type) throw new NewerFileError(`It has a kind of layer this version of SundayLoops doesn't have (${raw.type}). Update SundayLoops (Help › Check for Updates…) to open it.`);
  // Unknown settings are dropped; missing ones take their defaults; numbers aren't clamped.
  return makeContent(type, raw.settings ?? {});
}

/** A layer's settings as a project file stores them. A setting added after version 4 (`since`) isn't
 *  written while it's at its default, as reading takes it as missing: so a file that doesn't use it saves as it was. */
export function encodeContent(c: LayerContent): { type: string; settings: Record<string, Value> } {
  const settings = { ...c.params };
  for (const spec of c.type.params) {
    if (spec.since !== undefined && JSON.stringify(settings[spec.id]) === JSON.stringify(spec.default)) delete settings[spec.id];
  }
  return { type: c.type.id, settings };
}
