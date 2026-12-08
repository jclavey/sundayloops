<script lang="ts">
  // Export: the settings, then the file, checked after it's written (ExportSheet).
  import { bitrate, exportFileName, frameRates, resolutionSize, type ExportSettings, type Quality, type Resolution } from "../core/project";
  import { summary } from "../export/verify";
  import { baseName } from "../files/document.svelte";
  import Dialog from "../ui/Dialog.svelte";
  import type { AppState } from "./app.svelte";
  import { sizeText } from "./format";
  import { estimatedBytes } from "../core/project";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const ex = $derived(app.exporter);
  const e = $derived(editor.project.export);
  const plan = $derived(editor.plan);
  const busy = $derived(ex.busy);
  const isWindows = /Windows/.test(navigator.userAgent);
  const qualities: { value: Quality; label: string }[] = [{ value: "standard", label: "Standard" }, { value: "high", label: "High" }, { value: "maximum", label: "Maximum" }];

  const set = (fields: Partial<ExportSettings>, label: string) => editor.perform(label, (p) => ({ ...p, export: { ...p.export, ...fields } }));

  // Time left, refreshed while exporting.
  let now = $state(performance.now());
  $effect(() => { if (!busy) return; const t = setInterval(() => (now = performance.now()), 500); return () => clearInterval(t); });

  async function exportNow() {
    const { invoke } = await import("@tauri-apps/api/core");
    const folder = localStorage.getItem("exportFolder") ?? undefined;
    // The save dialog asks before replacing a file, so overwriting is never silent.
    const path = await invoke<string | null>("pick_movie_destination", { fileName: exportFileName(editor.project, plan.duration), directory: folder });
    if (!path) return;
    localStorage.setItem("exportFolder", path.slice(0, Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"))));
    await ex.run(path);
  }

  async function reveal(path: string) {
    const { invoke } = await import("@tauri-apps/api/core");
    await invoke("reveal_file", { path }).catch((err) => (app.error = `Couldn't show the file: ${err}`));
  }

  const message = $derived.by(() => {
    const f = ex.finished;
    if (!f) return ex.error;
    const ok = f.verdict?.passed && !f.checkError;
    return `${ok ? "Exported and checked" : "Exported, but the check found a problem"} in ${f.result.seconds.toFixed(0)}s.`;
  });
</script>

<Dialog bind:open={app.showExport} width="540px" locked={busy} label="Export">
  <div class="body">
    <h2>Export</h2>
    <div class="form">
      <label for="exp-res">Resolution</label>
      <select id="exp-res" disabled={busy} value={e.resolution} onchange={(ev) => set({ resolution: ev.currentTarget.value as Resolution }, "Export Size")}>
        {#each Object.entries(resolutionSize) as [r, [w, h]] (r)}<option value={r}>{w}×{h}</option>{/each}
      </select>
      <label for="exp-fps">Frame rate</label>
      <select id="exp-fps" disabled={busy} value={String(e.fps)} onchange={(ev) => set({ fps: +ev.currentTarget.value }, "Frame Rate")}>
        {#each frameRates as f (f)}<option value={String(f)}>{f} fps</option>{/each}
      </select>
      <label for="exp-q">Quality</label>
      <select id="exp-q" disabled={busy} value={e.quality} onchange={(ev) => set({ quality: ev.currentTarget.value as Quality }, "Quality")}>
        {#each qualities as q (q.value)}<option value={q.value}>{q.label}</option>{/each}
      </select>
      <span class="label">Result</span>
      <span class="muted">H.264 mp4, {plan.duration.toFixed(1)}s ({plan.frameCount} frames),
        {isWindows ? "constant quality" : `${(bitrate(e) / 1e6).toFixed(0)} Mbps`}, {sizeText(estimatedBytes(e, plan.duration))}</span>
    </div>

    {#if ex.running}
      {@const r = ex.running}
      <div class="status">
        <progress max={r.total} value={r.frame}></progress>
        <span class="caption">{r.stage === "check" ? "Checking the file…" : (void now, ex.timeLeft(now)) || (r.pass > 1 ? "Exporting again, to keep the size in bounds…" : "Exporting…")}</span>
      </div>
    {:else if ex.finished || ex.error}
      <div class="status">
        <span class:warn-text={ex.error || (ex.finished && (!ex.finished.verdict?.passed || ex.finished.checkError))}>{message}</span>
        {#if ex.finished}
          {@const f = ex.finished}
          {#if f.verdict && !f.verdict.passed}<span class="warn-text caption">{f.verdict.problems.join(" ")}</span>{/if}
          {#if f.checkError}<span class="warn-text caption">{f.checkError}</span>{/if}
          {#if f.report}<pre class="report">{summary(f.report)}</pre>{/if}
          <div><button class="btn small" onclick={() => reveal(f.path)}>{isWindows ? "Show in Explorer" : "Show in Finder"}</button>
            <span class="caption">{baseName(f.path)}</span></div>
        {/if}
      </div>
    {/if}

    <div class="actions">
      {#if busy}
        <button class="btn" onclick={() => ex.cancel()}>Cancel</button>
      {:else}
        <button class="btn" onclick={() => (app.showExport = false)}>Close</button>
        <button class="btn primary" onclick={exportNow}>Export…</button>
      {/if}
    </div>
  </div>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 16px; padding: 20px; }
  .form { display: grid; grid-template-columns: max-content minmax(0, 1fr); gap: 8px 12px; align-items: center; }
  .form label, .form .label { text-align: right; }
  .form select { justify-self: start; }
  .status { display: flex; flex-direction: column; gap: 6px; }
  progress { width: 100%; accent-color: var(--blue); }
  .report { margin: 0; font: 11px/1.4 ui-monospace, Menlo, Consolas, monospace; color: var(--text-2); white-space: pre-wrap;
    -webkit-user-select: text; user-select: text; max-height: 150px; overflow-y: auto; }
</style>
