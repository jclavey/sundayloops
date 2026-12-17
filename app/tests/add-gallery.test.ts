// The Add gallery's logic: what it lists and finds, the scenes its pictures
// are drawn from, when a new layer counts as barely showing, and adding at
// the top of the stack (so a picture is exactly what adding does).
import { describe, expect, it } from "vitest";
import { canBeBackground, canBeOverlay, findType, layerTypes } from "../src/core/declarations";
import { newLayer, newProject, starterProject } from "../src/core/project";
import { buildScene } from "../src/core/scene";
import { loopPlan } from "../src/core/solver";
import {
  backdropScene, barelyShows, overBackdrop, particleZoom, tileZoom, changedShare, designScenes, gallerySections, matches, minVisibleShare, sampleImage, tileScene, withSample,
} from "../src/editor/addGallery";
import { Editor } from "../src/editor/editor.svelte";

const type = (id: string) => findType(id)!;
const ids = (mode: "add" | "background", q = "") => gallerySections(mode, q).flatMap((s) => s.types.map((t) => t.id));

describe("the gallery's captions", () => {
  it("gives every layer type a short plain caption", () => {
    for (const t of layerTypes) {
      expect(t.caption, `${t.id} has a caption`).toBeTruthy();
      expect(t.caption.split(/\s+/).length, `${t.id}'s caption is short`).toBeLessThanOrEqual(8);
      expect(t.caption, `${t.id}'s caption is a phrase, not a sentence`).not.toMatch(/\.$/);
    }
  });
});

describe("what the gallery lists", () => {
  it("lists every overlay type in Add, and every background type when changing the background, by category", () => {
    expect(new Set(ids("add"))).toEqual(new Set(layerTypes.filter(canBeOverlay).map((t) => t.id)));
    expect(new Set(ids("background"))).toEqual(new Set(layerTypes.filter(canBeBackground).map((t) => t.id)));
    expect(ids("add")).not.toContain("image");
    expect(ids("background")).not.toContain("snow");
    for (const s of gallerySections("add")) expect(s.types.every((t) => t.category === s.id)).toBe(true);
  });

  it("finds types by the start of words in their name, caption, description or category", () => {
    expect(ids("add", "snow")).toEqual(["snow"]);
    expect(ids("add", "candle")).toContain("glow");
    expect(ids("add", "SPARK")).toContain("embers");
    expect(ids("add", "particles")).toEqual(expect.arrayContaining(["snow", "embers", "dust", "stars", "sprites"]));
    expect(ids("add", "stage beams")).toEqual(["beams"]);
    expect(ids("add", "now")).not.toContain("snow");
    expect(ids("add", "zzz")).toEqual([]);
    expect(matches(type("fog"), "  ")).toBe(true);
  });
});

describe("the pictures' scenes", () => {
  const p = starterProject();

  it("draws a new layer alone, over the design drawn once without its grade", () => {
    const { base, graded } = designScenes(p);
    expect(base.grade).toBeNull();
    expect(base.layers).toEqual(graded.layers);
    const s = tileScene(p, type("snow"), 77, "add");
    expect(s.layers).toHaveLength(1);
    expect(s.layers[0]).toMatchObject({ type: "snow", seed: 77 });
    expect(s.grade).toEqual(graded.grade);
  });

  it("changes only the background in background mode, keeping the layers above it", () => {
    const withSnow = { ...p, layers: [...p.layers, newLayer(type("snow"))] };
    const s = tileScene(withSnow, type("mesh"), 5, "background");
    expect(s.layers.map((l) => l.type)).toEqual(["mesh", ...withSnow.layers.slice(1).map((l) => l.content.type.id)]);
  });

  it("gives types that need an image a sample, and leaves an image setting that's hidden alone", () => {
    expect(withSample(newLayer(type("picture")).content, "add").params.image).toBe(sampleImage.overlay);
    expect(withSample(newLayer(type("sprites")).content, "add").params.sprite).toBe(sampleImage.overlay);
    expect(withSample(newLayer(type("image")).content, "background").params.image).toBe(sampleImage.background);
    expect(withSample(newLayer(type("morph")).content, "add").params.image).toBe("");
  });

  it("has a plain dark backdrop for layers that barely show, and shows them there in their own colours", () => {
    const b = backdropScene();
    expect(b.layers.map((l) => l.type)).toEqual(["solid"]);
    expect(b.grade).toBeNull();
    const dark = { ...p, palette: ["#1A2230", "#1A2230", "#1B2331"] };
    const usual = tileScene(dark, type("rays"), 3, "add").layers[0].values.colors;
    const own = overBackdrop(dark, type("rays"), 3);
    expect(own.grade).toBeNull();
    expect(own.layers).toHaveLength(1);
    expect(own.layers[0].values.colors).not.toEqual(usual);
  });
});

describe("how close the tiles are", () => {
  it("shows particles closer, everything else (and every background) as the whole frame", () => {
    for (const t of layerTypes) {
      expect(tileZoom(t, "add")).toBe(t.category === "particles" ? particleZoom : 1);
      expect(tileZoom(t, "background")).toBe(1);
    }
    expect(tileZoom(type("snow"), "add")).toBeGreaterThan(1);
  });
});

describe("whether a new layer shows", () => {
  const picture = (n: number, f: (i: number) => number) => Float32Array.from({ length: n * 4 }, (_, i) => (i % 4 === 3 ? 1 : f(Math.floor(i / 4))));
  const n = 10000, design = picture(n, () => 0.1);

  it("counts a few strongly changed pixels (sparse snow) as showing", () => {
    const flakes = picture(n, (i) => (i % 200 === 0 ? 0.9 : 0.1));
    expect(changedShare(design, flakes)).toBeCloseTo(0.005);
    expect(barelyShows(design, flakes)).toBe(false);
  });

  it("counts a faint change everywhere, or almost nothing changing, as barely showing", () => {
    expect(barelyShows(design, picture(n, () => 0.1 + 8 / 255))).toBe(true);
    expect(barelyShows(design, picture(n, (i) => (i < n * minVisibleShare / 2 ? 0.9 : 0.1)))).toBe(true);
    expect(barelyShows(design, design)).toBe(true);
  });
});

describe("adding", () => {
  it("always adds at the top of the stack, whatever is selected, and selects the new layer", () => {
    const p = newProject("t", [newLayer(type("gradient")), newLayer(type("snow")), newLayer(type("fog"))]);
    const e = new Editor(p);
    e.selected = p.layers[1].id;
    e.add("embers", 1234);
    const top = e.project.layers.at(-1)!;
    expect(e.project.layers).toHaveLength(4);
    expect(top).toMatchObject({ seed: 1234 });
    expect(top.content.type.id).toBe("embers");
    expect(e.selected).toBe(top.id);
  });

  it("draws the tile with the same layer adding makes (same seed, at the top)", () => {
    const p = starterProject(), e = new Editor(p);
    e.add("dust", 99);
    const added = buildScene(e.project, loopPlan(e.project)).layers.at(-1)!;
    const pictured = tileScene(p, type("dust"), 99, "add").layers[0];
    expect({ ...pictured, values: { ...pictured.values } }).toEqual({ ...added, values: { ...added.values } });
  });
});
