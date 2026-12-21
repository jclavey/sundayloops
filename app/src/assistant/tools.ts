// The AI assistant's tools (AssistantTools.swift): read the project, list the
// layer types, change layers, the loop and export settings, render stills, run
// the checks and export. Every change is checked against the limits (settings,
// stack, loop length, speeds) and the comfort check (brightness, flashing)
// before it's made, and refused with the reasons if it breaks them. Locked
// layers are left alone. Replies are worded as the Swift tools word them.
//
// The tools work through a `Host`: the app's open document and its GPU work
// (appHost.ts), or a stand-in in the tests.

import { parseHex, toHex } from "../core/color";
import { converted, isLinked, image as imageSetting, makeContent } from "../core/content";
import { canBeBackground, canBeOverlay, findType, layerTypes, param, standardPalette, type LayerType, type NamedPalette } from "../core/declarations";
import { encodeProject } from "../core/file";
import { cformat, swiftDouble } from "../core/format";
import { describeProblem, gradeSettings, newProblems, problems } from "../core/limits";
import { lyricsLayout } from "../core/lyrics";
import { schemes, randomPalette, type Scheme } from "../core/palettes";
import { builtInPresets, findPreset as findBuiltIn, layerFrom, projectFrom, type Preset } from "../core/presets";
import {
  addLayer as stackAdd, exportFileName, frameRates, neutralGrade, newLayer, newProject, projectImages, removeLayer as stackRemove, startingProject,
  resolutionLabel, resolutionSize, type Grade, type Layer, type Project, type Resolution,
} from "../core/project";
import { strengths, type Scope as RandomScope, type Strength } from "../core/randomiser";
import { loopPlan, speedChange, isAdjusted, type LoopPlan } from "../core/solver";
import { brightnessPasses, comfortPasses, comfortProblems, flashPasses, maxFlashArea, maxMeanLuminance, type ComfortResult } from "../checks/comfort";
import { continuityPasses, isStill, isStillOverLoop, loopCheckPasses, loopPasses, stepRatio, type LoopResult } from "../checks/loopCheck";
import { motionSummary, travels, type MotionResult } from "../checks/motion";
import { solo } from "../checks/render";
import { changedMeanwhile, compact, dimsText, gradeJSON, isLargelyAdjusted, projectInfo, ToolError, typeInfo, valueFrom } from "./describe";
import { spriteMatches, type LibrarySprite } from "../files/spriteLibrary";
import { stringify, textSafeAreas, tools as toolSpecs, varieties, qualities, type Json } from "./specs";

export type Content = { type: "text"; text: string } | { type: "image"; mimeType: "image/png"; data: string };
export interface ToolResult { content: Content[]; isError: boolean }

export interface ToolContext {
  progress: (fraction: number, message?: string) => void;
  isCancelled: () => boolean;
}

export const noContext: ToolContext = { progress: () => {}, isCancelled: () => false };

export interface Lyrics { text: string; font: string; sizePx: number; centreY: number }
export interface ExportOutcome { seconds: number; summary: string; ok: boolean }

/** The user's palettes and presets, as src/files/userStore.ts keeps them. */
export interface PaletteStore {
  all(): Promise<NamedPalette[]>;
  find(key: string): Promise<NamedPalette | undefined>;
  save(name: string, colors: string[], replace?: boolean): Promise<NamedPalette>;
  newProjectPaletteId(): Promise<string | undefined>;
  setNewProjectPalette(id: string | undefined): Promise<void>;
  newProjectPalette(): Promise<NamedPalette | undefined>;
}
export interface PresetStore {
  list(): Promise<Preset[]>;
  saveProject(project: Project, name: string, assetsFrom: string | null, replace?: boolean, thumbnail?: Uint8Array): Promise<Preset>;
  saveLayer(layer: Layer, palette: readonly string[], name: string, assetsFrom: string | null, replace?: boolean, thumbnail?: Uint8Array): Promise<Preset>;
}

/** What the tools work on: the app's open project, its files and its GPU. */
export interface Host {
  /** Whether a project is open (not the start screen). */
  hasProject(): boolean;
  project(): Project;
  /** The project's file, or null while it's untitled. */
  filePath(): string | null;
  /** Where the project's working files are (its file, or the untitled one in the app's data folder), for copying its images. */
  storePath(): string;
  /** The images in the project's assets. */
  imageNames(): Promise<string[]>;
  /** Makes a checked change as one undo step named `action`; refused if the project changed since `before`. */
  commit(after: Project, before: Project, action: string): void;
  importImage(src: string): Promise<string>;
  /** The built-in sprite library. */
  librarySprites(): Promise<LibrarySprite[]>;
  /** Copies a library sprite into the project's assets, as importImage does; returns its file name. */
  importLibrarySprite(sprite: LibrarySprite): Promise<string>;
  /** Why the open project can't be replaced now (it has unsaved changes), or undefined if it can. */
  replaceProblem(): string | undefined;
  /** Stops the app's preview while a heavy tool runs (Preview.hold); returns the release. */
  holdPreview?(reason: string): () => void;
  /** Opens a project file in the app. `copyOf`: the project as it was when save_as wrote this copy of it. */
  open(path: string, copyOf?: Project): Promise<void>;
  /** Saves the open project to its file (File › Save). */
  save(): Promise<void>;
  /** Writes a new project file, with images from `assetsFrom` (a project or preset file); `onlyUsed` limits them to those it uses. */
  writeProject(path: string, p: Project, assetsFrom: string | null, onlyUsed?: boolean): Promise<void>;
  /** Copies images from another project or preset file into the open project's assets. */
  bringImages(fromProject: string, names: string[]): Promise<void>;
  pathInfo(path: string): Promise<{ exists: boolean; folderExists: boolean }>;
  /** Lets a movie beside the open project's file be written; returns its path. */
  allowBeside(project: string, fileName: string): Promise<string>;
  palettes: PaletteStore | null;
  presets: PresetStore | null;
  /** After a palette or preset is saved: the app's menus update. */
  storesChanged(): void;
  // GPU work, on the app's device.
  comfort(p: Project): Promise<ComfortResult>;
  loopCheck(p: Project, plan: LoopPlan): Promise<LoopResult>;
  motion(p: Project, plan: LoopPlan): Promise<MotionResult>;
  /** One checked variation (SafeRandomiser), or none. */
  variation(p: Project, strength: Strength, scope: RandomScope, seed: number): Promise<{ project: Project; seed: number; comfort: ComfortResult } | undefined>;
  thumbnail(p: Project): Promise<Uint8Array | undefined>;
  /** A frame as a PNG (base64), with sample lyrics drawn over it if given. */
  stillPNG(p: Project, plan: LoopPlan, phase: number, width: number, height: number, lyrics?: Lyrics): Promise<string>;
  /** Frames in a grid, labelled, as one PNG (base64). */
  filmstripPNG(p: Project, plan: LoopPlan, frames: { frame: number; label: string }[], tileWidth: number, tileHeight: number, columns: number): Promise<string>;
  /** Exports, then checks the file. */
  exportMovie(p: Project, path: string, ctx: ToolContext): Promise<ExportOutcome>;
  paletteFromImage(path: string): Promise<string[]>;
  fontInstalled(family: string): boolean;
  /** Installed fonts to suggest (the common presentation fonts that are). */
  someFonts(): string[];
}

const text = (s: string): ToolResult => ({ content: [{ type: "text", text: s }], isError: false });
const errorResult = (s: string): ToolResult => ({ content: [{ type: "text", text: s }], isError: true });

