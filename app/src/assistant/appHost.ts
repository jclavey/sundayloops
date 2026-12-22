// The assistant's tools in the running app (AppModel+Assistant.swift): they
// work on the project open in the window, each change one named undo step
// ("MCP: Add Snow") shown at once in the preview, and their rendering runs
// on the app's GPU device with its own renderer, so it never disturbs the
// preview's. Started once the window is ready (`startAssistant`), which opens
// the socket the relay (`SundayLoops --mcp`) connects to.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { encodeProject } from "../core/file";
import { commonLyricsFonts, lyricsLayout } from "../core/lyrics";
import { paletteFromImage } from "../core/palettes";
import { loopPlan } from "../core/solver";
import { comfortCheck } from "../checks/comfort";
import { loopCheck } from "../checks/loopCheck";
import { measureMotion } from "../checks/motion";
import { showProject } from "../checks/render";
import { safeVariations } from "../checks/safeRandomiser";
import type { AppState } from "../editor/app.svelte";
import { isInstalled } from "../editor/lyricsFonts";
import { forgetThumbs } from "../editor/thumbs";
import { summary } from "../export/verify";
import { folderAssets, type AssetSource } from "../files/assets";
import { keptRenderer, type Renderer } from "../render/renderer";
import { fileThumbnailSize, thumbnailPNG, toBytes } from "../render/thumbnails";
import { changedMeanwhile, ToolError } from "./describe";
import { librarySprites } from "../files/spriteLibrary";
import { AssistantServer } from "./server";
import { AssistantTools, type Host, type Lyrics, type ToolContext } from "./tools";

/** Starts listening for the assistant. Returns why it can't, if it can't (another copy is listening). */
export async function startAssistant(app: AppState): Promise<string | undefined> {
  const tools = new AssistantTools(appHost(app));
  const server = new AssistantServer(tools, (conn, line) => invoke("assistant_send", { conn, line }));
  await listen<{ conn: number; line: string }>("assistant-message", (e) => server.receive(e.payload.conn, e.payload.line));
  await listen<number>("assistant-closed", (e) => server.closed(e.payload));
  try {
    await invoke<string>("assistant_listen");
    return undefined;
  } catch (e) {
    console.warn(`AI assistant control is off: ${e}`);
    return String(e);
  }
}

/** The tools' own renderer (32-bit float, so frames read back exactly), made when first needed. */
const gpu = keptRenderer("rgba32float");

const base64 = async (blob: Blob) => {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
};

/** The assets of another project or preset file (its images, for a thumbnail). */
async function assetsOf(projectPath: string): Promise<AssetSource> {
  return folderAssets(await invoke<string>("project_assets", { path: projectPath }));
}

/** The sample lyrics, drawn as the window's overlay draws them (SampleLyrics.svelte). */
function drawLyrics(ctx: OffscreenCanvasRenderingContext2D, l: Lyrics, width: number, height: number) {
  ctx.save();
  ctx.font = `600 ${l.sizePx}px ${l.font ? `"${l.font}", ` : ""}system-ui, -apple-system, "Segoe UI", sans-serif`;
  ctx.fillStyle = "#fff";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.shadowColor = "rgba(0, 0, 0, 0.6)";
  ctx.shadowOffsetY = height * 0.003;
  ctx.shadowBlur = height * 0.012;
  const maxWidth = width * lyricsLayout.maxWidth;
  const lines: string[] = [];
  for (const para of l.text.split("\n")) {
    let line = "";
    for (const word of para.split(/\s+/).filter(Boolean)) {
      const tryLine = line ? `${line} ${word}` : word;
      if (line && ctx.measureText(tryLine).width > maxWidth) { lines.push(line); line = word; } else line = tryLine;
    }
    lines.push(line);
  }
  const step = l.sizePx * 1.2 + height * lyricsLayout.lineSpacing;
  const top = l.centreY * height - ((lines.length - 1) * step) / 2;
  lines.forEach((s, i) => ctx.fillText(s, width / 2, top + i * step));
  ctx.restore();
}

