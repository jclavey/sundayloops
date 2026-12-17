// Project files (LoopCore/ProjectFile.swift): JSON of any known version,
// upgraded when read, and written as Swift writes it (sorted keys, pretty
// printed), so a file saved here reads the same in the Mac app and the
// reverse. Project files (.sundayloop) and assets are in files/.

import { normaliseHex } from "./color";
import { decodeContent, encodeContent } from "./content";
import data from "./data/declarations.json";
import { blendModes, findType, param, standardPalette, type BlendMode } from "./declarations";
import { currentVersion, neutralGrade, type ExportSettings, type Grade, type Layer, type LoopSettings, type Project } from "./project";

import { NewerFileError } from "./errors";

export class ProjectFileError extends Error {}

type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
type Obj = { [k: string]: Json };

const isObj = (v: unknown): v is Obj => typeof v === "object" && v !== null && !Array.isArray(v);

function need<T>(v: T | undefined, what: string): T {
  if (v === undefined || v === null) throw new ProjectFileError(`Missing ${what}`);
  return v;
}
function num(v: Json | undefined, what: string): number {
  if (typeof v !== "number") throw new ProjectFileError(`${what} should be a number`);
  return v;
}
function str(v: Json | undefined, what: string): string {
  if (typeof v !== "string") throw new ProjectFileError(`${what} should be text`);
  return v;
}
function bool(v: Json | undefined, what: string): boolean {
  if (typeof v !== "boolean") throw new ProjectFileError(`${what} should be true or false`);
  return v;
}
function oneOf<T extends string>(v: Json | undefined, options: readonly T[], what: string): T {
  if (typeof v !== "string" || !options.includes(v as T)) throw new ProjectFileError(`${what}: unknown value ${JSON.stringify(v)}`);
  return v as T;
}

/** Decodes project JSON of any known version. */
export function decodeProject(text: string): Project {
  let dict: Json;
  try { dict = JSON.parse(text); } catch { throw new ProjectFileError("Not a project file"); }
  if (!isObj(dict)) throw new ProjectFileError("Not a project file");
  const version = typeof dict.version === "number" && Number.isInteger(dict.version) ? dict.version : 1;
  if (version > currentVersion) {
    throw new NewerFileError(`It uses things from a newer version of SundayLoops (file version ${version}). Update SundayLoops (Help › Check for Updates…) to open it.`);
  }
  if (version < 2) dict = upgrade1to2(dict);
  if (version < 3) dict = upgrade2to3(dict);
  if (version < 4) dict = upgrade3to4(dict);
  // Version 5 reads as version 4: it only says that the file uses something
  // added since (a layer type, setting, choice or grade setting marked `since`).
  return fromJson(dict);
}

function fromJson(d: Obj): Project {
  const loopRaw = need(d.loop, "loop");
  if (!isObj(loopRaw)) throw new ProjectFileError("loop should be an object");
  const loop: LoopSettings = {
    variety: loopRaw.variety === undefined ? "balanced" : oneOf(loopRaw.variety, ["shorter", "balanced", "longer"] as const, "loop › variety"),
    ...(loopRaw.lockedDuration != null ? { lockedDuration: num(loopRaw.lockedDuration, "loop › lockedDuration") } : {}),
    ...(loopRaw.maxDuration != null ? { maxDuration: num(loopRaw.maxDuration, "loop › maxDuration") } : {}),
    motionIntensity: loopRaw.motionIntensity == null ? 1 : num(loopRaw.motionIntensity, "loop › motionIntensity"),
  };
  const exp = need(d.export, "export");
  if (!isObj(exp)) throw new ProjectFileError("export should be an object");
  const exportSettings: ExportSettings = {
    resolution: oneOf(exp.resolution, ["p1080", "p900", "p720", "p540"] as const, "export › resolution"),
    fps: num(exp.fps, "export › fps"),
    quality: oneOf(exp.quality, ["standard", "high", "maximum"] as const, "export › quality"),
  };
  const layersRaw = need(d.layers, "layers");
  if (!Array.isArray(layersRaw)) throw new ProjectFileError("layers should be a list");
  const blendIds = blendModes.map((b) => b.id);
  const layers: Layer[] = layersRaw.map((l, i) => {
    if (!isObj(l)) throw new ProjectFileError(`layer ${i} should be an object`);
    const content = need(l.content, `layer ${i} › content`);
    if (!isObj(content)) throw new ProjectFileError(`layer ${i} › content should be an object`);
    return {
      id: str(l.id, `layer ${i} › id`).toUpperCase(),
      name: str(l.name, `layer ${i} › name`),
      isVisible: bool(l.isVisible, `layer ${i} › isVisible`),
      opacity: num(l.opacity, `layer ${i} › opacity`),
      blendMode: oneOf(l.blendMode, blendIds, `layer ${i} › blendMode`) as BlendMode,
      seed: num(l.seed, `layer ${i} › seed`) >>> 0,
      isLocked: bool(l.isLocked, `layer ${i} › isLocked`),
      content: decodeContent({ type: str(content.type, `layer ${i} › type`), settings: (isObj(content.settings) ? content.settings : {}) as never }),
    };
  });
  const paletteRaw = need(d.palette, "palette");
  if (!Array.isArray(paletteRaw)) throw new ProjectFileError("palette should be a list");
  return {
    version: currentVersion,
    name: str(d.name, "name"),
    loop, layers, export: exportSettings,
    palette: paletteRaw.map((c) => normaliseHex(str(c, "palette colour"))),
    grade: decodeGrade(need(d.grade, "grade")),
  };
}

