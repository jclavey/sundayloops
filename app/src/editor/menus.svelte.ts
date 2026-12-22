// The native menu bar in Tauri (SundayLoopsApp's commands): the app menu,
// File, Edit, View, Layer and Help. Undo and Redo are the editor's own, with names
// ("Undo Density"); Cut, Copy, Paste and Select All are the system's, for
// text fields. Names and enabled states follow the window's state.

import { storeProblem, unrecognised } from "./errors";
import type { CheckMenuItem as CheckMenuItemT, MenuItem as MenuItemT, Submenu as SubmenuT } from "@tauri-apps/api/menu";
import { canBeOverlay, categories, layerTypes } from "../core/declarations";
import { canMove } from "../core/project";
import { stem } from "../files/document.svelte";
import type { AppState } from "./app.svelte";

export async function installMenus(app: AppState, actions: { importImage: () => void }) {
  if (!("__TAURI_INTERNALS__" in window) || !app.doc) return;
  const doc = app.doc, editor = app.editor;
  const { invoke } = await import("@tauri-apps/api/core");
  const { Menu, Submenu, MenuItem, CheckMenuItem, PredefinedMenuItem } = await import("@tauri-apps/api/menu");
  const sep = () => PredefinedMenuItem.new({ item: "Separator" });
  const item = (text: string, action: () => void, accelerator?: string) => MenuItem.new({ text, action, accelerator });

  const isMac = /Mac/.test(navigator.platform);
  const app_ = await Submenu.new({ text: "SundayLoops", items: [
    await PredefinedMenuItem.new({ item: { About: null } }),
    await sep(),
    await PredefinedMenuItem.new({ item: "Hide" }),
    await PredefinedMenuItem.new({ item: "HideOthers" }),
    await sep(),
    // Not the system's Quit, which ends the app without a close request: offer to save first.
    await item("Quit SundayLoops", async () => { if (await doc.confirmClose()) await invoke("quit"); }, "CmdOrCtrl+Q"),
  ] });

  // File
  const recent = await Submenu.new({ text: "Open Recent", items: [] });
  const save = await item("Save", () => void doc.save(), "CmdOrCtrl+S");
  const saveAs = await item("Save As…", () => void doc.saveAs(), "CmdOrCtrl+Shift+S");
  const savePreset = await item("Save Project as Preset…", () => app.saveProjectAsPreset());
  const exportItem = await item("Export…", () => (app.showExport = true), "CmdOrCtrl+E");
  const importItem = await item("Import Image…", () => actions.importImage(), "CmdOrCtrl+I");
  const file = await Submenu.new({ text: "File", items: [
    await item("New", () => void doc.newProject(), "CmdOrCtrl+N"),
    await item("New from Preset…", () => (app.showPresets = true), "CmdOrCtrl+Shift+N"),
    await item("Open…", () => void doc.openDialog(), "CmdOrCtrl+O"),
    recent,
    await sep(), save, saveAs, await sep(), savePreset, await sep(), exportItem, importItem,
    ...(isMac ? [await sep(), await PredefinedMenuItem.new({ item: "CloseWindow" })] : []),
  ] });

  // Edit
  const undo = await item("Undo", () => editor.undo(), "CmdOrCtrl+Z");
  const redo = await item("Redo", () => editor.redo(), "CmdOrCtrl+Shift+Z");
  const edit = await Submenu.new({ text: "Edit", items: [
    undo, redo, await sep(),
    await PredefinedMenuItem.new({ item: "Cut" }),
    await PredefinedMenuItem.new({ item: "Copy" }),
    await PredefinedMenuItem.new({ item: "Paste" }),
    await PredefinedMenuItem.new({ item: "SelectAll" }),
  ] });

  // View: the preview's size (the export is unaffected). Sharper costs speed on a slow GPU.
  const sizes: [number, string][] = [[360, "Fastest (360p)"], [540, "Standard (540p)"], [720, "Sharp (720p)"], [1080, "Sharpest (1080p)"]];
  const sizeItems: CheckMenuItemT[] = [];
  for (const [h, text] of sizes) {
    sizeItems.push(await CheckMenuItem.new({ text, checked: app.previewHeight === h, action: () => {
      app.previewHeight = h;
      // Clicking the checked one unchecks it natively: put the marks right whatever changed.
      sizes.forEach(([s], i) => void sizeItems[i].setChecked(s === h));
    } }));
  }
  const view = await Submenu.new({ text: "View", items: [await Submenu.new({ text: "Preview Size", items: sizeItems })] });

  // Layer
  const addItems: (MenuItemT | Awaited<ReturnType<typeof sep>>)[] = [];
  for (const c of categories) {
    const types = layerTypes.filter((t) => canBeOverlay(t) && t.category === c.id);
    if (!types.length) continue;
    if (addItems.length) addItems.push(await sep());
    for (const t of types) addItems.push(await item(t.name, () => editor.add(t.id)));
  }
  const add = await Submenu.new({ text: "Add", items: addItems });
  const layerPresets = await Submenu.new({ text: "Add Preset Layer", items: [] });
  const duplicate = await item("Duplicate", () => editor.duplicate(), "CmdOrCtrl+D");
  const del = await item("Delete", () => editor.remove(), "CmdOrCtrl+Backspace");
  const up = await item("Move Up", () => editor.move(editor.selected, 1), "CmdOrCtrl+]");
  const down = await item("Move Down", () => editor.move(editor.selected, -1), "CmdOrCtrl+[");
  const hide = await item("Hide Layer", () => editor.layer && editor.toggleVisible(editor.layer.id), "CmdOrCtrl+Shift+H");
  const lock = await item("Lock Layer", () => editor.layer && editor.toggleLocked(editor.layer.id), "CmdOrCtrl+L");
  const saveLayer = await item("Save Layer as Preset…", () => app.saveLayerAsPreset());
  const randomise = await item("Randomise…", () => (app.showRandomise = true), "CmdOrCtrl+Alt+R");
  const layer = await Submenu.new({ text: "Layer", items: [
    add, layerPresets, duplicate, del, await sep(), up, down, await sep(), hide, lock, await sep(), saveLayer, randomise,
  ] });

  // Help
  const isWindows = /Win/.test(navigator.platform);
  // Help › Debug: the preview's figures, for finding out why it's slow (not everyone's concern, so out of the window).
  const frameRate = await CheckMenuItem.new({ text: "Show Frame Rate", checked: app.showFrameRate,
    action: () => { app.showFrameRate = !app.showFrameRate; } });
  const figures = await item("Preview Figures…", () => (app.showStats = true));
  const debug = await Submenu.new({ text: "Debug", items: [frameRate, figures] });
  const help = await Submenu.new({ text: "Help", items: [
    // Pages on the website, in the browser: the guides aren't in the app.
    await item("SundayLoops Guides", () => website("guides", "the guides")),
    await item("Support SundayLoops", () => website("donate", "the donations page")),
    await sep(),
    await item("Connect to Claude…", () => (app.showConnect = true)),
    await item("Check for Updates…", () => void app.updates.check(false)),
    await sep(),
    // Windows: which GPU WebView2 uses (the Mac's WebKit picks the discrete one itself).
    ...(isWindows ? [await graphicsMenu()] : []),
    debug,
  ] });

  function website(page: "guides" | "donate", name: string) {
    void invoke("open_website", { page }).catch((e) => (app.error = unrecognised(`Opening ${name}`, e)));
  }

  /** Help › Graphics: the GPU setting (shipping.rs), from the next launch. */
  async function graphicsMenu() {
    const [current, overridden] = await invoke<[string, boolean]>("gpu_setting");
    const choices: [string, string][] = [["high", "High Performance GPU"], ["low", "Power Saving GPU"], ["system", "Let Windows Choose"]];
    const items: CheckMenuItemT[] = [];
    for (const [id, text] of choices) {
      items.push(await CheckMenuItem.new({ text, checked: id === current, enabled: !overridden, action: async () => {
        for (const [i, it] of items.entries()) await it.setChecked(choices[i][0] === id);
        try {
          await invoke("set_gpu_setting", { choice: id });
          app.notice = "The graphics setting applies the next time SundayLoops opens.";
        } catch (e) { app.error = storeProblem("save the graphics setting", "Saving the graphics setting", e); }
      } }));
    }
    return Submenu.new({ text: "Graphics", items });
  }

  const menu = await Menu.new({ items: [...(isMac ? [app_] : []), file, edit, view, layer, help] });
  await menu.setAsAppMenu();

  // A submenu's items, replaced.
  async function refill(sub: SubmenuT, items: (MenuItemT | Awaited<ReturnType<typeof sep>>)[]) {
    for (const old of await sub.items()) await sub.remove(old);
    await sub.append(items);
  }

  $effect.root(() => {
    // Undo and Redo, named after the step.
    $effect(() => {
      const u = editor.undoName, r = editor.redoName, cu = editor.canUndo && doc.hasSession, cr = editor.canRedo && doc.hasSession;
      void undo.setText(u ? `Undo ${u}` : "Undo"); void undo.setEnabled(cu);
      void redo.setText(r ? `Redo ${r}` : "Redo"); void redo.setEnabled(cr);
    });
    // Commands that need a project open, a layer selected, or a layer above the background.
    $effect(() => {
      const on = doc.hasSession, p = editor.project, l = editor.layer, i = l ? p.layers.indexOf(l) : -1;
      for (const m of [save, saveAs, savePreset, exportItem, importItem, add, layerPresets, randomise]) void m.setEnabled(on);
      void savePreset.setEnabled(on && !!app.presets);
      void duplicate.setEnabled(on && i > 0);
      void del.setEnabled(on && i > 0);
      void up.setEnabled(on && !!l && canMove(p, l.id, 1));
      void down.setEnabled(on && !!l && canMove(p, l.id, -1));
      void hide.setEnabled(on && !!l); void hide.setText(l && !l.isVisible ? "Show Layer" : "Hide Layer");
      void lock.setEnabled(on && !!l); void lock.setText(l?.isLocked ? "Unlock Layer" : "Lock Layer");
      void saveLayer.setEnabled(on && i > 0 && !!app.presets);
    });
    // View › Preview Size follows the setting.
    $effect(() => { const h = app.previewHeight; sizes.forEach(([s], i) => void sizeItems[i].setChecked(s === h)); });
    // Help › Debug follows the window (the menu item toggles it too).
    $effect(() => { const on = app.showFrameRate; void frameRate.setChecked(on); });
    $effect(() => { void figures.setEnabled(doc.hasSession); });
    // Open Recent.
    $effect(() => {
      const list = [...doc.recent];
      void (async () => refill(recent, [
        ...(await Promise.all(list.map((path) => item(stem(path), () => void doc.open(path))))),
        ...(list.length ? [await sep()] : []),
        await MenuItem.new({ text: "Clear Menu", enabled: list.length > 0, action: () => doc.clearRecent() }),
      ]))();
    });
    // The user's layer presets.
    $effect(() => {
      const presets = app.userPresets.filter((p) => p.kind === "layer");
      void (async () => {
        await refill(layerPresets, await Promise.all(presets.map((p) => item(p.name, () => void app.addLayerPreset(p)))));
        await layerPresets.setEnabled(doc.hasSession && presets.length > 0);
      })();
    });
  });
}
