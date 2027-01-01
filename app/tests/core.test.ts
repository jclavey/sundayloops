// The TypeScript core against the Swift app's answers, frozen in
// tests/reference when Swift was retired (tag swift-final): a corpus of
// projects (built-in presets, randomised variations and the examples) with
// Swift's loop plans and shader values for each, and older-version files
// (tests/old) with Swift's reading of them. A deliberate change that alters
// an answer updates the expected file, and says why in the commit, or is
// allowed for here (the 10 s shortest loop, milestone 5).

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { decodeProject, encodeProject, fileVersion } from "../src/core/file";
import { gradeSettings } from "../src/core/limits";
import { layerTypes, findType } from "../src/core/declarations";
import { addLayer, bitrate, canMove, currentVersion, duplicateLayer, moveLayer, newLayer, newProject, removeLayer, type Project } from "../src/core/project";
import { loopPlan, minDuration } from "../src/core/solver";
import { buildScene } from "../src/core/scene";
import { SnapshotUndo } from "../src/core/undo";

const dir = join(__dirname, "reference");
const corpus = readdirSync(join(dir, "corpus")).filter((f) => f.endsWith(".json") && !f.endsWith(".expected.json")).sort();

// The same loop settings Swift solved each project under (SpikeCore.loopVariants).
const variants: Record<string, (p: Project) => Project> = {
  "as saved": (p) => p,
  shorter: (p) => ({ ...p, loop: { ...p.loop, variety: "shorter", lockedDuration: undefined } }),
  longer: (p) => ({ ...p, loop: { ...p.loop, variety: "longer", lockedDuration: undefined } }),
  "max 12": (p) => ({ ...p, loop: { ...p.loop, maxDuration: 12, lockedDuration: undefined } }),
  "longer, max 15": (p) => ({ ...p, loop: { ...p.loop, variety: "longer", maxDuration: 15, lockedDuration: undefined } }),
  "locked 7.3": (p) => ({ ...p, loop: { ...p.loop, lockedDuration: 7.3 } }),
  "intensity 0": (p) => ({ ...p, loop: { ...p.loop, motionIntensity: 0 } }),
  "intensity 0.4": (p) => ({ ...p, loop: { ...p.loop, motionIntensity: 0.4 } }),
  "intensity 1.6": (p) => ({ ...p, loop: { ...p.loop, motionIntensity: 1.6, lockedDuration: undefined } }),
  "intensity 2": (p) => ({ ...p, loop: { ...p.loop, motionIntensity: 2, lockedDuration: undefined } }),
};

/** Deep equality, with numbers equal to within 1e-12 (relative). */
function near(a: unknown, b: unknown, path = ""): string | undefined {
  if (typeof a === "number" && typeof b === "number") {
    return Math.abs(a - b) <= 1e-12 * Math.max(1, Math.abs(a), Math.abs(b)) ? undefined : `${path}: ${a} vs ${b}`;
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    if (a.length !== b.length) return `${path}: length ${a.length} vs ${b.length}`;
    for (let i = 0; i < a.length; i++) { const d = near(a[i], b[i], `${path}[${i}]`); if (d) return d; }
    return undefined;
  }
  if (a && b && typeof a === "object" && typeof b === "object") {
    const ka = Object.keys(a).sort(), kb = Object.keys(b).sort();
    if (ka.join() !== kb.join()) return `${path}: keys ${ka} vs ${kb}`;
    for (const k of ka) { const d = near((a as never)[k], (b as never)[k], `${path}.${k}`); if (d) return d; }
    return undefined;
  }
  return a === b ? undefined : `${path}: ${JSON.stringify(a)} vs ${JSON.stringify(b)}`;
}

test("every layer type the Swift app had is declared", () => {
  expect(layerTypes.length).toBeGreaterThanOrEqual(18);
  for (const id of ["gradient", "snow", "embers", "sprites"]) expect(findType(id)).toBeDefined();
});

describe.each(corpus)("%s", (file) => {
  const text = readFileSync(join(dir, "corpus", file), "utf8");
  const expected = JSON.parse(readFileSync(join(dir, "corpus", file.replace(/\.json$/, ".expected.json")), "utf8"));
  const project = decodeProject(text);

  test("saves byte for byte as Swift does", () => {
    expect(encodeProject(project)).toBe(text);
  });

  test("loop plans match Swift's (5 frame rates × 10 loop settings)", () => {
    for (const e of expected.plans) {
      const p = variants[e.variant]({ ...project, export: { ...project.export, fps: e.fps } });
      const plan = loopPlan(p);
      const got = { frameCount: plan.frameCount, cycles: plan.cycles, speedRatios: plan.speedRatios };
      const want = { frameCount: e.frameCount, cycles: e.cycles, speedRatios: e.speedRatios };
      // Since milestone 5 the shortest loop is 10 s (Swift's was 1 s): where Swift's
      // plan was shorter, ours is at least 10 s (exactly 10 s for a shorter locked length).
      if (e.frameCount / e.fps < minDuration - 1e-9) {
        expect(plan.duration, `${e.variant} at ${e.fps} fps`).toBeGreaterThanOrEqual(minDuration - 1e-9);
        if (p.loop.lockedDuration !== undefined) expect(plan.frameCount).toBe(Math.round(minDuration * e.fps));
        continue;
      }
      const d = near(got, want, `${e.variant} at ${e.fps} fps`);
      expect(d).toBeUndefined();
    }
  });

  test("shader values match Swift's", () => {
    const scene = buildScene(project, loopPlan(project));
    expect(near(scene, expected.scene)).toBeUndefined();
    expect(bitrate(project.export)).toBe(expected.bitrate);
  });
});

