// Layer type declarations, read from `data/declarations.json`: the source of
// every layer type's settings, motion, shader name and defaults, and of the
// blend modes, categories, grade settings and limits. Edit the JSON to add or
// change a type (see CLAUDE.md). It was first written from the Swift app's
// declarations, retired in milestone S phase 7.

import data from "./data/declarations.json";

/** A setting's value as project files store it: a number, a choice or image
 *  file name, colours as "#RRGGBB", a toggle, or "palette" (colours that
 *  follow the project palette). */
export type Value = number | string | string[] | boolean;

export type ParamKind =
  | { kind: "number"; min: number; max: number; format: string }
  | { kind: "signedSpeed"; min: number; max: number; format: string; directions: [string, string] }
  | { kind: "choice"; choices: { id: string; label: string; since?: number }[] }
  | { kind: "colors"; min: number; max: number }
  | { kind: "toggle" }
  | { kind: "image" };

export type PalettePick =
  | { pick: "all" }
  | { pick: "darkest"; n: number }
  | { pick: "lightest"; n: number }
  | { pick: "darkAndLight" }
  | { pick: "accent" };

export interface ParamSpec {
  id: string;
  label: string;
  type: ParamKind;
  default: Value;
  group: string;
  visibleWhen?: { param: string; values: string[] };
  palette?: PalettePick;
  /** Fine-tuning: the inspector puts it under its section's "More…" (design critique F20). Nothing else treats it differently. */
  advanced?: boolean;
  /** The project file version it needs, if added after version 4 (see `fileVersion`). */
  since?: number;
  /** false: Randomise leaves it alone (Flip: mirroring a logo's lettering or turning a figure upside down isn't a variation). */
  randomise?: false;
}

export type MotionSpec =
  | { style: "none" }
  /** `flicker`: only brightness changes (Glow), so the loop check judges the join by phase 1 equalling phase 0 alone. */
  | { style: "continuous"; speed: string; perCycle: number; noun: string; flicker?: boolean }
  | { style: "wander"; speed: string }
  | { style: "lifetimes"; speed: string };

export type BlendMode = "normal" | "screen" | "add" | "softLight" | "multiply" | "lighten";

export interface LayerType {
  id: string;
  name: string;
  summary: string;
  /** A short plain line for people choosing a layer (the Add gallery); `summary` is the assistant's fuller description. */
  caption: string;
  role: "background" | "overlay" | "either";
  category: string;
  shader: string;
  defaultOpacity: number;
  defaultBlend: BlendMode;
  motionNote: string;
  motion: MotionSpec;
  params: ParamSpec[];
  /** The project file version it needs, if added after version 4 (see `fileVersion`). */
  since?: number;
  /** false: Randomise leaves it alone (Flip: mirroring a logo's lettering or turning a figure upside down isn't a variation). */
  randomise?: false;
}

export interface NamedPalette { id: string; name: string; group: string; colors: string[] }

const decl = data as unknown as {
  layerTypes: LayerType[];
  palettes: NamedPalette[];
  standardPalette: string;
  blendModes: { id: BlendMode; name: string; /** What it does, in a line, under the Blend menu. */ hint: string; shaderIndex: number }[];
  categories: { id: string; title: string }[];
};

export const layerTypes: readonly LayerType[] = decl.layerTypes;
export const palettes: readonly NamedPalette[] = decl.palettes;
export const blendModes = decl.blendModes;
export const categories = decl.categories;
export const standardPalette: NamedPalette = palettes.find((p) => p.id === decl.standardPalette)!;

const byId = new Map(layerTypes.map((t) => [t.id, t]));
export function findType(id: string): LayerType | undefined { return byId.get(id); }
export function param(type: LayerType, id: string): ParamSpec | undefined { return type.params.find((p) => p.id === id); }

export function blendIndex(mode: BlendMode): number { return blendModes.find((b) => b.id === mode)!.shaderIndex; }

export const canBeBackground = (t: LayerType) => t.role !== "overlay";
export const canBeOverlay = (t: LayerType) => t.role !== "background";

/** Setting groups in declaration order. */
export function groups(t: LayerType): string[] {
  const seen: string[] = [];
  for (const p of t.params) if (!seen.includes(p.group)) seen.push(p.group);
  return seen;
}
