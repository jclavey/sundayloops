// The project (LoopCore/Project.swift, Loop*.swift, ExportSettings.swift,
// Grade.swift, LayerStack.swift). Plain immutable data: edits return a new
// project, so undo can keep snapshots.

import { link, linkedContent, makeContent, newContent, resolved, scaledMotion, images as contentImages, type LayerContent } from "./content";
import { findType, standardPalette, type BlendMode, type LayerType } from "./declarations";

/** The newest project file version this app reads. It writes the lowest version
 *  that can read each project (`fileVersion` in file.ts), so a project that uses
 *  nothing new still opens in older apps. */
export const currentVersion = 6;

export interface Layer {
  readonly id: string;          // a UUID, upper case as Swift writes it
  readonly name: string;
  readonly isVisible: boolean;
  readonly opacity: number;
  readonly blendMode: BlendMode;
  readonly seed: number;        // UInt32
  /** Locked layers are left alone by Randomise and can't be edited. */
  readonly isLocked: boolean;
  readonly content: LayerContent;
}

export type Variety = "shorter" | "balanced" | "longer";
export const varietyTarget: Record<Variety, number> = { shorter: 10, balanced: 20, longer: 30 };

export interface LoopSettings {
  readonly variety: Variety;
  /** When set, the loop is this long (to the nearest frame) and speeds adjust to fit. */
  readonly lockedDuration?: number;
  /** The longest the loop may be. */
  readonly maxDuration?: number;
  /** Scales every layer's speed (each within its range). 0 to 2. */
  readonly motionIntensity: number;
}

export type Resolution = "p1080" | "p900" | "p720" | "p540";
export type Quality = "standard" | "high" | "maximum";
export interface ExportSettings { readonly resolution: Resolution; readonly fps: number; readonly quality: Quality }

export const resolutionSize: Record<Resolution, [number, number]> = { p1080: [1920, 1080], p900: [1600, 900], p720: [1280, 720], p540: [960, 540] };
export const frameRates = [24, 25, 30, 50, 60];

/** Average bitrate in bits per second: the 1080p60 figure scaled by pixel rate to the power 0.75. */
export function bitrate(e: ExportSettings): number {
  const [w, h] = resolutionSize[e.resolution];
  const mbps = { standard: 15, high: 25, maximum: 40 }[e.quality];
  return Math.trunc(mbps * 1_000_000 * Math.pow((w * h * e.fps) / (1920 * 1080 * 60), 0.75));
}

/** The final grade (LoopCore/Grade.swift), applied after compositing. */
export interface Grade {
  readonly brightness: number;
  readonly contrast: number;
  readonly saturation: number;
  readonly tint: string;
  readonly tintAmount: number;
  readonly vignette: number;
  /** "#RRGGBB" or "palette". */
  readonly vignetteColor: string;
  readonly textSafe: "off" | "centre" | "lowerThird";
  readonly textSafeAmount: number;
  /** Bloom (milestone 5 on): glow added round bright parts, 0 (off) to 1, and its size, 0 (tight) to 1 (wide). */
  readonly bloom: number;
  readonly bloomSize: number;
}

export const neutralGrade: Grade = {
  brightness: 0, contrast: 0, saturation: 0, tint: "#A3824C", tintAmount: 0, vignette: 0,
  vignetteColor: "#000000", textSafe: "off", textSafeAmount: 0.5, bloom: 0, bloomSize: 0.4,
};

export interface Project {
  readonly version: number;
  readonly name: string;
  readonly loop: LoopSettings;
  /** The first layer is the background; the rest are composited on top in order. */
  readonly layers: readonly Layer[];
  /** 3 to 5 colours, dark to light, that layers can follow. */
  readonly palette: readonly string[];
  readonly grade: Grade;
  readonly export: ExportSettings;
}

export const newId = () => crypto.randomUUID().toUpperCase();

/** A new layer of `type` with the type's default opacity and blend mode, and its settings' starting values
 *  (`startingValues`: new Sprites drift). Files are read with `decodeContent`, never this. */
export function newLayer(type: LayerType, opts: { name?: string; seed?: number; followingPalette?: boolean } = {}): Layer {
  return {
    id: newId(), name: opts.name ?? type.name, isVisible: true, opacity: type.defaultOpacity,
    blendMode: type.defaultBlend, seed: opts.seed ?? 1, isLocked: false,
    content: opts.followingPalette ? linkedContent(type) : newContent(type),
  };
}

/**
 * The frame rate a project someone starts exports at: smooth enough behind
 * lyrics, and about 40% smaller than 60 (37 MB against 63 for 20 s at High). `newProject` keeps 60 because the
 * check scenes (and their frozen references) are built with it; the places
 * people start projects use `startingProject`. Saved projects keep theirs.
 */
export const startingFps = 30;
/** `p` as a project someone has just started: exporting at `startingFps`. */
export const startingProject = (p: Project): Project => ({ ...p, export: { ...p.export, fps: startingFps } });

