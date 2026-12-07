<script lang="ts">
  // The app-shell spike's editor (steps 3 to 5). Layer list on the left,
  // the live preview in the middle, settings on the right; File and Edit as
  // native menus in Tauri (keyboard shortcuts in a plain browser).
  import { onMount } from "svelte";
  import { Editor } from "./editor/editor.svelte";
  import LayerList from "./editor/LayerList.svelte";
  import LayerSettings from "./editor/LayerSettings.svelte";
  import ProjectSettings from "./editor/ProjectSettings.svelte";
  import { installMenus } from "./editor/menus.svelte";
  import { Document } from "./files/document";
  import { tauri } from "./files/assets";
  import { dragTest } from "./editor/dragtest";
  import { newLayer, newProject } from "./core/project";
  import { findType } from "./core/declarations";
  import { Renderer } from "./render/renderer";
  import { Preview, type PreviewStats } from "./render/preview";
  import { ExportCancelled, exportProject, type ExportResult } from "./export/export";

  /** Scripted drags to run and save, then quit (SPIKE_RUN=editor). */
  let { autoTests = [] as { test: string; height: number }[], fileCheck = "", exportCheck = "", save = async (_n: string, _d: unknown) => {}, done = () => {} } = $props();

  const editor = new Editor(newProject("Untitled", [newLayer(findType("gradient")!, { followingPalette: true })]));
  let canvas: HTMLCanvasElement;
  let stats = $state<PreviewStats | null>(null);
  let error = $state("");
  let playing = $state(true);
  let previewHeight = $state(540);
  let preview: Preview | undefined;
  let exporting = $state<{ frame: number; total: number; abort: AbortController } | null>(null);
  let exported = $state<{ path: string; result: ExportResult } | null>(null);

  /** Exports the project to an MP4, asking where unless given a path. */
  async function exportVideo(path?: string): Promise<ExportResult | undefined> {
    if (exporting) return;
    const { invoke } = await import("@tauri-apps/api/core");
    if (!path) {
      const { save: saveDialog } = await import("@tauri-apps/plugin-dialog");
      const chosen = await saveDialog({ defaultPath: `${editor.project.name || "Untitled"}.mp4`, filters: [{ name: "MPEG-4 video", extensions: ["mp4"] }] });
      if (!chosen) return;
      path = /\.mp4$/i.test(chosen) ? chosen : chosen + ".mp4";
    }
    const abort = new AbortController();
    exporting = { frame: 0, total: 1, abort };
    exported = null;
    if (preview) preview.suspended = true;    // the GPU is the export's while it runs
    try {
      const result = await exportProject(editor.project, editor.assets, {
        signal: abort.signal, onProgress: (p) => { if (exporting) exporting = { ...exporting, ...p }; } });
      await invoke("write_file", result.file, { headers: { path: encodeURIComponent(path) } });
      exported = { path, result };
      return result;
    } catch (e) {
      if (!(e instanceof ExportCancelled)) error = `Export failed: ${e instanceof Error ? e.message : e}`;
    } finally {
      exporting = null;
      if (preview) preview.suspended = false;
    }
  }

  onMount(() => {
    let stopped = false;
    (async () => {
      try {
        const renderer = await Renderer.create();
        preview = await Preview.create(canvas, renderer);
        if (stopped) { preview.stop(); return; }
        preview.onStats = (s) => (stats = s);
        ready = true;
        // Scenes go straight to the renderer, not through Svelte.
        editor.sink = (scene, t, opened) => {
          preview!.duration = scene.duration;
          renderer.setScene(scene, editor.assets).then(() => preview!.changeApplied(t, opened), (e) => (error = String(e)));
        };
        if (tauri() && !autoTests.length) {
          const doc = new Document(editor);
          editor.importImage = () => doc.importImage();
          await installMenus(editor, doc, { exportVideo: () => void exportVideo() });
          const { getCurrentWindow } = await import("@tauri-apps/api/window");
          // Write any change still waiting for autosave, then close.
          const win = getCurrentWindow();
          await win.onCloseRequested(async () => { await doc.flush(); });
          await doc.start();
          if (fileCheck) {
            const { checkFiles } = await import("./files/filecheck");
            await save("files.json", await checkFiles(doc, editor, fileCheck));
            done();
          }
          if (exportCheck) {
            // SPIKE_RUN=export SPIKE_ARGS=out=<folder>&projects=<path>,<path>
            const q = new URLSearchParams(exportCheck);
            const results: Record<string, unknown> = {};
            for (const path of (q.get("projects") ?? "").split(",").filter(Boolean)) {
              await doc.open(path);
              const name = path.split(/[\\/]/).pop()!.replace(/\.(json|sundayloop)$/i, "");
              const r = await exportVideo(`${q.get("out")}/${name}.mp4`);
              results[name] = r ? { ...r, file: undefined, export: editor.project.export } : { error };
            }
            await save("export.json", results);
            done();
          }
        } else {
          await editor.open("projects/heavy.json");
        }
        if (autoTests.length) {
          for (const { test, height } of autoTests) await save(`editor-${test}-${height}.json`, await dragTest(editor, preview, test, height));
          done();
        }
      } catch (e) { error = String(e); console.error(e); }
    })();
    return () => { stopped = true; preview?.stop(); };
  });

  // Read the state first: an effect that reads nothing before the preview exists never runs again.
  let ready = $state(false);
  let statsOpen = $state(false);
  $effect(() => { const h = previewHeight; if (ready && preview) preview.height = h; });
  $effect(() => { const on = playing, d = editor.plan.duration; if (ready && preview) preview.setPlaying(on, d); });

  function keydown(e: KeyboardEvent) {
    if ("__TAURI_INTERNALS__" in window) return;    // the native menus have the shortcuts
    const mod = e.metaKey || e.ctrlKey;
    if (mod && e.key.toLowerCase() === "z") { e.preventDefault(); if (e.shiftKey) editor.redo(); else editor.undo(); }
  }
