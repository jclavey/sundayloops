// The open project's file, as AppModel+Document does on the Mac. There is
// one window and one project at a time.
//
// - At launch no project is open: the start screen offers New, a preset,
//   Open and the recent projects.
// - A saved project autosaves to its .sundayloop file a moment after each change.
// - An untitled project autosaves to Untitled.sundayloop in the app's own
//   data folder, so nothing is lost on quit; if it has changes it's offered
//   on the start screen, and replacing it (New, a preset, opening project
//   JSON) first offers to save it.
// - Opening project JSON makes it untitled, bringing in the images it uses.
// - Save As names the project after the file, without an undo step.
// - Every save writes a thumbnail (the design at phase 0) into the file.

import { invoke } from "@tauri-apps/api/core";
import { message } from "@tauri-apps/plugin-dialog";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { decodeProject, encodeProject } from "../core/file";
import { projectFrom, type Preset } from "../core/presets";
import { projectImages, starterProject, type Project } from "../core/project";
import type { Editor } from "../editor/editor.svelte";
import { thumbnailPNG } from "../render/thumbnails";
import { folderAssets } from "./assets";
import { importImage } from "./importImage";
import type { UserPalettes } from "./userStore";

const autosaveDelay = 1000;
const maxRecent = 10;
const keys = { recent: "recentProjects", last: "lastProject", untitledEdited: "untitledEdited" };

export class Document {
  /** The saved project file, or null while untitled. */
  path = $state<string | null>(null);
  /** False at launch, until a project is opened or started: the window shows the start screen. */
  hasSession = $state(false);
  /** Saved projects opened or saved lately, most recent first. */
  recent = $state<string[]>([]);
  /** Whether the untitled project kept in the data folder has changes the user hasn't decided about. */
  untitledEdited = $state(false);
  /** The last problem with a file, shown in a banner until dismissed. */
  error = $state("");
  untitled = "";
  private untitledExists = $state(false);
  private timer: ReturnType<typeof setTimeout> | undefined;
  private saving: Promise<void> = Promise.resolve();

  constructor(private editor: Editor, private palettes: UserPalettes) {
    editor.onChanged = () => {
      if (this.path === null) this.untitledEdited = true;
      this.scheduleAutosave();
      void this.updateTitle();
    };
  }

  private get target() { return this.path ?? this.untitled; }
  /** Where a project's images are: its working folder for a project file, else assets/ beside the JSON. */
  private static folder(projectPath: string) {
    return invoke<string>("project_assets", { path: projectPath });
  }

  /** The untitled project in the data folder has changes not saved by the user. */
  get untitledHasChanges() { return this.untitledEdited && this.untitledExists; }

  /** At launch: reads the recent projects; opens nothing (the start screen shows). */
  async start() {
    this.untitled = await invoke<string>("untitled_path");
    this.untitledEdited = localStorage.getItem(keys.untitledEdited) === "1";
    let recent: string[] = [];
    try { recent = JSON.parse(localStorage.getItem(keys.recent) ?? "[]"); } catch { /* none */ }
    // Before the start screen, only the last project was kept, to reopen at launch.
    const last = localStorage.getItem(keys.last);
    if (last) { if (!recent.length) recent = [last]; localStorage.removeItem(keys.last); }
    this.recent = recent;
    await this.refreshRecent();
    await this.updateTitle();
  }

  /** Drops recent projects that have been moved or deleted, and notes whether the untitled one is there. */
  async refreshRecent() {
    const exists = (p: string) => invoke<boolean>("file_exists", { path: p }).catch(() => false);
    const kept: string[] = [];
    for (const p of this.recent) if (await exists(p)) kept.push(p);
    if (kept.length !== this.recent.length) this.setRecent(kept);
    this.untitledExists = !!this.untitled && (await exists(this.untitled));
  }

  private setRecent(list: string[]) {
    this.recent = list.slice(0, maxRecent);
    localStorage.setItem(keys.recent, JSON.stringify(this.recent));
  }

  private noteRecent(path: string) { this.setRecent([path, ...this.recent.filter((p) => p !== path)]); }

  clearRecent() { this.setRecent([]); }