const uint32Max = 0xffffffff;
const randomSeed = () => 1 + Math.floor(Math.random() * (uint32Max - 1));
const extension = "sundayloop";
const baseName = (p: string) => p.split(/[\\/]/).pop() ?? p;
const stem = (p: string) => baseName(p).replace(/\.[^.]*$/, "");
const folderOf = (p: string) => p.slice(0, Math.max(p.lastIndexOf("/"), p.lastIndexOf("\\")));
const ext = (p: string) => { const b = baseName(p); const i = b.lastIndexOf("."); return i < 0 ? "" : b.slice(i + 1).toLowerCase(); };
const hex = (s: string) => { const c = parseHex(s); return c ? toHex(c) : undefined; };
/** A whole number, as Swift's JSON.int reads one. */
const whole = (v: unknown): number | undefined =>
  typeof v === "number" && Number.isInteger(v) && Math.abs(v) < 1e15 ? v : undefined;

/** Tool arguments, with errors that say what was expected. */
class Args {
  constructor(readonly values: Record<string, unknown>) {}

  /** The value, if given; null counts as not given, except where null means something. */
  get(key: string): unknown {
    const v = this.values[key];
    if (v === undefined || (v === null && key !== "locked_duration" && key !== "max_duration")) return undefined;
    return v;
  }
  has(key: string) { return this.get(key) !== undefined; }

  string(key: string): string | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    if (typeof v !== "string") throw new ToolError(`${key} must be a string`);
    return v;
  }
  required(key: string): string {
    const s = this.string(key);
    if (!s) throw new ToolError(`${key} is needed`);
    return s;
  }
  number(key: string): number | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    if (typeof v !== "number" || !Number.isFinite(v)) throw new ToolError(`${key} must be a number`);
    return v;
  }
  int(key: string): number | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    const i = whole(v);
    if (i === undefined) throw new ToolError(`${key} must be a whole number`);
    return i;
  }
  requiredInt(key: string): number {
    const i = this.int(key);
    if (i === undefined) throw new ToolError(`${key} is needed`);
    return i;
  }
  bool(key: string): boolean | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    if (typeof v !== "boolean") throw new ToolError(`${key} must be true or false`);
    return v;
  }
  array(key: string): unknown[] | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    if (!Array.isArray(v)) throw new ToolError(`${key} must be a list`);
    return v;
  }
  object(key: string): Record<string, unknown> | undefined {
    const v = this.get(key);
    if (v === undefined) return undefined;
    if (typeof v !== "object" || v === null || Array.isArray(v)) throw new ToolError(`${key} must be an object`);
    return v as Record<string, unknown>;
  }
}

type Change = { project: Project; summary: string; action: string };

/** Tools that render many frames on the GPU, with what the preview says while it waits for them. */
const heavyTools: Record<string, string> = { render_still: "Rendering stills", show_motion: "Measuring motion", check: "Checking",
  randomise: "Randomising", save: "Saving", save_as: "Saving" };

export class AssistantTools {
  /** Run the brightness and flash checks on every change. Tests turn this off where it isn't what they test. */
  checksComfort = true;
  private comfortCache = new Map<string, ComfortResult>();

  constructor(readonly host: Host) {}

  async call(name: string, args: Record<string, unknown>, context: ToolContext = noContext): Promise<ToolResult> {
    try {
      const spec = toolSpecs.find((t) => t.name === name);
      if (!spec) throw new ToolError(`Unknown tool ${name}`);
      const props = Object.keys((spec.inputSchema as { properties: Record<string, Json> }).properties);
      const unknown = Object.keys(args).filter((k) => !props.includes(k)).sort();
      if (unknown.length) throw new ToolError(`${name} has no argument ${unknown.join(", ")}; its arguments are ${[...props].sort().join(", ")}`);
      const a = new Args(args);
      // The heavy ones render many frames on the GPU: the preview stops meanwhile, rather than stutter.
      const heavy = heavyTools[name];
      if (heavy && this.host.holdPreview) {
        const release = this.host.holdPreview(heavy);
        try { return await this.run(name, a, context); } finally { release(); }
      }
      return await this.run(name, a, context);
    } catch (e) {
      const message = e instanceof ToolError ? e.message : e instanceof Error ? e.message : String(e);
      // Calls that follow may have been meant for the new project: say what they'd work on.
      if (name === "create_project" || name === "open_project") {
        return errorResult(`${message}\n${this.openNow()} ${this.host.hasProject() ? "The other tools still work on it." : ""}`.trimEnd());
      }
      return errorResult(message);
    }
  }

  private async run(name: string, a: Args, context: ToolContext): Promise<ToolResult> {
    switch (name) {
      case "open_project": return await this.openProject(a);
      case "create_project": return await this.createProject(a);
      case "save": return await this.save();
      case "save_as": return await this.saveAs(a);
      case "get_project": return text(stringify(projectInfo(this.current(), this.host.filePath()), true));
      case "list_layer_types": return this.listLayerTypes(a);
      case "add_layer": return await this.addLayer(a);
      case "update_layer": return await this.updateLayer(a);
      case "remove_layer": return await this.removeLayer(a);
      case "move_layer": return await this.moveLayer(a);
      case "set_loop": return await this.setLoop(a);
      case "set_export": return await this.setExport(a);
      case "list_palettes": return await this.listPalettes();
      case "save_palette": return await this.savePalette(a);
      case "set_palette": return await this.setPalette(a);
      case "set_grade": return await this.setGrade(a);
      case "set_text_safe": return await this.setTextSafe(a);
      case "randomise": return await this.randomise(a);
      case "list_presets": return await this.listPresets();
      case "save_preset": return await this.savePreset(a);
      case "render_still": return await this.renderStill(a);
      case "show_motion": return await this.showMotion(a);
      case "check": return await this.check();
      case "export": return await this.export(a, context);
      case "import_image": return await this.importImage(a);
      case "list_sprites": return await this.listSprites(a);
      default: throw new ToolError(`Unknown tool ${name}`);
    }
  }

  /** What's open now, as a sentence (after a create or open that failed). */
  openNow(): string {
    if (!this.host.hasProject()) return "The app is still on its start screen, with no project open.";
    const file = this.host.filePath();
    return file ? `The open project is still ${baseName(file)}.` : "The open project is still the untitled one.";
  }

  static readonly noProject = "No project is open in the app: it's showing its start screen. Use open_project or create_project, or ask the user to open one.";

  private current(): Project {
    if (!this.host.hasProject()) throw new ToolError(AssistantTools.noProject);
    return this.host.project();
  }

  // MARK: Project

  private async openProject(a: Args): Promise<ToolResult> {
    const path = a.required("path");
    if (ext(path) !== extension) throw new ToolError(`${baseName(path)} isn't a SundayLoops project: projects are .${extension} files`);
    if (!(await this.host.pathInfo(path)).exists) throw new ToolError(`No file at ${path}`);
    await this.host.open(path);
    return text(`Opened ${baseName(path)}.\n` + stringify(projectInfo(this.host.project(), this.host.filePath()), true));
  }

  private async newFile(path: string, exists: string) {
    if (ext(path) !== extension) throw new ToolError(`The path should end .${extension}: projects are .${extension} files`);
    const info = await this.host.pathInfo(path);
    if (info.exists) throw new ToolError(exists);
    if (!info.folderExists) throw new ToolError(`The folder ${folderOf(path)} doesn't exist`);
  }

