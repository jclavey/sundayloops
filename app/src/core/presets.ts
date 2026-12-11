// Presets: whole designs to start from, and single layers to add. The
// built-in ones are in `data/presets.json` (first written from the Swift
// app's presets, now the source). The user's own are `.sundayloop` files in the app's
// data folder (`UserPresets`, files/userStore.ts).

import { decodeProject } from "./file";
import data from "./data/declarations.json";
import presetData from "./data/presets.json";
import { newId, type Layer, type Project } from "./project";

export interface Preset {
  /** "midnight-silk" for a built-in; "user/project/Name" or "user/layer/Name" for the user's own. */
  id: string;
  name: string;
  group: string;
  summary: string;
  kind: "project" | "layer";
  /** For a layer preset, a project holding just that layer (and the palette it was made with). */
  project: Project;
  /** The user's own: its file, which holds any images. */
  path?: string;
}

export const presetGroups: readonly string[] = (data as unknown as { presetGroups: string[] }).presetGroups;

export const builtInPresets: readonly Preset[] = (presetData as { id: string; name: string; group: string; summary: string; project: string }[])
  .map((p) => ({ id: p.id, name: p.name, group: p.group, summary: p.summary, kind: "project", project: decodeProject(p.project) }));

export const findPreset = (id: string) => builtInPresets.find((p) => p.id === id);

/** A new project from this preset, with new layer ids. */
export function projectFrom(preset: Preset): Project {
  return { ...preset.project, name: preset.name, layers: preset.project.layers.map((l) => ({ ...l, id: newId() })) };
}

/** A layer preset's layer, with a new id. */
export function layerFrom(preset: Preset): Layer | undefined {
  const l = preset.project.layers.at(-1);
  return preset.kind === "layer" && l ? { ...l, id: newId() } : undefined;
}