function appHost(app: AppState): Host {
  const editor = app.editor;
  const doc = () => {
    if (!app.doc) throw new ToolError("The app isn't ready yet: try again in a moment.");
    return app.doc;
  };
  const assets = () => editor.assets;

  const pixels = async (r: Renderer, phase: number, width: number, height: number) =>
    new ImageData(toBytes(await r.readPixels(phase, width, height), width, height), width, height);

  return {
    hasProject: () => app.doc?.hasSession ?? false,
    project: () => editor.project,
    filePath: () => doc().path,
    storePath: () => doc().path ?? doc().untitled,
    imageNames: () => editor.assets.list(),

    commit(after, before, action) {
      if (editor.project !== before) throw changedMeanwhile;
      const had = new Set(before.layers.map((l) => l.id));
      editor.replaceProject(after, `MCP: ${action}`);
      // A layer it adds is selected.
      const added = after.layers.findLast((l) => !had.has(l.id));
      if (added) editor.selected = added.id;
    },

    async importImage(src) { return doc().importImageFrom(src); },
    librarySprites: () => librarySprites(),
    async importLibrarySprite(sprite) { return doc().copyLibrarySprite(sprite); },

    replaceProblem: () => doc().replaceProblem(),
    holdPreview: (reason) => app.preview?.hold(reason) ?? (() => {}),

    async open(path, copyOf) {
      const e = await doc().openForAssistant(path, copyOf);
      if (e) throw new ToolError(e);
    },

    async save() {
      const d = doc();
      await d.write();
      if (d.error) throw new ToolError([d.error.text, d.error.details].filter(Boolean).join("\n"));
    },

    async writeProject(path, p, assetsFrom, onlyUsed) {
      const json = encodeProject(p);
      const used = p.layers.flatMap((l) => l.content.type.params.flatMap((s) => {
        const v = l.content.params[s.id];
        return s.type.kind === "image" && typeof v === "string" && v ? [v] : [];
      }));
      const pictureAssets = assetsFrom && assetsFrom !== doc().path && assetsFrom !== doc().untitled ? await assetsOf(assetsFrom) : assets();
      let thumbnail: number[] | null = null;
      try { thumbnail = [...new Uint8Array(await (await thumbnailPNG(p, pictureAssets, fileThumbnailSize)).arrayBuffer())]; } catch { /* saved without one */ }
      await invoke("save_project", { path, json, assetsFrom, used, thumbnail, onlyUsed: onlyUsed ?? false });
    },

    async bringImages(fromProject, names) {
      const { assets: from } = await invoke<{ assets: string }>("read_project", { path: fromProject });
      await invoke("bring_images", { fromAssets: from, toProject: doc().path ?? doc().untitled, names });
      await editor.refreshAssets();
    },

    pathInfo: (path) => invoke<{ exists: boolean; folderExists: boolean }>("assistant_path", { path }),
    allowBeside: (project, fileName) => invoke<string>("allow_beside", { project, fileName }),

    get palettes() { return app.palettes; },
    get presets() { return app.presets; },
    storesChanged() { forgetThumbs("preset:user/"); void app.refreshUserStores(); },

    async comfort(p) { return comfortCheck(await gpu(), p, loopPlan(p), assets()); },
    async loopCheck(p, plan) { return loopCheck(await gpu(), p, plan, assets()); },
    async motion(p, plan) { return measureMotion(await gpu(), p, plan, assets()); },
    async variation(p, strength, scope, seed) {
      const found = await safeVariations(p, { count: 1, strength, scope, seed, renderer: await gpu(), assets: assets() });
      return found[0];
    },
    async thumbnail(p) {
      try { return new Uint8Array(await (await thumbnailPNG(p, assets())).arrayBuffer()); } catch { return undefined; }
    },

    async stillPNG(p, plan, phase, width, height, lyrics) {
      const r = await gpu();
      await showProject(r, p, plan, assets());
      const canvas = new OffscreenCanvas(width, height);
      const ctx = canvas.getContext("2d")!;
      ctx.putImageData(await pixels(r, phase, width, height), 0, 0);
      if (lyrics) drawLyrics(ctx, lyrics, width, height);
      return base64(await canvas.convertToBlob({ type: "image/png" }));
    },

    async filmstripPNG(p, plan, frames, tileWidth, tileHeight, columns) {
      const r = await gpu();
      await showProject(r, p, plan, assets());
      const gap = 4, rows = Math.ceil(frames.length / columns);
      const canvas = new OffscreenCanvas(columns * tileWidth + (columns - 1) * gap, rows * tileHeight + (rows - 1) * gap);
      const ctx = canvas.getContext("2d")!;
      ctx.fillStyle = "#000";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      for (const [k, f] of frames.entries()) {
        const x = (k % columns) * (tileWidth + gap), y = Math.trunc(k / columns) * (tileHeight + gap);
        ctx.putImageData(await pixels(r, f.frame / plan.frameCount, tileWidth, tileHeight), x, y);
        const size = Math.max(11, Math.round(tileHeight * 0.08));
        ctx.font = `600 ${size}px system-ui, -apple-system, "Segoe UI", sans-serif`;
        ctx.textBaseline = "top";
        ctx.fillStyle = "rgba(0, 0, 0, 0.6)";
        ctx.fillRect(x, y, ctx.measureText(f.label).width + size, size * 1.6);
        ctx.fillStyle = "#fff";
        ctx.fillText(f.label, x + size / 2, y + size * 0.3);
      }
      return base64(await canvas.convertToBlob({ type: "image/png" }));
    },

    async exportMovie(p, path, ctx: ToolContext) {
      const exporter = app.exporter;
      if (exporter.busy) throw new ToolError("An export is already running in the app; wait for it to finish, then try again.");
      let last = 0;
      const watch = setInterval(() => {
        if (ctx.isCancelled()) exporter.cancel();
        const r = exporter.running;
        if (r && r.stage === "export" && r.total > 0 && performance.now() - last > 1000) {
          last = performance.now();
          const f = r.frame / r.total;
          ctx.progress(f, `Exporting: ${Math.round(f * 100)}%`);
        }
      }, 200);
      // Shown in the export sheet while it runs, with its own settings, so the person sees the progress and can cancel it.
      // The outcome is the tool's to report: the sheet closes after (unless the person had it open already).
      const opened = !app.showExport;
      app.showExport = true;
      try {
        const done = await exporter.run(path, { project: p, by: "assistant" });
        if (!done) throw new ToolError(exporter.cancelled ? "Export cancelled" : exporter.error ? [exporter.error.text, exporter.error.details].filter(Boolean).join("\n") : "Export failed");
        const v = done.verdict;
        return {
          seconds: done.result.seconds,
          summary: done.report ? summary(done.report) : done.checkError,
          ok: v !== null && v.sizeAndTimingOK && v.joinOK,
        };
      } finally {
        clearInterval(watch);
        exporter.forget();
        if (opened) app.showExport = false;
      }
    },

    async paletteFromImage(path) {
      return paletteFromImage(new Blob([await invoke<ArrayBuffer>("read_file", { path })]));
    },
    fontInstalled: (family) => isInstalled(family),
    someFonts: () => commonLyricsFonts.filter(isInstalled),
  };
}
