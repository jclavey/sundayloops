<script lang="ts">
  // Below the preview: play, scrub and the preview's own options, then the
  // loop's length and size (what the export will be).
  import { onMount } from "svelte";
  import Icon from "../ui/Icon.svelte";
  import Menu from "../ui/Menu.svelte";
  import type { PreviewStats } from "../render/preview";
  import type { AppState } from "./app.svelte";
  import { fontEntries } from "./lyricsFonts";
  import LoopLength from "./LoopLength.svelte";
  import ReadabilityChip from "./ReadabilityChip.svelte";
  import StatsChip from "./StatsChip.svelte";
  import StatsPanel from "./StatsPanel.svelte";

  let { app, stats }: { app: AppState; stats: PreviewStats | null } = $props();
  let scrubber: HTMLInputElement;

  // The scrubber follows the preview's clock without going through Svelte each frame.
  onMount(() => {
    let raf = 0;
    const tick = () => {
      raf = requestAnimationFrame(tick);
      const p = app.preview;
      if (!p || !scrubber || document.activeElement === scrubber && !app.playing) return;
      const v = p.phase(app.editor.plan.duration);
      scrubber.value = String(v);
      scrubber.style.setProperty("--fill", `${v * 100}%`);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  });
</script>

<div class="transport">
  {#if app.showStats}<StatsPanel {app} {stats} />{/if}
  <div class="row">
    <button class="btn play" title={app.playing ? "Pause (Space)" : "Play (Space)"} onclick={() => app.togglePlay()}>
      <Icon name={app.playing ? "pause" : "play"} size={13} />
    </button>
    <input bind:this={scrubber} class="scrub" type="range" min="0" max="0.9999" step="any" value="0" aria-label="Position in the loop"
      oninput={(e) => { app.scrub(+e.currentTarget.value); e.currentTarget.style.setProperty("--fill", `${+e.currentTarget.value * 100}%`); }} />
    <button class="btn" class:on={app.checkSeam} title="Plays the last second and the first second, repeatedly"
      onclick={() => app.setCheckSeam(!app.checkSeam)}>Check seam</button>
    <button class="btn" class:on={app.showLyrics} title="Sample lyrics over the preview, where the text-safe area is. Never exported."
      onclick={() => (app.showLyrics = !app.showLyrics)}>Lyrics</button>
    {#if app.showLyrics}
      <Menu class="btn" entries={() => fontEntries(app)} align="end" side="top"
        title={`The sample lyrics' font: ${app.lyricsFont || "System"}. Pick the one your lyrics slides use.`}><Icon name="text" size={14} /></Menu>
    {/if}
    <ReadabilityChip {app} />
    <select aria-label="Preview size" title="The preview's size (export is unaffected)" value={String(app.previewHeight)}
      onchange={(e) => (app.previewHeight = +e.currentTarget.value)}>
      {#each [360, 540, 720, 1080] as h (h)}<option value={String(h)}>{h}p</option>{/each}
    </select>
  </div>
  <div class="row second">
    {#if app.showFrameRate}<StatsChip {app} {stats} />{/if}
    <span class="spacer"></span>
    <LoopLength {app} />
  </div>
</div>

<style>
  .transport { position: relative; display: flex; flex-direction: column; gap: 8px; padding: 8px 14px; background: var(--panel); border-top: 1px solid #0006; }
  .row { display: flex; align-items: center; gap: 12px; }
  .play { width: 34px; padding: 0; }
  .scrub { flex: 1; }
  .spacer { flex: 1; }
</style>
