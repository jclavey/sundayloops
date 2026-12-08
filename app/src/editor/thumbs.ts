// Pictures for the start screen, the preset gallery and Randomise, as
// object URLs: from a project file's thumbnail when it has one, otherwise
// rendered (render/thumbnails.ts). Cached until the source changes.

import { projectFrom, type Preset } from "../core/presets";
import type { Project } from "../core/project";
import { httpAssets, type AssetSource } from "../files/assets";
import { thumbnailPNG } from "../render/thumbnails";

const cache = new Map<string, Promise<string | null>>();
const noAssets: AssetSource = httpAssets("none", []);

async function fileThumbnail(path: string): Promise<string | null> {
  const { invoke } = await import("@tauri-apps/api/core");
  const bytes = await invoke<ArrayBuffer>("read_thumbnail", { path });
  return bytes.byteLength ? URL.createObjectURL(new Blob([bytes], { type: "image/png" })) : null;
}

const render = async (p: Project, assets: AssetSource) => URL.createObjectURL(await thumbnailPNG(p, assets));

/** A project file's thumbnail (`version` changes when the file may have). */
export function projectFileThumb(path: string, version = 0): Promise<string | null> {
  const key = `file:${path}@${version}`;
  if (!cache.has(key)) cache.set(key, fileThumbnail(path).catch(() => null));
  return cache.get(key)!;
}

/** A preset's picture: the user's from their file (rendered if it has none), built-ins rendered once. */
export function presetThumb(p: Preset): Promise<string | null> {
  const key = `preset:${p.id}:${p.path ?? ""}`;
  if (!cache.has(key)) cache.set(key, (async () => {
    if (p.path) { const t = await fileThumbnail(p.path).catch(() => null); if (t) return t; }
    return render(projectFrom(p), noAssets).catch(() => null);
  })());
  return cache.get(key)!;
}

/** Forgets cached pictures of a file or preset (after it's saved again or deleted). */
export function forgetThumbs(prefix: string) { for (const k of [...cache.keys()]) if (k.includes(prefix)) cache.delete(k); }

/** A picture of a project made now (Randomise's variations), not cached. */
export const projectThumb = (p: Project, assets: AssetSource) => render(p, assets).catch(() => null);
