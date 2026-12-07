// The open project's file, as AppModel+Document does on the Mac:
//
// - A saved project autosaves to its .sundayloop file a moment after each change.
// - An untitled project autosaves to Untitled.sundayloop in the app's own
//   data folder, so nothing is lost on quit, and is reopened
//   at launch. Replacing it (New, or opening project JSON) offers to save it
//   first if it has changes.
// - Opening project JSON makes it untitled, bringing in the images it uses.
// - Save As names the project after the file, without an undo step.

import { invoke } from "@tauri-apps/api/core";
import { message, open, save } from "@tauri-apps/plugin-dialog";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { decodeProject, encodeProject } from "../core/file";
import { findType } from "../core/declarations";
import { newLayer, newProject, projectImages, type Project } from "../core/project";
import type { Editor } from "../editor/editor.svelte";
import { folderAssets } from "./assets";
import { importImage } from "./importImage";

const autosaveDelay = 1000;

export class Document {
  /** The saved project file, or null while untitled. */
  path: string | null = null;
  private untitled = "";
  private timer: ReturnType<typeof setTimeout> | undefined;
  private saving: Promise<void> = Promise.resolve();
  /** Whether the untitled project has changes the user hasn't decided about. */
  private untitledEdited = false;

  constructor(private editor: Editor) {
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

  /** At launch: the last saved project, else the untitled one, else a new one. */
  async start() {
    this.untitled = await invoke<string>("untitled_path");
    this.untitledEdited = localStorage.getItem("untitledEdited") === "1";
    const last = localStorage.getItem("lastProject");
    if (last) {
      try {
        const { json } = await invoke<{ json: string }>("read_project", { path: last });
        return await this.show(decodeProject(json), last);
      } catch { localStorage.removeItem("lastProject"); }
    }
    try {
      const { json } = await invoke<{ json: string }>("read_project", { path: this.untitled });
      await this.show(decodeProject(json), null);
    } catch {
      await this.show(starter(), null);
      await this.write();
    }
  }

  private async show(p: Project, path: string | null, edited = false) {
    this.path = path;
    if (path) localStorage.setItem("lastProject", path); else localStorage.removeItem("lastProject");
    this.editor.load(p, path ? baseName(path) : "", await folderAssets(await Document.folder(path ?? this.untitled)));
    this.editor.edited = edited;
    // Nothing to undo now, so images no layer uses can go (ImageAssets.removeUnused).
    if (path === null || isProjectFile(path)) {
      await invoke("remove_unused", { folder: await Document.folder(path ?? this.untitled), keep: projectImages(p) });
      void this.editor.refreshAssets();
    }
    await this.updateTitle();
  }

  private async updateTitle() {
    const name = this.path ? stem(this.path) : this.editor.project.name || "Untitled";
    await getCurrentWindow().setTitle(this.path ? name : `${name} (not saved)`);
  }

  // MARK: Saving

  private scheduleAutosave() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => void this.write(), autosaveDelay);
  }

  /** Writes the project now, to its file or the untitled autosave. Saves run one at a time. */
  write(to = this.target, assetsFrom = this.target): Promise<void> {
    clearTimeout(this.timer);
    const json = encodeProject(this.editor.project);
    const used = projectImages(this.editor.project);
    localStorage.setItem("untitledEdited", this.untitledEdited ? "1" : "0");
    this.saving = this.saving.then(() => invoke<void>("save_project", { path: to, json, assetsFrom, used }))
      .catch((e) => { void message(`Couldn't save: ${e}`, { kind: "error" }); });
    return this.saving;
  }

  async save() {
    if (this.path === null) await this.saveAs();
    else { await this.write(); this.editor.edited = false; }
  }

  async saveAs(): Promise<boolean> {
    let path = await save({ defaultPath: `${this.editor.project.name || "Untitled"}.${extension}`,
      filters: [{ name: "SundayLoops project", extensions: [extension] }] });
    if (!path) return false;
    if (!isProjectFile(path)) path += `.${extension}`;
    const from = this.target;
    const wasUntitled = this.path === null;
    // Naming the file names the project (used for export file names), without an undo step.
    this.editor.quietly((p) => ({ ...p, name: stem(path!) }));
    await this.write(path, from);
    this.path = path;
    localStorage.setItem("lastProject", path);
    this.editor.fileName = baseName(path);
    this.editor.assets = await folderAssets(await Document.folder(path));
    this.editor.edited = false;
    if (wasUntitled) {
      // The untitled project now lives in the file: start the next one afresh.
      this.untitledEdited = false;
      localStorage.setItem("untitledEdited", "0");
    }
    await this.updateTitle();
    return true;
  }

  /** Before replacing the untitled project: offers to save it if it has changes. False if cancelled. */
  private async confirmReplaceUntitled(): Promise<boolean> {
    if (this.path !== null) { await this.write(); if (!this.untitledEdited) return true; }
    if (!this.untitledEdited) return true;
    if (this.path !== null) {
      // Show it, so the user can see what they're deciding about.
      const { json } = await invoke<{ json: string }>("read_project", { path: this.untitled });
      await this.show(decodeProject(json), null);
    }
    const choice = await message("Your changes will be lost if you don't save them.", {
      title: `Do you want to save the changes to “${this.editor.project.name || "Untitled"}”?`,
      kind: "warning", buttons: { yes: "Save…", no: "Don't Save", cancel: "Cancel" },
    });
    if (choice === "Save…" || choice === "Yes") return this.saveAs();
    return choice === "Don't Save" || choice === "No";
  }

  // MARK: New and open

  async newProject() {
    if (!(await this.confirmReplaceUntitled())) return;
    this.untitledEdited = false;
    await this.show(starter(), null);
    await this.write();
  }

  async openDialog() {
    const path = await open({ multiple: false, directory: false,
      filters: [{ name: "SundayLoops project", extensions: [extension, "json"] }] });
    if (typeof path === "string") await this.open(path);
  }

  async open(path: string) {
    if (path === this.path) return;
    const isJSON = /\.json$/i.test(path);
    if (isJSON) { if (!(await this.confirmReplaceUntitled())) return; }
    else await this.write();
    try {
      const { json, assets } = await invoke<{ json: string; assets: string }>("read_project", { path });
      const p = decodeProject(json);
      if (isJSON) {
        // Imported: its images come into the untitled project, which is saved as a project file when the user saves.
        await invoke("bring_images", { fromAssets: assets, toProject: this.untitled, names: projectImages(p) });
        this.untitledEdited = true;
        await this.show(p, null, true);
        await this.write();
      } else {
        await this.show(p, path);
      }
    } catch (e) {
      await message(`Couldn't open ${baseName(path)}: ${e instanceof Error ? e.message : e}`, { kind: "error" });
    }
  }

  /** Imports an image into the project's assets; returns its file name. */
  async importImage(): Promise<string | undefined> {
    const src = await open({ multiple: false, filters: [{ name: "Images", extensions: ["png", "jpg", "jpeg", "webp", "heic", "tif", "tiff", "gif", "bmp"] }] });
    if (typeof src !== "string") return undefined;
    try {
      const name = await importImage(src, this.editor.assets.folder!);
      await this.editor.refreshAssets();
      return name;
    } catch (e) {
      await message(String(e instanceof Error ? e.message : e), { kind: "error" });
      return undefined;
    }
  }

  /** Before quitting: write any change still waiting. */
  async flush() { if (this.timer !== undefined) await this.write(); }

  /** For the scripted checks: everything the dialogs would do, without them. */
  async saveAsPath(path: string) {
    const from = this.target;
    this.editor.quietly((p) => ({ ...p, name: stem(path) }));
    await this.write(path, from);
    this.path = path;
    this.editor.assets = await folderAssets(await Document.folder(path));
  }
  async importImageFrom(src: string) { const n = await importImage(src, this.editor.assets.folder!); await this.editor.refreshAssets(); return n; }
}

const extension = "sundayloop";
const isProjectFile = (p: string) => p.toLowerCase().endsWith(`.${extension}`);
function baseName(p: string) { return p.split(/[\\/]/).pop() ?? p; }
function stem(p: string) { return baseName(p).replace(/\.(sundayloop|json)$/i, ""); }

function starter(): Project {
  return newProject("Untitled", [newLayer(findType("gradient")!, { followingPalette: true })]);
}
