// The sample lyrics' font: common presentation fonts that are installed, the
// one chosen, and Other… to type any installed family's name. The page can't
// list every installed font in WebKit, so there's no All Fonts menu.

import { notice } from "./errors";
import { commonLyricsFonts } from "../core/lyrics";
import { separator, type MenuEntry } from "../ui/menu";
import type { AppState } from "./app.svelte";

let installed: Map<string, boolean> | null = null;

/** Whether a font family is installed: text measured in it differs from the fallbacks. */
export function isInstalled(family: string): boolean {
  installed ??= new Map();
  const known = installed.get(family);
  if (known !== undefined) return known;
  const ctx = new OffscreenCanvas(8, 8).getContext("2d")!;
  const sample = "Amazing grace! How sweet the sound mmmwwwiii 0123456789";
  const width = (font: string) => { ctx.font = `48px ${font}`; return ctx.measureText(sample).width; };
  const yes = ["monospace", "serif", "sans-serif"].some((fb) => width(`"${family}", ${fb}`) !== width(fb));
  installed.set(family, yes);
  return yes;
}

export function fontEntries(app: AppState): MenuEntry[] {
  const current = app.lyricsFont;
  const offered = commonLyricsFonts.filter(isInstalled);
  return [
    { label: "System", checked: current === "", action: () => (app.lyricsFont = "") },
    ...offered.map((f) => ({ label: f, checked: current === f, action: () => (app.lyricsFont = f) })),
    ...(current && !offered.includes(current) ? [{ label: current, checked: true, action: () => {} }] : []),
    separator,
    { label: "Other…", action: () => {
      app.prompt = { title: "Sample lyrics font", detail: "The name of an installed font family, as your lyrics slides use it.", value: current,
        done: (name) => {
          if (isInstalled(name)) { app.lyricsFont = name; app.error = null; }
          else app.error = notice(`“${name}” isn't an installed font family.`);
        } };
    } },
  ];
}
