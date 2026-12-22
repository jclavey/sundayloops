// Sprites' Movement (22 December 2026): Drift (lifetimes, as dust and bokeh: each sprite drifts a short way, fades and
// comes back elsewhere, so any loop length fits) or Travel (the field slides, as before). A file without the setting
// is Travel, as it was made; a layer added in the app or by the assistant starts on Drift.

import { describe, expect, test } from "vitest";
import { converted, decodeContent, layerMotion, makeContent, motion, motionNote, startingValues, withSetting } from "../src/core/content";
import { findType, type Value } from "../src/core/declarations";
import { decodeProject, encodeProject, fileVersion } from "../src/core/file";
import { problems } from "../src/core/limits";
import { newLayer, newProject, type Layer, type Project } from "../src/core/project";
import { variation } from "../src/core/randomiser";
import { buildScene } from "../src/core/scene";
import { isAdjusted, loopPlan } from "../src/core/solver";
import { tileScene } from "../src/editor/addGallery";
import { Editor } from "../src/editor/editor.svelte";

const sprites = findType("sprites")!, gradient = findType("gradient")!, snow = findType("snow")!;

/** A sprites layer as a file stores it: `settings` over the defaults, so without movement it's Travel. */
function fileLayer(settings: Record<string, Value>, id: string): Layer {
  return { ...newLayer(sprites), id, content: makeContent(sprites, { sprite: "star.png", ...settings }) };
}

/** Like snowflake-drift (in sundayloops-tools): five slow sprite layers at a motion intensity of 0.372, whose
 *  periods are 107 s and 4 × 53.7 s. */
function fiveSlow(movement?: string): Project {
  const extra = movement ? { movement } : {};
  const layers = [
    fileLayer({ speed: 0.02512, ...extra }, "A"),
    ...["B", "C", "D", "E"].map((id) => fileLayer({ speed: 0.05006, ...extra }, id)),
  ];
  const p = newProject("Five", [newLayer(gradient), ...layers]);
  return { ...p, loop: { ...p.loop, motionIntensity: 0.372 } };
}

describe("files", () => {
  test("a sprites layer without the setting is Travel, with the same motion as before", () => {
    const c = decodeContent({ type: "sprites", settings: { speed: 0.05 } });
    expect(c.params.movement).toBe("travel");
    expect(layerMotion(c)).toBe(sprites.motion);
    expect(motion(c)).toEqual({ kind: "cyclic", period: 20 });
  });

  test("slow Travel layers still set the loop as before: 60 s, every speed changed to fit", () => {
    const p = decodeProject(encodeProject(fiveSlow()));
    const plan = loopPlan(p);
    expect(plan.duration).toBe(60);
    const ratios = ["A", "B", "C", "D", "E"].map((id) => plan.speedRatios[id] - 1);
    expect(ratios[0]).toBeCloseTo(0.78, 2);
    for (const r of ratios.slice(1)) expect(r).toBeCloseTo(-0.105, 2);
    for (const id of ["A", "B", "C", "D", "E"]) expect(isAdjusted(plan, id)).toBe(true);
  });

  test("Travel saves as before (no setting, version 4); Drift is written, as version 6", () => {
    const travel = fiveSlow();
    const json = encodeProject(travel);
    expect(json).not.toContain("movement");
    expect(JSON.parse(json).version).toBe(4);
    expect(fileVersion(fiveSlow("travel"))).toBe(4);

    const drift = encodeProject(fiveSlow("drift"));
    expect(JSON.parse(drift).version).toBe(6);
    expect(JSON.parse(drift).layers[1].content.settings.movement).toBe("drift");
    expect(decodeProject(drift).layers[1].content.params.movement).toBe("drift");
  });
});

describe("new layers drift", () => {
  test("by newLayer, following the palette or not", () => {
    expect(newLayer(sprites).content.params.movement).toBe("drift");
    expect(newLayer(sprites, { followingPalette: true }).content.params.movement).toBe("drift");
    expect(startingValues(sprites).movement).toBe("drift");
    // Other settings start at their defaults.
    expect(newLayer(sprites).content.params.speed).toBe(0.05);
  });

  test("by the Add menu, and its tile shows them drifting", () => {
    const e = new Editor(newProject("Add", [newLayer(gradient)]));
    e.add("sprites", 5);
    expect(e.project.layers[1].content.params.movement).toBe("drift");
    const tile = tileScene(newProject("Add", [newLayer(gradient)]), sprites, 5, "add");
    const layer = tile.layers.find((l) => l.type === "sprites")!;
    expect(layer.values.movement).toBe(0);   // the index of drift
    expect(layer.values.loopCycles).toBe(0);
  });

  test("by becoming a sprites layer (the assistant changing a layer's type)", () => {
    expect(converted(makeContent(snow), sprites).params.movement).toBe("drift");
  });

  test("other types aren't changed", () => {
    expect(newLayer(snow).content).toEqual(makeContent(snow));
    expect(newLayer(findType("picture")!).content).toEqual(makeContent(findType("picture")!));
  });
});

describe("drift", () => {
  test("adds nothing to the solver: five slow Drift layers on About 20 s give 20 s, no speed changed", () => {
    const p = fiveSlow("drift");
    const plan = loopPlan(p);
    expect(plan.duration).toBe(20);
    expect(plan.speedRatios).toEqual({});
    expect(plan.cycles).toEqual({});
    expect(problems(p)).toEqual([]);
  });

  test("the fastest drift never needs a speed change, at any loop length", () => {
    for (const lockedDuration of [10, 13.7, 60]) {
      const p0 = newProject("Fast", [newLayer(gradient), fileLayer({ movement: "drift", speed: 0.3, lifetime: 30 }, "F")]);
      const p = { ...p0, loop: { ...p0.loop, lockedDuration } };
      expect(loopPlan(p).duration).toBeCloseTo(lockedDuration, 1);
      expect(problems(p)).toEqual([]);
    }
  });

  test("the motion is lifetimes, with its own note", () => {
    const c = withSetting(makeContent(sprites), "movement", "drift");
    expect(layerMotion(c)).toEqual({ style: "lifetimes", speed: "speed" });
    expect(motion(c)).toEqual({ kind: "lifetimes" });
    expect(motion(withSetting(c, "speed", 0))).toEqual({ kind: "lifetimes" });
    expect(motionNote(c)).toContain("slow sprites");
    expect(motionNote(makeContent(sprites))).toContain("fast or crowded");
  });

  test("the shader gets the speed as it renders (motion intensity applied) and no travel", () => {
    const p = fiveSlow("drift");
    const scene = buildScene(p, loopPlan(p));
    const a = scene.layers[1];
    expect(a.values.movement).toBe(0);
    expect(a.values.loopCycles).toBe(0);
    expect(a.values.speed).toBeCloseTo(0.02512 * 0.372, 9);
  });

  test("travel fills the shader as before: whole cycles, and its own index", () => {
    const p = fiveSlow();
    const plan = loopPlan(p);
    const a = buildScene(p, plan).layers[1];
    expect(a.values.movement).toBe(1);
    expect(a.values.loopCycles).toBe(plan.cycles.A);
    expect(plan.cycles.A).toBeGreaterThan(0);
  });

  test("Randomise never changes it, even bold", () => {
    for (const movement of ["drift", "travel"]) {
      const p = fiveSlow(movement);
      for (let seed = 1; seed <= 40; seed++) {
        const v = variation(p, seed, "bold");
        for (const l of v.layers.slice(1)) expect(l.content.params.movement).toBe(movement);
      }
    }
  });
});
