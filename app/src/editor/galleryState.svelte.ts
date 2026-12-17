// The Add gallery's state for the session: the pictures (drawn when the
// gallery opens, again only when the design has changed), the seed each type
// is shown with (and added with, so the layer added is the one in the
// picture), the searches, and the live tile.

import { findType } from "../core/declarations";
import type { Project } from "../core/project";
import type { AssetSource } from "../files/assets";
import { galleryRenderer, pictureURL, type Base } from "../render/gallery";
import { addZooms, backdropScene, barelyShows, designScenes, gallerySections, overBackdrop, tileScene, tileZoom, type GalleryMode } from "./addGallery";
import type { AppState } from "./app.svelte";
import { randomSeed } from "./editor.svelte";

export interface Tile {
  /** The picture, or null while it's being drawn (or if it couldn't be). */
  url: string | null;
  /** Add mode: the layer barely shows on the design, so it's pictured over a dark backdrop instead. */
  faint: boolean;
}

export class GalleryState {
  queries = $state<Record<GalleryMode, string>>({ add: "", background: "" });
  tiles = $state<Record<string, Tile>>({});
  private seeds = new Map<string, number>();
  /** The design each mode's pictures were drawn from. */
  private drawnFor: Record<GalleryMode, { project: Project; assets: AssetSource } | null> = { add: null, background: null };
  private gen: Record<GalleryMode, number> = { add: 0, background: 0 };

  constructor(private app: AppState) {}

  private seed(typeId: string): number {
    if (!this.seeds.has(typeId)) this.seeds.set(typeId, randomSeed());
    return this.seeds.get(typeId)!;
  }

  tile(mode: GalleryMode, typeId: string): Tile { return this.tiles[`${mode}:${typeId}`] ?? { url: null, faint: false }; }

  private setTile(mode: GalleryMode, typeId: string, t: Tile) {
    const key = `${mode}:${typeId}`, old = this.tiles[key]?.url;
    this.tiles[key] = t;
    if (old && old !== t.url) URL.revokeObjectURL(old);
  }

  /** Draws a mode's pictures, in the order they're shown, unless they're of the design as it is now. */
  refresh(mode: GalleryMode) {
    const project = this.app.editor.project, assets = this.app.editor.assets, drawn = this.drawnFor[mode];
    if (drawn && drawn.project === project && drawn.assets === assets) return;
    this.drawnFor[mode] = { project, assets };
    const gen = ++this.gen[mode];
    void this.draw(mode, project, assets, gen).catch((e) => console.error("Add gallery:", e));
  }

  private async draw(mode: GalleryMode, project: Project, assets: AssetSource, gen: number) {
    const r = await galleryRenderer();
    const { base, graded } = designScenes(project);
    // Background mode doesn't use the kept design, but compares nothing either: the design is drawn for Add only.
    const designs = mode === "add" ? await r.setDesign(base, graded, backdropScene(), assets, addZooms) : null;
    for (const section of gallerySections(mode)) {
      for (const type of section.types) {
        if (gen !== this.gen[mode]) return;
        try {
          const scene = tileScene(project, type, this.seed(type.id), mode), zoom = tileZoom(type, mode);
          let px = await r.still(scene, mode === "add" ? "design" : "none", assets, zoom), faint = false;
          const design = designs?.get(zoom);
          if (design && barelyShows(design, px)) {
            faint = true;
            px = await r.still(overBackdrop(project, type, this.seed(type.id)), "backdrop", assets, zoom);
          }
          if (gen !== this.gen[mode]) return;
          this.setTile(mode, type.id, { url: await pictureURL(px), faint });
        } catch (e) {
          console.error(`Add gallery: ${type.id}:`, e);
        }
      }
    }
  }

  /** Plays a type's tile live in `canvas`; `onFirstFrame` when it's showing. */
  async play(canvas: HTMLCanvasElement, mode: GalleryMode, typeId: string, onFirstFrame: () => void) {
    const type = findType(typeId), project = this.app.editor.project, assets = this.app.editor.assets;
    if (!type) return;
    const r = await galleryRenderer();
    let scene = tileScene(project, type, this.seed(typeId), mode), over: Base = mode === "add" ? "design" : "none";
    if (this.tile(mode, typeId).faint) { scene = overBackdrop(project, type, this.seed(typeId)); over = "backdrop"; }
    await r.play(canvas, scene, over, assets, tileZoom(type, mode), onFirstFrame);
  }

  async stop() { (await galleryRenderer()).stop(); }

  /** Adds the type as pictured (its seed), or makes it the background. */
  pick(mode: GalleryMode, typeId: string) {
    void this.stop();
    if (mode === "background") { this.app.editor.setBackgroundType(typeId); return; }
    this.app.editor.add(typeId, this.seed(typeId));
    // A second one of the same type gets a different pattern.
    this.seeds.delete(typeId);
  }
}

const states = new WeakMap<AppState, GalleryState>();
export function galleryState(app: AppState): GalleryState {
  if (!states.has(app)) states.set(app, new GalleryState(app));
  return states.get(app)!;
}