</script>

<svelte:window onkeydown={keydown}
  onpointerdown={(e) => { if (statsOpen && !(e.target as Element).closest(".chip-wrap")) statsOpen = false; }} />

<div class="app">
  <aside class="left"><LayerList {editor} /></aside>
  <main>
    <div class="canvas-wrap"><canvas bind:this={canvas}></canvas></div>
    <div class="bar">
      <button onclick={() => (playing = !playing)}>{playing ? "Pause" : "Play"}</button>
      <select bind:value={previewHeight}>
        {#each [360, 540, 720, 1080] as h (h)}<option value={h}>{h}p</option>{/each}
      </select>
      <span class="file">{editor.fileName}</span>
      {#if exporting}
        <span class="status">Exporting
          <progress max={exporting.total} value={exporting.frame}></progress>
          {Math.round((100 * exporting.frame) / exporting.total)}%
          <button onclick={() => exporting?.abort.abort()}>Cancel</button></span>
      {:else if exported}
        {@const r = exported.result}
        <span class="status" title={`${exported.path}\n${r.frames} frames in ${r.seconds.toFixed(1)} s (${r.fps.toFixed(0)} fps)\n${r.mbps.toFixed(1)} Mbps, ${(r.bytes / 1e6).toFixed(1)} MB (${r.rateControl})${r.rangeCorrected ? "\nRange flag corrected" : ""}`}>
          <span class="name">Exported {exported.path.split(/[\\/]/).pop()}</span>
          <button onclick={() => (exported = null)}>OK</button></span>
      {/if}
      <div class="chip-wrap">
        <button class="chip" class:open={statsOpen} onclick={() => (statsOpen = !statsOpen)} title="Preview figures">
          {!stats ? "Starting" : stats.state === "playing" ? `${stats.fps.toFixed(0)} fps` : stats.state === "paused" ? "Paused" : "Exporting"} ⓘ
        </button>
        {#if statsOpen}
          <div class="popup" role="dialog" aria-label="Preview figures">
            <table><tbody>
              {#if stats?.state === "playing"}
                <tr><th>Frame rate</th><td>{stats.fps.toFixed(1)} fps</td></tr>
                <tr><th>Slowest frame</th><td>{stats.worstMs.toFixed(1)} ms</td></tr>
                <tr><th>Late frames</th><td>{stats.late}</td></tr>
                <tr><th>Skipped (GPU busy)</th><td>{stats.skipped}</td></tr>
                {#if stats.stalls}<tr><th>Stalls over 1 s</th><td>{stats.stalls}</td></tr>{/if}
              {:else}
                <tr><th>Preview</th><td>{stats?.state === "exporting" ? "Stopped while exporting" : stats?.state === "paused" ? "Paused" : "Starting"}</td></tr>
              {/if}
              {#if stats?.openMs != null}
                <tr><th>Open → first frame</th><td>{stats.openMs.toFixed(0)} ms</td></tr>
              {/if}
              {#if stats?.changeMs != null}
                <tr><th>Change → frame</th><td>{stats.changeMs.toFixed(1)} ms</td></tr>
                <tr><th>Worst change → frame</th><td>{stats.changeWorstMs!.toFixed(1)} ms</td></tr>
              {/if}
              <tr><th>Preview size</th><td>{Math.round((previewHeight * 16) / 9)} × {previewHeight}</td></tr>
              <tr><th>Loop</th><td>{editor.plan.duration.toFixed(2)} s, {editor.plan.frameCount} frames at {editor.plan.fps} fps</td></tr>
            </tbody></table>
            <p>Frame figures are for the last half second. Change → frame: the last 30 edits. Open → first frame includes compiling shaders and loading images.</p>
          </div>
        {/if}
      </div>
    </div>
    {#if error}<p class="error">{error}</p>{/if}
  </main>
  <aside class="right">
    {#if editor.layer}
      {#key editor.layer.id}<LayerSettings {editor} layer={editor.layer} />{/key}
    {:else}
      <ProjectSettings {editor} />
    {/if}
  </aside>
</div>

<style>
  /* One row, exactly the window's height: without it the row grows to fit its content (the canvas's
     own pixel size is part of that, at the display's scale), and the status bar falls off the bottom. */
  .app { display: grid; grid-template-columns: 15rem minmax(0, 1fr) 23rem; grid-template-rows: minmax(0, 1fr); height: 100vh; overflow: hidden; }
  aside { overflow-y: auto; padding: 0.75rem; background: #161616; }
  .left { border-right: 1px solid #2a2a2a; }
  .right { border-left: 1px solid #2a2a2a; }
  main { display: flex; flex-direction: column; min-width: 0; min-height: 0; background: #0c0c0c; }
  /* The canvas is out of the flow, so its drawing-buffer size never feeds back into the layout. */
  .canvas-wrap { flex: 1; min-height: 0; position: relative; }
  canvas { position: absolute; inset: 0.75rem; width: calc(100% - 1.5rem); height: calc(100% - 1.5rem); display: block; }
  .bar { display: flex; min-width: 0; gap: 0.6rem; align-items: center; padding: 0.4rem 0.75rem; border-top: 1px solid #2a2a2a; font-size: 0.85em; }
  .file { color: #888; }
  .bar > * { flex: none; }
  .bar .file { flex: 0 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .status { flex: 0 1 auto !important; min-width: 0; display: flex; gap: 0.4rem; align-items: center; color: #cde; white-space: nowrap; }
  .status .name { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
  .status progress { width: 8rem; }
  .chip-wrap { margin-left: auto; position: relative; }
  .chip { font: inherit; font-variant-numeric: tabular-nums; color: #9a9; background: #1e1e1e; border: 1px solid #333;
    border-radius: 999px; padding: 0.1rem 0.6rem; cursor: default; }
  .chip.open { background: #2a2a2a; color: #cdc; }
  .popup { position: absolute; right: 0; bottom: calc(100% + 0.5rem); z-index: 10; width: 23rem; padding: 0.6rem 0.75rem;
    background: #202020; border: 1px solid #3a3a3a; border-radius: 8px; box-shadow: 0 6px 24px #000a; }
  .popup table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
  .popup th { white-space: nowrap; text-align: left; font-weight: normal; color: #999; padding: 0.15rem 0; }
  .popup td { white-space: nowrap; text-align: right; color: #ddd; }
  .popup p { margin: 0.5rem 0 0; color: #777; font-size: 0.85em; }
  .error { color: #f77; padding: 0 0.75rem; }
</style>
