// Limits, Randomise, palettes and presets against the Swift app's answers,
// frozen in tests/reference when Swift was retired (tag swift-final):
// checks.json (setting problems, broken projects, layer-scope variations,
// random palettes and hue turns), presets.json, and each corpus project's
// limit problems. A deliberate change that alters an answer updates the
// expected data, and says why in the commit.

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { decodeProject, encodeProject } from "../src/core/file";
import { findType, layerTypes, palettes, type Value } from "../src/core/declarations";
import { cformat, swiftDouble } from "../src/core/format";
import { minDuration } from "../src/core/solver";
import { hash, mix, Rng, unit } from "../src/core/hash";
import { newProblems, problem, problems, type LimitProblem } from "../src/core/limits";
import { kMeans, randomPalette, turnHues, type Scheme } from "../src/core/palettes";
import { builtInPresets, findPreset, layerFrom, projectFrom, presetGroups } from "../src/core/presets";
import { variation, type Strength } from "../src/core/randomiser";
import { isLinked } from "../src/core/content";
import { newLayer, newProject, type Project } from "../src/core/project";
import { fileName, UserPalettes, UserPresets, UserStoreError, type UserFiles } from "../src/files/userStore";
import { oklab, parseHex } from "../src/core/color";

const dir = join(__dirname, "reference");
const checks = JSON.parse(readFileSync(join(dir, "checks.json"), "utf8"));
const corpusDir = join(dir, "corpus");
const read = (f: string) => readFileSync(join(corpusDir, f), "utf8");

type SwiftProblem = { path: string; message: string; layer: string | null };
const isLayerLimit = (p: { path: string; message: string }) => p.path === "layers" && p.message.startsWith("at most 8 layers");
/**
 * Swift's problems, as they are since the shortest loop went from 1 s to 10 s
 * (milestone 5, decided 11 December 2026): the range in the message, and for a
 * project whose locked or longest length Swift took but is now under 10 s, the
 * length's own problem in place of the speed problems (which aren't checked
 * against a length out of range). Swift's limit of 8 layers above the background
 * is gone (removed 13 December 2026: any number is allowed; the preview's frame
 * rate shows when it can't keep up). With `project`, the project the problems are of.
 */
function swiftProblems(ps: SwiftProblem[], project?: Project) {
  let out = ps.filter((p) => !isLayerLimit(p)).map((p) => ({ path: p.path, message: p.message.replace("from 1 to 60 seconds", `from ${minDuration} to 60 seconds`),
                              ...(p.layer ? { layer: p.layer } : {}) }));
  for (const name of ["maxDuration", "lockedDuration"] as const) {
    const v = project?.loop[name];
    if (v !== undefined && v >= 1 && v < minDuration) {
      out = out.filter((p) => !/s loop speeds it up/.test(p.message));
      out.push({ path: `loop › ${name}`, message: `must be from ${minDuration} to 60 seconds; got ${swiftDouble(v)}` });
      break;
    }
  }
  return out;
}
/** Swift's answers list the layer types it had; types added since (milestone 5 on) are left out of ours to compare. */
const swiftTypeCount = 18;
/** Likewise the presets Swift had: the first 15. */
const swiftPresetCount = 15;
const since = layerTypes.slice(swiftTypeCount).map((t) => t.id);
const withoutNewTypes = (m: string) => since.reduce((s, id) => s.replace(`, ${id}`, ""), m);
/** Likewise the settings added to Swift's types since (Flip, Movement; version 6), in a list of a type's settings:
 *  by type, as an id can be new to one type and old in another (Sprites' movement, Picture's). */
const newSettings = new Map(layerTypes.slice(0, swiftTypeCount).map((t) => [t.id, t.params.filter((p) => p.since !== undefined).map((p) => p.id)]));
const withoutNewSettings = (typeId: string, m: string) => (newSettings.get(typeId) ?? []).reduce((s, id) => s.replace(`, ${id},`, ","), m);
const plain = (ps: LimitProblem[]) => ps.map((p) => ({ ...p, message: withoutNewTypes(p.message) }));

