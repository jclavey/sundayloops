// Makes the web view behave like an app's window rather than a browser page
// (WebView2 on Windows, WebKit on the Mac and iPad):
//
// - No browser context menu. Text fields get the app's own (Cut, Copy, Paste,
//   Select All) through Tauri's native menu; the layer list and the preset
//   gallery have their own; everything else gets none.
// - Browser keys do nothing: reload (F5, Ctrl/Cmd+R), find (Ctrl+F, F3, Ctrl+G),
//   print, view source, history, downloads, caret browsing (F7), dev tools
//   (F12), back and forward (Alt+arrows, the mouse's back and forward buttons)
//   and zoom (Ctrl with +, -, 0 or the wheel). The app's own shortcuts are
//   native menu accelerators and aren't affected.
// - Select All (and drag-selecting) only selects inside text fields: the rest
//   of the page can't be selected (CSS in app.css), and images and links
//   can't be dragged out of the window.
// - No spelling underlines, autocorrect bubbles, capitals or autofill in text
//   fields (layer names, search, typed values): set on the page, which fields
//   inherit, and on each field as it takes focus, for those that don't.
// - On the iPad (touchInterface): no pinch or double-tap zoom (nor the zoom
//   into a text field that iOS does for small type), no grey flash on a tap,
//   no bounce past the page's edges, and controls sized for a finger (app.css's
//   `.touch`).

import { isIPad, touchInterface } from "./platform";

const isEditable = (t: EventTarget | null): t is HTMLElement => {
  if (!(t instanceof HTMLElement)) return false;
  if (t.isContentEditable || t instanceof HTMLTextAreaElement) return true;
  return t instanceof HTMLInputElement && ["text", "search", "number", "email", "url", "password", "tel", ""].includes(t.type);
};

function blockedKey(e: KeyboardEvent): boolean {
  const k = e.key.toLowerCase();
  const mod = e.ctrlKey || e.metaKey;
  if (["f3", "f5", "f7", "f12", "browserback", "browserforward", "browserrefresh", "browsersearch"].includes(k)) return true;
  if (e.altKey && (k === "arrowleft" || k === "arrowright")) return true;
  if (mod && ["r", "f", "g", "p", "u", "j", "h", "+", "=", "-", "_", "0"].includes(k) && !isMenuKey(e)) return true;
  if (mod && e.shiftKey && ["i", "j", "c", "delete"].includes(k)) return true;
  // Select All: only inside a text field.
  if (mod && !e.shiftKey && k === "a" && !isEditable(e.target)) return true;
  return false;
}

/** Key combinations the app's own menus use (menus.svelte.ts), with Cmd or Ctrl: left for the menu to handle. */
const menuCombos = new Set(["n", "shift+n", "o", "s", "shift+s", "e", "i", "d", "z", "shift+z", "q", "l", "]", "[", "shift+h", "alt+r",
  "backspace", ...(/Mac/.test(navigator.platform) ? ["h"] : [])]);   // Cmd+H hides on the Mac
/** The key as the menus name it: by position for letters (Alt changes e.key on the Mac). */
function comboOf(e: KeyboardEvent) {
  const c = e.code;
  const key = c.startsWith("Key") ? c.slice(3).toLowerCase() : c === "BracketLeft" ? "[" : c === "BracketRight" ? "]" : c === "Backspace" ? "backspace" : e.key.toLowerCase();
  return `${e.shiftKey ? "shift+" : ""}${e.altKey ? "alt+" : ""}${key}`;
}
function isMenuKey(e: KeyboardEvent) { return menuCombos.has(comboOf(e)); }

let installed = false;

export function installAppFeel() {
  if (installed) return;
  installed = true;
  document.documentElement.classList.add("app-feel");
  if (touchInterface()) touchFeel();
  plainTyping(document.documentElement);
  window.addEventListener("focusin", (e) => { if (isEditable(e.target)) plainTyping(e.target); }, { capture: true });

  window.addEventListener("keydown", (e) => {
    if (blockedKey(e)) { e.preventDefault(); e.stopPropagation(); }
  }, { capture: true });

  // Zoom with Ctrl and the wheel or a pinch (which arrives as a Ctrl+wheel).
  window.addEventListener("wheel", (e) => { if (e.ctrlKey) e.preventDefault(); }, { passive: false, capture: true });

  // The mouse's back and forward buttons.
  window.addEventListener("mouseup", (e) => { if (e.button === 3 || e.button === 4) e.preventDefault(); }, { capture: true });

  window.addEventListener("dragstart", (e) => {
    if (!isEditable(e.target)) e.preventDefault();
  }, { capture: true });

  window.addEventListener("contextmenu", (e) => {
    // The app's own context menus (ui/ContextMenu.svelte) handle it themselves.
    if (e.target instanceof Element && e.target.closest("[data-app-context]")) return;
    e.preventDefault();
    if (isEditable(e.target)) void editMenu(e.target);
  }, { capture: true });
}

function touchFeel() {
  document.documentElement.classList.add("touch");
  const viewport = document.querySelector<HTMLMetaElement>("meta[name=viewport]");
  if (viewport) viewport.content = "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover";
  // WebKit's pinch, which the viewport alone doesn't always stop.
  for (const type of ["gesturestart", "gesturechange"]) document.addEventListener(type, (e) => e.preventDefault(), { passive: false });
}

/** Spellcheck, autocorrect (WebKit), autocapitalise and autocomplete off. */
function plainTyping(el: HTMLElement) {
  el.spellcheck = false;
  el.setAttribute("autocorrect", "off");
  el.setAttribute("autocapitalize", "off");
  if (el instanceof HTMLInputElement) el.autocomplete = "off";
}

async function editMenu(target: HTMLElement) {
  // The iPad: Tauri's menus don't exist on iOS (the system's own edit menu is for the touch work).
  if (!("__TAURI_INTERNALS__" in window) || isIPad()) return;
  target.focus();
  const { Menu, PredefinedMenuItem } = await import("@tauri-apps/api/menu");
  const menu = await Menu.new({ items: [
    await PredefinedMenuItem.new({ item: "Cut" }),
    await PredefinedMenuItem.new({ item: "Copy" }),
    await PredefinedMenuItem.new({ item: "Paste" }),
    await PredefinedMenuItem.new({ item: "Separator" }),
    await PredefinedMenuItem.new({ item: "SelectAll" }),
  ] });
  await menu.popup();
}
