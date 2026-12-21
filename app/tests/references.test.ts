// The reference scenes (src/checks/referenceScenes.ts): every layer type and
// setting value is covered, names are unique, timings come from names, and the
// scenes are Swift's corpus scenes again (the same projects, apart from layer
// ids and, for type and blend scenes, the loop length and frame rate), when
// the Metal corpus is on this computer (checks/scenes, not in git).

import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { layerTypes } from "../src/core/declarations";
import { decodeProject } from "../src/core/file";
import type { Project } from "../src/core/project";
import { referenceScenes, timed, timings } from "../src/checks/referenceScenes";
import { continuityPasses, flickers, loopCheckPasses, stepRatio } from "../src/checks/loopCheck";
import { describe as describeLoopResult } from "../src/assistant/tools";

const repo = join(__dirname, "..", "..");
const examples = readdirSync(join(repo, "Examples")).filter((f) => f.endsWith(".json"))
  .map((file) => ({ file, text: readFileSync(join(repo, "Examples", file), "utf8") }));
const scenes = referenceScenes(examples);

describe("reference scenes", () => {
  test("names are unique and safe as folder names", () => {
    const names = scenes.map((s) => s.name);
    expect(new Set(names).size).toBe(names.length);
    for (const n of names) expect(n).toMatch(/^[a-z0-9][a-zA-Z0-9.-]*$/);
  });

  test("every layer type has its default, every choice value and every toggle flipped", () => {
    const names = new Set(scenes.map((s) => s.name));
    for (const t of layerTypes) {
      expect(names).toContain(`type-${t.id}-default`);
      expect(names).toContain(`type-${t.id}-seed`);
      for (const p of t.params) {
        if (p.type.kind === "choice") for (const c of p.type.choices) if (c.id !== p.default) expect(names).toContain(`type-${t.id}-${p.id}-${c.id}`);
        if (p.type.kind === "toggle") expect(names).toContain(`type-${t.id}-${p.id}-flipped`);
      }
    }
  });

  test("a scene's timing depends only on its name", () => {
    const s = scenes.find((x) => x.name === "type-rays-default")!;
    const again = timed("type-rays-default", s.project);
    expect([again.loop.lockedDuration, again.export.fps]).toEqual([s.project.loop.lockedDuration, s.project.export.fps]);
    // Spread over every timing.
    const used = new Set(scenes.filter((x) => x.name.startsWith("type-")).map((x) => `${x.project.loop.lockedDuration}@${x.project.export.fps}`));
    expect(used.size).toBe(timings.length);
  });

  const corpus = join(__dirname, "..", "checks", "scenes");
  test.skipIf(!existsSync(join(corpus, "scenes.json")))("Swift's corpus scenes are made again (the Metal corpus is here)", () => {
    const swift = (JSON.parse(readFileSync(join(corpus, "scenes.json"), "utf8")) as { scenes: { name: string; phases: number[] }[] }).scenes;
    const ours = new Map(scenes.map((s) => [s.name, s]));
    // Comparable: no ids; type and blend scenes without their timing (chosen differently here).
    const comparable = (name: string, p: Project) => {
      const { layers, loop, export: ex, ...rest } = p;
      const untimed = name.startsWith("type-") || name.startsWith("blend-");
      return { ...rest, ...(untimed ? {} : { loop, export: ex }),
               layers: layers.map(({ id: _id, content, ...l }) => ({ ...l, type: content.type.id, settings: content.params })) };
    };
    const missing = swift.filter((s) => !ours.has(s.name)).map((s) => s.name);
    expect(missing).toEqual([]);
    for (const s of swift) {
      const mine = ours.get(s.name)!;
      const theirs = decodeProject(readFileSync(join(corpus, s.name, "project.json"), "utf8"));
      expect(comparable(s.name, mine.project), s.name).toEqual(comparable(s.name, theirs));
      expect(mine.phases, s.name).toEqual(s.phases);
    }
  });
});

describe("flicker in the loop check", () => {
  const glow = scenes.find((s) => s.name === "type-glow-default")!.project;
  const still = scenes.find((s) => s.name === "type-glow-still")!.project;
  const rays = scenes.find((s) => s.name === "type-rays-default")!.project;
  const r = { seamError: 0, joinStep: 1e-4, typicalStep: 3e-4, twoFrameRatio: 2.2, loopChange: 1e-3 };

  test("a showing, moving flicker layer exempts the step ratios; nothing else does", () => {
    expect(flickers(glow)).toBe(true);
    expect(flickers(still)).toBe(false);
    expect(flickers(rays)).toBe(false);
    expect(flickers({ ...glow, layers: glow.layers.map((l, i) => (i === 1 ? { ...l, isVisible: false } : l)) })).toBe(false);
    expect(flickers({ ...glow, loop: { ...glow.loop, motionIntensity: 0 } })).toBe(false);
    expect(continuityPasses(r)).toBe(false);
    expect(continuityPasses({ ...r, flicker: true })).toBe(true);
    // The loop itself is still judged.
    expect(loopCheckPasses({ ...r, flicker: true, seamError: 0.01 })).toBe(false);
  });
});

describe("steps measured again closer", () => {
  // The session's Stars with bloom (18 Dec): 0.49× at 192×108, 1.04× at 960×540.
  const coarse = { seamError: 0, joinStep: 0.49e-3, typicalStep: 1e-3, twoFrameRatio: 1.47, loopChange: 1e-2 };
  const fine = { width: 960, height: 540, joinStep: 1.04e-3, typicalStep: 1e-3, twoFrameRatio: 1.0 };

  test("the closer steps are the ones judged", () => {
    expect(continuityPasses(coarse)).toBe(false);
    expect(continuityPasses({ ...coarse, closer: fine })).toBe(true);
    expect(stepRatio({ ...coarse, closer: fine })).toBeCloseTo(1.04);
    // A real jump still fails closer.
    expect(continuityPasses({ ...coarse, closer: { ...fine, joinStep: 0.4e-3 } })).toBe(false);
    expect(continuityPasses({ ...coarse, closer: { ...fine, twoFrameRatio: 2 } })).toBe(false);
  });

  test("the assistant says where it measured", () => {
    expect(describeLoopResult({ ...coarse, closer: fine })).toBe("loops, smooth at the join (step 1.04× the usual, measured at 960×540, since its detail is too fine to judge smaller)");
    expect(describeLoopResult({ ...coarse, closer: { ...fine, joinStep: 0.4e-3 } })).toBe(
      "FAILS: the motion jumps at the join (step 0.40× the usual, measured at 960×540, since its detail is too fine to judge smaller)");
    expect(describeLoopResult({ ...coarse, joinStep: 1e-3, twoFrameRatio: 1 })).toBe("loops, smooth at the join (step 1.00× the usual)");
  });
});
