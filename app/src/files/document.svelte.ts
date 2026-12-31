// The open project's file, as AppModel+Document does on the Mac. There is
// one window and one project at a time.
//
// - At launch no project is open: the start screen offers New, a preset,
//   Open and the recent projects.
// - A saved project is written only when the user saves (File › Save): its
//   file is last week's design until then, never overwritten behind their back.
// - An untitled project is kept in Untitled.sundayloop in the app's own data
//   folder a moment after each change while it's open (its images are there too).
//   It's discarded when it's replaced or the app closes, so the next launch
//   starts afresh.
// - Replacing a project with changes (New, a preset, Open, Open Recent) or
//   closing the window first asks: Save, Don't Save or Cancel.
// - Opening project JSON makes it untitled, bringing in the images it uses.
// - A saved project's name is its file's: Save As names the project after
//   the file, without an undo step, and opening one takes the file's name.
//   To rename a project, Save As.
// - Every save writes a thumbnail (the design at phase 0) into the file.

import { pickImage } from "./pickImage";
import { invoke } from "@tauri-apps/api/core";
import { message } from "@tauri-apps/plugin-dialog";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { isMac } from "../ui/menu";
import { decodeProject, encodeProject } from "../core/file";
import { projectFrom, type Preset } from "../core/presets";
import { projectImages, starterProject, startingProject, type Project } from "../core/project";
import type { Editor } from "../editor/editor.svelte";
import { copyImagesProblem, imageProblem, openProblem, passing, saveProblem, unrecognised, type Problem } from "../editor/errors";
import { isIPad } from "../shell/platform";
import { exportFile, importProject, listProjects, projectPathFor, shareFile } from "./projectsFolder";
import { fileThumbnailSize, thumbnailPNG } from "../render/thumbnails";
import { folderAssets } from "./assets";
import { importImage } from "./importImage";
import { appCopyIO, copySprite, type LibrarySprite } from "./spriteLibrary";
import type { UserPalettes } from "./userStore";

const keepDelay = 1000;
/** When another app has the file (a sync client, say): tries again this many times, this far apart. */
const saveRetries = 3, saveRetryDelay = 3000;
const maxRecent = 10;
const keys = { recent: "recentProjects", last: "lastProject", untitledEdited: "untitledEdited" };  // untitledEdited: no longer used, only cleared

export class Document {
  /** The saved project file, or null while untitled. */
  path = $state<string | null>(null);
  /** False at launch, until a project is opened or started: the window shows the start screen. */
  hasSession = $state(false);
  /** Saved projects opened or saved lately, most recent first. */
  recent = $state<string[]>([]);
  /** The last problem with a file, shown in a banner until dismissed. */
  error = $state<Problem | null>(null);
  /** For a problem's buttons: Check for Updates (opening a newer file). */
  checkForUpdates?: () => void;
  /** Stops the preview while saving or opening (Preview.hold), so it doesn't stutter alongside. */
  holdPreview: (reason: string) => () => void = () => () => {};
  /** Asks for a name (the iPad's Save As, which saves into the projects folder); null if cancelled. */
  askName: (title: string, detail: string, value: string) => Promise<string | null> = async () => null;
  private retries = 0;
  untitled = "";
  private timer: ReturnType<typeof setTimeout> | undefined;
  private saving: Promise<void> = Promise.resolve();

  constructor(private editor: Editor, private palettes: UserPalettes) {
    editor.onChanged = () => {
      // Only the untitled project is kept as it changes; a saved one waits for File › Save.
      if (this.path === null) this.scheduleKeep();
      void this.updateTitle();
    };
  }

  private get target() { return this.path ?? this.untitled; }
  /** Where a project's images are: its working folder for a project file, else assets/ beside the JSON. */
  private static folder(projectPath: string) {
    return invoke<string>("project_assets", { path: projectPath });
  }

  /** At launch: reads the recent projects; opens nothing (the start screen shows). */
  async start() {
    this.untitled = await invoke<string>("untitled_path");
    // Nothing is kept from the last session's untitled project (its changes were offered at close).
    await this.discardUntitled();
    let recent: string[] = [];
    try { recent = JSON.parse(localStorage.getItem(keys.recent) ?? "[]"); } catch { /* none */ }
    // Before the start screen, only the last project was kept, to reopen at launch.
    const last = localStorage.getItem(keys.last);
    if (last) { if (!recent.length) recent = [last]; localStorage.removeItem(keys.last); }
    this.recent = recent;
    await this.refreshRecent();
    if (isIPad()) localStorage.removeItem(keys.recent);
    await this.updateTitle();
  }