  private async createProject(a: Args): Promise<ToolResult> {
    const path = a.required("path");
    await this.newFile(path, `${path} already exists; open it with open_project, or choose another name`);
    // Before writing anything: refused afterwards, it would leave a file with only the starting design.
    const busy = this.host.replaceProblem();
    if (busy) throw new ToolError(busy);
    const name = stem(path);
    let p: Project;
    let assetsFrom: string | null = null;
    const presetId = a.string("preset");
    if (presetId !== undefined) {
      if (a.has("background") || a.has("settings")) throw new ToolError("Give a preset, or a background and settings, not both");
      const preset = await this.findPreset(presetId);
      if (preset.kind !== "project") throw new ToolError(`${presetId} is a layer preset: add it with add_layer's preset`);
      p = { ...(preset.path ? projectFrom(preset) : startingProject(projectFrom(preset))), name };
      assetsFrom = preset.path ?? null;
    } else {
      const type = this.layerType(a.string("background") ?? "gradient");
      if (!canBeBackground(type)) {
        throw new ToolError(`${type.id} can't be the background; backgrounds are ${layerTypes.filter(canBeBackground).map((t) => t.id).join(", ")}`);
      }
      // A background is opaque and normal, whatever the type's defaults as an overlay.
      let bg: Layer = { ...newLayer(type, { name: "Background", seed: randomSeed(), followingPalette: true }), opacity: 1, blendMode: "normal" };
      const settings = a.object("settings");
      if (settings) bg = { ...bg, content: this.apply(settings, bg.content) };
      const palette = (await this.host.palettes?.newProjectPalette().catch(() => undefined))?.colors ?? standardPalette.colors;
      p = { ...startingProject(newProject(name, [bg])), palette: [...palette] };
    }
    const broken = problems(p);
    if (broken.length) throw new ToolError(refusal(broken.map(describeProblem)));
    await this.host.writeProject(path, p, assetsFrom);
    await this.host.open(path);
    return text(`Created ${path}.\n` + stringify(projectInfo(this.host.project(), this.host.filePath() ?? path), true));
  }

  private async save(): Promise<ToolResult> {
    this.current();
    const file = this.host.filePath();
    if (!file) throw new ToolError("The project is untitled, so it has no file yet: save it with save_as (it goes on working on the saved file)");
    await this.host.save();
    return text(`Saved ${file}.`);
  }

  private async saveAs(a: Args): Promise<ToolResult> {
    const original = this.current();
    const path = a.required("path");
    await this.newFile(path, `${path} already exists; choose another name`);
    const p = { ...original, name: stem(path) };
    // Only the images the copy uses, not ones kept for the original's undo.
    await this.host.writeProject(path, p, this.host.storePath(), true);
    const file = this.host.filePath();
    const source = file ? `the copy of ${baseName(file)}` : "the copy of the untitled project";
    if (!(a.bool("open") ?? true)) return text(`Saved a copy at ${path}. The original is still open; open_project opens the copy.`);
    await this.host.open(path, original);
    return text(`Saved ${path} and opened it: the tools now work on ${source}. The original file is unchanged.\n`
      + stringify(projectInfo(this.host.project(), this.host.filePath() ?? path), true));
  }

  private listLayerTypes(a: Args): ToolResult {
    let types: readonly LayerType[] = layerTypes;
    const ids = a.array("types");
    if (ids) {
      types = ids.map((j) => {
        if (typeof j !== "string") throw new ToolError("types is a list of type ids");
        return this.layerType(j);
      });
    }
    const intro = "Positions are the same in every layer type: x is 0 to 1 across the frame from the left and y 0 to 1 up from the bottom "
      + "(0.5, 0.5 is the centre; outside 0 to 1 is off the frame), so a picture's x and y can be given to rays or a flare to put "
      + "them at the same place. Sizes are in frame heights (1 is the height of the frame) and directions in degrees (0 points right, 90 up) unless a unit says otherwise. "
      + "Colours are mixed in Oklab. Particle density is particles per square frame height.";
    return text(intro + "\n" + stringify(types.map(typeInfo)));
  }

  private async listSprites(a: Args): Promise<ToolResult> {
    const query = a.string("query") ?? "", category = a.string("category");
    const all = await this.host.librarySprites();
    if (category !== undefined && !all.some((s) => s.category === category)) {
      throw new ToolError(`No category "${category}". The categories are ${[...new Set(all.map((s) => s.category))].join(", ")}.`);
    }
    const found = all.filter((s) => (category === undefined || s.category === category) && spriteMatches(s, query))
      .map((s) => ({ id: s.id, name: s.name, category: s.category, tags: s.tags, layers: s.layers, ...(s.fit ? { fit: s.fit } : {}) }));
    if (!found.length) return text(`No sprites match. There are ${all.length}; list_sprites with no query lists them all.`);
    return text(stringify(found as unknown as Json));
  }

  private async importImage(a: Args): Promise<ToolResult> {
    this.current();
    const spriteId = a.string("sprite");
    if (spriteId !== undefined) {
      if (a.has("path")) throw new ToolError("Give a path or a sprite, not both");
      const all = await this.host.librarySprites();
      const sprite = all.find((s) => s.id === spriteId);
      if (!sprite) throw new ToolError(`No sprite "${spriteId}" in the library; list_sprites lists them`);
      let name: string;
      try { name = await this.host.importLibrarySprite(sprite); } catch (e) { throw new ToolError(`Can't copy ${sprite.name}: ${e instanceof Error ? e.message : e}`); }
      const fill = sprite.fit === "fill" ? ` It's full-frame artwork: on a picture layer, also set "fit": "fill".` : "";
      return text(`Copied ${sprite.name} into the project as "${name}". Use it as an image setting's value, for example update_layer with settings {"image": "${name}"} on a picture layer or {"sprite": "${name}"} on a sprites layer.${fill}`);
    }
    if (!a.has("path")) throw new ToolError("Give a path to an image, or a sprite id from list_sprites");
    const src = a.required("path");
    if (!(await this.host.pathInfo(src)).exists) throw new ToolError(`No file at ${src}`);
    let name: string;
    try { name = await this.host.importImage(src); } catch (e) { throw new ToolError(`Can't import ${baseName(src)}: ${e instanceof Error ? e.message : e}`); }
    return text(`Imported as "${name}". Use it as an image setting's value, for example update_layer with settings {"image": "${name}"} on an image layer.`);
  }

  // MARK: Layers

  private async addLayer(a: Args): Promise<ToolResult> {
    this.current();
    const typeId = a.string("type"), presetId = a.string("preset");
    let layer: Layer;
    if (typeId !== undefined && presetId === undefined) {
      const type = this.layerType(typeId);
      if (!canBeOverlay(type)) {
        throw new ToolError(`${type.id} can only be the background; change the background's type with update_layer (layer 0, type "${type.id}") instead`);
      }
      layer = newLayer(type, { seed: randomSeed(), followingPalette: true });
    } else if (typeId === undefined && presetId !== undefined) {
      const preset = await this.findPreset(presetId);
      const l = layerFrom(preset);
      if (!l) throw new ToolError(`${presetId} is a project preset: start a project from it with create_project's preset`);
      layer = { ...l, name: preset.name };
      const images = projectImages(preset.project);
      if (preset.path && images.length) await this.host.bringImages(preset.path, images);
    } else {
      throw new ToolError("Give a layer type, or a layer preset, but not both");
    }
    layer = this.applyFields(a, layer);
    const position = a.int("position");
    return this.change((p) => {
      let index: number;
      let q: Project;
      if (position !== undefined) {
        if (position < 1 || position > p.layers.length) {
          throw new ToolError(`position must be from 1 (just above the background) to ${p.layers.length} (the top)`);
        }
        const layers = [...p.layers];
        layers.splice(position, 0, layer);
        q = { ...p, layers };
        index = position;
      } else {
        q = stackAdd(p, layer);
        index = q.layers.length - 1;
      }
      return { project: q, summary: `Added ${layer.name} as layer ${index} (id ${layer.id}).`, action: `Add ${layer.name}` };
    });
  }

