// Native File and Edit menus in Tauri. Undo and Redo are the editor's own,
// with names ("Undo Density"); Cut, Copy, Paste and Select All are the
// system's, for text fields. File works through the document (step 4).

import type { Editor } from "./editor.svelte";
import type { Document } from "../files/document";

export const examples = ["gradient-snow", "heavy", "sprites", "embers", "linear-gradient"];

export async function installMenus(editor: Editor, doc: Document, actions: { exportVideo: () => void }) {
  if (!("__TAURI_INTERNALS__" in window)) return;
  const { invoke } = await import("@tauri-apps/api/core");
  const examplesDir = await invoke<string>("examples_dir");
  const { Menu, Submenu, MenuItem, PredefinedMenuItem } = await import("@tauri-apps/api/menu");

  const undo = await MenuItem.new({ id: "undo", text: "Undo", accelerator: "CmdOrCtrl+Z", action: () => editor.undo() });
  const redo = await MenuItem.new({ id: "redo", text: "Redo", accelerator: "CmdOrCtrl+Shift+Z", action: () => editor.redo() });
  const app = await Submenu.new({ text: "SundayLoops", items: [
    await PredefinedMenuItem.new({ item: { About: null } }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "Hide" }),
    await PredefinedMenuItem.new({ item: "HideOthers" }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    // Not the system's Quit, which ends the app without a close request: write any change still waiting first.
    await MenuItem.new({ text: "Quit SundayLoops", accelerator: "CmdOrCtrl+Q", action: async () => { await doc.flush(); await invoke("quit"); } }),
  ] });
  const file = await Submenu.new({ text: "File", items: [
    await MenuItem.new({ text: "New", accelerator: "CmdOrCtrl+N", action: () => void doc.newProject() }),
    await MenuItem.new({ text: "Open…", accelerator: "CmdOrCtrl+O", action: () => void doc.openDialog() }),
    await Submenu.new({ text: "Open Example", items: await Promise.all(examples.map((name) =>
      MenuItem.new({ text: name, action: () => void doc.open(`${examplesDir}/${name}.json`) }))) }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await MenuItem.new({ text: "Save", accelerator: "CmdOrCtrl+S", action: () => void doc.save() }),
    await MenuItem.new({ text: "Save As…", accelerator: "CmdOrCtrl+Shift+S", action: () => void doc.saveAs() }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await MenuItem.new({ text: "Export Video…", accelerator: "CmdOrCtrl+E", action: () => actions.exportVideo() }),
    await MenuItem.new({ text: "Import Image…", accelerator: "CmdOrCtrl+I", action: async () => {
      // Into the selected layer's first image setting, if it has one.
      const l = editor.layer, spec = l?.content.type.params.find((p) => p.type.kind === "image");
      const name = await doc.importImage();
      if (name && l && spec) { editor.setSetting(l.id, spec.id, name, "Image"); editor.endEdit(); }
    } }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "CloseWindow" }),
  ] });
  const edit = await Submenu.new({ text: "Edit", items: [
    undo, redo,
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "Cut" }),
    await PredefinedMenuItem.new({ item: "Copy" }),
    await PredefinedMenuItem.new({ item: "Paste" }),
    await PredefinedMenuItem.new({ item: "SelectAll" }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await MenuItem.new({ text: "Duplicate Layer", accelerator: "CmdOrCtrl+D", action: () => editor.duplicate() }),
    await MenuItem.new({ text: "Delete Layer", accelerator: "CmdOrCtrl+Backspace", action: () => editor.remove() }),
  ] });
  const menu = await Menu.new({ items: [app, file, edit] });
  await menu.setAsAppMenu();

  // Keep the names and enabled states in step with the undo history.
  $effect.root(() => {
    $effect(() => {
      const u = editor.undoName, r = editor.redoName, cu = editor.canUndo, cr = editor.canRedo;
      void undo.setText(u ? `Undo ${u}` : "Undo"); void undo.setEnabled(cu);
      void redo.setText(r ? `Redo ${r}` : "Redo"); void redo.setEnabled(cr);
    });
  });
}