  private async show(p: Project, path: string | null) {
    this.path = path;
    this.hasSession = true;
    this.editor.load(p, path ? baseName(path) : "", await folderAssets(await Document.folder(path ?? this.untitled)));
    // Nothing to undo now, so images no layer uses can go (ImageAssets.removeUnused).
    if (path === null || isProjectFile(path)) {
      await invoke("remove_unused", { folder: await Document.folder(path ?? this.untitled), keep: projectImages(p) });
      void this.editor.refreshAssets();
    }
    await this.updateTitle();
  }

  get displayName() { return this.path ? stem(this.path) : "Untitled"; }

  private async updateTitle() {
    if (!this.hasSession) { await getCurrentWindow().setTitle("SundayLoops"); return; }
    await getCurrentWindow().setTitle(this.path ? this.displayName : `${this.editor.project.name || "Untitled"} (not saved)`);
  }

  // MARK: Saving

  private scheduleAutosave() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => void this.write(), autosaveDelay);
  }

  /** Writes the project now, to its file or the untitled autosave, with a thumbnail. Saves run one at a time. */
  write(to = this.target, assetsFrom = this.target): Promise<void> {
    clearTimeout(this.timer);
    this.timer = undefined;
    if (!this.hasSession) return this.saving;
    const project = this.editor.project, assets = this.editor.assets;
    const json = encodeProject(project);
    const used = projectImages(project);
    if (to === this.untitled) localStorage.setItem(keys.untitledEdited, this.untitledEdited ? "1" : "0");
    this.saving = this.saving.then(async () => {
      let thumbnail: number[] | null = null;
      try { thumbnail = [...new Uint8Array(await (await thumbnailPNG(project, assets)).arrayBuffer())]; } catch { /* saved without one */ }
      await invoke<void>("save_project", { path: to, json, assetsFrom, used, thumbnail });
      if (to === this.untitled) this.untitledExists = true;
      this.error = "";
    }).catch((e) => { this.error = `Couldn't save ${baseName(to)}: ${e}`; });
    return this.saving;
  }

  async save() {
    if (!this.hasSession) return;
    if (this.path === null) await this.saveAs();
    else { await this.write(); this.editor.edited = false; }
  }

  async saveAs(): Promise<boolean> {
    if (!this.hasSession) return false;
    // The dialog is the app's (it adds the extension, and asks before replacing a file).
    const path = await invoke<string | null>("pick_project_destination", { fileName: `${this.editor.project.name || "Untitled"}.${extension}` });
    if (!path) return false;
    await this.saveTo(path);
    return true;
  }

  private async saveTo(path: string) {
    const from = this.target;
    const wasUntitled = this.path === null;
    // Naming the file names the project (used for export file names), without an undo step.
    this.editor.quietly((p) => ({ ...p, name: stem(path) }));
    await this.write(path, from);
    if (this.error) return;
    this.path = path;
    this.editor.fileName = baseName(path);
    this.editor.assets = await folderAssets(await Document.folder(path));
    this.editor.edited = false;
    this.noteRecent(path);
    if (wasUntitled) {
      // The untitled project now lives in the file: start the next one afresh.
      this.untitledEdited = false;
      localStorage.setItem(keys.untitledEdited, "0");
      await invoke("trash_file", { path: this.untitled, permanently: true }).catch(() => {});
      this.untitledExists = false;
    }
    await this.updateTitle();
  }

  // MARK: Replacing the open project

  /**
   * Before replacing the open project: offers to save an untitled one with
   * changes. `replacingAutosave`: the next project will be untitled too, so
   * it takes the place of the untitled project kept in the data folder; if
   * that has changes (from before the start screen, say), it's opened first,
   * so the user can see what they're deciding about. False if cancelled.
   */
  private async confirmReplace(replacingAutosave: boolean): Promise<boolean> {
    if (this.hasSession && this.path === null) {
      if (!this.untitledEdited) { await this.write(); return true; }
      return this.askToSaveUntitled();
    }
    if (this.hasSession) await this.write();
    if (!replacingAutosave || !this.untitledHasChanges) return true;
    await this.resumeUntitled();
    if (!this.hasSession || this.path !== null) return true;   // couldn't be read: nothing to save
    return this.askToSaveUntitled();
  }

  private async askToSaveUntitled(): Promise<boolean> {
    const choice = await message("Your changes will be lost if you don't save them.", {
      title: `Do you want to save the changes to “${this.editor.project.name || "Untitled"}”?`,
      kind: "warning", buttons: { yes: "Save…", no: "Don't Save", cancel: "Cancel" },
    });
    if (choice === "Save…" || choice === "Yes") return this.saveAs();
    if (choice === "Don't Save" || choice === "No") { this.untitledEdited = false; return true; }
    return false;
  }

  /** Opens the untitled project kept in the data folder. */
  async resumeUntitled() {
    try {
      const { json } = await invoke<{ json: string }>("read_project", { path: this.untitled });
      const edited = this.untitledEdited;
      await this.show(decodeProject(json), null);
      this.untitledEdited = edited;
      this.editor.edited = edited;
    } catch (e) {
      this.error = `Couldn't open the untitled project: ${e}`;
    }
  }

  /** A new untitled project, with the palette chosen for new projects. */
  async newProject() {
    if (!(await this.confirmReplace(true))) return;
    const palette = await this.palettes.newProjectPalette().catch(() => undefined);
    await this.startUntitled(starterProject(palette?.colors));
  }

  /** A new untitled project from a preset (with its images, for one of the user's own). */
  async newFromPreset(preset: Preset) {
    if (preset.kind !== "project" || !(await this.confirmReplace(true))) return;
    const p = projectFrom(preset);
    try {
      if (preset.path) {
        const { assets } = await invoke<{ assets: string }>("read_project", { path: preset.path });
        await invoke("bring_images", { fromAssets: assets, toProject: this.untitled, names: projectImages(p) });
      }
    } catch (e) {
      this.error = `Couldn't copy the preset's images: ${e}`;
      return;
    }
    await this.startUntitled(p);
  }

  private async startUntitled(p: Project) {
    this.untitledEdited = false;
    await this.show(p, null);
    await this.write();
  }

  async openDialog() {
    const path = await invoke<string | null>("pick_project");
    if (path) await this.open(path);
  }

  async open(path: string) {
    if (this.hasSession && path === this.path) return;
    const isJSON = /\.json$/i.test(path);
    if (!isJSON && !isProjectFile(path)) { this.error = `${baseName(path)} isn't a SundayLoops project.`; return; }
    if (!(await this.confirmReplace(isJSON))) return;
    try {
      const { json, assets } = await invoke<{ json: string; assets: string }>("read_project", { path });
      const p = decodeProject(json);
      if (isJSON) {
        // Imported: its images come into the untitled project, which is saved as a project file when the user saves.
        await invoke("bring_images", { fromAssets: assets, toProject: this.untitled, names: projectImages(p) });
        await this.show(p, null);
        this.untitledEdited = true;
        this.editor.edited = true;
        await this.write();
      } else {
        await this.show(p, path);
        this.noteRecent(path);
      }
      this.error = "";
    } catch (e) {
      this.error = `Couldn't open ${baseName(path)}: ${e instanceof Error ? e.message : e}`;
      if (!isJSON) await this.refreshRecent();
    }
  }

  /** Imports an image into the project's assets; returns its file name. */
  async importImage(src?: string): Promise<string | undefined> {
    src ??= (await invoke<string | null>("pick_image")) ?? undefined;
    if (!src) return undefined;
    try {
      const name = await importImage(src, this.editor.assets.folder!);
      await this.editor.refreshAssets();
      this.error = "";
      return name;
    } catch (e) {
      this.error = `Couldn't add ${baseName(src)}: ${e instanceof Error ? e.message : e}`;
      return undefined;
    }
  }

  /** Before quitting: write any change still waiting. */
  async flush() { if (this.timer !== undefined) await this.write(); else await this.saving; }

  /** For the scripted checks: everything the dialogs would do, without them. */
  async saveAsPath(path: string) { await this.saveTo(path); }
  async importImageFrom(src: string) { const n = await importImage(src, this.editor.assets.folder!); await this.editor.refreshAssets(); return n; }
}

export const extension = "sundayloop";
const isProjectFile = (p: string) => p.toLowerCase().endsWith(`.${extension}`);
export function baseName(p: string) { return p.split(/[\\/]/).pop() ?? p; }
export function stem(p: string) { return baseName(p).replace(/\.(sundayloop|json)$/i, ""); }
/** The folder a file is in, with the home folder as ~. */
export function folderName(p: string) {
  const dir = p.slice(0, Math.max(p.lastIndexOf("/"), p.lastIndexOf("\\")));
  return dir.replace(/^\/Users\/[^/]+/, "~").replace(/^[A-Z]:\\Users\\[^\\]+/i, "~");
}
