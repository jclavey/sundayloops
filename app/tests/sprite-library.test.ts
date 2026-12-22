// The built-in sprite library (public/sprite-library) and the picker's
// copying, and the Flip settings of Picture and Sprites.

import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { findType } from "../src/core/declarations";
import { decodeProject, encodeProject } from "../src/core/file";
import { newLayer, newProject, type Project } from "../src/core/project";
import { variation } from "../src/core/randomiser";
import { buildScene } from "../src/core/scene";
import { loopPlan } from "../src/core/solver";
import { displayName } from "../src/files/assets";
import { copySprite, librarySections, spriteMatches, thumbnailFile, type CopyIO, type LibrarySprite } from "../src/files/spriteLibrary";
import { maxPixels } from "../src/files/importImage";

const publicDir = join(__dirname, "../public");
const library = JSON.parse(readFileSync(join(publicDir, "sprite-library/index.json"), "utf8")) as { licence: string; sprites: LibrarySprite[] };
const sprites = library.sprites;
const pngSize = (bytes: Buffer) => ({ width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) });

describe("the library as shipped", () => {
  test("every sprite has its PNG and thumbnail, white on transparent PNGs Import… would take unchanged", () => {
    const wrong: string[] = [];
    for (const s of sprites) {
      const file = join(publicDir, "sprite-library", s.file);
      const thumb = join(publicDir, "sprite-library", thumbnailFile(s));
      if (!existsSync(file)) { wrong.push(`${s.id}: no ${s.file}`); continue; }
      if (!existsSync(thumb)) wrong.push(`${s.id}: no thumbnail`);
      const bytes = readFileSync(file);
      if (bytes.subarray(1, 4).toString() !== "PNG") wrong.push(`${s.id}: not a PNG`);
      const { width, height } = pngSize(bytes);
      if (Math.max(width, height) > maxPixels) wrong.push(`${s.id}: ${width}×${height}, over ${maxPixels}`);
      if (bytes[25] !== 6) wrong.push(`${s.id}: not RGBA`);
    }
    expect(wrong).toEqual([]);
  });

  test("bundled once, as a resource, and left out of the page each architecture embeds", () => {
    const conf = JSON.parse(readFileSync(join(__dirname, "../src-tauri/tauri.conf.json"), "utf8"));
    expect(conf.bundle.resources["../public/sprite-library/"]).toBe("sprite-library/");
    expect(readFileSync(join(__dirname, "../vite.config.ts"), "utf8")).toMatch(/rmSync\(join\(options\.dir!, 'sprite-library'\)/);
    expect(readFileSync(join(__dirname, "../scripts/build-windows.sh"), "utf8")).toContain(`cp -R public/sprite-library "$out/app/sprite-library"`);
  });

  test("ids are unique, and the index says what the picker needs", () => {
    expect(new Set(sprites.map((s) => s.id)).size).toBe(sprites.length);
    for (const s of sprites) {
      expect(s.name.length, s.id).toBeGreaterThan(0);
      expect(s.layers.length, s.id).toBeGreaterThan(0);
      expect(s.layers.every((l) => l === "sprites" || l === "picture"), s.id).toBe(true);
      expect(s.fit === undefined || s.fit === "fill", s.id).toBe(true);
    }
    expect(library.licence).toContain("CC0");
    expect(existsSync(join(publicDir, "sprite-library/LICENCE.md"))).toBe(true);
  });
});

describe("the picker", () => {
  test("shows every sprite once, by category, nativity first", () => {
    const sections = librarySections(sprites);
    expect(sections[0].id).toBe("nativity");
    expect(sections.flatMap((s) => s.sprites).length).toBe(sprites.length);
  });

  test("searches names, tags and categories by the start of their words", () => {
    const ids = (q: string) => sprites.filter((s) => spriteMatches(s, q)).map((s) => s.id);
    expect(ids("sheep")).toContain("sheep");
    expect(ids("SHE")).toContain("sheep");
    expect(ids("good fri")).toContain("cross");
    expect(ids("christmas star")).toContain("star-bethlehem");
    expect(ids("nativity").length).toBe(sprites.filter((s) => s.category === "nativity").length);
    expect(ids("zzz")).toEqual([]);
    expect(librarySections(sprites, "snowflake").map((s) => s.id)).toEqual(["winter"]);
  });
});

/** The project's assets folder, in memory, and the app's library from disk. */
function memoryIO() {
  const assets = new Map<string, ArrayBuffer>();
  const io: CopyIO = {
    async fetchSprite(s) { const b = readFileSync(join(publicDir, "sprite-library", s.file)); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength); },
    async assetNames() { return [...assets.keys()]; },
    async readAsset(name) { return assets.get(name) ?? null; },
    async writeAsset(name, bytes) { assets.set(name, bytes); },
  };
  return { assets, io };
}