function decodeGrade(g: Json): Grade {
  if (!isObj(g)) throw new ProjectFileError("grade should be an object");
  const n = (k: keyof Grade, def: number) => (g[k] == null ? def : num(g[k], `grade › ${k}`));
  // A colour or area this version can't read is black, or off, rather than an error.
  let vignetteColor = "#000000";
  if (g.vignetteColor === "palette") vignetteColor = "palette";
  else if (typeof g.vignetteColor === "string") { try { vignetteColor = normaliseHex(g.vignetteColor); } catch { /* black */ } }
  const textSafe = ["off", "centre", "lowerThird"].includes(g.textSafe as string) ? (g.textSafe as Grade["textSafe"]) : "off";
  return {
    brightness: n("brightness", 0), contrast: n("contrast", 0), saturation: n("saturation", 0),
    tint: g.tint == null ? neutralGrade.tint : normaliseHex(str(g.tint, "grade › tint")),
    tintAmount: n("tintAmount", 0), vignette: n("vignette", 0), vignetteColor, textSafe,
    textSafeAmount: n("textSafeAmount", 0.5),
    // Added after version 4's files were first written: missing means off, so no upgrade.
    bloom: n("bloom", neutralGrade.bloom), bloomSize: n("bloomSize", neutralGrade.bloomSize),
  };
}

/** The project as JSON, as Swift's JSONEncoder writes it (sorted keys, pretty printed). */
export function encodeProject(p: Project): string {
  const g = p.grade;
  const grade: Obj = {
    brightness: g.brightness, contrast: g.contrast, saturation: g.saturation, tint: g.tint, tintAmount: g.tintAmount,
    vignette: g.vignette, textSafe: g.textSafe, textSafeAmount: g.textSafeAmount,
  };
  if (g.vignetteColor !== "#000000") grade.vignetteColor = g.vignetteColor;   // black isn't written
  // Bloom isn't written while it's as new, so files without it re-save as they were.
  if (g.bloom !== neutralGrade.bloom || g.bloomSize !== neutralGrade.bloomSize) { grade.bloom = g.bloom; grade.bloomSize = g.bloomSize; }
  const loop: Obj = { variety: p.loop.variety };
  if (p.loop.lockedDuration !== undefined) loop.lockedDuration = p.loop.lockedDuration;
  if (p.loop.maxDuration !== undefined) loop.maxDuration = p.loop.maxDuration;
  if (p.loop.motionIntensity !== 1) loop.motionIntensity = p.loop.motionIntensity;   // 1 isn't written
  const obj: Obj = {
    version: fileVersion(p), name: p.name, loop, palette: [...p.palette], grade,
    export: { resolution: p.export.resolution, fps: p.export.fps, quality: p.export.quality },
    layers: p.layers.map((l) => ({
      id: l.id, name: l.name, isVisible: l.isVisible, opacity: l.opacity, blendMode: l.blendMode,
      seed: l.seed, isLocked: l.isLocked, content: encodeContent(l.content) as unknown as Json,
    })),
  };
  return swiftJSON(obj);
}

/** The grade settings that need a newer file version than 4, by id. */
const gradeSince = new Map((data.gradeSettings as { id: string; since?: number }[]).filter((g) => g.since).map((g) => [g.id, g.since!]));

/**
 * The lowest project file version that can read `p` without losing anything.
 * Apps refuse a file of a newer version than they know, with a message to
 * update, but open an older one and quietly drop what they don't know (an
 * unknown setting, so a later save loses it) or fail on it (an unknown layer
 * type). So anything added since version 4 (SundayLoops 2.0.0) is marked in
 * the declarations with the version it needs, `since`, and a project that uses
 * it is written as that version: a layer type, a setting not at its default
 * (older apps take the default), a choice, or a grade setting that is written.
 * A project that uses none of them stays version 4, and still opens in 2.0.0.
 */
