// Native File and Edit menus in Tauri (step 3 asks for them). Undo and Redo
// are the editor's own, with names ("Undo Density"); Cut, Copy, Paste and
// Select All are the system's, for text fields. Open and Save dialogs come in
// step 4; until then File opens the spike's example projects.

import type { Editor } from "./editor.svelte";

export const examples = ["gradient-snow", "heavy", "sprites", "embers", "linear-gradient"];

export async function installMenus(editor: Editor) {
  if (!("__TAURI_INTERNALS__" in window)) return;
  const { Menu, Submenu, MenuItem, PredefinedMenuItem } = await import("@tauri-apps/api/menu");

  const undo = await MenuItem.new({ id: "undo", text: "Undo", accelerator: "CmdOrCtrl+Z", action: () => editor.undo() });
  const redo = await MenuItem.new({ id: "redo", text: "Redo", accelerator: "CmdOrCtrl+Shift+Z", action: () => editor.redo() });
  const app = await Submenu.new({ text: "SundayLoops", items: [
    await PredefinedMenuItem.new({ item: { About: null } }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "Hide" }),
    await PredefinedMenuItem.new({ item: "HideOthers" }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "Quit" }),
  ] });
  const file = await Submenu.new({ text: "File", items: [
    await Submenu.new({ text: "Open Example", items: await Promise.all(examples.map((name) =>
      MenuItem.new({ text: name, action: () => void editor.open(`projects/${name}.json`) }))) }),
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
