// The layer menus' entries, shared by the Add button, the context menu and the native Layer menu.

import { canBeOverlay, categories, layerTypes } from "../core/declarations";
import { canMove, indexOf } from "../core/project";
import { separator, shortcut, type MenuEntry } from "../ui/menu";
import type { AppState } from "./app.svelte";

/** Layer types in a section per category, then the user's layer presets. */
export function addEntries(app: AppState): MenuEntry[] {
  const out: MenuEntry[] = [];
  for (const c of categories) {
    const types = layerTypes.filter((t) => canBeOverlay(t) && t.category === c.id);
    if (!types.length) continue;
    if (out.length) out.push(separator);
    out.push({ heading: c.title }, ...types.map((t) => ({ label: t.name, action: () => app.editor.add(t.id) })));
  }
  const presets = app.userPresets.filter((p) => p.kind === "layer");
  if (presets.length) {
    out.push(separator, { heading: "Your layer presets" }, ...presets.map((p) => ({ label: p.name, action: () => void app.addLayerPreset(p) })));
  }
  return out;
}

/** Commands for one layer (the context menu), as LayerMenuItems. */
export function layerEntries(app: AppState, id: string): MenuEntry[] {
  const e = app.editor, p = e.project, i = indexOf(p, id), l = p.layers[i];
  if (!l) return [];
  const select = () => { e.selected = id; };
  return [
    { label: "Duplicate", shortcut: shortcut("Mod+D"), disabled: i === 0, action: () => { select(); e.duplicate(id); } },
    { label: "Delete", shortcut: shortcut("Mod+Backspace"), disabled: i === 0, action: () => { select(); e.remove(id); } },
    separator,
    { label: "Move Up", shortcut: shortcut("Mod+]"), disabled: !canMove(p, id, 1), action: () => { select(); e.move(id, 1); } },
    { label: "Move Down", shortcut: shortcut("Mod+["), disabled: !canMove(p, id, -1), action: () => { select(); e.move(id, -1); } },
    separator,
    { label: l.isVisible ? "Hide" : "Show", action: () => e.toggleVisible(id) },
    { label: l.isLocked ? "Unlock" : "Lock", action: () => e.toggleLocked(id) },
    separator,
    { label: "Save Layer as Preset…", disabled: i === 0 || !app.presets, action: () => { select(); app.saveLayerAsPreset(); } },
  ];
}