  private async updateLayer(a: Args): Promise<ToolResult> {
    return this.change((p) => {
      const i = this.layerIndex(a.get("layer"), p);
      this.requireUnlocked(p.layers[i], i);
      let layer = p.layers[i];
      const t = a.string("type");
      if (t !== undefined) {
        const type = this.layerType(t);
        if (type.id !== layer.content.type.id) {
          if (i === 0 && !canBeBackground(type)) {
            throw new ToolError(`${type.id} can't be the background; backgrounds are ${layerTypes.filter(canBeBackground).map((x) => x.id).join(", ")}`);
          }
          if (i > 0 && !canBeOverlay(type)) {
            throw new ToolError(`${type.id} can only be the background; layers above it are ${layerTypes.filter(canBeOverlay).map((x) => x.id).join(", ")}`);
          }
          layer = { ...layer, name: layer.name === layer.content.type.name ? type.name : layer.name, content: converted(layer.content, type) };
        }
      }
      layer = this.applyFields(a, layer);
      const layers = [...p.layers];
      layers[i] = layer;
      return { project: { ...p, layers }, summary: `Changed layer ${i} (${layer.name}).`, action: `Change ${layer.name}` };
    });
  }

  private async removeLayer(a: Args): Promise<ToolResult> {
    return this.change((p) => {
      const i = this.layerIndex(a.get("layer"), p);
      if (i === 0) throw new ToolError("The background can't be removed; change its type with update_layer instead");
      this.requireUnlocked(p.layers[i], i);
      const name = p.layers[i].name;
      return { project: stackRemove(p, p.layers[i].id)[0], summary: `Removed layer ${i} (${name}).`, action: `Remove ${name}` };
    });
  }

  private async moveLayer(a: Args): Promise<ToolResult> {
    const to = a.requiredInt("position");
    return this.change((p) => {
      const i = this.layerIndex(a.get("layer"), p);
      if (i === 0) throw new ToolError("The background stays at the bottom");
      this.requireUnlocked(p.layers[i], i);
      if (to < 1 || to >= p.layers.length) {
        throw new ToolError(`position must be from 1 (just above the background) to ${p.layers.length - 1} (the top)`);
      }
      const layers = [...p.layers];
      const [l] = layers.splice(i, 1);
      layers.splice(to, 0, l);
      return { project: { ...p, layers }, summary: `Moved ${l.name} from ${i} to ${to}.`, action: `Move ${l.name}` };
    });
  }

  // MARK: Loop and export

  private async setLoop(a: Args): Promise<ToolResult> {
    return this.change((p) => {
      let loop = p.loop;
      const v = a.string("variety");
      if (v !== undefined) {
        if (!(varieties as readonly string[]).includes(v)) throw new ToolError(`variety must be one of ${varieties.join(", ")}`);
        loop = { ...loop, variety: v as typeof loop.variety };
      }
      if (a.has("locked_duration")) {
        const lock = a.get("locked_duration");
        if (lock === null) loop = { ...loop, lockedDuration: undefined };
        else if (typeof lock === "number") loop = { ...loop, lockedDuration: lock };
        else throw new ToolError("locked_duration is a number of seconds, or null to unlock");
      }
      if (a.has("max_duration")) {
        const longest = a.get("max_duration");
        if (longest === null) loop = { ...loop, maxDuration: undefined };
        else if (typeof longest === "number") loop = { ...loop, maxDuration: longest };
        else throw new ToolError("max_duration is a number of seconds, or null for no maximum");
      }
      const k = a.number("motion_intensity");
      if (k !== undefined) loop = { ...loop, motionIntensity: k };
      return { project: { ...p, loop }, summary: "Loop settings changed.", action: "Change Loop" };
    });
  }

  private async setExport(a: Args): Promise<ToolResult> {
    return this.change((p) => {
      let e = p.export;
      const r = a.get("resolution");
      if (r !== undefined) {
        const s = (typeof r === "string" ? r : whole(r) !== undefined ? String(r) : "").toLowerCase().replaceAll("p", "");
        const res = ("p" + s) as Resolution;
        if (!(res in resolutionSize)) {
          throw new ToolError(`resolution must be one of ${(Object.keys(resolutionSize) as Resolution[]).map((x) => resolutionSize[x][1]).join(", ")}`);
        }
        e = { ...e, resolution: res };
      }
      const f = a.int("fps");
      if (f !== undefined) {
        if (!frameRates.includes(f)) throw new ToolError(`fps must be one of ${frameRates.join(", ")}`);
        e = { ...e, fps: f };
      }
      const q = a.string("quality");
      if (q !== undefined) {
        if (!(qualities as readonly string[]).includes(q)) throw new ToolError(`quality must be one of ${qualities.join(", ")}`);
        e = { ...e, quality: q as typeof e.quality };
      }
      return { project: { ...p, export: e },
        summary: `Export settings changed: ${resolutionLabel(e.resolution)}${e.fps}, ${e.quality} quality.`, action: "Change Export Settings" };
    });
  }

  // MARK: Palette and grade

  private palettes() {
    if (!this.host.palettes) throw new ToolError("The user's palettes aren't available here");
    return this.host.palettes;
  }

  private presets() {
    if (!this.host.presets) throw new ToolError("The user's presets aren't available here");
    return this.host.presets;
  }

  private async listPalettes(): Promise<ToolResult> {
    const store = this.palettes();
    const list = (await store.all()).map((p) => ({ id: p.id, name: p.name, group: p.group, colors: [...p.colors] }));
    return text(stringify({
      palettes: list,
      newProjectsStartWith: (await store.newProjectPalette())?.id ?? standardPalette.id,
      randomSchemes: [...schemes],
    }, true));
  }

  private async savePalette(a: Args): Promise<ToolResult> {
    const name = a.required("name");
    const colors = a.has("colors") ? this.hexColors(a.array("colors") ?? []) : [...this.current().palette];
    const store = this.palettes();
    let saved: NamedPalette;
    try {
      saved = await store.save(name, colors, a.bool("replace") ?? false);
      if (a.bool("for_new_projects") === true) await store.setNewProjectPalette(saved.id);
    } catch (e) {
      throw storeError(e);
    } finally {
      this.host.storesChanged();
    }
    const forNew = (await store.newProjectPaletteId()) === saved.id ? " New projects start with it." : "";
    return text(`Saved the palette "${saved.name}" (${saved.colors.join(", ")}). Use it with set_palette preset "${saved.name}"; it's in the app's palette menu.${forNew}`);
  }

  private hexColors(items: unknown[]): string[] {
    return items.map((j) => {
      const c = typeof j === "string" ? hex(j) : undefined;
      if (!c) throw new ToolError(`colors are hex strings such as "#0E1A2B"; got ${compact(j)}`);
      return c;
    });
  }

