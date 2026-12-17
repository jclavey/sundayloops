// The Add gallery's plain logic (no GPU, no Svelte): which layer types it
// shows and in what order, search, the scenes its pictures are drawn from,
// and whether a picture shows the new layer at all.
//
// Add mode draws each type, at its defaults and following the palette, on
// top of the whole design, dimmed so the new layer stands out: the design is
// drawn once without the grade, and each tile is the new layer over it, then
// the grade (new layers always go on top, so the picture is what adding it
// does, apart from the dimming). A layer that would be lost on the design is
// shown on its own over a dark backdrop instead. Background mode draws the
// whole design with the background changed to each type.

import { canBeBackground, canBeOverlay, categories, findType, layerTypes, type LayerType } from "../core/declarations";
import { converted, makeContent, type LayerContent } from "../core/content";
import { addLayer, newLayer, newProject, updateLayer, type Layer, type Project } from "../core/project";
import { buildScene, type Scene } from "../core/scene";
import { loopPlan } from "../core/solver";

export type GalleryMode = "add" | "background";

export interface GallerySection { id: string; title: string; types: LayerType[] }

/** Lowercase words of a search. */
const words = (q: string) => q.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);

/** Whether every word searched for starts a word of the type's name, caption, description or category. */
export function matches(t: LayerType, query: string, categoryTitle = ""): boolean {
  const want = words(query);
  if (!want.length) return true;
  const have = words(`${t.name} ${t.caption} ${t.summary} ${categoryTitle}`);
  return want.every((w) => have.some((h) => h.startsWith(w)));
}

/** The types the gallery shows for a mode, by category in the declared order, filtered by a search. */
export function gallerySections(mode: GalleryMode, query = ""): GallerySection[] {
  const allowed = mode === "add" ? canBeOverlay : canBeBackground;
  return categories
    .map((c) => ({ id: c.id, title: c.title, types: layerTypes.filter((t) => t.category === c.id && allowed(t) && matches(t, query, c.title)) }))
    .filter((s) => s.types.length > 0);
}

/** Whether a user's layer preset matches a search (its name only). */
export function presetMatches(name: string, query: string): boolean {
  const want = words(query), have = words(name);
  return want.every((w) => have.some((h) => h.startsWith(w)));
}

// MARK: How close

/** How many times closer the Particles tiles show their layer: at tile size a flake or spark is a pixel or two, so they all look alike. */
export const particleZoom = 2.5;
/** How many times closer a type's tile is drawn (1: the whole frame). */
export const tileZoom = (t: LayerType, mode: GalleryMode): number => (mode === "add" && t.category === "particles" ? particleZoom : 1);
/** Every zoom the Add gallery's tiles use. */
export const addZooms = [1, particleZoom];

// MARK: Bigger in the picture

/**
 * Settings an Add tile draws larger (or denser) than the type's default, so a small, thin or sparse layer is easy to see at
 * tile size: each multiplies the default, kept within the setting's range. Only the picture: the layer added keeps
 * its defaults.
 */
export const tileBoost: Readonly<Record<string, Readonly<Record<string, number>>>> = {
  snow: { size: 2 }, embers: { size: 2.5, density: 2 }, dust: { size: 3 }, stars: { size: 3 }, sprites: { size: 1.6 },
  streaks: { thickness: 3 },
};

/** A type's settings for its Add tile: `tileBoost` applied. */
export function boosted(c: LayerContent, mode: GalleryMode): LayerContent {
  const boost = mode === "add" ? tileBoost[c.type.id] : undefined;
  if (!boost) return c;
  const params = { ...c.params };
  for (const p of c.type.params) {
    const k = boost[p.id], v = params[p.id];
    if (k === undefined || p.type.kind !== "number" || typeof v !== "number") continue;
    params[p.id] = Math.min(v * k, p.type.max);
  }
  return { ...c, params };
}

// MARK: Sample images

/** Images the pictures use for types that need one (they're made by the gallery, never saved in a project). */
export const sampleImage = { overlay: "gallery-sample-star.png", background: "gallery-sample-scene.png" } as const;

/** A type's settings for its picture: an image setting that's always shown gets a sample, so it isn't a grey square. */
export function withSample(c: LayerContent, mode: GalleryMode): LayerContent {
  const params = { ...c.params };
  for (const p of c.type.params) {
    if (p.type.kind === "image" && !p.visibleWhen && !params[p.id]) params[p.id] = mode === "add" ? sampleImage.overlay : sampleImage.background;
  }
  return { ...c, params };
}

// MARK: Scenes