describe("copying a sprite into the project", () => {
  const sheep = sprites.find((s) => s.id === "sheep")!;

  test("lands in its assets as Import… leaves an image: the PNG unchanged, named like an import", async () => {
    const { assets, io } = memoryIO();
    const name = await copySprite(sheep, io);
    expect(name).toMatch(/^sheep-[0-9a-f]{8}\.png$/);
    expect(displayName(name)).toBe("sheep.png");
    expect(Buffer.from(assets.get(name)!).equals(readFileSync(join(publicDir, "sprite-library", sheep.file)))).toBe(true);
  });

  test("picking it again uses the copy already there; a different file with its name doesn't count", async () => {
    const { assets, io } = memoryIO();
    assets.set("sheep-00000000.png", new ArrayBuffer(8));   // the user's own sheep, imported
    const first = await copySprite(sheep, io);
    expect(first).not.toBe("sheep-00000000.png");
    expect(await copySprite(sheep, io)).toBe(first);
    expect(assets.size).toBe(2);
    await copySprite(sprites.find((s) => s.id === "lamb")!, io);
    expect(assets.size).toBe(3);
  });

  test("a project using one names only its own asset, and the file version doesn't change", async () => {
    const { io } = memoryIO();
    const name = await copySprite(sheep, io);
    const picture = newLayer(findType("picture")!);
    const p = newProject("Sheep", [newLayer(findType("gradient")!), { ...picture, content: { ...picture.content, params: { ...picture.content.params, image: name } } }]);
    const json = encodeProject(p);
    expect(json).not.toContain("sprite-library");
    expect(JSON.parse(json).version).toBe(4);
    expect(decodeProject(json).layers[1].content.params.image).toBe(name);
  });
});

describe("Flip", () => {
  const withFlip = (typeId: string, settings: Record<string, boolean | string>): Project => {
    const l = newLayer(findType(typeId)!);
    return newProject("Flip", [newLayer(findType("gradient")!), { ...l, content: { ...l.content, params: { ...l.content.params, ...settings } } }]);
  };

  test.each(["picture", "sprites"])("%s: off by default and not written then, so older files save as they were", (typeId) => {
    // As an older file has it: new Sprites drift, which is itself version 6 (see the Movement tests).
    const p = withFlip(typeId, typeId === "sprites" ? { movement: "travel" } : {});
    expect(p.layers[1].content.params.flipHorizontal).toBe(false);
    expect(p.layers[1].content.params.flipVertical).toBe(false);
    const json = encodeProject(p);
    expect(json).not.toContain("flip");
    expect(JSON.parse(json).version).toBe(4);
  });

  test.each(["picture", "sprites"])("%s: on, it's written as version 6, which older apps refuse rather than show unflipped", (typeId) => {
    for (const settings of [{ flipHorizontal: true }, { flipVertical: true }]) {
      const json = encodeProject(withFlip(typeId, settings));
      expect(JSON.parse(json).version).toBe(6);
      const back = decodeProject(json);
      expect(back.layers[1].content.params).toMatchObject({ flipHorizontal: false, flipVertical: false, ...settings });
    }
  });

  test("the kernels get it as 1 or 0", () => {
    const p = withFlip("picture", { flipHorizontal: true });
    p.layers[1].content.params.image = "sheep-1a2b3c4d.png";
    const values = buildScene(p, loopPlan(p)).layers[1].values;
    expect(values.flipHorizontal).toBe(1);
    expect(values.flipVertical).toBe(0);
  });

  test("Randomise never flips (lettering would read backwards, figures stand on their heads)", () => {
    const p = withFlip("picture", {});
    const q = withFlip("sprites", { flipHorizontal: true });
    for (let seed = 1; seed <= 200; seed++) {
      expect(variation(p, seed, "bold").layers[1].content.params.flipHorizontal).toBe(false);
      expect(variation(p, seed, "bold").layers[1].content.params.flipVertical).toBe(false);
      expect(variation(q, seed, "bold").layers[1].content.params.flipHorizontal).toBe(true);
    }
  });
});