  private async setPalette(a: Args): Promise<ToolResult> {
    const sources = ["colors", "preset", "random", "from_image"].filter((k) => a.has(k));
    if (sources.length !== 1) throw new ToolError("Give exactly one of colors, preset, random or from_image");
    let colors: string[], how: string;
    switch (sources[0]) {
      case "colors":
        colors = this.hexColors(a.array("colors") ?? []);
        how = "the colours given";
        break;
      case "preset": {
        const id = a.required("preset");
        const store = this.palettes();
        const p = await store.find(id);
        if (!p) throw new ToolError(`No palette "${id}"; they are ${(await store.all()).map((x) => x.id).join(", ")}`);
        colors = [...p.colors];
        how = p.name;
        break;
      }
      case "random": {
        const r = a.object("random") ?? {};
        const given = whole(r.seed);
        const seed = given !== undefined ? given >>> 0 : randomSeed();
        let scheme: Scheme | undefined;
        if (r.scheme !== undefined && r.scheme !== null) {
          if (typeof r.scheme !== "string" || !(schemes as readonly string[]).includes(r.scheme)) {
            throw new ToolError(`scheme must be one of ${schemes.join(", ")}`);
          }
          scheme = r.scheme as Scheme;
        }
        colors = randomPalette(seed, scheme);
        how = `a random ${scheme ?? ""} palette (seed ${seed})`.replace("  ", " ");
        break;
      }
      default: {
        const path = a.required("from_image");
        if (!(await this.host.pathInfo(path)).exists) throw new ToolError(`No file at ${path}`);
        try { colors = await this.host.paletteFromImage(path); } catch (e) {
          throw new ToolError(`Can't read colours from ${baseName(path)}: ${e instanceof Error ? e.message : e}`);
        }
        how = `the main colours of ${baseName(path)}`;
      }
    }
    return this.change((p) => {
      const following = p.layers.filter((l) => l.content.type.params.some((s) => isLinked(l.content, s.id))).map((l) => l.name);
      const who = following.length === 0
        ? "No layer follows the palette yet: set a colours setting to \"palette\" to use it."
        : `Layers following it: ${following.join(", ")}.`;
      return { project: { ...p, palette: colors }, summary: `Palette set from ${how}: ${colors.join(", ")}. ${who}`, action: "Change Palette" };
    });
  }

  private async setGrade(a: Args): Promise<ToolResult> {
    const found: string[] = [];
    const values: [typeof gradeSettings[number]["id"], number][] = [];
    for (const s of gradeSettings) {
      const arg = s.id.replace(/[A-Z]/g, (c) => "_" + c.toLowerCase());   // tint_amount, bloom_size
      const v = a.number(arg);
      if (v === undefined) continue;
      if (v >= s.min && v <= s.max) values.push([s.id, v]);
      else found.push(`${arg}: must be from ${cformat("%g", s.min)} to ${cformat("%g", s.max)}; got ${cformat("%g", v)}`);
    }
    let tint: string | undefined;
    const t = a.string("tint");
    if (t !== undefined) { tint = hex(t); if (!tint) found.push("tint: a hex colour such as \"#A3824C\""); }
    let vignetteColor: string | undefined;
    const vc = a.string("vignette_color");
    if (vc !== undefined) {
      vignetteColor = vc === "palette" ? "palette" : hex(vc);
      if (!vignetteColor) found.push("vignette_color: a hex colour such as \"#000000\", or \"palette\"");
    }
    if (found.length) throw new ToolError("Not changed:\n- " + found.join("\n- "));
    const reset = a.bool("reset") ?? false;
    return this.change((p) => {
      let g: Grade = reset ? neutralGrade : p.grade;
      for (const [id, v] of values) g = { ...g, [id]: v };
      if (tint) g = { ...g, tint };
      if (vignetteColor) g = { ...g, vignetteColor };
      return { project: { ...p, grade: g }, summary: "Grade: " + stringify(gradeJSON(g)), action: "Change Grade" };
    });
  }

  private async setTextSafe(a: Args): Promise<ToolResult> {
    const area = a.string("area");
    if (area !== undefined && !(textSafeAreas as readonly string[]).includes(area)) {
      throw new ToolError(`area must be one of ${textSafeAreas.join(", ")}`);
    }
    const amount = a.number("amount");
    if (amount !== undefined && !(amount >= 0 && amount <= 1)) throw new ToolError(`amount must be from 0 to 1; got ${swiftDouble(amount)}`);
    return this.change((p) => {
      let g = p.grade;
      if (area !== undefined) g = { ...g, textSafe: area as Grade["textSafe"] };
      if (amount !== undefined) g = { ...g, textSafeAmount: amount };
      const label = { off: "off", centre: "centre", lowerThird: "lower third" }[g.textSafe];
      const what = dimsText(g) ? `Text-safe dimming: ${label}, amount ${cformat("%.2f", g.textSafeAmount)}.` : "Text-safe dimming is off.";
      return { project: { ...p, grade: g }, summary: what, action: "Change Text-Safe Dimming" };
    });
  }

  private async randomise(a: Args): Promise<ToolResult> {
    const p = this.current();
    let strength: Strength = "subtle";
    const st = a.string("strength");
    if (st !== undefined) {
      if (!(strengths as readonly string[]).includes(st)) throw new ToolError(`strength must be one of ${strengths.join(", ")}`);
      strength = st as Strength;
    }
    let scope: RandomScope = "project";
    let what = "the design";
    if (a.has("layer")) {
      const i = this.layerIndex(a.get("layer"), p);
      this.requireUnlocked(p.layers[i], i);
      scope = { layer: p.layers[i].id };
      what = `layer ${i} (${p.layers[i].name})`;
    } else if (p.layers.every((l) => l.isLocked) && strength === "subtle") {
      throw new ToolError("Every layer is locked, so there's nothing to randomise");
    }
    const given = a.int("seed");
    const seed = given !== undefined ? given >>> 0 : randomSeed();
    const v = await this.host.variation(p, strength, scope, seed);
    if (!v) throw new ToolError(`No variation passed the limits from seed ${seed}. Try another seed, a gentler strength, or one layer.`);
    // Already checked: don't render it again.
    if (this.checksComfort) this.comfortCache.set(this.comfortKey(v.project), v.comfort);
    const locked = p.layers.filter((l) => l.isLocked).map((l) => l.name);
    return this.change((project) => {
      if (project !== p) throw changedMeanwhile;
      let summary = `Randomised ${what} (${strength}, seed ${v.seed}).`;
      if (locked.length && scope === "project") summary += ` Left locked layers alone: ${locked.join(", ")}.`;
      if (v.project.palette.join() !== p.palette.join()) summary += ` Palette: ${v.project.palette.join(", ")}.`;
      return { project: v.project, summary: summary + " Look at it with render_still.", action: "Randomise" };
    });
  }

  private async findPreset(id: string): Promise<Preset> {
    const yours = this.host.presets ? await this.host.presets.list() : [];
    const p = findBuiltIn(id) ?? yours.find((x) => x.id === id);
    if (p) return p;
    throw new ToolError(`No preset "${id}"; they are ${[...builtInPresets, ...yours].map((x) => x.id).join(", ")}`);
  }