/** Projects equal, numbers to within 1e-12 relative (libm's exp and cbrt may differ from V8's in the last place). */
function sameProject(a: Project, b: Project): string | undefined {
  const x = JSON.parse(encodeProject(a)), y = JSON.parse(encodeProject(b));
  const walk = (u: unknown, v: unknown, path: string): string | undefined => {
    if (typeof u === "number" && typeof v === "number") return Math.abs(u - v) <= 1e-12 * Math.max(1, Math.abs(u)) ? undefined : `${path}: ${u} vs ${v}`;
    if (u && v && typeof u === "object" && typeof v === "object") {
      const ku = Object.keys(u).sort(), kv = Object.keys(v).sort();
      if (ku.join() !== kv.join()) return `${path}: keys ${ku} vs ${kv}`;
      for (const k of ku) { const d = walk((u as never)[k], (v as never)[k], `${path}.${k}`); if (d) return d; }
      return undefined;
    }
    return u === v ? undefined : `${path}: ${JSON.stringify(u)} vs ${JSON.stringify(v)}`;
  };
  return walk(x, y, "");
}

describe("hash", () => {
  test("matches LoopHash (known values)", () => {
    expect(mix(0)).toBe(0);
    expect(hash(1, 2)).toBe(mix(mix(1) ^ 2));
    expect(hash(1, 2, 3)).toBe(mix((hash(1, 2) ^ 3) >>> 0));
    expect(unit(0xffffffff)).toBeLessThan(1);
    const r = new Rng(9);
    expect(r.next()).toBe(hash(9, 1, 0xa11ce));
    expect(r.next()).toBe(hash(9, 2, 0xa11ce));
  });
});

describe("formats", () => {
  test("printf as Swift's String(format:)", () => {
    expect(cformat("%.2f", 0.5)).toBe("0.50");
    expect(cformat("%+.2f stops", 0.5)).toBe("+0.50 stops");
    expect(cformat("%+.2f", -0.5)).toBe("-0.50");
    expect(cformat("%.0f°/s", 36)).toBe("36°/s");
    expect(cformat("%g", 0.5)).toBe("0.5");
    expect(cformat("%g", 61)).toBe("61");
    expect(cformat("%g", 1234567)).toBe("1.23457e+06");
    expect(cformat("%g", 0.00001)).toBe("1e-05");
    expect(cformat("%g", -0.75)).toBe("-0.75");
    expect(cformat("%.1f%%", 12.34)).toBe("12.3%");
  });
  test("doubles as Swift interpolates them", () => {
    expect(swiftDouble(1)).toBe("1.0");
    expect(swiftDouble(1.2)).toBe("1.2");
    expect(swiftDouble(-0.25)).toBe("-0.25");
    expect(swiftDouble(61)).toBe("61.0");
    expect(swiftDouble(0.00001)).toBe("1e-05");
    expect(swiftDouble(NaN)).toBe("nan");
  });
});

