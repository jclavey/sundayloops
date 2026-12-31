// The menu bar's commands where there's no menu bar (the iPad): in the toolbar's ⋯ menu
// (Toolbar.svelte), with Undo, Redo and Save also as buttons beside it, and as shortcuts on a
// hardware keyboard (EditorApp.svelte). The desktop's are native menus (menus.svelte.ts),
// which also take the preview sizes and the website from here.
//
// Left out on the iPad: Open Recent (the start screen lists Projects), Connect to Claude,
// Check for Updates and Quit. The Layer menu's commands are the layer list's (Add, its
// buttons, a row's long-press menu); Randomise and Export… are on the toolbar.

import { canMove } from "../core/project";
import { isIPad, videoExport } from "../shell/platform";
import { separator, shortcut, type MenuEntry } from "../ui/menu";
import type { AppState } from "./app.svelte";
import { unrecognised } from "./errors";

/** View › Preview Size: the preview's height (the export is unaffected). Sharper costs speed on a slow GPU. */
export const previewSizes: [number, string][] = [[360, "Fastest (360p)"], [540, "Standard (540p)"], [720, "Sharp (720p)"], [1080, "Sharpest (1080p)"]];

/** Help's pages on the website, in the browser: the guides aren't in the app. The iPad
 *  opens them through its own plugin (sundayloops-ipad's documents plugin). */
export function openWebsite(app: AppState, page: "guides" | "donate") {
  const name = page === "guides" ? "the guides" : "the donations page";
  void import("@tauri-apps/api/core").then(async ({ invoke }) => {
    if (!isIPad()) return invoke("open_website", { page });
    await invoke("plugin:documents|open_url", { url: await invoke<string>("website_url", { page }) });
  }).catch((e) => (app.error = unrecognised(`Opening ${name}`, e)));
}

type Command = { label: string; keys?: string; run: () => void; disabled?: boolean };

/** What the page does itself: importing an image (into the selected layer, or as a Picture), and where Share points from. */
export type Actions = { importImage: () => void; shareFrom: () => DOMRect | undefined };

function commands(app: AppState, actions: Actions) {
  const doc = app.doc!, e = app.editor, layer = e.layer, i = layer ? e.project.layers.indexOf(layer) : -1;
  const c = (label: string, run: () => void, keys?: string, disabled?: boolean): Command => ({ label, run, keys, disabled });
  return {
    file: [
      c("New", () => void doc.newProject(), "Mod+N"),
      c("New from Preset…", () => (app.showPresets = true), "Mod+Shift+N"),
      c("Open…", () => void doc.openDialog(), "Mod+O"),
      c("Close Project", () => void doc.close(), "Mod+W"),
    ],
    save: [
      c("Save", () => void doc.save(), "Mod+S"),
      c("Save As…", () => void doc.saveAs(), "Mod+Shift+S"),
      c("Save Project as Preset…", () => app.saveProjectAsPreset(), undefined, !app.presets),
    ],
    out: [
      // A copy of the project's file, to the Files app (not a movie: that's Export…, on a computer).
      c("Save to Files…", () => void doc.exportProject()),
      c("Share Project…", () => void doc.shareProject(actions.shareFrom())),
      c("Import Image…", () => actions.importImage(), "Mod+I"),
    ],
    // In the toolbar too.
    edit: [
      c("Undo", () => e.undo(), "Mod+Z", !e.canUndo),
      c("Redo", () => e.redo(), "Mod+Shift+Z", !e.canRedo),
    ],
    // Only as keys: the rest have places of their own.
    keysOnly: [
      c("Export…", () => (app.showExport = true), "Mod+E", !videoExport()),
      c("Duplicate", () => e.duplicate(), "Mod+D", i <= 0),
      c("Delete", () => e.remove(), "Mod+Backspace", i <= 0),
      c("Move Up", () => e.move(e.selected, 1), "Mod+]", !layer || !canMove(e.project, e.selected, 1)),
      c("Move Down", () => e.move(e.selected, -1), "Mod+[", !layer || !canMove(e.project, e.selected, -1)),
      c("Hide Layer", () => layer && e.toggleVisible(layer.id), "Mod+Shift+H", !layer),
      c("Lock Layer", () => layer && e.toggleLocked(layer.id), "Mod+L", !layer),
      c("Randomise…", () => (app.showRandomise = true), "Mod+Alt+R"),
    ],
  };
}

/** The toolbar's ⋯ menu. */
export function moreEntries(app: AppState, actions: Actions): MenuEntry[] {
  const cs = commands(app, actions);
  const entry = (x: Command): MenuEntry => ({ label: x.label, action: x.run, disabled: x.disabled, shortcut: x.keys && shortcut(x.keys) });
  return [
    ...cs.edit.map(entry), separator, ...cs.file.map(entry), separator, ...cs.save.map(entry), separator, ...cs.out.map(entry), separator,
    { label: "Preview Size", items: previewSizes.map(([h, label]) => ({ label, checked: app.previewHeight === h, action: () => (app.previewHeight = h) })) },
    separator,
    { label: "SundayLoops Guides", action: () => openWebsite(app, "guides") },
    { label: "Support SundayLoops", action: () => openWebsite(app, "donate") },
    { label: "Debug", items: [
      { label: "Show Frame Rate", checked: app.showFrameRate, action: () => (app.showFrameRate = !app.showFrameRate) },
      { label: "Preview Figures…", action: () => (app.showStats = true) },
    ] },
  ];
}

/** The command a key press asks for (Cmd, or Ctrl, with a key), if any and if it can run now. */
export function commandForKey(app: AppState, actions: Actions, ev: KeyboardEvent): (() => void) | undefined {
  if (!(ev.metaKey || ev.ctrlKey)) return undefined;
  const code = ev.code, key = code.startsWith("Key") ? code.slice(3) : code === "BracketLeft" ? "[" : code === "BracketRight" ? "]" : code === "Backspace" ? "Backspace" : "";
  if (!key) return undefined;
  const pressed = ["Mod", ev.shiftKey && "Shift", ev.altKey && "Alt", key].filter(Boolean).join("+");
  const cs = commands(app, actions);
  const hit = [...cs.edit, ...cs.file, ...cs.save, ...cs.out, ...cs.keysOnly].find((x) => x.keys === pressed);
  return hit && !hit.disabled ? hit.run : undefined;
}