  private async listPresets(): Promise<ToolResult> {
    const entry = (p: Preset): Json => {
      const o: Record<string, Json> = { id: p.id, name: p.name, kind: p.kind, group: p.group, layers: p.project.layers.map((l) => l.content.type.id) };
      if (p.summary) o.summary = p.summary;
      if (p.kind === "project") o.palette = [...p.project.palette];
      return o;
    };
    const yours = this.host.presets ? await this.host.presets.list() : [];
    return text(stringify({ builtIn: builtInPresets.map(entry), yours: yours.map(entry) }, true));
  }

  private async savePreset(a: Args): Promise<ToolResult> {
    const p = this.current();
    const name = a.required("name");
    const replace = a.bool("replace") ?? false;
    const store = this.presets();
    let preset: Preset;
    try {
      if (a.has("layer")) {
        const i = this.layerIndex(a.get("layer"), p);
        if (i === 0) throw new ToolError("The background can't be saved as a layer preset; save the whole project instead");
        // The thumbnail shows the layer over plain dark blue.
        const solid = findType("solid")!;
        const bg: Layer = { ...newLayer(solid, { name: "Background" }), opacity: 1, blendMode: "normal", content: makeContent(solid, { colors: ["#0B0F17"] }) };
        const soloProject: Project = { ...p, layers: [bg, p.layers[i]], grade: neutralGrade };
        preset = await store.saveLayer(p.layers[i], p.palette, name, this.host.storePath(), replace, await this.host.thumbnail(soloProject));
      } else {
        preset = await store.saveProject(p, name, this.host.storePath(), replace, await this.host.thumbnail(p));
      }
    } catch (e) {
      throw e instanceof ToolError ? e : storeError(e);
    } finally {
      this.host.storesChanged();
    }
    return text(`Saved the ${preset.kind === "layer" ? "layer" : "project"} preset "${preset.name}" (id ${preset.id}). It's in the app's preset gallery.`);
  }

  // MARK: Rendering, checks and export

  private async renderStill(a: Args): Promise<ToolResult> {
    const p = this.current();
    const height = a.int("height") ?? 540;
    if (height < 108 || height > 1080) throw new ToolError("height must be from 108 to 1080");
    let phases = [0];
    const list = a.array("phases");
    if (list) {
      phases = list.map((j) => {
        if (typeof j !== "number" || !(j >= 0 && j <= 1)) throw new ToolError("phases are numbers from 0 to 1");
        return j;
      });
      if (phases.length < 1 || phases.length > 4) throw new ToolError("give 1 to 4 phases");
    }
    const width = Math.trunc((height * 16) / 9);
    const lyrics = this.lyricsOptions(a, p, height);
    const plan = loopPlan(p);
    const content: Content[] = [];
    if (lyrics) content.push({ type: "text", text: lyrics.note });
    for (const ph of phases) {
      const png = await this.host.stillPNG(p, plan, ph, width, height, lyrics?.lyrics);
      content.push({ type: "text", text: cformat("Phase %.3g (%.1fs into the %.1fs loop), %d×%d:", ph, ph * plan.duration, plan.duration, width, height) });
      content.push({ type: "image", mimeType: "image/png", data: png });
    }
    return { content, isError: false };
  }

  /** render_still's lyrics argument: false or missing for none. */
  private lyricsOptions(a: Args, p: Project, height: number): { lyrics: Lyrics; note: string } | undefined {
    const v = a.values.lyrics;
    let o: Record<string, unknown> = {};
    if (v === undefined || v === null || v === false) return undefined;
    if (v !== true) {
      if (typeof v !== "object" || Array.isArray(v)) {
        throw new ToolError(`lyrics is true or an object such as {"font": "Avenir Next", "size": 72}; got ${compact(v)}`);
      }
      const known = ["area", "font", "size", "text"];
      const unknown = Object.keys(v).filter((k) => !known.includes(k)).sort();
      if (unknown.length) throw new ToolError(`lyrics has no ${unknown.join(", ")}; it takes ${known.join(", ")}`);
      o = v as Record<string, unknown>;
    }
    const lo = new Args(o);
    const lines = lo.string("text") ?? lyricsLayout.text;
    if (!lines.trim()) throw new ToolError("lyrics text is empty");
    const points = lo.number("size") ?? 65;
    if (points < 20 || points > 160) throw new ToolError("lyrics size is in points at 1080p, from 20 to 160");
    const font = lo.string("font") ?? "";
    if (font && !this.host.fontInstalled(font)) {
      const families = this.host.someFonts();
      const near = families.filter((f) => f.toLowerCase().includes(font.toLowerCase()) || font.toLowerCase().includes(f.toLowerCase()));
      throw new ToolError(`No installed font "${font}". ` + (near.length ? `Close matches: ${near.slice(0, 8).join(", ")}. ` : "")
        + `Some installed families: ${families.slice(0, 40).join(", ")}.`);
    }
    let area: Grade["textSafe"];
    const name = lo.string("area");
    if (name !== undefined) {
      if (name !== "centre" && name !== "lowerThird") throw new ToolError("lyrics area is centre or lowerThird");
      area = name;
    } else {
      area = p.grade.textSafe;
    }
    const where = area === "lowerThird" ? "in the lower third" : "in the middle";
    const dimmed = p.grade.textSafe === "off" ? ", with text-safe dimming off (set_text_safe turns it on)"
      : p.grade.textSafe === area ? cformat(", over the text-safe dimming (amount %.2f)", p.grade.textSafeAmount) : ", with no text-safe dimming there";
    const sizePx = (points / 1080) * height;
    return {
      lyrics: { text: lines, font, sizePx, centreY: lyricsLayout.centreY(area) },
      note: `Sample lyrics (never exported) in ${font || "the system font"} at ${cformat("%g", points)} pt, ${where}${dimmed}.`,
    };
  }

  private async showMotion(a: Args): Promise<ToolResult> {
    const p = this.current();
    const plan = loopPlan(p);
    const fps = plan.fps, n = plan.frameCount;
    const count = a.int("frames") ?? 8;
    if (count < 4 || count > 12) throw new ToolError("frames is from 4 to 12");
    const tileHeight = a.int("height") ?? 180;
    if (tileHeight < 90 || tileHeight > 360) throw new ToolError("height is from 90 to 360");
    const start = a.number("start") ?? 0;
    if (start < 0 || start > 1) throw new ToolError("start is from 0 to 1");
    const soloIndex = a.has("layer") ? this.layerIndex(a.get("layer"), p) : undefined;

    const lines: string[] = [];
    let shown: MotionResult | undefined;
    for (const [i, l] of p.layers.entries()) {
      if (!l.isVisible) continue;
      const m = await this.host.motion(solo(p, i), plan);
      lines.push(`Layer ${i} (${l.name}, ${l.content.type.id}): ${motionSummary(m)}.`);
      if (i === soloIndex) shown = m;
    }
    const whole = await this.host.motion(p, plan);
    lines.push(`Whole project: ${motionSummary(whole)}.`);
    shown ??= whole;

    // Frames between filmstrip frames: given, or so the fastest parts move about 3% of the height.
    const maxStep = Math.max(1, Math.trunc(n / count));
    let step: number;
    const interval = a.number("interval");
    if (interval !== undefined) {
      if (!(interval > 0)) throw new ToolError("interval is in seconds, more than 0");
      step = Math.max(1, Math.round(interval * fps));
    } else if (travels(shown) && shown.fastest > 0) {
      step = Math.round((0.03 / shown.fastest) * fps);
    } else {
      step = Math.trunc(fps / 2);
    }
    step = Math.min(Math.max(step, 1), maxStep);
    const shownProject = soloIndex !== undefined ? solo(p, soloIndex) : p;
    const tileWidth = Math.trunc((tileHeight * 16) / 9);
    const first = Math.round(start * n);
    const frames = Array.from({ length: count }, (_, k) => {
      const frame = (first + k * step) % n;
      return { frame, label: cformat("%d  %.2fs", k + 1, frame / fps) };
    });
    const png = await this.host.filmstripPNG(shownProject, plan, frames, tileWidth, tileHeight, 4);
    const what = soloIndex !== undefined ? `layer ${soloIndex} (${p.layers[soloIndex].name}) on its own` : "the whole project";
    const header = cformat("Filmstrip of %@: %d frames %.2fs apart (%d frame%@ at %d fps), from %.2fs into the %.1fs loop; left to right, then down.",
      what, count, step / fps, step, step === 1 ? "" : "s", fps, first / fps, plan.duration);
    const legend = "Speeds are measured from rendered frames, following textured parts from frame to frame, in frame heights per second "
      + "(one frame height is 1080 px at 1080p). Rough guide: a sharp edge crossing the frame in under about 7 seconds "
      + "(0.25 frame heights a second) can judder at 24 to 30 fps; soft and blurred things hide it. Fading, twinkling and "
      + "morphing show in the change figure rather than as speed.";
    return { content: [{ type: "text", text: [header, "", ...lines, "", legend].join("\n") }, { type: "image", mimeType: "image/png", data: png }], isError: false };
  }