export function fileVersion(p: Project): number {
  let v = 4;
  const need = (since: number | undefined) => { if (since && since > v) v = since; };
  for (const [id, since] of gradeSince) if (p.grade[id as keyof Grade] !== neutralGrade[id as keyof Grade]) need(since);
  for (const l of p.layers) {
    const type = l.content.type;
    need(type.since);
    for (const spec of type.params) {
      const value = l.content.params[spec.id];
      if (spec.since && JSON.stringify(value) !== JSON.stringify(spec.default)) need(spec.since);
      if (spec.type.kind === "choice") need(spec.type.choices.find((c) => c.id === value)?.since);
    }
  }
  return v;
}

/** Foundation's pretty-printed, sorted-keys JSON: two-space indents and "key" : value. */
export function swiftJSON(v: Json, indent = ""): string {
  const inner = indent + "  ";
  if (Array.isArray(v)) {
    if (v.length === 0) return "[\n\n" + indent + "]";
    return "[\n" + v.map((x) => inner + swiftJSON(x, inner)).join(",\n") + "\n" + indent + "]";
  }
  if (isObj(v)) {
    const keys = Object.keys(v).filter((k) => v[k] !== undefined).sort();
    if (keys.length === 0) return "{\n\n" + indent + "}";
    return "{\n" + keys.map((k) => `${inner}${JSON.stringify(k)} : ${swiftJSON(v[k], inner)}`).join(",\n") + "\n" + indent + "}";
  }
  if (typeof v === "string") return JSON.stringify(v).replace(/\//g, "\\/");
  return JSON.stringify(v);
}

// MARK: - Upgrades (as ProjectFile.swift)

/** Version 2: a fixed duration becomes a locked length; gradient turns become a rotation speed. */
function upgrade1to2(old: Obj): Obj {
  const d: Obj = { ...old };
  const duration = typeof old.duration === "number" ? old.duration : 20;
  delete d.duration;
  d.loop = { variety: "balanced", lockedDuration: duration };
  d.version = 2;
  const layers = Array.isArray(old.layers) ? old.layers : [];
  d.layers = layers.map((layer) => {
    if (!isObj(layer)) return layer;
    const l: Obj = { ...layer, isLocked: false };
    // Swift's synthesized enum coding: {"gradient": {"_0": {...}}}.
    const content = layer.content;
    if (isObj(content)) {
      const [type, wrapped] = Object.entries(content)[0] ?? [];
      if (type !== undefined && isObj(wrapped) && isObj(wrapped._0)) {
        const settings: Obj = { ...wrapped._0 };
        if (type === "gradient") {
          const turns = typeof settings.turns === "number" && Number.isInteger(settings.turns) ? settings.turns : 0;
          delete settings.turns;
          settings.rotationSpeed = (turns * 360) / duration;
        }
        l.content = { type, settings };
      }
    }
    return l;
  });
  return d;
}

/** Version 3 adds the project palette and the final grade, neutral, so old files look the same. */
function upgrade2to3(old: Obj): Obj {
  return { ...old, palette: [...standardPalette.colors], grade: {}, version: 3 };
}

/** Version 4: every type places points with x and y from 0 to 1, from the bottom left. */
function upgrade3to4(old: Obj): Obj {
  const renames: Record<string, [string | null, string]> = {
    gradient: ["centerX", "centerY"], rays: ["originX", "originY"], flare: ["originX", "originY"], aurora: [null, "position"],
  };
  const layers = Array.isArray(old.layers) ? old.layers : [];
  return {
    ...old, version: 4,
    layers: layers.map((layer) => {
      if (!isObj(layer) || !isObj(layer.content)) return layer;
      const type = layer.content.type;
      const keys = typeof type === "string" ? renames[type] : undefined;
      if (!keys || !isObj(layer.content.settings)) return layer;
      const settings: Obj = { ...layer.content.settings };
      const clamped = (v: number, id: string) => {
        const spec = findType(type as string) && param(findType(type as string)!, id);
        return spec && spec.type.kind === "number" ? Math.min(Math.max(v, spec.type.min), spec.type.max) : v;
      };
      const [xKey, yKey] = keys;
      if (xKey && xKey in settings) { const v = settings[xKey]; delete settings[xKey]; if (typeof v === "number") settings.x = clamped(0.5 + (v * 9) / 16, "x"); }
      if (yKey in settings) { const v = settings[yKey]; delete settings[yKey]; if (typeof v === "number") settings.y = clamped(0.5 + v, "y"); }
      return { ...layer, content: { ...layer.content, settings } };
    }),
  };
}