/**
 * How much of the design's light an Add tile keeps under the new layer (linear light, so it looks about 40% as
 * bright): on a busy design, a new layer drawn over it at full brightness is lost among the layers already there.
 */
export const designLight = 0.15;

/** The design as the Add tiles show it: a black layer on top lets through `designLight` of it. */
export function dimmedDesign(p: Project): Project {
  const solid = findType("solid")!;
  const veil = { ...newLayer(solid), opacity: 1 - designLight, blendMode: "normal" as const, content: makeContent(solid, { colors: ["#000000"] }) };
  return { ...p, layers: [...p.layers, veil] };
}

/** The dimmed design without the grade (what each new layer is drawn over), and with it (to compare against). */
export function designScenes(p: Project): { base: Scene; graded: Scene } {
  const d = dimmedDesign(p), graded = buildScene(d, loopPlan(d));
  return { base: { ...graded, grade: null }, graded };
}

/**
 * A tile's scene. Add mode: only the new layer, at the top, with the grade
 * (drawn over the design's picture); its loop plan is the design's with the
 * layer added, so it moves as it will. Background mode: the whole design
 * with its background changed to `type`.
 */
export function tileScene(p: Project, type: LayerType, seed: number, mode: GalleryMode, opts: { ownColours?: boolean } = {}): Scene {
  if (mode === "background") {
    const bg = p.layers[0];
    const q = updateLayer(p, bg.id, (l) => ({ ...l, content: withSample(converted(l.content, type), mode) }));
    return buildScene(q, loopPlan(q));
  }
  const layer = newLayer(type, { followingPalette: !opts.ownColours, seed });
  const q = addLayer(p, { ...layer, content: boosted(withSample(layer.content, mode), mode) });
  const s = buildScene(q, loopPlan(q));
  return { ...s, layers: s.layers.slice(-1) };
}

/** The dark sample backdrop a layer is shown over when it barely shows on the design: a solid colour, no grade. */
export const backdropColour = "#14171c";
export function backdropScene(): Scene {
  const solid = layerTypes.find((t) => t.id === "solid")!;
  const p = newProject("backdrop", [{ ...newLayer(solid), content: makeContent(solid, { colors: [backdropColour] }) }]);
  return { ...buildScene(p, loopPlan(p)), grade: null };
}

/**
 * The scene for a layer shown on its own, over the backdrop, without the grade: following the palette, or in the
 * type's own default colours when the palette's are what hid it (they may be as dark as the backdrop).
 */
export const overBackdrop = (p: Project, type: LayerType, seed: number, ownColours = true): Scene =>
  ({ ...tileScene(p, type, seed, "add", { ownColours }), grade: null });

// MARK: Does the new layer show?

// MARK: Shown on its own

/**
 * Why an Add tile shows its layer on its own, over the backdrop, rather than on the design: it barely changes the
 * picture ("faint"), or the design already has a layer it would be lost among ("alike"). null: on the design.
 */
export type Alone = "faint" | "alike" | null;

/** A visible layer above the background that a new `type` would be lost among: one of the same type, or any particles for particles. */
export function alikeLayer(p: Project, type: LayerType): Layer | undefined {
  return p.layers.slice(1).find((l) => l.isVisible &&
    (l.content.type.id === type.id || (type.category === "particles" && l.content.type.category === "particles")));
}

/** A pixel counts as changed when a channel moves by this much (display-encoded, 0 to 1: about 12 of 255). */
export const visibleStep = 12 / 255;
/**
 * A layer barely shows when fewer than this share of the picture's pixels change: about 80 pixels of a tile.
 * Sparse particles at their defaults change little but plainly show: on the built-in presets, dimmed as the tiles
 * show them (December 2026, `SUNDAYLOOPS_RUN=gallery`), stars change 0.25% or more, dust and embers 0.37%, snow
 * 0.66%, everything else 2.8% or more, except Light streaks (none at the start of their loop) and a solid colour
 * overlay (most of the time).
 */
export const minVisibleShare = 0.001;

/** The share of pixels (RGBA floats, the same size) that visibly differ between two pictures. */
export function changedShare(a: Float32Array, b: Float32Array): number {
  const n = Math.min(a.length, b.length) / 4;
  if (!n) return 0;
  let changed = 0;
  for (let i = 0; i < n; i++) {
    const j = i * 4;
    if (Math.abs(a[j] - b[j]) > visibleStep || Math.abs(a[j + 1] - b[j + 1]) > visibleStep || Math.abs(a[j + 2] - b[j + 2]) > visibleStep) changed++;
  }
  return changed / n;
}

export const barelyShows = (design: Float32Array, withLayer: Float32Array) => changedShare(design, withLayer) < minVisibleShare;