  private async check(): Promise<ToolResult> {
    const p = this.current();
    const plan = loopPlan(p);
    const lines = [cformat("Loop: %.2fs, %d frames at %d fps.", plan.duration, plan.frameCount, plan.fps)];
    let pass = true;
    for (const [i, layer] of p.layers.entries()) {
      if (!layer.isVisible) continue;
      const res = await this.host.loopCheck(solo(p, i), plan);
      pass &&= loopCheckPasses(res);
      lines.push(`Layer ${i} (${layer.name}): ${describe(res)}`);
    }
    const whole = await this.host.loopCheck(p, plan);
    pass &&= loopCheckPasses(whole);
    lines.push(`Whole project: ${describe(whole)}`);
    const broken = problems(p);
    lines.push(broken.length === 0 ? "Limits: all settings within range." : "Limits broken:\n- " + broken.map(describeProblem).join("\n- "));
    const c = await this.comfort(p);
    lines.push(cformat("Brightness: brightest moment %.3f relative luminance (limit %.2f)%@.", c.brightestMean, maxMeanLuminance,
      brightnessPasses(c) ? "" : ", TOO BRIGHT"));
    lines.push(cformat("Flashing: %.0f%% of the frame at most (limit %.0f%%)%@.", Math.max(c.flashArea, c.redFlashArea) * 100,
      maxFlashArea * 100, flashPasses(c) ? "" : ", FLASHES"));
    pass &&= broken.length === 0 && comfortPasses(c);
    lines.unshift(pass ? "All checks pass." : "Some checks FAIL.");
    lines.push("The final check is by eye in the presentation software.");
    return text(lines.join("\n"));
  }

  private async export(a: Args, context: ToolContext): Promise<ToolResult> {
    let p = this.current();
    const preview = a.bool("preview") ?? false;
    // Small and quick, for the person to watch; the project's own settings are kept.
    if (preview) p = { ...p, export: { resolution: "p540", fps: 30, quality: "standard" } };
    const plan = loopPlan(p);
    let path = a.string("path");
    if (path === undefined) {
      const file = this.host.filePath();
      if (!file) throw new ToolError("Give a path for the mp4");
      const name = preview ? cformat("%@ preview %.0fs.mp4", p.name, plan.duration) : exportFileName(p, plan.duration);
      path = await this.host.allowBeside(file, name);
    }
    if (ext(path) !== "mp4") throw new ToolError("The path should end .mp4");
    const overwrite = a.bool("overwrite") ?? false;
    if ((await this.host.pathInfo(path)).exists && !overwrite) throw new ToolError(`${path} already exists; set overwrite to true to replace it`);
    const r = await this.host.exportMovie(p, path, context);
    return text(`Exported ${path} in ${cformat("%.1f", r.seconds)}s.\n${r.summary}\n`
      + `${r.ok ? "The file checks pass." : "The file checks FAIL."} Look at it in the presentation software to be sure: that's the final check.`);
  }

  // MARK: Changes

  /** Makes a change to the project: checks it against the limits and the brightness and flash checks, then commits it as one step. */
  private async change(body: (p: Project) => Change): Promise<ToolResult> {
    const before = this.current();
    const { project: after, summary, action } = body(before);
    if (encodeProject(after) === encodeProject(before)) return text("Nothing changed: the project already had those values.");
    const notes = await this.validate(before, after);
    if (!this.host.hasProject() || this.host.project() !== before) throw changedMeanwhile;
    this.host.commit(after, before, action);
    return text([summary, ...notes].join("\n"));
  }

  /** Why a change can't be made (thrown), or notes about it. */
  private async validate(before: Project, after: Project): Promise<string[]> {
    const found = newProblems(before, after).map(describeProblem);
    const had = new Set(projectImages(before));
    let names: string[] | undefined;
    for (const [i, l] of after.layers.entries()) {
      for (const spec of l.content.type.params) {
        if (spec.type.kind !== "image") continue;
        const name = imageSetting(l.content, spec.id);
        if (!name || had.has(name)) continue;
        names ??= await this.host.imageNames();
        if (!names.includes(name)) {
          found.push(`layer ${i} (${l.name}) › ${spec.id}: there's no image "${name}" in the project's assets; import it with import_image first`);
        }
      }
    }
    if (found.length) throw new ToolError(refusal(found));

    const plan = loopPlan(after);
    const notes = [cformat("Loop: %.1fs (%@).", plan.duration, after.loop.lockedDuration === undefined ? "chosen by the loop solver" : "length locked")];
    const large = after.layers.filter((l) => isLargelyAdjusted(plan, l.id));
    if (large.length) {
      notes.push("WARNING: the loop changes how fast these look, noticeably: " + large.map((l) => {
        const r = 1 + speedChange(plan, l.id);
        return cformat("%@ moves %@ as set (%+.0f%%)", l.name, r >= 1 ? cformat("%.2g× as fast", r) : cformat("at %.0f%% of the speed", r * 100), (r - 1) * 100);
      }).join("; ") + ". Each cyclic layer makes a whole number of cycles per loop, so a speed far from a whole number of cycles in this length moves a lot. A longer maximum (or no maximum, or a different locked length), or a speed nearer a whole number of cycles per loop, keeps it closer to what was set. Look at it before keeping this.");
    }
    const adjusted = after.layers.filter((l) => isAdjusted(plan, l.id) && !isLargelyAdjusted(plan, l.id));
    if (adjusted.length) {
      notes.push("Speeds changed by more than 5% to fit the loop: " + adjusted.map((l) => cformat("%@ %+.0f%%", l.name, speedChange(plan, l.id) * 100)).join(", ")
        + ". Locking or unlocking the length, or changing the variety, may fit them better.");
    }
    if (!this.checksComfort) return notes;

    const c = await this.comfort(after);
    const refused: string[] = [];
    let old: ComfortResult | undefined;
    const beforeResult = async () => (old ??= await this.comfort(before));
    const [bright, flash, red] = splitProblems(c);
    // A check that already failed only refuses the change if it makes it worse.
    if (bright) {
      const b = await beforeResult();
      if (brightnessPasses(b) || c.brightestMean > b.brightestMean + 0.005) refused.push(bright);
      else notes.push("Still too bright, as it was before this change: " + bright);
    }
    if (flash) {
      const b = await beforeResult();
      if (b.flashArea <= maxFlashArea || c.flashArea > b.flashArea + 0.005) refused.push(flash);
      else notes.push("Still flashing, as it was before this change: " + flash);
    }
    if (red) {
      const b = await beforeResult();
      if (b.redFlashArea <= maxFlashArea || c.redFlashArea > b.redFlashArea + 0.005) refused.push(red);
      else notes.push("Still flashing red, as it was before this change: " + red);
    }
    if (refused.length) throw new ToolError(refusal(refused));
    notes.push(cformat("Brightest moment %.2f (limit %.2f)%@.", c.brightestMean, maxMeanLuminance, flashPasses(c) ? "; no flashing" : ""));
    return notes;
  }

