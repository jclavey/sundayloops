// The user's own palettes and presets (LoopCore/UserPalettes.swift and
// UserPresets in Presets.swift), in the app's data folder:
//
//     Palettes/<Name>.json              {"colors": [...], "name": ...}
//     Palettes/new-projects.json        {"palette": "<id>"}: what new projects start with
//     Presets/Projects/<Name>.sundayloop
//     Presets/Layers/<Name>.sundayloop  a project holding just the layer, and its palette
//
// The file work goes through `UserFiles`, so the logic can be tested without
// Tauri; `tauriFiles` is the app's. Deleting moves a file to the Trash (the
// Recycle Bin on Windows), so it can be put back.

import { normaliseHex } from "../core/color";
import { canBeOverlay, palettes as builtInPalettes, type NamedPalette } from "../core/declarations";
import { decodeProject, encodeProject } from "../core/file";
import { paletteCount } from "../core/palettes";
import { projectImages, type Layer, type Project } from "../core/project";
import { newProject } from "../core/project";
import type { Preset } from "../core/presets";

export interface UserFiles {
  /** The folders, created if missing. */
  folders(): Promise<{ palettes: string; presetProjects: string; presetLayers: string }>;
  /** File names in a folder (none if it's missing). */
  list(folder: string): Promise<string[]>;
  readText(path: string): Promise<string>;
  writeText(path: string, text: string): Promise<void>;
  exists(path: string): Promise<boolean>;
  remove(path: string): Promise<void>;
  trash(path: string): Promise<void>;
  /** A project file, with the images it uses from `assetsFrom` (a project's file, as save_project takes it). */
  writeProject(path: string, json: string, assetsFrom: string | null, used: string[], thumbnail?: Uint8Array): Promise<void>;
  readProject(path: string): Promise<string>;
}

export class UserStoreError extends Error {}

export const userGroup = "Yours";
const idPrefix = "user/";
const newProjectsFile = "new-projects.json";
const byName = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });
const sameName = (a: string, b: string) => a.localeCompare(b, undefined, { sensitivity: "accent" }) === 0;
const join = (dir: string, name: string) => `${dir}${dir.includes("\\") ? "\\" : "/"}${name}`;
const stem = (file: string) => file.replace(/\.[^.]*$/, "");

/** A name usable as a file name: no slashes or colons, no leading dot, at most 80 characters. */
export function fileName(name: string): string {
  let s = name.replaceAll("/", "-").replaceAll(":", "-").trim();
  while (s.startsWith(".")) s = s.slice(1);
  return [...s].slice(0, 80).join("");
}

export class UserPalettes {
  constructor(private readonly files: UserFiles) {}

  /** Saved palettes, by name. Files that can't be read, or have the wrong number of colours, are skipped. */
  async list(): Promise<NamedPalette[]> {
    const { palettes: dir } = await this.files.folders();
    const out: NamedPalette[] = [];
    for (const f of await this.files.list(dir)) {
      if (!f.endsWith(".json") || f === newProjectsFile) continue;
      try {
        const s = JSON.parse(await this.files.readText(join(dir, f))) as { colors?: unknown };
        if (!Array.isArray(s.colors) || s.colors.length < paletteCount.min || s.colors.length > paletteCount.max) continue;
        const name = stem(f);
        out.push({ id: idPrefix + name, name, group: userGroup, colors: s.colors.map((c) => normaliseHex(String(c))) });
      } catch { /* skipped */ }
    }
    return out.sort((a, b) => byName.compare(a.name, b.name));
  }

  /** Every palette: built-in, then the user's. */
  async all(): Promise<NamedPalette[]> { return [...builtInPalettes, ...(await this.list())]; }

  /** A palette by id, or by name (case ignored), built-in or saved. */
  async find(key: string): Promise<NamedPalette | undefined> {
    const all = await this.all();
    return all.find((p) => p.id === key) ?? all.find((p) => sameName(p.name, key));
  }

  /** Saves a palette under a name. Refuses to replace one with the same name
   *  unless `replace`, and refuses a built-in palette's name. */
  async save(name: string, colors: string[], replace = false): Promise<NamedPalette> {
    const clean = fileName(name);
    if (!clean) throw new UserStoreError("A palette needs a name");
    if (colors.length < paletteCount.min || colors.length > paletteCount.max) {
      throw new UserStoreError(`A palette has ${paletteCount.min} to ${paletteCount.max} colours; got ${colors.length}`);
    }
    const builtIn = builtInPalettes.find((p) => sameName(p.name, clean));
    if (builtIn) throw new UserStoreError(`“${builtIn.name}” is a built-in palette; choose another name`);
    const { palettes: dir } = await this.files.folders();
    const path = join(dir, `${clean}.json`);
    // By name too, case ignored, as on the Mac's and Windows' file systems.
    if (!replace && ((await this.files.exists(path)) || (await this.list()).some((p) => sameName(p.name, clean)))) {
      throw new UserStoreError(`There's already a palette called “${clean}”`);
    }
    const hex = colors.map(normaliseHex);
    await this.files.writeText(path, JSON.stringify({ colors: hex, name: clean }, null, 2));
    return { id: idPrefix + clean, name: clean, group: userGroup, colors: hex };
  }

