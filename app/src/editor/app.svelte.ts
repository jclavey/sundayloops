// The window's state beyond the project itself: which sheet is open,
// playback, the sample lyrics' settings, the user's palettes and presets,
// and the file and export work. Components read and change it; the project
// and undo are the editor's.

import { ReadabilityCheck } from "./readability.svelte";
import { Updates } from "./updates.svelte";
import { makeContent } from "../core/content";
import { findType, type NamedPalette } from "../core/declarations";
import { layerFrom, type Preset } from "../core/presets";
import { neutralGrade, newLayer, projectImages, type Project } from "../core/project";
import { Exporter } from "../export/exporter.svelte";
import { tauri } from "../files/assets";
import type { Document } from "../files/document.svelte";
import { tauriFiles, UserPalettes, UserPresets, UserStoreError } from "../files/userStore";
import type { Preview } from "../render/preview";
import { thumbnailPNG } from "../render/thumbnails";
import { Editor } from "./editor.svelte";
import { copyImagesProblem, storeProblem, storesProblem, type Problem } from "./errors";
import type { RandomiseState } from "./randomise.svelte";
import { forgetThumbs } from "./thumbs";

const stored = (k: string, fallback: string) => (typeof localStorage !== "undefined" ? localStorage.getItem(k) ?? fallback : fallback);

export class AppState {
  readonly editor: Editor;
  doc = $state.raw<Document | null>(null);
  palettes = $state.raw<UserPalettes | null>(null);
  presets = $state.raw<UserPresets | null>(null);
  readonly exporter: Exporter;
  /** Whether lyrics will read over the design: the live check behind the readability chip and the Export sheet. */
  readonly readability: ReadabilityCheck;
  /** Made when Randomise is first opened, and kept, so reopening it shows the same grid. */
  randomise: RandomiseState | null = null;

  // Sheets and popovers.
  showPresets = $state(false);
  showExport = $state(false);
  showRandomise = $state(false);
  /** Help › Connect to Claude… */
  showConnect = $state(false);
  /** Why AI assistant control is off, if it is (another copy of the app is listening). */
  assistantError = $state("");
  /** A name to ask for (Save Palette…, Save as Preset…), or on the iPad any typing (ui/askText), shown by NamePrompt. */
  prompt = $state<{ title: string; detail: string; value: string; done: (name: string) => void; cancelled?: () => void;
    numeric?: boolean; action?: string } | null>(null);
  /** A warning shown above the window (the slower GPU), not dismissable. */
  gpuWarning = $state("");
  /** Updates: a newer release, and the result of a check. */
  readonly updates = new Updates();
  /** Information to show above the window until dismissed (a setting that applies at the next launch). */
  notice = $state("");
  /** A problem outside files (an export failing to start, say), dismissable. */
  error = $state<Problem | null>(null);

  // Playback (the preview keeps the clock; these are the controls' state).
  playing = $state(true);
  checkSeam = $state(false);
  previewHeight = $state(+stored("previewHeight", "540"));
  preview: Preview | undefined;

  // Help › Debug: the preview's frame rate chip (off by default) and its figures.
  showFrameRate = $state(stored("showFrameRate", "0") === "1");
  showStats = $state(false);

  // Sample lyrics over the preview: never exported. On unless turned off (lyrics come first: design critique F7);
  // a new key, since every earlier install stored "off", the old default, whether or not anyone chose it.
  showLyrics = $state(stored("sampleLyricsOn", "1") === "1");
  lyricsFont = $state(stored("sampleLyricsFont", ""));

  // The iPad's layer list: narrow (names only) unless widened with its button. The desktop's is always full.
  layerListNarrow = $state(stored("layerListNarrow", "1") === "1");

  // The user's own palettes and presets (refreshed when they change).
  userPalettes = $state.raw<NamedPalette[]>([]);
  userPresets = $state.raw<Preset[]>([]);
  newProjectPaletteId = $state<string | undefined>(undefined);

  constructor(project: Project) {
    this.editor = new Editor(project);
    this.exporter = new Exporter(this.editor, () => this.preview);
    this.readability = new ReadabilityCheck(this.editor, () => this.exporter.busy);
    $effect.root(() => {
      $effect(() => { localStorage.setItem("previewHeight", String(this.previewHeight)); });
      $effect(() => { localStorage.setItem("sampleLyricsOn", this.showLyrics ? "1" : "0"); });
      $effect(() => { localStorage.setItem("sampleLyricsFont", this.lyricsFont); });
      $effect(() => { localStorage.setItem("showFrameRate", this.showFrameRate ? "1" : "0"); });
      $effect(() => { localStorage.setItem("layerListNarrow", this.layerListNarrow ? "1" : "0"); });
    });
  }

  /** In the app (not a plain browser): the user's stores, then their contents. */
  async startStores() {
    if (!tauri()) return;
    const files = await tauriFiles();
    this.palettes = new UserPalettes(files);
    this.presets = new UserPresets(files);
    await this.refreshUserStores();
  }

  async refreshUserStores() {
    if (!this.palettes || !this.presets) return;
    try {
      this.userPalettes = await this.palettes.list();
      this.userPresets = await this.presets.list();
      this.newProjectPaletteId = await this.palettes.newProjectPaletteId();
    } catch (e) { this.error = storesProblem(e); }
  }

  /** Whether a project is open (always, in a plain browser). */
  get hasSession() { return this.doc ? this.doc.hasSession : true; }

