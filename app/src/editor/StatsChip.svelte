<script lang="ts">
  // The preview's figures: frame rate in a chip, the rest in a popover.
  import { Popover } from "bits-ui";
  import type { PreviewStats } from "../render/preview";
  import type { AppState } from "./app.svelte";

  let { app, stats }: { app: AppState; stats: PreviewStats | null } = $props();
  const plan = $derived(app.editor.plan);
  // While playing, the frame rate as shown (whole frames a second): yellow
  // under 60 (the preview's most), red under 30 (slower than a 30 fps loop).
  const shown = $derived(stats?.state === "playing" ? Math.round(stats.fps) : null);
</script>

<Popover.Root>
  <Popover.Trigger class={["chip tabular", shown != null && shown < 30 ? "slow" : shown != null && shown < 60 ? "behind" : ""]} title="Preview figures">
    {!stats ? "Starting" : stats.state === "playing" ? `${stats.fps.toFixed(0)} fps` : stats.state === "paused" ? "Paused" : "Exporting"} ⓘ
  </Popover.Trigger>
  <Popover.Portal>
    <Popover.Content class="popover stats" side="top" align="start" sideOffset={6}>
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
        {#if stats?.openMs != null}<tr><th>Open → first frame</th><td>{stats.openMs.toFixed(0)} ms</td></tr>{/if}
        {#if stats?.changeMs != null}
          <tr><th>Change → frame</th><td>{stats.changeMs.toFixed(1)} ms</td></tr>
          <tr><th>Worst change → frame</th><td>{stats.changeWorstMs!.toFixed(1)} ms</td></tr>
        {/if}
        <tr><th>Preview size</th><td>{Math.round((app.previewHeight * 16) / 9)} × {app.previewHeight}</td></tr>
        <tr><th>Loop</th><td>{plan.duration.toFixed(2)} s, {plan.frameCount} frames at {plan.fps} fps</td></tr>
      </tbody></table>
    </Popover.Content>
  </Popover.Portal>
</Popover.Root>

<style>
  :global(.chip) { font: inherit; font-size: 12px; color: var(--text-3); background: #15171a; border: 1px solid var(--line-soft); border-radius: 999px; padding: 1px 9px; }
  :global(.chip:hover) { color: var(--text-2); }
  :global(.chip.behind), :global(.chip.behind:hover) { color: #f2d15c; border-color: #f2d15c66; }
  :global(.chip.slow), :global(.chip.slow:hover) { color: var(--danger); border-color: color-mix(in srgb, var(--danger) 40%, transparent); }
  :global(.popover.stats) { width: max-content; max-width: calc(100vw - 24px); box-sizing: border-box; padding: 10px 14px; }
  table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
  th { white-space: nowrap; text-align: left; font-weight: normal; color: var(--text-2); padding: 2px 1.5rem 2px 0; }
  td { white-space: nowrap; text-align: right; }
</style>