export function newProject(name: string, layers: Layer[]): Project {
  return {
    version: currentVersion, name, layers,
    loop: { variety: "balanced", motionIntensity: 1 },
    palette: standardPalette.colors, grade: neutralGrade,
    export: { resolution: "p1080", fps: 60, quality: "high" },
  };
}

/** A layer's content as it renders: palette colours filled in, speed scaled by the motion intensity. */
export function renderContent(p: Project, layer: Layer): LayerContent {
  return scaledMotion(resolved(layer.content, [...p.palette]), p.loop.motionIntensity);
}

export const projectImages = (p: Project) => p.layers.flatMap((l) => contentImages(l.content));

// MARK: - Editing the stack (LayerStack.swift). Index 0 is the background:
// there is always exactly one, it can't be removed, and nothing moves below it.

export const indexOf = (p: Project, id: string) => p.layers.findIndex((l) => l.id === id);

export function updateLayer(p: Project, id: string, change: (l: Layer) => Layer): Project {
  return { ...p, layers: p.layers.map((l) => (l.id === id ? change(l) : l)) };
}

/** Adds a layer above `aboveId` (or at the top). */
export function addLayer(p: Project, layer: Layer, aboveId?: string): Project {
  const i = aboveId !== undefined ? indexOf(p, aboveId) : -1;
  const at = Math.max(i >= 0 ? i + 1 : p.layers.length, 1);
  const layers = [...p.layers];
  layers.splice(at, 0, layer);
  return { ...p, layers };
}

/** Removes a layer (not the background). Returns the project and the id to select next. */
export function removeLayer(p: Project, id: string): [Project, string | undefined] {
  const i = indexOf(p, id);
  if (i <= 0) return [p, undefined];
  const layers = p.layers.filter((_, j) => j !== i);
  return [{ ...p, layers }, layers[i - 1].id];
}

/** Copies a layer, with a new id, just above it. It takes `seed`, as a copy with the
 *  same pattern would sit exactly over the original and look as if nothing was added. */
export function duplicateLayer(p: Project, id: string, seed: number): [Project, string | undefined] {
  const i = indexOf(p, id);
  if (i <= 0) return [p, undefined];
  const copy = { ...p.layers[i], id: newId(), name: p.layers[i].name + " copy", seed };
  const layers = [...p.layers];
  layers.splice(i + 1, 0, copy);
  return [{ ...p, layers }, copy.id];
}

/** Moves a layer up (positive) or down (negative), staying above the background. */
export function moveLayer(p: Project, id: string, delta: number): Project {
  const i = indexOf(p, id);
  if (i <= 0) return p;
  const to = Math.min(Math.max(i + delta, 1), p.layers.length - 1);
  if (to === i) return p;
  const layers = [...p.layers];
  const [l] = layers.splice(i, 1);
  layers.splice(to, 0, l);
  return { ...p, layers };
}

export function canMove(p: Project, id: string, delta: number): boolean {
  const i = indexOf(p, id);
  return i > 0 && i + delta >= 1 && i + delta < p.layers.length;
}

/** What File › New starts with (Project.starter): a gradient and a morphing
 *  colour. Given a palette (the one chosen for new projects), it takes it and
 *  its layers follow it. */
export function starterProject(palette?: readonly string[]): Project {
  const gradient = findTypeOrThrow("gradient"), morph = findTypeOrThrow("morph");
  let layers: Layer[] = [
    { ...newLayer(gradient), name: "Background" },
    { ...newLayer(morph), name: "Morphing colour", opacity: 0.55, blendMode: "screen", seed: 7,
      content: makeContent(morph, { colors: ["#000000", "#355979", "#CEA753"] }) },
  ];
  if (palette) {
    layers = layers.map((l) => ({ ...l, content: l.content.type.params.reduce((c, spec) =>
      spec.type.kind === "colors" ? link(c, spec.id, true, [...palette]) : c, l.content) }));
  }
  return { ...newProject("Untitled", layers), ...(palette ? { palette: [...palette] } : {}) };
}

function findTypeOrThrow(id: string): LayerType {
  const t = findType(id);
  if (!t) throw new Error(`No layer type ${id}`);
  return t;
}

/** "1080p" */
export const resolutionLabel = (r: Resolution) => `${resolutionSize[r][1]}p`;

/** The export's file name, such as `Advent Glow 1080p60 18s.mp4` (ExportSettings.fileName). */
export function exportFileName(p: Project, duration: number): string {
  const secs = Math.round(duration) === duration ? String(duration) : duration.toFixed(1);
  return `${p.name || "Untitled"} ${resolutionLabel(p.export.resolution)}${p.export.fps} ${secs}s.mp4`;
}

/** The export's size at its nominal bitrate, in bytes. */
export const estimatedBytes = (e: ExportSettings, duration: number) => Math.trunc((bitrate(e) * duration) / 8);
