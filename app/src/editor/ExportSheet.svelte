<script lang="ts">
  // Export: the settings, then the file, checked after it's written (ExportSheet).
  // The result is one plain sentence; the check's measures are under Details.
  // Before exporting it says whether lyrics will read (the readability chip's
  // check), with a way to fix it, but never stops the export.
  import { bitrate, exportFileName, frameRates, resolutionSize, startingFps, type ExportSettings, type Quality, type Resolution } from "../core/project";
  import { summary } from "../export/verify";
  import { baseName } from "../files/document.svelte";
  import Dialog from "../ui/Dialog.svelte";
  import Icon from "../ui/Icon.svelte";
  import CopyDetails from "./CopyDetails.svelte";
  import { unrecognised } from "./errors";
  import type { AppState } from "./app.svelte";
  import { sizeText } from "./format";
  import { estimatedBytes } from "../core/project";
  import { readabilityStatus } from "./readabilityText";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const ex = $derived(app.exporter);
  const busy = $derived(ex.busy);
  // While the AI assistant exports, the sheet shows its export, whose settings can differ from the project's (a preview).
  const theirs = $derived(busy && ex.job?.by === "assistant" ? ex.job : null);
  const e = $derived(theirs ? theirs.settings : editor.project.export);
  const plan = $derived(theirs ? { duration: theirs.duration, frameCount: Math.round(theirs.duration * theirs.settings.fps) } : editor.plan);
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
    showDetails = false;
    localStorage.setItem("exportFolder", path.slice(0, Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"))));
    await ex.run(path);
  }

  async function reveal(path: string) {
    const { invoke } = await import("@tauri-apps/api/core");
    await invoke("reveal_file", { path }).catch((err) => (app.error = unrecognised(`Showing ${baseName(path)}`, err)));
  }

  /** Each size with what it's for: Full HD for Sunday, the smallest for trying a design out. */
  const resolutionNotes: Partial<Record<Resolution, string>> = { p1080: "Full HD (recommended)", p720: "HD", p540: "small, for trying out" };
  const resolutionText = (r: Resolution) => { const [w, h] = resolutionSize[r]; return `${w}×${h}${resolutionNotes[r] ? `, ${resolutionNotes[r]}` : ""}`; };

  // Whether lyrics will read: the same live check as the chip by Lyrics.
  const check = $derived(app.readability);
  const lyrics = $derived(check.result ? readabilityStatus(check.result) : null);

  /** To Whole design, where Brightness and Text safe are (the hint says what to change). */
  function fixLyrics() {
    editor.selected = "";
    app.showExport = false;
  }

  /** Each frame rate with what it would make, so the size is the reason to choose. */
  const fpsLabel = (f: number) => `${f} fps${f === startingFps ? " (recommended)" : ""}, ${sizeText(estimatedBytes({ ...e, fps: f }, plan.duration))}`;

  /** Hidden layers are left out of the export (as in the preview): said, so it's never a surprise. */
  const hidden = $derived(editor.project.layers.filter((l) => !l.isVisible).map((l) => l.name));
  // Names after a colon, not in brackets: a layer's own name can have brackets ("Sprites (tinted)").
  const hiddenLine = $derived(hidden.length === 1 ? `1 hidden layer isn't included: ${hidden[0]}.`
    : hidden.length > 1 ? `${hidden.length} hidden layers aren't included: ${hidden.join(", ")}.` : "");

  let showDetails = $state(false);
  const seconds = (s: number) => (Math.abs(s - Math.round(s)) < 0.05 ? s.toFixed(0) : s.toFixed(1));
  const megabytes = (b: number) => (b < 10e6 ? (b / 1e6).toFixed(1) : (b / 1e6).toFixed(0));

  /** What happened, in a sentence, then what the check found: descriptions only (F30), no advice. */
  const outcome = $derived.by((): { ok: boolean; line: string; next: string[] } | null => {
    const f = ex.finished;
    if (!f) return ex.error ? { ok: false, line: ex.error.text, next: [] } : ex.cancelled ? { ok: true, line: "Export cancelled.", next: [] } : null;
    const r = f.report;
    if (!r) return f.checkError === "Check cancelled"
      ? { ok: true, line: "Exported. The check was cancelled, so the file wasn't checked.", next: [] }
      : { ok: false, line: "Exported, but the file couldn't be read back to check it.", next: [] };
    if (f.verdict?.passed) {
      return { ok: true, line: `Ready: a ${seconds(r.seconds)} s seamless loop, ${r.width}×${r.height}, ${megabytes(r.bytes)} MB.`,
        next: ["It was read back and checked, including the loop point."] };
    }
    return { ok: false, line: "Exported, but the check found a problem.", next: f.verdict?.problems ?? [] };
  });

  const details = $derived.by(() => {
    const f = ex.finished;
    if (!f) return "";
    const lines = [`Exported in ${f.result.seconds.toFixed(0)} s${f.report ? `, checked in ${f.checkSeconds.toFixed(0)} s` : ""}.`];
    if (f.report) lines.push(summary(f.report));
    if (f.checkError) lines.push(f.checkError);
    return lines.join("\n");
  });
</script>

<Dialog bind:open={app.showExport} width="540px" locked={busy} label="Export">
  <div class="body">
    <h2>Export</h2>
    {#if theirs}<p class="caption theirs">Exporting over MCP: {baseName(theirs.path)}, with these settings.</p>{/if}
    <div class="form">
      <label for="exp-res">Resolution</label>
      <select id="exp-res" disabled={busy} value={e.resolution} onchange={(ev) => set({ resolution: ev.currentTarget.value as Resolution }, "Export Size")}>
        {#each Object.keys(resolutionSize) as Resolution[] as r (r)}<option value={r}>{resolutionText(r)}</option>{/each}
      </select>
      <label for="exp-fps">Frame rate</label>
      <select id="exp-fps" disabled={busy} value={String(e.fps)} onchange={(ev) => set({ fps: +ev.currentTarget.value }, "Frame Rate")}>
        {#each frameRates as f (f)}<option value={String(f)}>{fpsLabel(f)}</option>{/each}
      </select>
      <label for="exp-q">Quality</label>
      <select id="exp-q" disabled={busy} value={e.quality} onchange={(ev) => set({ quality: ev.currentTarget.value as Quality }, "Quality")}>
        {#each qualities as q (q.value)}<option value={q.value}>{q.label}</option>{/each}
      </select>
      <span class="label">Result</span>
      <!-- Plain words (F36); the encoder's terms are in the tooltip, for the tech lead. -->
      <span class="muted" title={`H.264 mp4, ${plan.frameCount} frames, ${isWindows ? "constant quality" : `${(bitrate(e) / 1e6).toFixed(0)} Mbps`}`}>
        A {seconds(plan.duration)} s seamless loop (MP4), {sizeText(estimatedBytes(e, plan.duration))}</span>
      {#if hiddenLine}<span></span><span class="muted under">{hiddenLine}</span>{/if}
      {#if !check.failed}
        <span class="label">Lyrics</span>
        <div class="lyrics" class:warn-text={lyrics && !lyrics.ok} title={lyrics?.hint}>
          {#if lyrics}
            <Icon name={lyrics.ok ? "check" : "warning"} size={13} />
            <span>{lyrics.sentence}{#if check.stale}<span class="caption"> Checking again…</span>{/if}</span>
            {#if !lyrics.ok && !busy}<button class="link" onclick={fixLyrics}>Fix in Whole design</button>{/if}
          {:else}
            <span class="muted">Checking whether white lyrics will read over it…</span>
          {/if}
        </div>
      {/if}
    </div>

    {#if ex.running}
      {@const r = ex.running}
      {@const left = r.stage === "export" ? (void now, ex.timeLeft(now)) : ""}
      <div class="status">
        <progress max={r.total} value={r.frame}></progress>
        <span class="caption">{r.stage === "check" ? "Checking the file, and that the loop point plays smoothly…"
          : `${r.pass > 1 ? "Exporting again, to keep the size in bounds" : "Exporting"}${left ? `: ${left}` : "…"}`}</span>
        {#if r.stage === "export"}<span class="caption">Then it checks the file, and that the loop point plays smoothly on Sunday.</span>{/if}
      </div>
    {:else if outcome}
      <div class="status" role="status">
        <span class="outcome" class:warn-text={!outcome.ok}>{outcome.line}</span>
        {#each outcome.next as n (n)}<span class="caption">{n}</span>{/each}
        {#if ex.finished}
          <div class="file">
            <span class="caption name" title={ex.finished.path}>{baseName(ex.finished.path)}</span>
            <button class="link" aria-expanded={showDetails} aria-controls="export-details" onclick={() => (showDetails = !showDetails)}>
              {showDetails ? "Hide details" : "Details"}</button>
          </div>
          {#if showDetails}<pre id="export-details" class="report">{details}</pre>{/if}
        {:else if ex.error}
          <div class="file"><CopyDetails problem={ex.error} /></div>
        {/if}
      </div>
    {/if}

    <div class="actions">
      {#if busy}
        <button class="btn" onclick={() => ex.cancel()}>Cancel</button>
      {:else if ex.finished}
        {@const f = ex.finished}
        <button class="btn" onclick={() => (app.showExport = false)}>Done</button>
        <button class="btn" onclick={exportNow}>Export again…</button>
        <button class="btn primary" onclick={() => reveal(f.path)}>{isWindows ? "Show in Explorer" : "Show in Finder"}</button>
      {:else}
        <!-- Done, not Cancel: the settings above are kept (each change is an undo step). -->
        <button class="btn" onclick={() => (app.showExport = false)}>Done</button>
        <button class="btn primary" onclick={exportNow}>Export…</button>
      {/if}
    </div>
  </div>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 16px; padding: 20px; }
  .theirs { margin: -10px 0 0; }
  .form { display: grid; grid-template-columns: max-content minmax(0, 1fr); gap: 8px 12px; align-items: center; }
  .form label, .form .label { text-align: right; }
  .form select { justify-self: start; }
  .under { margin-top: -4px; }
  .lyrics { display: flex; align-items: baseline; gap: 6px; flex-wrap: wrap; }
  .lyrics :global(svg) { align-self: center; flex: none; }
  .status { display: flex; flex-direction: column; gap: 4px; }
  .outcome { font-weight: 600; }
  .file { display: flex; align-items: baseline; gap: 10px; margin-top: 2px; }
  .name { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .link { border: none; background: none; padding: 0; font: inherit; font-size: 11.5px; color: var(--text-2);
    text-decoration: underline; text-underline-offset: 2px; text-decoration-color: var(--text-3); cursor: default; white-space: nowrap; }
  .link:hover { color: var(--text); }
  progress { width: 100%; accent-color: var(--blue); }
  .report { margin: 4px 0 0; font: 11px/1.4 ui-monospace, Menlo, Consolas, monospace; color: var(--text-2); white-space: pre-wrap;
    -webkit-user-select: text; user-select: text; max-height: 150px; overflow-y: auto; }
</style>
