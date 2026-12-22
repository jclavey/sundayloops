// The AI assistant's tools (src/assistant), as the Swift tests checked them
// (AssistantToolsTests.swift), on a stand-in for the app: projects kept in
// memory, and a brightness estimate in place of the GPU's comfort check.
// Rendering, the real checks and export run in the app (a Claude session, and
// check mode); these cover the wording, the limits and the edits.

import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { parseHex, srgbToLinear } from "../src/core/color";
import { colors, isLinked } from "../src/core/content";
import { layerTypes, palettes, categories } from "../src/core/declarations";
import { encodeProject } from "../src/core/file";
import { cformat } from "../src/core/format";
import { builtInPresets } from "../src/core/presets";
import { projectImages, type Project } from "../src/core/project";
import { randomPalette } from "../src/core/palettes";
import { variation } from "../src/core/randomiser";
import { loopPlan } from "../src/core/solver";
import type { ComfortResult } from "../src/checks/comfort";
import { UserPalettes, UserPresets, type UserFiles } from "../src/files/userStore";
import type { LibrarySprite } from "../src/files/spriteLibrary";
import { relayTools } from "../src/assistant/specs";
import { ToolError } from "../src/assistant/describe";
import { AssistantServer } from "../src/assistant/server";
import { AssistantTools, type Host, type ToolResult } from "../src/assistant/tools";

