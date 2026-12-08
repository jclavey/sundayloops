// Menus as data, so the same entries can be a dropdown (Menu.svelte), a
// context menu (ContextMenu.svelte) or, later, the native menu bar.

export type MenuEntry =
  | { label: string; action: () => void; disabled?: boolean; checked?: boolean; shortcut?: string }
  | { label: string; items: MenuEntry[]; disabled?: boolean }
  | { heading: string }
  | { separator: true };

export const separator: MenuEntry = { separator: true };

/** Shortcut text in the platform's style: "⌘D" on the Mac, "Ctrl+D" on Windows. */
export const isMac = typeof navigator !== "undefined" && /Mac/.test(navigator.platform);
export function shortcut(keys: string): string {
  // keys like "Mod+Shift+N"
  if (!isMac) return keys.replace("Mod", "Ctrl");
  return keys.split("+").map((k) => ({ Mod: "⌘", Shift: "⇧", Alt: "⌥", Backspace: "⌫" })[k] ?? k).join("");
}
