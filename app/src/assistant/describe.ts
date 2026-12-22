// Layer types and projects as JSON for the assistant (Describe.swift),
// generated from the layer declarations, so new types and settings appear
// without changes here.

import { parseHex, toHex } from "../core/color";
import { colors, imageNeeded, isLinked, isVisible } from "../core/content";
import { categories, type LayerType, type MotionSpec, type ParamSpec, type PalettePick, type Value } from "../core/declarations";
import { cformat } from "../core/format";
import { describeProblem, expected, gradeSettings, problems, settingProblem } from "../core/limits";
import { estimatedBytes, resolutionLabel, type Grade, type Project } from "../core/project";
import { loopPlan, speedChange, isAdjusted, type LoopPlan } from "../core/solver";
import type { Json } from "./specs";

/** A request that can't be done, with the reason, for the assistant to correct. */
export class ToolError extends Error {}

export const changedMeanwhile = new ToolError("Not changed: the project changed while this was being checked (edited in the app, or the file by something else). Use get_project to see it as it is now, then try again.");

/** A JSON value as Swift's JSON.compact() prints it in messages. */
export const compact = (v: unknown) => JSON.stringify(v ?? null);

/** A JSON value as a setting's value, or why it can't be one. Strict: the shape must match, and the value must be within the limits. */
export function valueFrom(spec: ParamSpec, j: unknown): Value {
  const k = spec.type.kind;
  let v: Value;
  if ((k === "number" || k === "signedSpeed") && typeof j === "number") v = j;
  else if ((k === "choice" || k === "image") && typeof j === "string") v = j;
  else if (k === "toggle" && typeof j === "boolean") v = j;
  else if (k === "colors" && j === "palette") v = "palette";
  else if (k === "colors" && Array.isArray(j)) {
    v = j.map((item) => {
      const c = typeof item === "string" ? parseHex(item) : undefined;
      const hex = c ? toHex(c) : undefined;
      if (!hex) throw new ToolError(`colours are hex strings such as "#0E1A2B"; got ${compact(item)}`);
      return hex;
    });
  } else throw new ToolError(`must be ${expected(spec)}; got ${compact(j)}`);
  const p = settingProblem(spec, v);
  if (p) throw new ToolError(p);
  return v;
}