describe("limits", () => {
  test(`every setting's problems match Swift's (${checks.settings.length} cases)`, () => {
    const wrong: string[] = [];
    for (const c of checks.settings as { type: string; setting: string; value: Value; problem: string | null }[]) {
      const found = problem(findType(c.type)!, c.setting, c.value);
      const got = found === undefined ? null : withoutNewSettings(c.type, found);
      if (got !== c.problem) wrong.push(`${c.type}.${c.setting} = ${JSON.stringify(c.value)}: ${got} vs ${c.problem}`);
    }
    expect(wrong).toEqual([]);
  });

  test("every default is within limits", () => {
    for (const t of layerTypes) for (const s of t.params) expect(problem(t, s.id, s.default), `${t.id}.${s.id}`).toBeUndefined();
  });

  for (const c of checks.projects as { name: string; project: string; problems: SwiftProblem[] }[]) {
    test(`a broken project's problems match Swift's: ${c.name}`, () => {
      const p = decodeProject(c.project);
      expect(plain(problems(p))).toEqual(swiftProblems(c.problems, p));
    });
  }

  test("any number of layers is allowed (Swift's limit of 8 is gone)", () => {
    const c = (checks.projects as { name: string; project: string; problems: SwiftProblem[] }[]).find((x) => x.name === "too many layers")!;
    expect(c.problems.some(isLayerLimit)).toBe(true);
    const p = decodeProject(c.project);
    expect(p.layers.length - 1).toBeGreaterThan(8);
    expect(problems(p)).toEqual([]);
    const more = { ...p, layers: [...p.layers, ...p.layers.slice(1).map((l, i) => ({ ...l, id: `extra-${i}` }))] };
    expect(more.layers.length - 1).toBeGreaterThan(16);
    expect(problems(more)).toEqual([]);
  });

  test("changes are judged by the problems they add, as in Swift", () => {
    const base = decodeProject(checks.base);
    for (const c of checks.changes as { name: string; added: SwiftProblem[]; removed: SwiftProblem[] }[]) {
      const p = decodeProject((checks.projects as { name: string; project: string }[]).find((x) => x.name === c.name)!.project);
      expect(plain(newProblems(base, p)), c.name).toEqual(swiftProblems(c.added, p));
      expect(plain(newProblems(p, base)), c.name).toEqual(swiftProblems(c.removed));
    }
  });

  test("a speed the loop raises past its limit, at a length allowed since the 10 s minimum", () => {
    // Swift's "speed raised" cases lock 9 s and 9.4 s, now too short; at 15.5 s a 36°/s turn (10 s) needs 2 turns.
    const g = newLayer(findType("gradient")!);
    const p = { ...newProject("T", [{ ...g, content: { ...g.content, params: { ...g.content.params, rotationSpeed: 36 } } }]),
                loop: { variety: "balanced" as const, motionIntensity: 1, lockedDuration: 15.5 } };
    expect(plain(problems(p))).toEqual([{ path: "layer 0 (background, Gradient) › rotationSpeed", layer: g.id,
      message: "the 15.5s loop speeds it up to 46.5°/s, past the fastest allowed (36.0°/s). Lower the speed, or change the loop length or variety" }]);
  });

  test("an empty project needs a background", () => {
    expect(problems(newProject("E", []))).toEqual([{ path: "layers", message: "a project needs a background layer" }]);
  });

  test("moving a layer with a problem adds nothing", () => {
    const p = projectFrom(findPreset("midnight-silk")!);
    const bad = { ...p, layers: p.layers.map((l, i) => (i === 1 ? { ...l, opacity: 2 } : l)) };
    const moved = { ...bad, layers: [bad.layers[0], bad.layers[2], bad.layers[1]] };
    expect(problems(moved)).toHaveLength(1);
    expect(newProblems(bad, moved)).toEqual([]);
  });

  const corpus = readdirSync(corpusDir).filter((f) => f.endsWith(".json") && !f.endsWith(".expected.json")).sort();
  test(`every corpus project's problems match Swift's (${corpus.length} projects)`, () => {
    for (const f of corpus) {
      const expected = JSON.parse(read(f.replace(/\.json$/, ".expected.json")));
      expect(plain(problems(decodeProject(read(f)))), f).toEqual(swiftProblems(expected.limits));
    }
  });
});

