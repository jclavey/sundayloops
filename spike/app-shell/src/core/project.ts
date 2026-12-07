// The project (LoopCore/Project.swift, Loop*.swift, ExportSettings.swift,
// Grade.swift, LayerStack.swift). Plain immutable data: edits return a new
// project, so undo can keep snapshots.

import { linkedContent, makeContent, resolved, scaledMotion, images as contentImages, type LayerContent } from "./content";
import { standardPalette, type BlendMode, type LayerType } from "./declarations";

export const currentVersion = 4;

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

/** The final grade. Not rendered by the spike yet, but kept and saved exactly. */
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
}

export const neutralGrade: Grade = {
  brightness: 0, contrast: 0, saturation: 0, tint: "#A3824C", tintAmount: 0, vignette: 0,
  vignetteColor: "#000000", textSafe: "off", textSafeAmount: 0.5,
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

/** A new layer of `type` with the type's default opacity and blend mode. */
export function newLayer(type: LayerType, opts: { name?: string; seed?: number; followingPalette?: boolean } = {}): Layer {
  return {
    id: newId(), name: opts.name ?? type.name, isVisible: true, opacity: type.defaultOpacity,
    blendMode: type.defaultBlend, seed: opts.seed ?? 1, isLocked: false,
    content: opts.followingPalette ? linkedContent(type) : makeContent(type),
  };
}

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

/** Copies a layer, with a new id, just above it. */
export function duplicateLayer(p: Project, id: string): [Project, string | undefined] {
  const i = indexOf(p, id);
  if (i <= 0) return [p, undefined];
  const copy = { ...p.layers[i], id: newId(), name: p.layers[i].name + " copy" };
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