  private comfortKey(p: Project) { return encodeProject(p) + "\u0000" + this.host.storePath(); }

  /** The brightness and flash checks, remembered for projects already checked. */
  private async comfort(p: Project): Promise<ComfortResult> {
    const key = this.comfortKey(p);
    const known = this.comfortCache.get(key);
    if (known) return known;
    const r = await this.host.comfort(p);
    if (this.comfortCache.size > 32) this.comfortCache.clear();
    this.comfortCache.set(key, r);
    return r;
  }

  // MARK: Helpers

  private layerType(id: string): LayerType {
    const t = findType(id);
    if (!t) throw new ToolError(`No layer type "${id}"; the types are ${layerTypes.map((x) => x.id).join(", ")}`);
    return t;
  }

  private layerIndex(ref: unknown, p: Project): number {
    const list = p.layers.map((l, i) => `${i} ${l.name}`).join(", ");
    if (ref === undefined || ref === null) throw new ToolError(`Say which layer: its index (0 is the background), id or name. Layers: ${list}`);
    const i = whole(ref) ?? (typeof ref === "string" && /^[+-]?\d+$/.test(ref) ? Number(ref) : undefined);
    if (i !== undefined) {
      if (i < 0 || i >= p.layers.length) throw new ToolError(`There's no layer ${i}. Layers: ${list}`);
      return i;
    }
    if (typeof ref === "string") {
      const byId = p.layers.findIndex((l) => l.id.toUpperCase() === ref.toUpperCase());
      if (byId >= 0) return byId;
      const named = p.layers.flatMap((l, j) => (l.name.toLowerCase() === ref.toLowerCase() ? [j] : []));
      if (named.length === 1) return named[0];
      if (named.length > 1) throw new ToolError(`Several layers are called "${ref}"; give its index or id. Layers: ${list}`);
    }
    throw new ToolError(`There's no layer ${compact(ref)}. Layers: ${list}`);
  }

  private requireUnlocked(l: Layer, i: number) {
    if (l.isLocked) throw new ToolError(`Layer ${i} (${l.name}) is locked, so it can't be changed. Ask the user to unlock it in the app if they want it changed.`);
  }

  /** Name, opacity, blend mode, seed, visibility and settings from the arguments. */
  private applyFields(a: Args, layer: Layer): Layer {
    const found: string[] = [];
    let l = layer;
    const n = a.string("name");
    if (n !== undefined) { const t = n.trim(); if (!t) found.push("name: can't be empty"); else l = { ...l, name: t }; }
    const o = a.number("opacity");
    if (o !== undefined) { if (o >= 0 && o <= 1) l = { ...l, opacity: o }; else found.push(`opacity: must be from 0 to 1; got ${swiftDouble(o)}`); }
    const b = a.string("blend_mode");
    if (b !== undefined) {
      const modes = ["normal", "screen", "add", "softLight", "multiply", "lighten"];
      if (modes.includes(b)) l = { ...l, blendMode: b as Layer["blendMode"] };
      else found.push(`blend_mode: must be one of ${modes.join(", ")}; got "${b}"`);
    }
    if (a.has("seed")) {
      const s = whole(a.get("seed"));
      if (s !== undefined && s >= 0 && s <= uint32Max) l = { ...l, seed: s };
      else found.push(`seed: must be a whole number from 0 to ${uint32Max}`);
    }
    const v = a.bool("visible");
    if (v !== undefined) l = { ...l, isVisible: v };
    const settings = a.object("settings");
    if (settings) {
      try { l = { ...l, content: this.apply(settings, l.content) }; } catch (e) { if (e instanceof ToolError) found.push(e.message); else throw e; }
    }
    if (found.length) throw new ToolError("Not changed:\n- " + found.join("\n- "));
    return l;
  }

  /** Setting values, each checked against its declaration. */
  private apply(settings: Record<string, unknown>, content: Layer["content"]): Layer["content"] {
    const found: string[] = [];
    const params = { ...content.params };
    for (const id of Object.keys(settings).sort()) {
      const spec = param(content.type, id);
      if (!spec) {
        found.push(`settings.${id}: isn't a setting of ${content.type.id}; its settings are ${content.type.params.map((s) => s.id).join(", ")}`);
        continue;
      }
      try { params[id] = valueFrom(spec, settings[id]); } catch (e) { if (e instanceof ToolError) found.push(`settings.${id}: ${e.message}`); else throw e; }
    }
    if (found.length) throw new ToolError(found.join("\n- "));
    return { type: content.type, params };
  }
}

const refusal = (found: string[]) => "Not changed. The change would break these limits:\n- " + found.join("\n- ");

/** A palette or preset store's refusal, said as the Swift tools say it. */
function storeError(e: unknown): ToolError {
  const m = e instanceof Error ? e.message : String(e);
  return new ToolError(m + (m.includes("already") ? "; set replace to true to replace it" : ""));
}

/** The comfort check's problems, one per check (brightness, flashing, red flashing), each undefined if it passes. */
function splitProblems(c: ComfortResult): [string | undefined, string | undefined, string | undefined] {
  const all = comfortProblems(c);
  return [all.find((s) => s.startsWith("too bright")), all.find((s) => s.startsWith("flashes")), all.find((s) => s.startsWith("red flashes"))];
}

/** A loop check's result in words (AssistantTools.describe). */
export function describe(r: LoopResult): string {
  if (!loopPasses(r)) return `FAILS: the end doesn't match the start (difference ${r.seamError.toExponential(2).replace(/e([+-])(\d)$/, "e$10$2")})`;
  // Measured again at a finer size: the usual one was too coarse for its fine detail (see loopCheck.ts).
  const at = r.closer ? `, measured at ${r.closer.width}×${r.closer.height}, since its detail is too fine to judge smaller` : "";
  if (!continuityPasses(r)) return cformat("FAILS: the motion jumps at the join (step %.2f× the usual", stepRatio(r)) + `${at})`;
  if (r.flicker) return "loops (the end matches the start; a flicker's steps at the join aren't judged, since its brightness turns)";
  if (isStillOverLoop(r)) return "loops (still)";
  if (isStill(r)) {
    return cformat("loops; moves very slowly (too little from frame to frame to measure, but the picture changes by %.2f%% of full brightness on average over a quarter or half of the loop)", r.loopChange * 100);
  }
  return cformat("loops, smooth at the join (step %.2f× the usual", stepRatio(r)) + `${at})`;
}