describe("older versions upgrade as in Swift", () => {
  const old = join(__dirname, "old");
  const files = readdirSync(old).filter((f) => f.endsWith(".json") && !f.endsWith(".saved.json")).sort();
  test.each(files)("%s", (file) => {
    const p = decodeProject(readFileSync(join(old, file), "utf8"));
    expect(encodeProject(p)).toBe(readFileSync(join(old, file.replace(/\.json$/, ".saved.json")), "utf8"));
  });

  test("bloom is saved only when it's used, and read back; files without it get none", () => {
    const p = newProject("Bloom", []);
    expect(encodeProject(p)).not.toContain("bloom");
    const q = decodeProject(encodeProject({ ...p, grade: { ...p.grade, bloom: 0.6, bloomSize: 0.8 } }));
    expect([q.grade.bloom, q.grade.bloomSize]).toEqual([0.6, 0.8]);
    expect(decodeProject(encodeProject(p)).grade).toEqual(p.grade);
  });

  test("a newer version is refused, saying to update", () => {
    expect(() => decodeProject('{"version": 99}')).toThrow(/newer version of SundayLoops.*Check for Updates/);
  });
});

describe("file versions: older apps refuse what they'd lose", () => {
  // What the apps that read each file version at most know, from their
  // declarations: known-v4.json is SundayLoops 2.0.0. When a release reads a
  // new version, add its own (known-v<n>.json, from the released declarations).
  type Known = { layerTypes: Record<string, Record<string, string[] | null>>; grade: string[] };
  const dir = join(__dirname, "versions");
  const snapshots = readdirSync(dir).map((f) => /^known-v(\d+)\.json$/.exec(f)).filter((m) => m !== null)
    .map((m) => ({ version: +m[1], known: JSON.parse(readFileSync(join(dir, m[0]), "utf8")) as Known }));
  const plain = () => newProject("V", [newLayer(findType("gradient")!), newLayer(findType("snow")!)]);
  const versionOf = (p: Project) => JSON.parse(encodeProject(p)).version;

  test("the newest snapshot is one version behind what this app reads", () => {
    expect(Math.max(...snapshots.map((s) => s.version))).toBe(currentVersion - 1);
  });

  test.each(snapshots.map((s) => [s.version, s.known] as const))("anything apps reading version %i don't know needs a later version; nothing they know does", (n, known) => {
    const wrong: string[] = [];
    const later = (since?: number) => since !== undefined && since > n;
    for (const t of layerTypes) {
      const k = known.layerTypes[t.id];
      if (!k !== later(t.since)) wrong.push(`${t.id}: since ${t.since}`);
      if (!k) continue;
      for (const s of t.params) {
        if (!(s.id in k) !== later(s.since)) wrong.push(`${t.id}.${s.id}: since ${s.since}`);
        if (s.type.kind !== "choice" || !(s.id in k)) continue;
        for (const c of s.type.choices) if (!k[s.id]!.includes(c.id) !== later(c.since)) wrong.push(`${t.id}.${s.id} = ${c.id}: since ${c.since}`);
      }
    }
    for (const g of gradeSettings as readonly { id: string; since?: number }[]) {
      if (!known.grade.includes(g.id) !== later(g.since)) wrong.push(`grade.${g.id}: since ${g.since}`);
    }
    expect(wrong).toEqual([]);
  });

  test("a project with nothing new is written as version 4, so 2.0.0 opens it", () => {
    expect(versionOf(plain())).toBe(4);
    expect(fileVersion(plain())).toBe(4);
  });

  test("a new layer type, even hidden, makes it version 5", () => {
    const p = addLayer(plain(), newLayer(findType("glow")!));
    expect(versionOf(p)).toBe(5);
    expect(versionOf({ ...p, layers: p.layers.map((l) => ({ ...l, isVisible: false })) })).toBe(5);
    expect(decodeProject(encodeProject(p)).layers[2].content.type.id).toBe("glow");
  });

  test("bloom makes it version 5 only when it's used", () => {
    const p = plain();
    expect(versionOf({ ...p, grade: { ...p.grade, bloom: 0.5 } })).toBe(5);
    expect(versionOf({ ...p, grade: { ...p.grade, bloomSize: 0.9 } })).toBe(5);
    expect(versionOf({ ...p, grade: { ...p.grade, vignette: 0.5 } })).toBe(4);
  });

  test("a version 5 file reads back the same", () => {
    const p = addLayer({ ...plain(), grade: { ...plain().grade, bloom: 0.4 } }, newLayer(findType("halftone")!));
    const text = encodeProject(p);
    expect(encodeProject(decodeProject(text))).toBe(text);
  });

  test("a layer type this app doesn't have says to update", () => {
    const text = encodeProject(plain()).replace('"type" : "snow"', '"type" : "sparkles"');
    expect(() => decodeProject(text)).toThrow(/doesn't have \(sparkles\)\. Update SundayLoops/);
  });
});

describe("editing the stack", () => {
  const p0 = newProject("T", [newLayer(findType("gradient")!), newLayer(findType("snow")!), newLayer(findType("embers")!)]);
  test("the background stays at the bottom", () => {
    const [bg, snow, embers] = p0.layers;
    expect(removeLayer(p0, bg.id)[0]).toBe(p0);
    expect(moveLayer(p0, snow.id, -1)).toBe(p0);
    expect(canMove(p0, snow.id, 1)).toBe(true);
    expect(moveLayer(p0, snow.id, 1).layers.map((l) => l.id)).toEqual([bg.id, embers.id, snow.id]);
    const [p1, next] = removeLayer(p0, embers.id);
    expect(p1.layers.length).toBe(2);
    expect(next).toBe(snow.id);
    expect(addLayer(p0, newLayer(findType("sprites")!), bg.id).layers[1].content.type.id).toBe("sprites");
    const [p2, copy] = duplicateLayer(p0, snow.id, 1234);
    expect(p2.layers[2].id).toBe(copy);
    expect(p2.layers[2].name).toBe("Snow copy");
    expect(p2.layers[2].seed).toBe(1234);   // its own pattern, with the same settings
    expect(p2.layers[2].content).toEqual(snow.content);
    expect(p2.layers[1]).toBe(p0.layers[1]);
  });
});

describe("undo", () => {
  test("a slider drag is one step; a pause starts another", () => {
    const u = new SnapshotUndo<number>();
    u.didChange(0, 1, "Density", 0);
    u.didChange(1, 2, "Density", 100);
    u.didChange(2, 3, "Density", 700);      // within 750 ms of the last change
    u.didChange(3, 4, "Density", 2000);     // after a pause
    expect(u.undo(4)).toBe(3);
    expect(u.undo(3)).toBe(0);
    expect(u.canUndo).toBe(false);
    expect(u.redo(0)).toBe(3);
    expect(u.redo(3)).toBe(4);
  });
  test("a new change clears redo", () => {
    const u = new SnapshotUndo<number>();
    u.didChange(0, 1, undefined, 0);
    expect(u.undo(1)).toBe(0);
    u.didChange(0, 5, undefined, 5000);
    expect(u.canRedo).toBe(false);
  });
});

describe("a layer without the image it needs isn't drawn", () => {
  const layer = (typeId: string, params: Record<string, string> = {}) => {
    const l = newLayer(findType(typeId)!);
    return { ...l, content: { ...l.content, params: { ...l.content.params, ...params } } };
  };
  const drawn = (p: Project) => buildScene(p, loopPlan(p)).layers.map((l) => [l.type, l.isBackground]);

  test("sprites, picture and an image background with none chosen are left out", () => {
    const p = newProject("Empty", [layer("gradient"), layer("sprites"), layer("picture"), layer("snow")]);
    expect(drawn(p)).toEqual([["gradient", 1], ["snow", 0]]);
    const q = newProject("Chosen", [layer("gradient"), layer("sprites", { sprite: "a.png" }), layer("picture", { image: "b.png" })]);
    expect(drawn(q)).toEqual([["gradient", 1], ["sprites", 0], ["picture", 0]]);
  });

  test("an image background without one is skipped as if hidden: the next layer is drawn as the background", () => {
    expect(drawn(newProject("Bg", [layer("image"), layer("snow")]))).toEqual([["snow", 1]]);
  });

  test("only an image the layer shows counts: morphing colour from colours needs none", () => {
    expect(drawn(newProject("Morph", [layer("gradient"), layer("morph")]))).toEqual([["gradient", 1], ["morph", 0]]);
    expect(drawn(newProject("Morph", [layer("gradient"), layer("morph", { source: "image" })]))).toEqual([["gradient", 1]]);
    const scene = buildScene(newProject("Morph", [layer("gradient"), layer("morph", { image: "old.png" })]), loopPlan(newProject("M", [])));
    expect(scene.layers[1].values.image, "a hidden image isn't asked for").toBeUndefined();
  });
});