/** The unit printed after the number, from the display format ("°", "/min"). */
export function unit(spec: ParamSpec): string {
  const t = spec.type;
  if (t.kind !== "number" && t.kind !== "signedSpeed") return "";
  return t.format.replace(/%[-+ 0#]*\d*(\.\d+)?[fgde]/g, "").replace(/%%/g, "%");
}

export function pickText(p: PalettePick | undefined): string {
  switch (p?.pick ?? "all") {
    case "darkest": { const n = (p as { n: number }).n; return n === 1 ? "the darkest" : `the ${n} darkest`; }
    case "lightest": { const n = (p as { n: number }).n; return n === 1 ? "the lightest" : `the ${n} lightest`; }
    case "darkAndLight": return "the darkest and the lightest";
    case "accent": return "the most colourful";
    default: return "all, in palette order";
  }
}

function paramInfo(spec: ParamSpec): Json {
  const o: Record<string, Json> = { id: spec.id, label: spec.label, group: spec.group, default: spec.default };
  const t = spec.type;
  switch (t.kind) {
    case "number": Object.assign(o, { type: "number", min: t.min, max: t.max }); break;
    case "signedSpeed":
      Object.assign(o, { type: "speed", min: t.min, max: t.max,
        note: `0 is still; otherwise from min to max, positive ${t.directions[0].toLowerCase()}, negative ${t.directions[1].toLowerCase()}` });
      break;
    case "choice":
      Object.assign(o, { type: "choice", choices: t.choices.map((c) => {
        const x: Record<string, Json> = { id: c.id, label: c.label };
        if (c.motion) x.motion = motionJSON(c.motion, c.motionNote);
        return x;
      }) });
      break;
    case "colors":
      Object.assign(o, { type: "colours", minColours: t.min, maxColours: t.max,
        note: `hex colours, or "palette" to follow the project palette (taking ${pickText(spec.palette)})` });
      break;
    case "toggle": o.type = "toggle"; break;
    case "image": Object.assign(o, { type: "image", note: "a file name in the project's assets, from import_image; empty for none" }); break;
  }
  if (spec.start !== undefined) {
    o.newLayers = spec.start as Json;
    const n = `add_layer starts it at ${JSON.stringify(spec.start)}; a layer saved without it is ${JSON.stringify(spec.default)}`;
    o.note = typeof o.note === "string" ? `${o.note}. ${n}` : n;
  }
  const u = unit(spec);
  if (u) o.unit = u;
  if (spec.visibleWhen) o.usedWhen = { setting: spec.visibleWhen.param, is: spec.visibleWhen.values };
  return o;
}

const roleText = { background: "background", overlay: "overlay", either: "background or overlay" } as const;

function motionInfo(t: LayerType): Json {
  const o = motionJSON(t.motion, t.motionNote) as Record<string, Json>;
  const by = t.params.find((p) => p.type.kind === "choice" && p.type.choices.some((c) => c.motion));
  if (by) o.dependsOn = `the ${by.id} setting: this is its motion at ${JSON.stringify(by.default)}; its other choices list theirs`;
  return o;
}

function motionJSON(m: MotionSpec, note: string | undefined): Json {
  const o: Record<string, Json> = {};
  switch (m.style) {
    case "none": o.style = "still"; break;
    case "continuous": {
      const per = m.perCycle === 1 ? `1 ${m.noun}` : `${cformat("%g", m.perCycle)} (${m.noun})`;
      Object.assign(o, { style: "continuous", speedSetting: m.speed,
        howItLoops: `travels and repeats; one cycle is ${per} in the speed setting's units. The loop length is chosen so each layer runs a whole number of cycles, adjusting speeds slightly` });
      break;
    }
    case "wander":
      Object.assign(o, { style: "wander", speedSetting: m.speed, howItLoops: "drifts organically and returns by another route; fits any loop length at any speed" });
      break;
    case "lifetimes":
      Object.assign(o, { style: "lifetimes", speedSetting: m.speed, howItLoops: "particles live a whole number of lifetimes per loop; fits any loop length at any speed" });
      break;
  }
  if (note) o.note = note;
  return o;
}

export function typeInfo(t: LayerType): Json {
  return {
    id: t.id, name: t.name, summary: t.summary, role: roleText[t.role],
    category: categories.find((c) => c.id === t.category)?.title ?? t.category,
    motion: motionInfo(t),
    newLayer: { opacity: t.defaultOpacity, blendMode: t.defaultBlend },
    settings: t.params.map(paramInfo),
  };
}

export const isNeutral = (g: Grade) => g.brightness === 0 && g.contrast === 0 && g.saturation === 0 && g.tintAmount === 0 && g.vignette === 0 && g.bloom === 0 && !dimsText(g);
export const dimsText = (g: Grade) => g.textSafe !== "off" && g.textSafeAmount > 0;

export function gradeJSON(g: Grade): Json {
  const o: Record<string, Json> = { tint: g.tint };
  for (const s of gradeSettings) o[s.id] = g[s.id];
  o.vignetteColor = g.vignetteColor === "palette" ? "palette (its darkest)" : g.vignetteColor;
  o.textSafe = g.textSafe;
  o.textSafeAmount = g.textSafeAmount;
  if (isNeutral(g)) o.note = "neutral: no change";
  return o;
}

/** Changed by a factor of 1.25 or more either way (LoopPlan.isLargelyAdjusted). */
export function isLargelyAdjusted(plan: LoopPlan, id: string): boolean {
  const r = plan.speedRatios[id] ?? 1;
  return r > 0 && Math.max(r, 1 / r) >= 1.25 - 1e-9;
}

/** Everything the assistant needs to see: layers with every setting, the loop and its plan, export settings, and any limits already broken. */
export function projectInfo(p: Project, file: string | null): Json {
  const plan = loopPlan(p);
  const layers: Json[] = p.layers.map((l, i) => {
    const settings: Record<string, Json> = {}, fromPalette: Record<string, Json> = {};
    const unused: string[] = [];
    for (const spec of l.content.type.params) {
      const v = l.content.params[spec.id];
      if (v === undefined) continue;
      settings[spec.id] = v;
      if (!isVisible(l.content, spec)) unused.push(spec.id);
      if (isLinked(l.content, spec.id)) fromPalette[spec.id] = colors(l.content, spec.id, [...p.palette]);
    }
    const o: Record<string, Json> = {
      index: i, id: l.id, name: l.name, type: l.content.type.id, visible: l.isVisible, locked: l.isLocked,
      opacity: l.opacity, blendMode: l.blendMode, seed: l.seed, settings,
    };
    if (unused.length) o.unusedSettings = unused;
    const needed = imageNeeded(l.content);
    if (needed) o.notDrawn = `no image chosen for ${needed.id}, so this layer isn't drawn: import_image, then set ${needed.id}`;
    if (Object.keys(fromPalette).length) o.coloursFromPalette = fromPalette;
    const c = plan.cycles[l.id];
    if (c !== undefined) {
      o.loop = `${c} cycle${c === 1 ? "" : "s"} per loop, speed ${cformat("%+.1f", speedChange(plan, l.id) * 100)}% to fit${isAdjusted(plan, l.id) ? " (more than the 5% tolerance)" : ""}`;
    }
    return o;
  });
  const loop = p.loop;
  const o: Record<string, Json> = {
    name: p.name,
    loop: {
      variety: loop.variety, lockedDuration: loop.lockedDuration ?? null, maxDuration: loop.maxDuration ?? null,
      motionIntensity: loop.motionIntensity, duration: plan.duration, frames: plan.frameCount, fps: plan.fps,
      note: loop.lockedDuration !== undefined ? "length locked"
        : loop.maxDuration !== undefined ? `length chosen by the loop solver, at most ${cformat("%g", loop.maxDuration)}s`
        : `length chosen by the loop solver, aiming for ${{ shorter: 10, balanced: 20, longer: 30 }[loop.variety]}s`,
    },
    export: {
      resolution: resolutionLabel(p.export.resolution), fps: p.export.fps, quality: p.export.quality,
      estimatedSize: `${cformat("%.0f", estimatedBytes(p.export, plan.duration) / 1e6)} MB`,
    },
    layers,
    palette: [...p.palette],
    grade: gradeJSON(p.grade),
  };
  if (file) o.file = file;
  const broken = problems(p);
  if (broken.length) o.limitsAlreadyBroken = broken.map(describeProblem);
  return o;
}