  /**
   * Drops recent projects that have been moved or deleted. On the iPad, the
   * recent projects are the projects folder, newest first: read afresh, as the
   * app's folders move when it's updated, so their paths can't be kept.
   */
  async refreshRecent() {
    if (isIPad()) { this.recent = (await listProjects().catch(() => [])).map((p) => p.path); return; }
    const exists = (p: string) => invoke<boolean>("file_exists", { path: p }).catch(() => false);
    const kept: string[] = [];
    for (const p of this.recent) if (await exists(p)) kept.push(p);
    if (kept.length !== this.recent.length) this.setRecent(kept);
  }

  private setRecent(list: string[]) {
    this.recent = list.slice(0, maxRecent);
    localStorage.setItem(keys.recent, JSON.stringify(this.recent));
  }

  private noteRecent(path: string) {
    if (isIPad()) { void this.refreshRecent(); return; }
    this.setRecent([path, ...this.recent.filter((p) => p !== path)]);
  }

  clearRecent() { this.setRecent([]); }

  private async show(p: Project, path: string | null) {
    // A project file's name is the project's (it may have been renamed outside the app).
    if (path && isProjectFile(path) && p.name !== stem(path)) p = { ...p, name: stem(path) };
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

  /** Whether the open project has changes that aren't in its file (or, untitled, that the user hasn't saved). */
  get unsaved() { return this.hasSession && this.editor.edited; }

  private shownTitle = "";
  private async updateTitle() {
    let title = "SundayLoops";
    if (this.hasSession) {
      const name = this.path ? this.displayName : this.editor.project.name || "Untitled";
      // The platforms' own ways of saying a document has changes.
      title = !this.unsaved ? name : isMac ? `${name} — Edited` : `*${name}`;
    }
    if (title === this.shownTitle) return;
    this.shownTitle = title;
    await getCurrentWindow().setTitle(title);
  }

  // MARK: Saving

  /** Keeps the untitled project in its file a moment after a change (not a saved project's: that waits for Save). */
  private scheduleKeep() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => void this.write(), keepDelay);
  }

  /**
   * Writes the project now, to its file or the untitled one, with a thumbnail.
   * Saves run one at a time. Written to the project's own file, the project
   * has no unsaved changes (unless it changed while it was being written).
   */
  write(to = this.target, assetsFrom = this.target): Promise<void> {
    clearTimeout(this.timer);
    this.timer = undefined;
    if (!this.hasSession) return this.saving;
    const project = this.editor.project, assets = this.editor.assets;
    const json = encodeProject(project);
    const used = projectImages(project);
    this.saving = this.saving.then(async () => {
      let thumbnail: number[] | null = null;
      try { thumbnail = [...new Uint8Array(await (await thumbnailPNG(project, assets, fileThumbnailSize)).arrayBuffer())]; } catch { /* saved without one */ }
      await invoke<void>("save_project", { path: to, json, assetsFrom, used, thumbnail });
      this.error = null;
      this.retries = 0;
      if (to === this.path && this.editor.project === project) { this.editor.edited = false; void this.updateTitle(); }
    }).catch((e) => {
      // Another app with the file for a moment (OneDrive syncing it): try again by itself, a few times.
      const retrying = passing(e) && this.retries < saveRetries;
      this.error = saveProblem(baseName(to), e, { untitled: to === this.untitled, retrying,
        saveAs: { label: "Save As…", run: () => void this.saveAs() } });
      if (retrying) {
        this.retries++;
        clearTimeout(this.timer);
        // Only while it's still this project's file: opening another meanwhile mustn't write it here.
        this.timer = setTimeout(() => { this.timer = undefined; if (this.target === to) void this.write(); }, saveRetryDelay);
      } else this.retries = 0;
    });
    return this.saving;
  }

  /** File › Save: to the project's file, or Save As for an untitled one. False if cancelled or it failed. */
  async save(): Promise<boolean> {
    if (!this.hasSession) return false;
    if (this.path === null) return this.saveAs();
    const release = this.holdPreview("Saving");
    try { await this.write(); } finally { release(); }
    return !this.error;
  }

  async saveAs(): Promise<boolean> {
    if (!this.hasSession) return false;
    // The dialog is the app's (it adds the extension, and asks before replacing a file).
    // On the iPad, a project is saved in the projects folder, under a name.
    const path = isIPad() ? await this.pathInProjects()
      : await invoke<string | null>("pick_project_destination", { fileName: `${this.editor.project.name || "Untitled"}.${extension}` });
    if (!path) return false;
    await this.saveTo(path);
    return !this.error;
  }

  /** The iPad: a name for the project, as a free path in the projects folder. */
  private async pathInProjects(): Promise<string | null> {
    const name = await this.askName(this.path === null ? "Save Project" : "Save a Copy",
      "Projects are kept in SundayLoops on this iPad. To put a copy somewhere else, use Export.", this.editor.project.name || "Untitled");
    return name ? projectPathFor(name) : null;
  }

  private async saveTo(path: string) {
    const from = this.target;
    const wasUntitled = this.path === null;
    // Naming the file names the project (used for export file names), without an undo step.
    this.editor.quietly((p) => ({ ...p, name: stem(path) }));
    const release = this.holdPreview("Saving");
    try { await this.write(path, from); } finally { release(); }
    if (this.error) return;
    this.path = path;
    this.editor.fileName = baseName(path);
    this.editor.assets = await folderAssets(await Document.folder(path));
    this.editor.edited = false;
    this.noteRecent(path);
    // The untitled project now lives in the file: start the next one afresh.
    if (wasUntitled) await this.discardUntitled();
    await this.updateTitle();
  }

  // MARK: Replacing the open project

  /** Before replacing the open project: offers to save it if it has changes. False if cancelled. */
  private async confirmReplace(): Promise<boolean> {
    if (!this.unsaved) return true;
    return this.askToSave();
  }

  /**
   * Before the window closes or the app quits: offers to save a project with
   * changes, then discards the untitled one. False if cancelled.
   */
  async confirmClose(): Promise<boolean> {
    if (!(await this.confirmReplace())) return false;
    await this.flush();
    if (this.path === null) await this.discardUntitled();
    return true;
  }

  /** Back to the start screen (the iPad's Projects, as it has no window to close), offering to save first. False if cancelled. */
  async close(): Promise<boolean> {
    if (!this.hasSession) return true;
    if (!(await this.confirmClose())) return false;
    this.path = null;
    this.hasSession = false;
    this.editor.edited = false;
    await this.updateTitle();
    return true;
  }

  /** Deletes the untitled project's file (and forgets its changes). */
  private async discardUntitled() {
    clearTimeout(this.timer);
    this.timer = undefined;
    localStorage.removeItem(keys.untitledEdited);
    if (this.untitled) await invoke("trash_file", { path: this.untitled, permanently: true }).catch(() => {});
  }

  private async askToSave(): Promise<boolean> {
    const untitled = this.path === null;
    const save = untitled ? "Save…" : "Save";
    const choice = await message("Your changes will be lost if you don't save them.", {
      title: `Do you want to save the changes to “${untitled ? this.editor.project.name || "Untitled" : this.displayName}”?`,
      kind: "warning", buttons: { yes: save, no: "Don't Save", cancel: "Cancel" },
    });
    if (choice === save || choice === "Yes") return this.save();
    if (choice === "Don't Save" || choice === "No") { this.editor.edited = false; return true; }
    return false;
  }

  /** A new untitled project, with the palette chosen for new projects. */
  async newProject() {
    if (!(await this.confirmReplace())) return;
    const palette = await this.palettes.newProjectPalette().catch(() => undefined);
    await this.startUntitled(startingProject(starterProject(palette?.colors)));
  }

  /** A new untitled project from a preset (with its images, for one of the user's own). */
  async newFromPreset(preset: Preset) {
    if (preset.kind !== "project" || !(await this.confirmReplace())) return;
    // A built-in preset starts at 30 fps (they were saved at 60); the user's own keeps what they chose.
    const p = preset.path ? projectFrom(preset) : startingProject(projectFrom(preset));
    try {
      if (preset.path) {
        const { assets } = await invoke<{ assets: string }>("read_project", { path: preset.path });
        await invoke("bring_images", { fromAssets: assets, toProject: this.untitled, names: projectImages(p) });
      }
    } catch (e) {
      this.error = copyImagesProblem("the new design", e);
      return;
    }
    await this.startUntitled(p);
  }

  private async startUntitled(p: Project) {
    await this.show(p, null);
    await this.write();
  }

  async openDialog() {
    let path = await invoke<string | null>("pick_project");
    if (!path) return;
    // The iPad: the picker gives a copy, which goes into the projects folder and is worked on there.
    if (isIPad()) {
      try { path = await importProject(path); } catch (e) { this.error = openProblem(baseName(path), e); return; }
    }
    await this.open(path);
  }

  // MARK: Export and Share (the iPad): a copy of the saved project, put somewhere else

  /** Saves the project first: an untitled one is named and saved into the projects folder. False if cancelled. */
  private async saved(): Promise<string | null> {
    if (this.path === null || this.unsaved) { if (!(await this.save())) return null; }
    return this.path;
  }

  /** Export: the system's Save to Files picker, for a copy of the project. */
  async exportProject() {
    const path = await this.saved();
    if (!path) return;
    try { await exportFile(path); } catch (e) { this.error = unrecognised(`Exporting ${baseName(path)}`, e); }
  }

  /** Share: the share sheet (AirDrop, Mail, cloud apps), pointing at the button that asked. */
  async shareProject(from?: DOMRect) {
    const path = await this.saved();
    if (!path) return;
    try { await shareFile(path, from); } catch (e) { this.error = unrecognised(`Sharing ${baseName(path)}`, e); }
  }

  async open(path: string) {
    if (this.hasSession && path === this.path) return;
    if (!isProjectFile(path)) { this.error = openProblem(baseName(path), "[not-project] not a .sundayloop file"); return; }
    if (!(await this.confirmReplace())) return;
    const release = this.holdPreview("Opening");
    try {
      const { json } = await invoke<{ json: string }>("read_project", { path });
      await this.show(decodeProject(json), path);
      this.noteRecent(path);
      this.error = null;
    } catch (e) {
      this.error = openProblem(baseName(path), e, {
        checkForUpdates: this.checkForUpdates && { label: "Check for Updates", run: this.checkForUpdates },
        tryAgain: { label: "Try again", run: () => void this.open(path) } });
      await this.refreshRecent();
    } finally {
      release();
    }
  }

  /**
   * Opens a project for the AI assistant, never with a dialog: returns why it
   * can't instead. `copyOf` is the project as it was when save_as wrote this
   * copy of it: a project still like that is safe in the copy, so it gives
   * way without being saved.
   */
  async openForAssistant(path: string, copyOf?: Project): Promise<string | undefined> {
    if (this.hasSession && path === this.path) return undefined;
    const refused = this.replaceProblem(copyOf);
    if (refused) return refused;
    // Unsaved, but safe in the copy being opened.
    if (this.unsaved) this.editor.edited = false;
    this.error = null;
    await this.open(path);
    const e = this.error as Problem | null;    // set by open()
    this.error = null;
    // The assistant gets the plain sentence and the system's own text.
    return e ? [e.text, e.details].filter(Boolean).join("\n") : undefined;
  }

  /**
   * Why the assistant can't replace the open project (it has unsaved changes,
   * and there's no dialog to ask), or undefined if it can. `copyOf`: as for
   * openForAssistant.
   */
  replaceProblem(copyOf?: Project): string | undefined {
    if (!this.unsaved || (copyOf !== undefined && this.editor.project === copyOf)) return undefined;
    return this.path === null
      ? "The app has an untitled project with unsaved changes. Ask the user to save it (File › Save) or start a new one before opening another project."
      : `The open project, ${this.displayName}, has unsaved changes. Save them with save, keep them in a copy with save_as, or ask the user, before opening another project.`;
  }

  /** Imports an image into the project's assets; returns its file name. */
  async importImage(src?: string): Promise<string | undefined> {
    src ??= (await pickImage()) ?? undefined;
    if (!src) return undefined;
    try {
      const name = await importImage(src, this.editor.assets.folder!);
      await this.editor.refreshAssets();
      this.error = null;
      return name;
    } catch (e) {
      this.error = imageProblem(baseName(src), e);
      return undefined;
    }
  }

  /** Copies a sprite from the built-in library into the project's assets, as importImage does; returns its file name. */
  async importLibrarySprite(sprite: LibrarySprite): Promise<string | undefined> {
    try {
      const name = await this.copyLibrarySprite(sprite);
      this.error = null;
      return name;
    } catch (e) {
      this.error = imageProblem(sprite.name, e);
      return undefined;
    }
  }

  /** As importLibrarySprite, throwing (for the assistant and the scripted checks). */
  async copyLibrarySprite(sprite: LibrarySprite): Promise<string> {
    const name = await copySprite(sprite, await appCopyIO(this.editor.assets.folder!, this.editor.assets));
    await this.editor.refreshAssets();
    return name;
  }

  /** Writes the untitled project if a change is waiting, and waits for any save under way. */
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