  /** Moves a saved palette to the Trash, so it can be put back. */
  async delete(p: NamedPalette): Promise<void> {
    if (!p.id.startsWith(idPrefix)) throw new UserStoreError("Built-in palettes can't be deleted");
    const { palettes: dir } = await this.files.folders();
    await this.files.trash(join(dir, `${p.name}.json`));
  }

  /** The id of the palette new projects start with, if one is chosen. */
  async newProjectPaletteId(): Promise<string | undefined> {
    const { palettes: dir } = await this.files.folders();
    try { return (JSON.parse(await this.files.readText(join(dir, newProjectsFile))) as { palette?: string }).palette; } catch { return undefined; }
  }

  /** Chooses the palette new projects start with (an id), or undefined for the standard one. */
  async setNewProjectPalette(id: string | undefined): Promise<void> {
    const { palettes: dir } = await this.files.folders();
    const path = join(dir, newProjectsFile);
    if (id === undefined) { if (await this.files.exists(path)) await this.files.remove(path); return; }
    await this.files.writeText(path, JSON.stringify({ palette: id }));
  }

  /** The palette new projects start with: the chosen one, if it still exists. */
  async newProjectPalette(): Promise<NamedPalette | undefined> {
    const id = await this.newProjectPaletteId();
    return id === undefined ? undefined : (await this.all()).find((p) => p.id === id);
  }
}

export class UserPresets {
  constructor(private readonly files: UserFiles) {}

  private async folder(kind: Preset["kind"]) {
    const f = await this.files.folders();
    return kind === "project" ? f.presetProjects : f.presetLayers;
  }

  async list(): Promise<Preset[]> {
    const out: Preset[] = [];
    for (const kind of ["project", "layer"] as const) {
      const dir = await this.folder(kind);
      for (const f of (await this.files.list(dir)).filter((f) => f.endsWith(".sundayloop")).sort(byName.compare)) {
        const path = join(dir, f);
        let p: Project;
        try { p = decodeProject(await this.files.readProject(path)); } catch { continue; }
        if (p.layers.length === 0) continue;
        const name = stem(f);
        out.push({ id: `user/${kind}/${name}`, name, group: userGroup, kind, project: p, path,
          summary: kind === "layer" ? `${p.layers[0].content.type.name} layer` : `${p.layers.length} layers` });
      }
    }
    return out;
  }

  async find(id: string): Promise<Preset | undefined> { return (await this.list()).find((p) => p.id === id); }

  /** Saves a whole project as a preset, with the images it uses from `assetsFrom`
   *  (the project's file). Refuses to replace one with the same name unless `replace`. */
  saveProject(project: Project, name: string, assetsFrom: string | null, replace = false, thumbnail?: Uint8Array): Promise<Preset> {
    return this.write(project, name, "project", assetsFrom, replace, thumbnail);
  }

  /** Saves one layer (above the background) as a preset, with the project's
   *  palette, so it looks the same until the palette changes. */
  async saveLayer(layer: Layer, palette: readonly string[], name: string, assetsFrom: string | null, replace = false, thumbnail?: Uint8Array): Promise<Preset> {
    if (!canBeOverlay(layer.content.type)) throw new UserStoreError(`${layer.content.type.name} can only be a background`);
    return this.write({ ...newProject(name, [layer]), palette: [...palette] }, name, "layer", assetsFrom, replace, thumbnail);
  }

  private async write(project: Project, name: string, kind: Preset["kind"], assetsFrom: string | null, replace: boolean, thumbnail?: Uint8Array): Promise<Preset> {
    const clean = fileName(name);
    if (!clean) throw new UserStoreError("A preset needs a name");
    const path = join(await this.folder(kind), `${clean}.sundayloop`);
    if (!replace && (await this.files.exists(path))) throw new UserStoreError(`There's already a ${kind} preset called "${clean}"`);
    const p = { ...project, name: clean };
    await this.files.writeProject(path, encodeProject(p), assetsFrom, projectImages(p), thumbnail);
    return { id: `user/${kind}/${clean}`, name: clean, group: userGroup, summary: "", kind, project: p, path };
  }

  /** Moves a preset to the Trash, so it can be put back. */
  async delete(preset: Preset): Promise<void> {
    if (!preset.path) throw new UserStoreError("Built-in presets can't be deleted");
    await this.files.trash(preset.path);
  }
}

/** The app's files, through its Rust commands (scoped to the app's data folder). */
export async function tauriFiles(): Promise<UserFiles> {
  const { invoke } = await import("@tauri-apps/api/core");
  let folders: Promise<{ palettes: string; presetProjects: string; presetLayers: string }> | null = null;
  return {
    folders: () => (folders ??= invoke("user_folders")),
    list: (folder) => invoke<string[]>("list_assets", { folder }),
    readText: async (path) => new TextDecoder().decode(await invoke<ArrayBuffer>("read_file", { path })),
    writeText: (path, text) => invoke("write_file", new TextEncoder().encode(text), { headers: { path: encodeURIComponent(path) } }),
    exists: (path) => invoke<boolean>("file_exists", { path }),
    remove: (path) => invoke("trash_file", { path, permanently: true }),
    trash: (path) => invoke("trash_file", { path, permanently: false }),
    writeProject: (path, json, assetsFrom, used, thumbnail) => invoke("save_project", { path, json, assetsFrom, used, thumbnail: thumbnail ? [...thumbnail] : null }),
    readProject: async (path) => (await invoke<{ json: string }>("read_project", { path })).json,
  };
}
