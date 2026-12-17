// The layer context menu's entries. (Adding is the Add gallery, AddGallery.svelte, and the native Layer menu.)

import { canMove, indexOf } from "../core/project";
import { separator, shortcut, type MenuEntry } from "../ui/menu";
import type { AppState } from "./app.svelte";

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
    { label: l.isVisible ? "Hide" : "Show", shortcut: shortcut("Mod+Shift+H"), action: () => e.toggleVisible(id) },
    { label: l.isLocked ? "Unlock" : "Lock", shortcut: shortcut("Mod+L"), action: () => e.toggleLocked(id) },
    separator,
    { label: "Save Layer as Preset…", disabled: i === 0 || !app.presets, action: () => { select(); app.saveLayerAsPreset(); } },
  ];
}
