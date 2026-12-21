// The built-in sprite library (public/sprite-library, copied from the
// maintainer's tools repository: don't edit it here): white silhouettes for
// Sprites and Picture layers, with an index of their names, categories and
// search tags, and a small thumbnail beside each (<name>-thumbnail.png).
//
// The app bundles it once as a resource and reads it from disk (sprite_library_dir);
// it's left out of the page (vite.config.ts), which each architecture of the
// universal Mac app embeds. In a plain browser (npm run dev) it's fetched.
//
// Picking one copies its PNG into the project's assets, as Import… does, and
// the layer names that copy: a project never points into the app, so it still
// opens on another machine or in an older app, and the file format is the same.

import { tauri } from "./assets";

export interface LibrarySprite {
  id: string;
  /** Path within the library, such as "nativity/sheep.png". */
  file: string;
  category: string;
  /** As shown. */
  name: string;
  /** Seasons and subjects, for search. */
  tags: string[];
  /** The layer types it suits, the better first. Not used yet. */
  layers: string[];
  /** "fill": full-frame artwork, for a Picture layer on Fill frame. */
  fit?: "fill";
}

export interface LibrarySection { id: string; title: string; sprites: LibrarySprite[] }

/** Where a plain browser fetches the library: beside the page, in development. */
export const libraryBase = "sprite-library";

/** The categories in the order the picker shows them; any other comes after, by its id. */
const categoryTitles: [string, string][] = [
  ["nativity", "Nativity"], ["celestial", "Stars"], ["easter", "Easter"],
  ["nature", "Nature"], ["winter", "Winter"], ["scenery", "Scenery"],
];

/** A sprite's thumbnail, beside it in the library. */
export const thumbnailFile = (s: LibrarySprite) => `${s.file.replace(/\.png$/i, "")}-thumbnail.png`;

let folder: Promise<string> | undefined;

/** A file of the library (a path within it, such as "nativity/sheep.png"), from the app's own copy. */
export async function readLibraryFile(path: string): Promise<ArrayBuffer> {
  if (!tauri()) {
    const r = await fetch(`${libraryBase}/${path}`);
    if (!r.ok) throw new Error(`${path} is missing from the sprite library.`);
    return r.arrayBuffer();
  }
  const { invoke } = await import("@tauri-apps/api/core");
  folder ??= invoke<string>("sprite_library_dir");
  try {
    return await invoke<ArrayBuffer>("read_file", { path: `${await folder}/${path}` });
  } catch {
    throw new Error(`${path} is missing from the app's sprite library. Reinstalling SundayLoops puts it back; Import… still works.`);
  }
}

let loaded: Promise<LibrarySprite[]> | undefined;

/** The library's sprites, read once. */
export function librarySprites(): Promise<LibrarySprite[]> {
  loaded ??= readLibraryFile("index.json")
    .then((b) => (JSON.parse(new TextDecoder().decode(b)) as { sprites: LibrarySprite[] }).sprites)
    .catch((e) => { loaded = undefined; throw e; });
  return loaded;
}

const thumbs = new Map<string, Promise<string>>();

/** A thumbnail as an image URL, read once for the session (about 10 KB each). */
export function thumbnailSrc(s: LibrarySprite): Promise<string> {
  let t = thumbs.get(s.id);
  if (!t) {
    t = readLibraryFile(thumbnailFile(s)).then((b) => URL.createObjectURL(new Blob([b], { type: "image/png" })));
    t.catch(() => thumbs.delete(s.id));
    thumbs.set(s.id, t);
  }
  return t;
}

/** Lowercase words of a search or a name. */
const words = (q: string) => q.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);

const categoryTitle = (id: string) => categoryTitles.find(([c]) => c === id)?.[1] ?? id.charAt(0).toUpperCase() + id.slice(1);

/** Whether every word searched for starts a word of the sprite's name, tags or category. */
export function spriteMatches(s: LibrarySprite, query: string): boolean {
  const want = words(query);
  if (!want.length) return true;
  const have = words(`${s.name} ${s.tags.join(" ")} ${s.category} ${categoryTitle(s.category)}`);
  return want.every((w) => have.some((h) => h.startsWith(w)));
}

/** The sprites by category, in the picker's order, filtered by a search. */
export function librarySections(sprites: LibrarySprite[], query = ""): LibrarySection[] {
  const ids = [...categoryTitles.map(([c]) => c), ...[...new Set(sprites.map((s) => s.category))].filter((c) => !categoryTitles.some(([k]) => k === c)).sort()];
  return ids
    .map((id) => ({ id, title: categoryTitle(id), sprites: sprites.filter((s) => s.category === id && spriteMatches(s, query)) }))
    .filter((s) => s.sprites.length > 0);
}

/** What copying needs: the library's bytes, and the project's assets to read and write. */
export interface CopyIO {
  fetchSprite(s: LibrarySprite): Promise<ArrayBuffer>;
  assetNames(): Promise<string[]>;
  readAsset(name: string): Promise<ArrayBuffer | null>;
  writeAsset(name: string, bytes: ArrayBuffer): Promise<void>;
}

const stemOf = (s: LibrarySprite) => s.file.split("/").pop()!.replace(/\.png$/i, "");

function sameBytes(a: ArrayBuffer, b: ArrayBuffer) {
  if (a.byteLength !== b.byteLength) return false;
  const x = new Uint8Array(a), y = new Uint8Array(b);
  for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return false;
  return true;
}

/**
 * Copies a library sprite into the project's assets and returns its file name,
 * named as Import… names a copy ("sheep-1a2b3c4d.png"). The PNG is copied
 * unchanged (2048 pixels at most, under Import…'s 4096). If the project
 * already has an identical copy (picked before), that one is used.
 */
export async function copySprite(s: LibrarySprite, io: CopyIO): Promise<string> {
  const bytes = await io.fetchSprite(s);
  const stem = stemOf(s);
  const copy = new RegExp(`^${stem.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}-[0-9a-f]{8}\\.png$`);
  for (const name of (await io.assetNames()).filter((n) => copy.test(n))) {
    const old = await io.readAsset(name);
    if (old && sameBytes(old, bytes)) return name;
  }
  const name = `${stem}-${crypto.randomUUID().slice(0, 8).toLowerCase()}.png`;
  await io.writeAsset(name, bytes);
  return name;
}

/** The copying as the app does it: from the page's own files into the project's assets folder. */
export async function appCopyIO(folder: string, assets: { list(): Promise<string[]>; load(name: string): Promise<Blob | null> }): Promise<CopyIO> {
  const { invoke } = await import("@tauri-apps/api/core");
  return {
    fetchSprite: (s) => readLibraryFile(s.file),
    assetNames: () => assets.list(),
    async readAsset(name) { return (await assets.load(name))?.arrayBuffer() ?? null; },
    async writeAsset(name, bytes) {
      await invoke("write_asset", bytes, { headers: { folder: encodeURIComponent(folder), name: encodeURIComponent(name) } });
    },
  };
}
