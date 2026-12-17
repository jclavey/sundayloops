<script lang="ts">
  // Below the preview, in one row: play and scrub, Check seam, Lyrics, the
  // readability chip, and the loop's length and size (what the export will
  // be; its settings in a popover). The preview's size is in View.
  import { onMount } from "svelte";
  import Icon from "../ui/Icon.svelte";
  import { Popover } from "bits-ui";
  import type { PreviewStats } from "../render/preview";
  import type { AppState } from "./app.svelte";
  import LyricsPanel from "./LyricsPanel.svelte";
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
    <!-- Lyrics, split: the button shows or hides sample lyrics; the chevron opens their font and text-safe dimming. -->
    <div class="split">
      <button class="btn" class:on={app.showLyrics} aria-pressed={app.showLyrics}
        title={app.showLyrics ? "Hide the sample lyrics (never exported)" : "Show sample lyrics over the preview (never exported)"}
        onclick={() => (app.showLyrics = !app.showLyrics)}>Lyrics</button>
      <Popover.Root>
        <Popover.Trigger class={["btn", "more", app.showLyrics && "on"]} aria-label="Lyrics settings" title="Font and text-safe dimming">
          <Icon name="chevron-down" size={11} />
        </Popover.Trigger>
        <Popover.Portal>
          <Popover.Content class="popover" side="top" align="end" sideOffset={8} collisionPadding={10}>
            <LyricsPanel {app} />
          </Popover.Content>
        </Popover.Portal>
      </Popover.Root>
    </div>
    <ReadabilityChip {app} />
    {#if app.showFrameRate}<StatsChip {app} {stats} />{/if}
    <LoopLength {app} />
  </div>
</div>

<style>
  .transport { position: relative; display: flex; flex-direction: column; padding: 8px 14px; background: var(--panel); border-top: 1px solid #0006; }
  .row { display: flex; align-items: center; gap: 12px; }
  .play { width: 34px; padding: 0; }
  .scrub { flex: 1; }
  /* Two buttons joined, with a hairline between. */
  .split { display: flex; }
  .split > :global(.btn:first-child) { border-top-right-radius: 0; border-bottom-right-radius: 0; }
  .split > :global(.btn.more) { width: 24px; padding: 0; margin-left: -1px; border-top-left-radius: 0; border-bottom-left-radius: 0; }
</style>