  /** The file problem or other error to show, if any. */
  get banner(): Problem | null { return this.doc?.error ?? this.error; }
  dismissBanner() { if (this.doc) this.doc.error = null; this.error = null; }

  // MARK: Playback

  togglePlay() { this.setPlaying(!this.playing); }

  setPlaying(on: boolean) {
    this.playing = on;
    if (!on) this.checkSeam = false;
    this.preview?.setPlaying(on, this.editor.plan.duration);
  }

  setCheckSeam(on: boolean) {
    this.checkSeam = on;
    this.playing = true;
    this.preview?.setCheckSeam(on, this.editor.plan.duration);
  }

  scrub(phase: number) {
    this.playing = false;
    this.checkSeam = false;
    this.preview?.scrub(phase);
  }

  // MARK: Palettes

  /** Saves the project's palette under a name, offering to replace one with the same name. */
  savePalette() {
    const palettes = this.palettes;
    if (!palettes) return;
    this.prompt = { title: "Save Palette", detail: "Saved palettes are in the Palettes menu, under Whole design, and the AI assistant can use them by name.", value: "",
      done: (name) => void this.withReplace(name, "palette", (replace) => palettes.save(name, [...this.editor.project.palette], replace)) };
  }

  async deletePalette(p: NamedPalette) {
    try { await this.palettes?.delete(p); } catch (e) { this.error = storeProblem(`delete the palette “${p.name}”`, `Deleting the palette “${p.name}”`, e); }
    await this.refreshUserStores();
  }

  /** The palette File › New starts with; the standard one clears the choice. */
  async setNewProjectPalette(p: NamedPalette, standardId: string) {
    try { await this.palettes?.setNewProjectPalette(p.id === standardId ? undefined : p.id); } catch (e) {
      this.error = storeProblem("save the palette for new projects", "Saving the palette for new projects", e);
    }
    await this.refreshUserStores();
  }

  // MARK: Presets

  saveProjectAsPreset() {
    const presets = this.presets, doc = this.doc;
    if (!presets || !doc) return;
    const project = this.editor.project;
    this.prompt = { title: "Save the project as a preset", detail: "Your presets are in the preset gallery.", value: project.name,
      done: (name) => void this.withReplace(name, "preset", async (replace) => {
        await doc.flush();
        const png = await this.thumbnail(project);
        return presets.saveProject(project, name, doc.path ?? doc.untitled, replace, png);
      }) };
  }

  saveLayerAsPreset() {
    const presets = this.presets, doc = this.doc, layer = this.editor.layer;
    if (!presets || !doc || !layer || layer.id === this.editor.project.layers[0]?.id) return;
    const project = this.editor.project;
    this.prompt = { title: `Save “${layer.name}” as a layer preset`, detail: "Your layer presets are in the Add menu.", value: layer.name,
      done: (name) => void this.withReplace(name, "preset", async (replace) => {
        await doc.flush();
        // The thumbnail shows the layer over plain dark blue.
        const solid = findType("solid")!;
        const bg = { ...newLayer(solid, { name: "Background" }), content: makeContent(solid, { colors: ["#0B0F17"] }) };
        const solo: Project = { ...project, layers: [bg, layer], grade: neutralGrade };
        const png = await this.thumbnail(solo);
        return presets.saveLayer(layer, project.palette, name, doc.path ?? doc.untitled, replace, png);
      }) };
  }

  async deletePreset(p: Preset) {
    try { await this.presets?.delete(p); } catch (e) { this.error = storeProblem(`delete the preset “${p.name}”`, `Deleting the preset “${p.name}”`, e); }
    await this.refreshUserStores();
  }

  /** Adds one of the user's layer presets at the top, with its images. */
  async addLayerPreset(p: Preset) {
    const layer = layerFrom(p);
    if (!layer || !this.doc) return;
    try {
      if (p.path) {
        const { invoke } = await import("@tauri-apps/api/core");
        const { assets } = await invoke<{ assets: string }>("read_project", { path: p.path });
        await invoke("bring_images", { fromAssets: assets, toProject: this.doc.path ?? this.doc.untitled,
          names: projectImages(p.project) });
        await this.editor.refreshAssets();
      }
    } catch (e) { this.error = copyImagesProblem("this design", e); return; }
    this.editor.addLayer({ ...layer, name: p.name }, `Add ${p.name}`);
  }

  private async thumbnail(p: Project): Promise<Uint8Array | undefined> {
    try { return new Uint8Array(await (await thumbnailPNG(p, this.editor.assets)).arrayBuffer()); } catch { return undefined; }
  }

  /** Saves, and if the name is taken, asks whether to replace it. */
  private async withReplace(name: string, what: "palette" | "preset", save: (replace: boolean) => Promise<unknown>) {
    try {
      await save(false);
    } catch (e) {
      if (!(e instanceof UserStoreError) || !/already/.test(e.message)) { this.error = storeProblem(`save the ${what} “${name}”`, `Saving the ${what} “${name}”`, e); return; }
      const { message } = await import("@tauri-apps/plugin-dialog");
      const choice = await message(`There's already a ${what} with that name.`, { title: `Replace the ${what} “${name}”?`, kind: "warning",
        buttons: { ok: "Replace", cancel: "Cancel" } });
      if (choice !== "Replace" && choice !== "Ok") return;
      try { await save(true); } catch (e2) { this.error = storeProblem(`save the ${what} “${name}”`, `Saving the ${what} “${name}”`, e2); return; }
    }
    this.error = null;
    forgetThumbs("preset:user/");
    await this.refreshUserStores();
  }
}
