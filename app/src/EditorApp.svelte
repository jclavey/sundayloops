<script lang="ts">
  // The editor (as built in the app-shell spike). Layer list on the left,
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
  import { newLayer, newProject, type Project } from "./core/project";
  import { findType } from "./core/declarations";
  import { Renderer } from "./render/renderer";
  import { Preview, type PreviewStats } from "./render/preview";
  import { ExportCancelled, exportProject, type ExportResult } from "./export/export";
  import { judge, summary, verifyExport, type ExportReport, type Verdict } from "./export/verify";
  import type { RateControl } from "./export/rate";

  /** Scripted drags to run and save, then quit (SUNDAYLOOPS_RUN=editor). */
  let { autoTests = [] as { test: string; height: number }[], fileCheck = "", exportCheck = "", save = async (_n: string, _d: unknown) => {}, done = () => {} } = $props();

  const editor = new Editor(newProject("Untitled", [newLayer(findType("gradient")!, { followingPalette: true })]));
  let canvas: HTMLCanvasElement;
  let stats = $state<PreviewStats | null>(null);
  let error = $state("");
  let playing = $state(true);
  let previewHeight = $state(540);
  let preview: Preview | undefined;
  let exporting = $state<{ stage: "export" | "check"; pass: number; frame: number; total: number; abort: AbortController } | null>(null);
  let exported = $state<{ path: string; result: ExportResult; report: ExportReport | null; verdict: Verdict | null; checkError: string; checkSeconds: number } | null>(null);

  interface ExportOptions {
    /** Fixed rate control, no second pass (calibration). */
    rate?: RateControl;
    /** Also compare every frame with a fresh render (luma PSNR). */
    psnr?: boolean;
    /** And measure banding at these frames (with psnr). */
    bandingFrames?: number[];
    /** Export this rather than the open project (a variant of it). */
    project?: Project;
  }

  /** PSNR in brief, for check mode's results. */
  function psnrFigures(r: ExportReport) {
    const p = r.psnr, keys = new Set(r.keyframes), mean = (a: number[]) => a.reduce((x, y) => x + y, 0) / Math.max(a.length, 1);
    return { mean: mean(p), min: Math.min(...p), max: Math.max(...p), keyframes: mean(p.filter((_, i) => keys.has(i))),
      others: mean(p.filter((_, i) => !keys.has(i))), pulse: p[0] - p[p.length - 1] };
  }

  /**
   * Exports the project to an MP4, asking where unless given a path, then
   * reads the file back and checks it (verify.ts): every export, since a
   * WebKit update could undo the fixes for its quirks.
   */
  async function exportVideo(path?: string, opts: ExportOptions = {}) {
    if (exporting) return;
    const { invoke } = await import("@tauri-apps/api/core");
    if (!path) {
      const chosen = await invoke<string | null>("pick_movie_destination", { fileName: `${editor.project.name || "Untitled"}.mp4` });
      if (!chosen) return;
      path = chosen;
    }
    const project = opts.project ?? editor.project;
    const abort = new AbortController();
    exporting = { stage: "export", pass: 1, frame: 0, total: 1, abort };
    exported = null;
    if (preview) preview.suspended = true;    // the GPU is the export's while it runs
    try {
      const result = await exportProject(project, editor.assets, { rate: opts.rate,
        signal: abort.signal, onProgress: (p) => { if (exporting) exporting = { ...exporting, ...p }; } });
      await invoke("write_file", result.file, { headers: { path: encodeURIComponent(path) } });
      exporting = { stage: "check", pass: 1, frame: 0, total: result.frames, abort };
      let report: ExportReport | null = null, checkError = "", checkSeconds = 0;
      try {
        const written = new Uint8Array(await invoke<ArrayBuffer>("read_file", { path }));
        const t0 = performance.now();
        report = await verifyExport(written, project, { bandingFrames: opts.bandingFrames,
          compare: opts.psnr ? { assets: editor.assets, grain: result.rate.grain } : undefined, signal: abort.signal,
          onProgress: (frame, total) => { if (exporting) exporting = { ...exporting, frame, total }; } });
        checkSeconds = (performance.now() - t0) / 1000;
      } catch (e) {
        if (abort.signal.aborted) checkError = "Check cancelled";
        else checkError = `The check couldn't read the file back: ${e instanceof Error ? e.message : e}`;
      }
      const done = { path, result: { ...result, file: new Uint8Array() }, report, verdict: report ? judge(report) : null, checkError, checkSeconds };
      exported = done;
      return done;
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
          if (!exportCheck) await doc.start();
          if (fileCheck) {
            const { checkFiles } = await import("./files/filecheck");
            await save("files.json", await checkFiles(doc, editor, fileCheck));
            done();
          }
          if (exportCheck) {
            // SUNDAYLOOPS_RUN=export SUNDAYLOOPS_ARGS=out=<folder>&projects=<path>,<path>
            //   &quality=standard,high,maximum (each; default the project's) &psnr=1 (compare every frame with a render)
            //   &qps=8,12,16 or &bitrates=10,20 (Mbps at the project's size: fixed, one pass, for calibration)
            //   &res=p1080 &fps=60 (override the project's) &banding=0,300 (frames; implies psnr) &keep=0 (delete each mp4 after checking)
            const q = new URLSearchParams(exportCheck);
            const list = (k: string) => (q.get(k) ?? "").split(",").filter(Boolean);
            const results: Record<string, unknown> = {};
            const { invoke } = await import("@tauri-apps/api/core");
            const { decodeProject } = await import("./core/file");
            const { folderAssets } = await import("./files/assets");
            const { bitrateGrain, qpGrain } = await import("./export/rate");
            const { encoderTakesQP } = await import("./export/export");
            for (const path of list("projects")) {
              // Straight into the editor, not through the document: no save prompts, and the untitled autosave is left alone.
              const { json, assets } = await invoke<{ json: string; assets: string }>("read_project", { path });
              const name = path.split(/[\\/]/).pop()!.replace(/\.(json|sundayloop)$/i, "");
              editor.load(decodeProject(json), name, await folderAssets(assets));
              const base = editor.project;
              const exp = { ...base.export, ...(q.get("res") ? { resolution: q.get("res") as typeof base.export.resolution } : {}),
                ...(q.get("fps") ? { fps: +q.get("fps")! } : {}) };
              type Variant = { tag: string; quality?: typeof exp.quality; rate?: RateControl };
              const variants: Variant[] = list("quality").length ? list("quality").map((ql) => ({ tag: ql, quality: ql as typeof exp.quality }))
                : list("qps").length ? list("qps").map((v) => ({ tag: `qp${v}`, rate: { kind: "qp", qp: +v, grain: qpGrain } as RateControl }))
                : list("bitrates").length ? list("bitrates").map((v) => ({ tag: `${v}mbps`, rate: { kind: "bitrate", ask: +v * 1e6, grain: bitrateGrain } as RateControl }))
                : [{ tag: "" }];
              for (const vt of variants) {
                const project = { ...base, export: { ...exp, ...(vt.quality ? { quality: vt.quality } : {}) } };
                const key = vt.tag ? `${name}-${vt.tag}` : name;
                if (vt.rate?.kind === "qp" && !(await encoderTakesQP(project))) { results[key] = { error: "This encoder doesn't take a QP" }; continue; }
                error = "";
                const bandingFrames = list("banding").map(Number);
                const r = await exportVideo(`${q.get("out")}/${key}.mp4`, { rate: vt.rate, psnr: !!q.get("psnr") || bandingFrames.length > 0, bandingFrames, project });
                if (r && q.get("keep") === "0") await invoke("trash_file", { path: `${q.get("out")}/${key}.mp4`, permanently: true }).catch(() => {});
                results[key] = r ? { ...r.result, file: undefined, export: project.export, check: r.verdict, checkError: r.checkError, checkSeconds: r.checkSeconds,
                  summary: r.report ? summary(r.report) : "", steps: undefined,
                  report: r.report ? { ...r.report, frameBytes: undefined, steps: undefined, psnr: undefined } : null,
                  psnr: r.report?.psnr.length ? psnrFigures(r.report) : null } : { error };
                await save("export.json", results);
              }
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
        <span class="status">{exporting.stage === "check" ? "Checking" : exporting.pass > 1 ? "Exporting again" : "Exporting"}
          <progress max={exporting.total} value={exporting.frame}></progress>
          {Math.round((100 * exporting.frame) / exporting.total)}%
          <button onclick={() => exporting?.abort.abort()}>Cancel</button></span>
      {:else if exported}
        {@const r = exported.result}
        {@const v = exported.verdict}
        <span class="status" class:warn={!v?.passed} title={[exported.path,
          `${r.frames} frames in ${r.seconds.toFixed(1)} s (${r.fps.toFixed(0)} fps), ${r.passes.length > 1 ? "two passes" : "one pass"}`,
          `${r.mbps.toFixed(1)} Mbps, busiest second ${r.peakMbps.toFixed(1)}, ${(r.bytes / 1e6).toFixed(1)} MB (${r.rateControl})`,
          ...r.passes.filter((p) => p.note).map((p) => `Encoded again: ${p.note}`),
          ...(r.rangeCorrected ? ["Range flag corrected"] : []),
          exported.report ? summary(exported.report) : exported.checkError].join("\n")}>
          <span class="name">Exported {exported.path.split(/[\\/]/).pop()}{v ? (v.passed ? " ✓ checked" : "") : ""}</span>
          {#if v && !v.passed}<span class="problem">{v.problems.join(" ")}</span>{/if}
          {#if exported.checkError}<span class="problem">{exported.checkError}</span>{/if}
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
  .status.warn .name { color: #fc6; }
  .status .problem { min-width: 0; overflow: hidden; text-overflow: ellipsis; color: #fc6; }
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