describe("randomise", () => {
  // The corpus has Swift's whole-project variations of each preset: preset-<id>-<strength>-<seed>.json.
  const variations = readdirSync(corpusDir).map((f) => f.match(/^(preset-.+)-(subtle|balanced|bold)-(\d+)\.json$/)).filter((m) => m !== null);
  test(`whole-project variations match Swift's (${variations.length})`, () => {
    expect(variations.length).toBeGreaterThan(40);
    for (const [f, base, strength, seed] of variations) {
      const got = variation(decodeProject(read(`${base}.json`)), +seed, strength as Strength);
      expect(sameProject(got, decodeProject(read(f))), f).toBeUndefined();
    }
  });

  test(`one-layer variations, locked layers and image sources match Swift's (${checks.variations.length})`, () => {
    for (const v of checks.variations as { preset: string; base: string; seed: number; strength: Strength; layer: number | null; project: string }[]) {
      const base = decodeProject(v.base);
      const got = variation(base, v.seed, v.strength, v.layer === null ? "project" : { layer: base.layers[v.layer].id });
      expect(sameProject(got, decodeProject(v.project)), `${v.preset} ${v.strength} ${v.seed}`).toBeUndefined();
    }
  });

  test("same seed, same result; locked layers and still layers stay", () => {
    const p = projectFrom(findPreset("northern-lights")!);
    const locked = { ...p, layers: p.layers.map((l, i) => (i === 1 ? { ...l, isLocked: true } : l)) };
    for (const s of ["subtle", "balanced", "bold"] as const) {
      expect(encodeProject(variation(p, 9, s))).toBe(encodeProject(variation(p, 9, s)));
      expect(encodeProject(variation(p, 9, s))).not.toBe(encodeProject(variation(p, 10, s)));
      for (let seed = 1; seed <= 10; seed++) expect(variation(locked, seed, s).layers[1]).toBe(locked.layers[1]);
    }
  });

  test(`random palettes match Swift's (${checks.randomPalettes.length})`, () => {
    for (const c of checks.randomPalettes as { seed: number; scheme: Scheme | null; colors: string[] }[]) {
      expect(randomPalette(c.seed, c.scheme ?? undefined), `${c.seed} ${c.scheme}`).toEqual(c.colors);
    }
  });

  test(`hue turns match Swift's (${checks.hueTurns.length})`, () => {
    for (const c of checks.hueTurns as { colors: string[]; degrees: number; turned: string[] }[]) {
      expect(turnHues(c.colors, c.degrees), `${c.colors} by ${c.degrees}`).toEqual(c.turned);
    }
  });

  test("k-means finds separate clusters, dark to light", () => {
    const colours = ["#0A0C1E", "#285078", "#C8A03C", "#F0E6C8", "#78141E"];
    const points = colours.flatMap((c) => Array.from({ length: 40 }, () => oklab(parseHex(c)!)));
    const centres = kMeans(points, 5);
    const want = colours.map((c) => oklab(parseHex(c)!)).sort((a, b) => a[0] - b[0]);
    centres.forEach((c, i) => c.forEach((x, j) => expect(Math.abs(x - want[i][j])).toBeLessThan(1e-9)));
  });
});

describe("presets", () => {
  test("built-in presets are Swift's, valid and follow the palette", () => {
    expect(builtInPresets.length).toBeGreaterThanOrEqual(12);
    expect(new Set(builtInPresets.map((p) => p.id)).size).toBe(builtInPresets.length);
    for (const preset of builtInPresets) {
      expect(problems(preset.project), preset.id).toEqual([]);
      expect(presetGroups).toContain(preset.group);
      expect(preset.summary).not.toBe("");
      for (const l of preset.project.layers) for (const s of l.content.type.params) {
        if (s.type.kind === "colors") expect(isLinked(l.content, s.id), `${preset.id} ${l.name} ${s.id}`).toBe(true);
      }
      // The same project as the corpus's copy of it (written by the same Swift run).
      // Swift's presets (the first 15) as Swift wrote them; those added since (milestone 5 on) have no Swift file.
      if (builtInPresets.indexOf(preset) < swiftPresetCount) expect(encodeProject(preset.project)).toBe(read(`preset-${preset.id}.json`));
    }
  });

  test("a new project has new ids and the preset's name", () => {
    const preset = findPreset("midnight-silk")!;
    const a = projectFrom(preset), b = projectFrom(preset);
    expect(a.name).toBe("Midnight silk");
    expect(a.layers.some((l) => b.layers.some((m) => m.id === l.id))).toBe(false);
    expect(a.layers.map((l) => l.content)).toEqual(b.layers.map((l) => l.content));
  });
});

/** UserFiles in memory, for the store tests. */
function memoryFiles(): UserFiles & { files: Map<string, string>; trashed: string[] } {
  const files = new Map<string, string>(), trashed: string[] = [];
  const folders = { palettes: "/d/Palettes", presetProjects: "/d/Presets/Projects", presetLayers: "/d/Presets/Layers" };
  return {
    files, trashed,
    folders: async () => folders,
    list: async (folder) => [...files.keys()].filter((k) => k.startsWith(folder + "/")).map((k) => k.slice(folder.length + 1)),
    readText: async (p) => { if (!files.has(p)) throw new Error("missing"); return files.get(p)!; },
    writeText: async (p, t) => { files.set(p, t); },
    exists: async (p) => files.has(p),
    remove: async (p) => { files.delete(p); },
    trash: async (p) => { files.delete(p); trashed.push(p); },
    writeProject: async (p, json) => { files.set(p, json); },
    readProject: async (p) => files.get(p)!,
  };
}