const textOf = (r: ToolResult) => r.content.flatMap((c) => (c.type === "text" ? [c.text] : [])).join("\n");
const jsonOf = (r: ToolResult) => JSON.parse(textOf(r).slice(textOf(r).search(/[[{]/)));

/** UserFiles in memory. */
function memoryFiles(): UserFiles {
  const files = new Map<string, string>();
  return {
    folders: async () => ({ palettes: "/d/Palettes", presetProjects: "/d/Presets/Projects", presetLayers: "/d/Presets/Layers" }),
    list: async (folder) => [...files.keys()].filter((k) => k.startsWith(folder + "/")).map((k) => k.slice(folder.length + 1)),
    readText: async (p) => { if (!files.has(p)) throw new Error("missing"); return files.get(p)!; },
    writeText: async (p, t) => { files.set(p, t); },
    exists: async (p) => files.has(p),
    remove: async (p) => { files.delete(p); },
    trash: async (p) => { files.delete(p); },
    writeProject: async (p, json) => { files.set(p, json); },
    readProject: async (p) => files.get(p)!,
  };
}

const luminance = (hex: string) => {
  const c = parseHex(hex)!;
  return 0.2126 * srgbToLinear(c.r) + 0.7152 * srgbToLinear(c.g) + 0.0722 * srgbToLinear(c.b);
};

/** Roughly how bright the comfort check finds a project: the background's colours, the grade's brightness, a little for each overlay. */
function fakeComfort(p: Project): ComfortResult {
  const bg = p.layers[0];
  const spec = bg.content.type.params.find((s) => s.type.kind === "colors");
  const cs = spec ? colors(bg.content, spec.id, [...p.palette]) : ["#000000"];
  const mean = cs.reduce((s, c) => s + luminance(c), 0) / Math.max(1, cs.length);
  const brightestMean = mean * Math.pow(2, p.grade.brightness) + 0.001 * (p.layers.length - 1);
  return { brightestMean, brightestFrame: 0, flashArea: 0, redFlashArea: 0, frameRate: p.export.fps };
}

/** The app, in memory: files by path, the open project, undo steps by name. */
class FakeHost implements Host {
  files = new Map<string, { project: Project; images: string[] }>();
  folders = new Set(["/work"]);
  other = new Set<string>();
  open_: { path: string | null; project: Project; images: string[] } | null = null;
  steps: string[] = [];
  palettes = new UserPalettes(memoryFiles());
  presets = new UserPresets(memoryFiles());
  presetImages = new Map<string, string[]>();

  hasProject() { return this.open_ !== null; }
  project() { return this.open_!.project; }
  filePath() { return this.open_!.path; }
  storePath() { return this.open_!.path ?? "/data/Untitled.sundayloop"; }
  async imageNames() { return this.open_!.images; }
  commit(after: Project, before: Project, action: string) {
    if (this.open_!.project !== before) throw new Error("changed meanwhile");
    this.open_!.project = after;
    this.steps.push(`MCP: ${action}`);
  }
  /** File › Save: the app doesn't write the file by itself. */
  async save() { this.files.set(this.open_!.path!, { project: this.open_!.project, images: this.open_!.images }); }
  /** A change the user makes in the app. */
  userChange(edit: (p: Project) => Project) { this.open_!.project = edit(this.open_!.project); }
  async importImage(src: string) {
    const name = src.split("/").pop()!.replace(/\.png$/, "-1a2b3c4d.png");
    this.open_!.images = [...this.open_!.images, name];
    return name;
  }
  /** The app's own library index. */
  async librarySprites() {
    return (JSON.parse(readFileSync(join(__dirname, "../public/sprite-library/index.json"), "utf8")) as { sprites: LibrarySprite[] }).sprites;
  }
  async importLibrarySprite(s: LibrarySprite) { return this.importImage(`/library/${s.file.split("/").pop()}`); }
  /** As the app: the open project has unsaved changes if it isn't what its file holds (a copy just written by save_as is safe). */
  replaceProblem(copyOf?: Project) {
    const o = this.open_;
    if (!o || (o.path !== null && this.files.get(o.path)?.project === o.project) || o.project === copyOf) return undefined;
    return `The open project, ${o.path}, has unsaved changes. Save them with save, keep them in a copy with save_as, or ask the user, before opening another project.`;
  }
  async open(path: string, copyOf?: Project) {
    const refused = this.replaceProblem(copyOf);
    if (refused) throw new ToolError(refused);
    const f = this.files.get(path)!;
    this.open_ = { path, project: f.project, images: [...f.images] };
  }
  async writeProject(path: string, p: Project, assetsFrom: string | null, onlyUsed?: boolean) {
    // The open project's images are in its working folder, saved or not.
    const from = !assetsFrom ? [] : assetsFrom === this.storePath() && this.open_ ? this.open_.images
      : (this.files.get(assetsFrom)?.images ?? this.presetImages.get(assetsFrom) ?? []);
    this.files.set(path, { project: p, images: onlyUsed ? from.filter((n) => projectImages(p).includes(n)) : [...from] });
  }
  async bringImages(_from: string, names: string[]) { this.open_!.images = [...new Set([...this.open_!.images, ...names])]; }
  async pathInfo(path: string) {
    return { exists: this.files.has(path) || this.other.has(path), folderExists: this.folders.has(path.slice(0, path.lastIndexOf("/"))) };
  }
  async allowBeside(project: string, fileName: string) { return project.slice(0, project.lastIndexOf("/") + 1) + fileName; }
  storesChanged() {}
  async comfort(p: Project) { return fakeComfort(p); }
  async loopCheck() { return { seamError: 0, joinStep: 0.01, typicalStep: 0.01, twoFrameRatio: 1, loopChange: 0.1 }; }
  async motion() { return { typical: 0.02, fastest: 0.05, largestStep: 0.001, direction: null, movingShare: 0.5, trackedShare: 0.5,
    change: 0.01, largestChange: 0.02, changeSeconds: 0.5, fps: 60, slowShare: 0, slowSeconds: 5 }; }
  async variation(p: Project, strength: "subtle" | "balanced" | "bold", scope: "project" | { layer: string }, seed: number) {
    const v = variation(p, seed, strength, scope);
    return { project: v, seed, comfort: fakeComfort(v) };
  }
  async thumbnail() { return new Uint8Array([1, 2, 3]); }
  stills: { phase: number; width: number; height: number; lyrics?: unknown }[] = [];
  async stillPNG(_p: Project, _plan: unknown, phase: number, width: number, height: number, lyrics?: unknown) {
    this.stills.push({ phase, width, height, lyrics });
    return "iVBORw0KGgo=";
  }
  async filmstripPNG() { return "iVBORw0KGgo="; }
  exported: { path: string; project: Project }[] = [];
  async exportMovie(p: Project, path: string) {
    this.exported.push({ path, project: p });
    return { seconds: 1.5, summary: "Size: 960×540", ok: true };
  }
  async paletteFromImage() { return ["#101010", "#505050", "#909090"]; }
  fontInstalled(f: string) { return ["Avenir Next", "Helvetica Neue"].includes(f); }
  someFonts() { return ["Avenir Next", "Helvetica Neue"]; }
}

/** Tools on a new project with a dark gradient (or other) background, as makeTools in Swift. */
async function makeTools(opts: { comfort?: boolean; background?: string } = {}) {
  const host = new FakeHost();
  const t = new AssistantTools(host);
  t.checksComfort = opts.comfort ?? false;
  const r = await t.call("create_project", { path: "/work/Test.sundayloop", background: opts.background ?? "gradient" });
  expect(r.isError, textOf(r)).toBe(false);
  return { t, host, call: (name: string, args: Record<string, unknown> = {}) => t.call(name, args), project: () => host.project() };
}

describe("the relay's built-in tool list", () => {
  test("is the tools' own (UPDATE_ASSISTANT_TOOLS=1 npx vitest run assistant to rewrite it)", () => {
    const file = join(__dirname, "../src-tauri/assistant-tools.json");
    const expected = relayTools();
    if (process.env.UPDATE_ASSISTANT_TOOLS) writeFileSync(file, expected);
    expect(readFileSync(file, "utf8"), "src-tauri/assistant-tools.json is stale").toBe(expected);
    expect(JSON.parse(expected).tools).toHaveLength(26);
  });
});

describe("assistant tools", () => {
  test("layer types come from their declarations", async () => {
    const t = new AssistantTools(new FakeHost());
    const types = jsonOf(await t.call("list_layer_types", {}));
    expect(types.map((x: { id: string }) => x.id)).toEqual(layerTypes.map((x) => x.id));
    for (const [i, type] of layerTypes.entries()) {
      expect(types[i].settings.map((s: { id: string }) => s.id)).toEqual(type.params.map((p) => p.id));
      expect(types[i].summary, `${type.id} has a summary`).not.toBe("");
      expect(types[i].category).toBe(categories.find((c) => c.id === type.category)!.title);
    }
    const snow = jsonOf(await t.call("list_layer_types", { types: ["snow"] }));
    const speed = snow[0].settings.find((s: { id: string }) => s.id === "speed");
    expect([speed.min, speed.max]).toEqual([0.02, 0.5]);
  });

  test("sprites: add_layer starts them drifting, and list_layer_types says what Movement does", async () => {
    const { call, project } = await makeTools();
    expect((await call("add_layer", { type: "sprites" })).isError).toBe(false);
    expect(project().layers[1].content.params.movement).toBe("drift");
    expect((await call("add_layer", { type: "sprites", settings: { movement: "travel" } })).isError).toBe(false);
    expect(project().layers[2].content.params.movement).toBe("travel");

    const [info] = jsonOf(await call("list_layer_types", { types: ["sprites"] }));
    const movement = info.settings.find((s: { id: string }) => s.id === "movement");
    expect([movement.default, movement.newLayers]).toEqual(["travel", "drift"]);
    expect(movement.choices[0]).toMatchObject({ id: "drift", motion: { style: "lifetimes", speedSetting: "speed" } });
    expect(movement.choices[0].motion.note).toContain("slow sprites");
    expect(info.motion.style).toBe("continuous");
    expect(info.motion.dependsOn).toContain("movement");
    expect(info.summary).toContain("Drift");
  });

  test("no project open: the start screen", async () => {
    const t = new AssistantTools(new FakeHost());
    const r = await t.call("get_project", {});
    expect(r.isError).toBe(true);
    expect(textOf(r)).toContain("start screen");
  });

  test("layers are added, changed, moved and removed, each one undo step", async () => {
    const { call, project, host } = await makeTools();
    let r = await call("add_layer", { type: "snow", settings: { density: 60, colors: ["#FFFFFF"] }, opacity: 0.7, blend_mode: "screen" });
    expect(r.isError, textOf(r)).toBe(false);
    r = await call("add_layer", { type: "embers", name: "Sparks", seed: 42 });
    expect(r.isError, textOf(r)).toBe(false);
    let p = project();
    expect(p.layers.map((l) => l.content.type.id)).toEqual(["gradient", "snow", "embers"]);
    expect(p.layers[1].content.params.density).toBe(60);
    expect(p.layers[1].content.params.colors).toEqual(["#FFFFFF"]);
    expect([p.layers[1].opacity, p.layers[1].blendMode]).toEqual([0.7, "screen"]);
    expect([p.layers[2].name, p.layers[2].seed]).toEqual(["Sparks", 42]);

    r = await call("update_layer", { layer: "Sparks", settings: { density: 30 }, visible: false });
    expect(r.isError, textOf(r)).toBe(false);
    r = await call("move_layer", { layer: p.layers[2].id, position: 1 });
    expect(r.isError, textOf(r)).toBe(false);
    p = project();
    expect(p.layers.map((l) => l.name)).toEqual(["Background", "Sparks", "Snow"]);
    expect(p.layers[1].content.params.density).toBe(30);
    expect(p.layers[1].isVisible).toBe(false);

    expect((await call("update_layer", { layer: 0, type: "mesh" })).isError).toBe(false);
    expect((await call("remove_layer", { layer: 2 })).isError).toBe(false);
    expect(project().layers.map((l) => l.content.type.id)).toEqual(["mesh", "embers"]);
    expect((await call("add_layer", { type: "snow", position: 1 })).isError).toBe(false);
    expect(project().layers[1].content.type.id).toBe("snow");
    expect(host.steps).toEqual(["MCP: Add Snow", "MCP: Add Sparks", "MCP: Change Sparks", "MCP: Move Sparks",
      "MCP: Change Background", "MCP: Remove Snow", "MCP: Add Snow"]);
    expect((await call("update_layer", { layer: 1, settings: {} })).content[0]).toEqual({ type: "text", text: "Nothing changed: the project already had those values." });
  });

  test("values outside the limits are refused with the reason", async () => {
    const { call, project } = await makeTools();
    const before = project();
    const cases: [string, Record<string, unknown>, string][] = [
      ["add_layer", { type: "snow", settings: { speed: 2 } }, "0.02 to 0.50"],
      ["add_layer", { type: "snow", settings: { colors: [] } }, "1 to 4"],
      ["add_layer", { type: "snow", settings: { colors: ["white"] } }, "hex"],
      ["add_layer", { type: "snow", settings: { sparkle: 1 } }, "density"],
      ["add_layer", { type: "snow", opacity: 1.5 }, "opacity"],
      ["add_layer", { type: "snow", blend_mode: "overlay" }, "screen"],
      ["add_layer", { type: "gradient" }, "only be the background"],
      ["add_layer", { type: "glitter" }, "snow"],
      ["add_layer", { type: "snow", colour: "#FFFFFF" }, "no argument colour"],
      ["update_layer", { layer: 0, settings: { kind: "conic" } }, "\"radial\""],
      ["update_layer", { layer: 0, type: "snow" }, "can't be the background"],
      ["update_layer", { layer: 5 }, "no layer 5"],
      ["remove_layer", { layer: 0 }, "background"],
      ["set_loop", { locked_duration: 90 }, "10 to 60"],
      ["set_loop", { max_duration: 5 }, "10 to 60"],
      ["set_loop", { motion_intensity: 3 }, "0 to 2"],
      ["set_loop", { max_duration: "short" }, "max_duration is a number"],
      ["set_export", { fps: 29 }, "24, 25, 30, 50, 60"],
    ];
    for (const [tool, args, expected] of cases) {
      const r = await call(tool, args);
      expect(r.isError, `${tool} ${JSON.stringify(args)}`).toBe(true);
      expect(textOf(r), `${tool} ${JSON.stringify(args)}`).toContain(expected);
    }
    expect(project()).toBe(before);
  });

  test("speeds the loop solver would push past their limit are refused", async () => {
    const { call, project } = await makeTools();
    expect((await call("add_layer", { type: "snow", settings: { speed: 0.5 } })).isError).toBe(false);
    // At 11 s, snow at its fastest (2 s a frame height) needs 6 cycles: 9% faster.
    const r = await call("set_loop", { locked_duration: 11 });
    expect(r.isError).toBe(true);
    expect(textOf(r)).toContain("fastest allowed");
    expect(project().loop.lockedDuration).toBeUndefined();
    expect((await call("set_loop", { locked_duration: 12 })).isError).toBe(false);
    expect((await call("set_loop", { locked_duration: 5 })).isError).toBe(true);
    expect((await call("set_loop", { locked_duration: null })).isError).toBe(false);
    expect(project().loop.lockedDuration).toBeUndefined();
  });

  test("maximum length and motion intensity", async () => {
    const { call, project } = await makeTools();
    expect((await call("add_layer", { type: "dust" })).isError).toBe(false);
    const r = await call("set_loop", { max_duration: 12, motion_intensity: 0.5 });
    expect(r.isError, textOf(r)).toBe(false);
    let p = project();
    expect([p.loop.maxDuration, p.loop.motionIntensity]).toEqual([12, 0.5]);
    expect(loopPlan(p).duration).toBeLessThanOrEqual(12);
    const got = textOf(await call("get_project"));
    expect(got).toContain("at most 12s");
    expect(got).toContain("motionIntensity");
    expect((await call("set_loop", { max_duration: null })).isError).toBe(false);
    p = project();
    expect(p.loop.maxDuration).toBeUndefined();
    expect(p.loop.motionIntensity).toBe(0.5);
  });

  test("large speed changes from the loop are warned about", async () => {
    const { call } = await makeTools();
    let r = await call("add_layer", { type: "picture", settings: { movement: "pulse", speed: 1.2 } });
    expect(r.isError, textOf(r)).toBe(false);
    r = await call("set_loop", { max_duration: 20 });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain("WARNING");
    expect(textOf(r)).toContain("2.5× as fast");
    expect(textOf(r)).toContain("+150%");
    r = await call("update_layer", { layer: 1, settings: { speed: 2.85 } });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).not.toContain("WARNING");
  });

  test("locked layers are left alone", async () => {
    const { call, project, host } = await makeTools();
    await call("add_layer", { type: "snow" });
    await call("add_layer", { type: "dust" });
    host.userChange((p) => ({ ...p, layers: p.layers.map((l, i) => (i === 1 ? { ...l, isLocked: true } : l)) }));
    const p = project();
    for (const [tool, args] of [["update_layer", { layer: 1, opacity: 0.2 }], ["remove_layer", { layer: 1 }],
      ["move_layer", { layer: 1, position: 2 }]] as [string, Record<string, unknown>][]) {
      const r = await call(tool, args);
      expect(r.isError && textOf(r).includes("locked"), `${tool}: ${textOf(r)}`).toBe(true);
    }
    expect(project()).toBe(p);
    expect((await call("move_layer", { layer: 2, position: 1 })).isError).toBe(false);
    expect(project().layers.map((l) => l.content.type.id)).toEqual(["gradient", "dust", "snow"]);
  });

  test("too bright is refused, but an already bright project can still change", async () => {
    const { call, project, host } = await makeTools({ comfort: true, background: "solid" });
    expect([project().layers[0].opacity, project().layers[0].blendMode]).toEqual([1, "normal"]);
    const r = await call("update_layer", { layer: 0, settings: { colors: ["#F0F0F0"] } });
    expect(r.isError).toBe(true);
    expect(textOf(r)).toContain("too bright");
    expect(isLinked(project().layers[0].content, "colors"), "still following the palette").toBe(true);

    host.userChange((p) => ({ ...p, layers: p.layers.map((l, i) => (i === 0 ? { ...l, content: { ...l.content, params: { ...l.content.params, colors: ["#C0C0C0"] } } } : l)) }));
    const ok = await call("add_layer", { type: "dust", opacity: 0.3 });
    expect(ok.isError, textOf(ok)).toBe(false);
    expect(textOf(ok)).toContain("as it was before");
    expect((await call("update_layer", { layer: 0, settings: { colors: ["#FFFFFF"] } })).isError).toBe(true);
  });

  test("images must be imported first", async () => {
    const { call, project, host } = await makeTools();
    let r = await call("update_layer", { layer: 0, type: "image", settings: { image: "church.png" } });
    expect(r.isError && textOf(r).includes("import_image"), textOf(r)).toBe(true);
    host.other.add("/work/church.png");
    r = await call("import_image", { path: "/work/church.png" });
    expect(r.isError, textOf(r)).toBe(false);
    const name = textOf(r).split("\"")[1];
    r = await call("update_layer", { layer: 0, type: "image", settings: { image: name } });
    expect(r.isError, textOf(r)).toBe(false);
    expect(projectImages(project())).toEqual([name]);
    expect((await call("import_image", { path: "/work/missing.png" })).content[0]).toMatchObject({ text: "No file at /work/missing.png" });
  });

  test("the sprite library: listed, searched and copied in like an image, and flipped", async () => {
    const { call, project, host } = await makeTools();
    const all = JSON.parse(textOf(await call("list_sprites", {}))) as { id: string; fit?: string }[];
    expect(all.length).toBe((await host.librarySprites()).length);
    const sheep = JSON.parse(textOf(await call("list_sprites", { query: "sheep" }))) as { id: string }[];
    expect(sheep.map((s) => s.id)).toContain("sheep");
    expect(JSON.parse(textOf(await call("list_sprites", { category: "scenery" }))).every((s: { fit?: string }) => s.fit === "fill")).toBe(true);
    expect(textOf(await call("list_sprites", { category: "dragons" }))).toContain("No category");
    expect((await call("import_image", { sprite: "unicorn" })).isError).toBe(true);
    expect((await call("import_image", { sprite: "sheep", path: "/work/a.png" })).isError).toBe(true);

    let r = await call("import_image", { sprite: "sheep" });
    expect(r.isError, textOf(r)).toBe(false);
    const name = textOf(r).split("\"")[1];
    expect(name).toMatch(/^sheep-[0-9a-f]{8}\.png$/);
    expect(host.open_!.images).toContain(name);
    r = await call("add_layer", { type: "sprites" });
    expect(textOf(await call("get_project", {}))).toContain("no image chosen for sprite, so this layer isn't drawn");
    expect((await call("remove_layer", { layer: 1 })).isError).toBe(false);
    r = await call("add_layer", { type: "picture", settings: { image: name, flipHorizontal: true } });
    expect(r.isError, textOf(r)).toBe(false);
    expect(projectImages(project())).toEqual([name]);
    expect(JSON.parse(encodeProject(project())).version).toBe(6);
    expect(textOf(await call("import_image", { sprite: "frame-knoll" }))).toContain(`"fit": "fill"`);
  });

  test("save_as copies the project with the images it uses, and opens it", async () => {
    const { call, project, host } = await makeTools();
    const asCreated = project();
    host.open_!.images = ["kept-for-undo-00000000.png"];
    host.other.add("/work/star.png");
    const name = textOf(await call("import_image", { path: "/work/star.png" })).split("\"")[1];
    expect((await call("update_layer", { layer: 0, type: "image", settings: { image: name } })).isError).toBe(false);
    let r = await call("save_as", { path: "/work/Copy.sundayloop" });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain("the copy of Test.sundayloop");
    expect(host.filePath()).toBe("/work/Copy.sundayloop");
    expect(project().name).toBe("Copy");
    expect(host.files.get("/work/Copy.sundayloop")!.images).toEqual([name]);
    // The original's file is as it was: its changes went into the copy, unsaved.
    expect(host.files.get("/work/Test.sundayloop")!.project).toBe(asCreated);
    r = await call("save_as", { path: "/work/Copy.sundayloop" });
    expect(textOf(r)).toContain("already exists");
    r = await call("save_as", { path: "/nowhere/X.sundayloop" });
    expect(textOf(r)).toContain("doesn't exist");
    r = await call("save_as", { path: "/work/Other.sundayloop", open: false });
    expect(textOf(r)).toContain("The original is still open");
    expect(host.files.get("/work/Other.sundayloop")!.project.name).toBe("Other");
    r = await call("save_as", { path: "/work/Other.json" });
    expect(textOf(r)).toContain("should end .sundayloop: projects are .sundayloop files");
    expect(host.filePath()).toBe("/work/Copy.sundayloop");
  });

  test("save writes the open project to its file; an untitled one needs save_as", async () => {
    const { call, project, host } = await makeTools();
    const asCreated = project();
    expect((await call("update_layer", { layer: 0, opacity: 0.9 })).isError).toBe(false);
    // The app doesn't save by itself.
    expect(host.files.get("/work/Test.sundayloop")!.project).toBe(asCreated);
    const r = await call("save");
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toBe("Saved /work/Test.sundayloop.");
    expect(host.files.get("/work/Test.sundayloop")!.project).toBe(project());
    host.open_!.path = null;
    expect(textOf(await call("save"))).toContain("save_as");
  });

  test("get_project shows layers and the plan", async () => {
    const { call } = await makeTools();
    expect((await call("add_layer", { type: "snow", settings: { speed: 0.1 } })).isError).toBe(false);
    const info = jsonOf(await call("get_project"));
    expect(info.layers).toHaveLength(2);
    expect(info.layers[1].settings.speed).toBe(0.1);
    expect(info.layers[1].loop).toContain("2 cycles");
    expect(info.loop.duration).toBe(20);
    expect(info.file).toBe("/work/Test.sundayloop");
    expect(textOf(await call("get_project"))).toMatch(/^\{\n {2}"export" : \{/);
  });

  test("stills, with sample lyrics", async () => {
    const { call, host } = await makeTools();
    let r = await call("render_still", { phases: [0, 0.5], height: 360 });
    expect(r.isError, textOf(r)).toBe(false);
    expect(r.content.filter((c) => c.type === "image")).toHaveLength(2);
    expect(textOf(r)).toContain("Phase 0.5 (10.0s into the 20.0s loop), 640×360:");
    r = await call("render_still", { lyrics: { font: "Avenir Next", size: 72, area: "lowerThird" } });
    expect(textOf(r)).toContain("Sample lyrics (never exported) in Avenir Next at 72 pt, in the lower third, with text-safe dimming off (set_text_safe turns it on).");
    expect(host.stills.at(-1)!.lyrics).toMatchObject({ font: "Avenir Next", sizePx: 36, centreY: 0.77 });
    await call("set_text_safe", { area: "centre", amount: 0.4 });
    r = await call("render_still", { lyrics: true });
    expect(textOf(r)).toContain("in the system font at 65 pt, in the middle, over the text-safe dimming (amount 0.40).");
    r = await call("render_still", { lyrics: { area: "lowerThird" } });
    expect(textOf(r)).toContain(", with no text-safe dimming there.");
    r = await call("render_still", { lyrics: { font: "Comic Papyrus" } });
    expect(r.isError).toBe(true);
    expect(textOf(r)).toContain("Some installed families: Avenir Next");
    expect((await call("render_still", { phases: [0, 0.2, 0.4, 0.6, 0.8] })).isError).toBe(true);
    expect(textOf(await call("render_still", { lyrics: { colour: "red" } }))).toContain("lyrics has no colour");
  });

  test("show_motion and check", async () => {
    const { call } = await makeTools();
    await call("add_layer", { type: "snow" });
    let r = await call("show_motion", { frames: 4 });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toMatch(/^Filmstrip of the whole project: 4 frames/);
    expect(textOf(r)).toContain("Layer 1 (Snow, snow):");
    r = await call("check");
    expect(textOf(r)).toMatch(/^All checks pass\.\nLoop: 20\.00s, 600 frames at 30 fps\./);
    expect(textOf(r)).toContain("Layer 1 (Snow): loops, smooth at the join (step 1.00× the usual)");
  });

  test("export: beside the project by default, and a preview to watch", async () => {
    const { call, host, project } = await makeTools();
    let r = await call("export", {});
    expect(r.isError, textOf(r)).toBe(false);
    expect(host.exported[0].path).toBe("/work/Test 1080p30 20s.mp4");
    expect(textOf(r)).toContain("The file checks pass.");
    r = await call("export", { preview: true });
    expect(host.exported[1].path).toBe("/work/Test preview 20s.mp4");
    expect(host.exported[1].project.export).toEqual({ resolution: "p540", fps: 30, quality: "standard" });
    expect(project().export.resolution).toBe("p1080");
    host.other.add("/work/Test 1080p30 20s.mp4");
    expect(textOf(await call("export", {}))).toContain("set overwrite to true");
    expect(textOf(await call("export", { path: "/work/a.mov" }))).toContain(".mp4");
  });

  test("set_palette recolours layers that follow it", async () => {
    const { call, project } = await makeTools();
    await call("add_layer", { type: "snow" });
    await call("add_layer", { type: "dust", settings: { colors: ["#FFFFFF"] } });
    let r = await call("set_palette", { preset: "advent" });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain("Background, Snow");
    let p = project();
    expect(p.palette).toEqual(palettes.find((x) => x.id === "advent")!.colors);
    expect(isLinked(p.layers[1].content, "colors")).toBe(true);
    expect(isLinked(p.layers[2].content, "colors")).toBe(false);
    r = await call("set_palette", { random: { seed: 7, scheme: "triadic" } });
    expect(r.isError, textOf(r)).toBe(false);
    expect(project().palette).toEqual(randomPalette(7, "triadic"));
    expect((await call("set_palette", { colors: ["#000000", "#111111", "#222222"] })).isError).toBe(false);
    for (const [args, expected] of [[{ colors: ["#000000"] }, "3 to 5"], [{ preset: "tartan" }, "advent"],
      [{ preset: "advent", colors: ["#000000"] }, "exactly one"], [{}, "exactly one"], [{ random: { scheme: "clashing" } }, "triadic"]] as [Record<string, unknown>, string][]) {
      const bad = await call("set_palette", args);
      expect(bad.isError && textOf(bad).includes(expected), `${JSON.stringify(args)}: ${textOf(bad)}`).toBe(true);
    }
    expect((await call("update_layer", { layer: 2, settings: { colors: "palette" } })).isError).toBe(false);
    p = project();
    expect(isLinked(p.layers[2].content, "colors")).toBe(true);
    const info = jsonOf(await call("get_project"));
    expect(info.palette).toHaveLength(3);
    expect(info.layers[2].settings.colors).toBe("palette");
    expect(info.layers[2].coloursFromPalette.colors).toBeDefined();
  });

  test("set_grade checks ranges and brightness", async () => {
    const { call, project } = await makeTools({ comfort: true });
    let r = await call("set_grade", { vignette: 0.5, tint: "#3374B0", tint_amount: 0.2 });
    expect(r.isError, textOf(r)).toBe(false);
    let g = project().grade;
    expect([g.vignette, g.tintAmount, g.tint]).toEqual([0.5, 0.2, "#3374B0"]);
    r = await call("set_grade", { contrast: 2, tint: "blue" });
    expect(r.isError && textOf(r).includes("-0.5 to 0.5") && textOf(r).includes("tint"), textOf(r)).toBe(true);
    expect((await call("set_palette", { colors: ["#707070", "#909090", "#B0B0B0"] })).isError).toBe(false);
    r = await call("set_grade", { reset: true, brightness: 1 });
    expect(r.isError && textOf(r).includes("too bright"), textOf(r)).toBe(true);
    expect((await call("set_grade", { reset: true })).isError).toBe(false);
    g = project().grade;
    expect([g.brightness, g.contrast, g.saturation, g.tintAmount, g.vignette, g.textSafe]).toEqual([0, 0, 0, 0, 0, "off"]);
    expect(textOf(await call("list_palettes"))).toContain("Pentecost");
  });

  test("vignette colour", async () => {
    const { call, project } = await makeTools();
    expect((await call("set_grade", { vignette: 0.6, vignette_color: "#1A0A2E" })).isError).toBe(false);
    expect(project().grade.vignetteColor).toBe("#1A0A2E");
    expect(textOf(await call("get_project"))).toContain("#1A0A2E");
    expect((await call("set_grade", { vignette_color: "palette" })).isError).toBe(false);
    expect(project().grade.vignetteColor).toBe("palette");
    const bad = await call("set_grade", { vignette_color: "purple" });
    expect(bad.isError && textOf(bad).includes("vignette_color")).toBe(true);
    expect((await call("set_grade", { reset: true })).isError).toBe(false);
    expect(project().grade.vignetteColor).toBe("#000000");
  });

  test("text-safe dimming", async () => {
    const { call, project } = await makeTools();
    let r = await call("set_text_safe", { area: "lowerThird", amount: 0.6 });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain("lower third");
    expect([project().grade.textSafe, project().grade.textSafeAmount]).toEqual(["lowerThird", 0.6]);
    expect(textOf(await call("set_text_safe", { amount: 2 }))).toBe("amount must be from 0 to 1; got 2.0");
    expect((await call("set_text_safe", { area: "top" })).isError).toBe(true);
    r = await call("set_text_safe", { area: "off" });
    expect(textOf(r)).toContain("off");
    expect(jsonOf(await call("get_project")).grade.textSafe).toBe("off");
  });

  test("a change made in the app meanwhile isn't overwritten", async () => {
    const { t, host, project } = await makeTools({ comfort: true });
    const slow = host.comfort.bind(host);
    host.comfort = async (p) => { host.userChange((q) => ({ ...q, name: "Renamed by the user" })); host.comfort = slow; return slow(p); };
    const r = await t.call("add_layer", { type: "snow" });
    expect(r.isError).toBe(true);
    expect(textOf(r)).toContain("changed while this was being checked");
    expect(project().name).toBe("Renamed by the user");
    expect(project().layers).toHaveLength(1);
  });
});

describe("palettes, presets and randomise", () => {
  const tools = () => {
    const host = new FakeHost();
    const t = new AssistantTools(host);
    t.checksComfort = false;
    return { host, t, call: (n: string, a: Record<string, unknown> = {}) => t.call(n, a) };
  };

  test("saved palettes and new projects", async () => {
    const { call, host } = tools();
    const brand = ["#140A1E", "#3A1E4A", "#B8862E", "#F4E6C8"];
    let r = await call("save_palette", { name: "CCD Christmas 2026", colors: brand, for_new_projects: true });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain("New projects start with it.");
    const list = jsonOf(await call("list_palettes"));
    const mine = list.palettes.find((p: { name: string }) => p.name === "CCD Christmas 2026");
    expect(mine.group).toBe("Yours");
    expect(mine.colors).toHaveLength(4);
    expect(list.newProjectsStartWith).toBe("user/CCD Christmas 2026");
    r = await call("create_project", { path: "/work/New.sundayloop" });
    expect(r.isError, textOf(r)).toBe(false);
    expect(host.project().palette).toEqual(brand);
    expect((await call("set_palette", { preset: "Advent" })).isError).toBe(false);
    expect(host.project().palette).toEqual(palettes.find((x) => x.id === "advent")!.colors);
    expect((await call("set_palette", { preset: "ccd christmas 2026" })).isError).toBe(false);
    expect(host.project().palette).toEqual(brand);
    expect((await call("save_palette", { name: "Copy" })).isError).toBe(false);
    expect(textOf(await call("save_palette", { name: "Copy" }))).toContain("replace");
    expect((await call("save_palette", { name: "Copy", replace: true })).isError).toBe(false);
    expect((await call("save_palette", { name: "advent" })).isError).toBe(true);
    expect((await call("save_palette", { name: "Two", colors: ["#000000", "#FFFFFF"] })).isError).toBe(true);
    expect(textOf(await call("set_palette", { preset: "Nope" }))).toContain("user/Copy");
  });

  test("create from a preset, and save your own", async () => {
    const { call, host } = tools();
    const list = jsonOf(await call("list_presets"));
    expect(list.builtIn).toHaveLength(builtInPresets.length);
    expect(list.yours).toEqual([]);

    let r = await call("create_project", { path: "/work/A.sundayloop", preset: "golden-bokeh" });
    expect(r.isError, textOf(r)).toBe(false);
    let p = host.project();
    expect(p.name).toBe("A");
    expect(p.layers.map((l) => l.content.type.id)).toEqual(["gradient", "bokeh", "dust"]);
    expect(p.palette).toEqual(palettes.find((x) => x.id === "midnight-gold")!.colors);
    expect(p.export.fps, "a built-in preset starts at 30 fps").toBe(30);
    r = await call("create_project", { path: "/work/B.sundayloop", preset: "neon" });
    expect(r.isError && textOf(r).includes("golden-bokeh")).toBe(true);
    r = await call("create_project", { path: "/work/B.sundayloop", preset: "golden-bokeh", background: "mesh" });
    expect(r.isError && textOf(r).includes("not both")).toBe(true);
    r = await call("create_project", { path: "/work/A.sundayloop" });
    expect(textOf(r)).toContain("already exists; open it with open_project");
    r = await call("create_project", { path: "/work/A.txt" });
    expect(textOf(r)).toContain("should end .sundayloop");
    r = await call("create_project", { path: "/work/A.json" });
    expect(textOf(r)).toContain("should end .sundayloop: projects are .sundayloop files");
    expect(textOf(await call("open_project", { path: "/work/A.json" }))).toContain("A.json isn't a SundayLoops project: projects are .sundayloop files");

    expect((await call("save_preset", { name: "Soft lights", layer: "Bokeh" })).isError).toBe(false);
    expect(textOf(await call("save_preset", { name: "Soft lights", layer: "Bokeh" }))).toContain("replace");
    expect((await call("save_preset", { name: "x", layer: 0 })).isError).toBe(true);
    expect((await call("set_export", { fps: 50 })).isError).toBe(false);
    expect((await call("save_preset", { name: "My bokeh" })).isError).toBe(false);
    const yours = jsonOf(await call("list_presets")).yours.map((x: { id: string }) => x.id);
    expect(yours.sort()).toEqual(["user/layer/Soft lights", "user/project/My bokeh"]);

    // A's export setting isn't saved: refused before anything is written, so no stray file with only the starting design.
    r = await call("create_project", { path: "/work/C.sundayloop", preset: "user/project/My bokeh" });
    expect(r.isError && textOf(r).includes("has unsaved changes. Save them with save")).toBe(true);
    expect(host.files.has("/work/C.sundayloop")).toBe(false);
    expect((await call("save")).isError).toBe(false);
    r = await call("create_project", { path: "/work/C.sundayloop", preset: "user/project/My bokeh" });
    expect(r.isError, textOf(r)).toBe(false);
    expect(host.project().layers.map((l) => l.content.params)).toEqual(p.layers.map((l) => l.content.params));
    expect(host.project().export.fps, "your own preset keeps its frame rate").toBe(50);
    r = await call("add_layer", { preset: "user/layer/Soft lights", opacity: 0.3 });
    expect(r.isError, textOf(r)).toBe(false);
    p = host.project();
    expect([p.layers.at(-1)!.name, p.layers.at(-1)!.opacity]).toEqual(["Soft lights", 0.3]);
    expect(p.layers.at(-1)!.content.params).toEqual(p.layers[1].content.params);
    expect(textOf(await call("add_layer", { preset: "golden-bokeh" }))).toContain("project preset");
    expect((await call("add_layer", { preset: "user/layer/Soft lights", type: "snow" })).isError).toBe(true);
  });

  test("randomise is reproducible and respects locks", async () => {
    const { call, host, t } = tools();
    t.checksComfort = true;
    expect((await call("create_project", { path: "/work/R.sundayloop", preset: "midnight-silk" })).isError).toBe(false);
    host.userChange((p) => ({ ...p, layers: p.layers.map((l, i) => (i === 1 ? { ...l, isLocked: true } : l)) }));
    const locked = host.project();

    let r = await call("randomise", { strength: "balanced", seed: 77 });
    expect(r.isError, textOf(r)).toBe(false);
    expect(textOf(r)).toContain(`Left locked layers alone: ${locked.layers[1].name}`);
    const after = host.project();
    expect(after.layers[1]).toBe(locked.layers[1]);
    expect(encodeProject(after)).not.toBe(encodeProject(locked));
    const seed = Number(textOf(r).split("seed ")[1].match(/^\d+/)![0]);
    expect(encodeProject(after)).toBe(encodeProject(variation(locked, seed, "balanced")));

    r = await call("randomise", { layer: 1 });
    expect(r.isError && textOf(r).includes("locked")).toBe(true);
    r = await call("randomise", { layer: 2, strength: "bold" });
    expect(r.isError, textOf(r)).toBe(false);
    const one = host.project();
    expect(one.palette).toEqual(after.palette);
    expect(one.layers[0]).toBe(after.layers[0]);
    expect(encodeProject({ ...one, layers: [one.layers[2]] })).not.toBe(encodeProject({ ...after, layers: [after.layers[2]] }));
    expect((await call("randomise", { strength: "wild" })).isError).toBe(true);
  });
});

describe("the preview while the assistant works", () => {
  test("the heavy tools hold the preview, and always let it go", async () => {
    const { call, host } = await makeTools();
    const held: string[] = [];
    let holding = 0;
    host.holdPreview = (reason: string) => { held.push(reason); holding++; return () => { holding--; }; };
    await call("render_still", {});
    await call("check", {});
    await call("show_motion", {});
    await call("add_layer", { type: "snow" });                 // an ordinary change: the preview shows it live
    await call("get_project", {});
    expect((await call("render_still", { phases: [2] })).isError).toBe(true);    // refused: still released
    expect(held).toEqual(["Rendering stills", "Checking", "Measuring motion", "Rendering stills"]);
    expect(holding).toBe(0);
  });
});

describe("the tools' end of the protocol", () => {
  test("after a failed create, calls sent before it could be seen are ignored, and say so", async () => {
    const host = new FakeHost();
    const t = new AssistantTools(host);
    t.checksComfort = false;
    await t.call("create_project", { path: "/work/Old.sundayloop" });
    await t.call("add_layer", { type: "snow" });             // unsaved changes: the next create is refused
    const layers = () => host.project().layers.length;
    const before = layers();
    let clock = 0;
    const sent: { id: number; result: ToolResult }[] = [];
    const server = new AssistantServer(t, async (_conn, line) => { sent.push(JSON.parse(line)); }, () => clock);
    const call = (conn: number, id: number, name: string, args: unknown = {}) =>
      server.receive(conn, JSON.stringify({ jsonrpc: "2.0", id, method: "tools/call", params: { name, arguments: args } }));
    const reply = (id: number) => textOf(sent.find((m) => m.id === id)!.result);

    // One turn: sent together, all arriving before the refusal goes back.
    call(1, 1, "create_project", { path: "/work/New.sundayloop" });
    call(1, 2, "add_layer", { type: "embers" });
    call(1, 3, "list_layer_types", { types: ["snow"] });
    call(1, 4, "set_grade", { vignette: 0.3 });
    await server.idle();
    expect(reply(1)).toContain("has unsaved changes");
    expect(reply(1)).toContain("The open project is still Old.sundayloop. The other tools still work on it.");
    expect(host.files.has("/work/New.sundayloop")).toBe(false);
    expect(reply(2)).toBe("Ignored: add_layer wasn't run, because the create_project before it failed (The open project, /work/Old.sundayloop, "
      + "has unsaved changes. Save them with save, keep them in a copy with save_as, or ask the user, before opening another project) and this call "
      + "was sent before that could be seen. The open project is still Old.sundayloop. Nothing was changed. Deal with the create_project first, "
      + "then send this call again if it's still wanted.");
    expect(reply(3)).toContain("\"snow\"");                 // a listing still runs, and ends the turn's ignoring
    expect(layers()).toBe(before);

    // A client that sends the turn's calls one at a time, each as the last reply arrives.
    call(1, 5, "create_project", { path: "/work/New.sundayloop" });
    await server.idle();
    clock += 20;
    call(1, 6, "add_layer", { type: "embers" });
    await server.idle();
    clock += 20;
    call(1, 7, "remove_layer", { layer: 1 });
    await server.idle();
    expect(reply(6)).toMatch(/^Ignored: add_layer/);
    expect(reply(7)).toMatch(/^Ignored: remove_layer/);
    expect(layers()).toBe(before);

    // Claude's next turn, after reading the refusal: run as usual.
    clock += 3000;
    call(1, 8, "add_layer", { type: "embers" });
    await server.idle();
    expect(reply(8)).toMatch(/^Added/);
    expect(layers()).toBe(before + 1);

    // Another session isn't affected by this one's failure.
    call(1, 9, "open_project", { path: "/work/Nowhere.sundayloop" });
    call(2, 10, "get_project");
    call(1, 11, "get_project");
    await server.idle();
    expect(reply(9)).toBe("No file at /work/Nowhere.sundayloop\nThe open project is still Old.sundayloop. The other tools still work on it.");
    expect(reply(10)).toContain("\"name\" : \"Old\"");
    expect(reply(11)).toMatch(/^Ignored: get_project wasn't run, because the open_project before it failed \(No file at \/work\/Nowhere.sundayloop\)/);
  });

  test("calls run one at a time, with progress, and a cancelled call still gets a reply", async () => {
    const host = new FakeHost();
    const t = new AssistantTools(host);
    t.checksComfort = false;
    await t.call("create_project", { path: "/work/P.sundayloop" });
    const sent: [number, unknown][] = [];
    const server = new AssistantServer(t, async (conn, line) => { sent.push([conn, JSON.parse(line)]); });
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    host.exportMovie = async (_p, path, ctx) => {
      ctx.progress(0.5, "Exporting: 50%");
      await gate;
      return { seconds: 2, summary: ctx.isCancelled() ? "cancelled" : "ok", ok: !ctx.isCancelled() };
    };
    const call = (id: number, name: string, args: unknown = {}) =>
      JSON.stringify({ jsonrpc: "2.0", id, method: "tools/call", params: { name, arguments: args, _meta: { progressToken: `t${id}` } } });
    server.receive(1, call(1, "export", { path: "/work/a.mp4" }));
    server.receive(1, call(2, "get_project"));
    await new Promise((r) => setTimeout(r, 10));
    expect(sent).toEqual([[1, { jsonrpc: "2.0", method: "notifications/progress", params: { progressToken: "t1", progress: 0.5, total: 1, message: "Exporting: 50%" } }]]);
    server.receive(1, JSON.stringify({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: 1 } }));
    release();
    await server.idle();
    const replies = sent.slice(1).map(([, m]) => m as { id: number; result: ToolResult });
    expect(replies.map((m) => m.id)).toEqual([1, 2]);
    expect(textOf(replies[0].result)).toContain("cancelled");
    expect(textOf(replies[1].result)).toContain("\"name\" : \"P\"");

    // The relay asks for the app's tools, to catch up if the app is newer: exactly its built-in copy's when they're the same.
    server.receive(2, JSON.stringify({ jsonrpc: "2.0", id: 9, method: "tools/list" }));
    expect(sent.at(-1)).toEqual([2, { jsonrpc: "2.0", id: 9, result: { tools: JSON.parse(relayTools()).tools } }]);
    server.receive(2, JSON.stringify({ jsonrpc: "2.0", id: 10, method: "resources/list" }));
    server.receive(2, "not json");
    await server.idle();
    expect(sent.slice(-2).map(([, m]) => (m as { error: { code: number } }).error.code)).toEqual([-32601, -32700]);
    expect(cformat("%@ moves %@ (%+.0f%%)", "Snow", "2.5× as fast", 150)).toBe("Snow moves 2.5× as fast (+150%)");
  });
});