describe("user palettes and presets", () => {
  test("palettes save, list, find and delete", async () => {
    const f = memoryFiles(), s = new UserPalettes(f);
    expect(await s.list()).toEqual([]);
    const brand = ["#140A1E", "#3A1E4A", "#B8862E", "#F4E6C8"];
    await s.save("CCD Christmas 2026", brand);
    await s.save("a 10", brand); await s.save("a 9", brand);
    await expect(s.save("ccd christmas 2026", brand)).rejects.toThrow("already");
    await expect(s.save("midnight GOLD", brand)).rejects.toThrow("built-in");
    await expect(s.save("Two", brand.slice(0, 2))).rejects.toThrow("3 to 5");
    await expect(s.save("  ", brand)).rejects.toThrow(UserStoreError);
    expect((await s.list()).map((p) => p.name)).toEqual(["a 9", "a 10", "CCD Christmas 2026"]);
    expect((await s.find("ccd christmas 2026"))?.colors).toEqual(brand);
    expect((await s.find("midnight-gold"))?.name).toBe("Midnight gold");
    expect((await s.all()).length).toBe(palettes.length + 3);
    // The file, as Swift writes it, so the Swift app's palettes can be brought in.
    expect(JSON.parse(f.files.get("/d/Palettes/CCD Christmas 2026.json")!)).toEqual({ colors: brand, name: "CCD Christmas 2026" });
    f.files.set("/d/Palettes/broken.json", "{");
    f.files.set("/d/Palettes/short.json", JSON.stringify({ colors: ["#000000"] }));
    expect((await s.list()).length).toBe(3);
    await s.delete((await s.find("a 9"))!);
    expect(f.trashed).toEqual(["/d/Palettes/a 9.json"]);
    await expect(s.delete(palettes[0])).rejects.toThrow("Built-in");
  });

  test("new projects start with the chosen palette while it exists", async () => {
    const f = memoryFiles(), s = new UserPalettes(f);
    expect(await s.newProjectPalette()).toBeUndefined();
    const mine = await s.save("Mine", ["#000000", "#333333", "#FFFFFF"]);
    await s.setNewProjectPalette(mine.id);
    expect((await s.newProjectPalette())?.colors).toEqual(mine.colors);
    expect((await s.list()).map((p) => p.name)).toEqual(["Mine"]);
    await s.delete(mine);
    expect(await s.newProjectPalette()).toBeUndefined();
    await s.setNewProjectPalette(undefined);
    expect(await s.newProjectPaletteId()).toBeUndefined();
  });

  test("presets save, list and delete", async () => {
    const f = memoryFiles(), s = new UserPresets(f);
    const project = projectFrom(builtInPresets[0]);
    await s.saveProject(project, "My look", null);
    await s.saveLayer(project.layers[1], project.palette, "My silk", null);
    await expect(s.saveProject(project, "My look", null)).rejects.toThrow("already");
    await expect(s.saveLayer(newLayer(findType("mesh")!), project.palette, "bg", null)).rejects.toThrow("only be a background");
    const list = await s.list();
    expect(list.map((p) => p.id)).toEqual(["user/project/My look", "user/layer/My silk"]);
    expect(projectFrom(list[0]).layers.map((l) => l.content)).toEqual(project.layers.map((l) => l.content));
    const layer = layerFrom(list[1])!;
    expect(layer.content).toEqual(project.layers[1].content);
    expect(layer.id).not.toBe(project.layers[1].id);
    expect(list[1].summary).toBe(`${project.layers[1].content.type.name} layer`);
    await s.delete(list[0]);
    expect((await s.list()).length).toBe(1);
    expect(fileName(" ../a/b:c ")).toBe("-a-b-c");
  });
});
