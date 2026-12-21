<script lang="ts">
  // The preview's figures (Help › Debug › Preview Figures…, or the frame rate
  // chip): a small panel over the preview's corner, live, until closed.
  import Icon from "../ui/Icon.svelte";
  import type { PreviewStats } from "../render/preview";
  import type { AppState } from "./app.svelte";

  let { app, stats }: { app: AppState; stats: PreviewStats | null } = $props();
  const plan = $derived(app.editor.plan);
</script>

<svelte:window onkeydown={(e) => { if (e.key === "Escape") app.showStats = false; }} />

<div class="popover stats" role="region" aria-label="Preview figures">
  <div class="head">
    <h3>Preview figures</h3>
    <button class="icon-btn" title="Close" onclick={() => (app.showStats = false)}><Icon name="close" size={12} /></button>
  </div>
  <table><tbody>
    {#if stats?.state === "playing"}
      <tr><th>Frame rate</th><td>{stats.fps.toFixed(1)} fps</td></tr>
      <tr><th>Slowest frame</th><td>{stats.worstMs.toFixed(1)} ms</td></tr>
      <tr><th>Late frames</th><td>{stats.late}</td></tr>
      <tr><th>Skipped (GPU busy)</th><td>{stats.skipped}</td></tr>
      {#if stats.stalls}<tr><th>Stalls over 1 s</th><td>{stats.stalls}</td></tr>{/if}
    {:else}
      <tr><th>Preview</th><td>{stats?.state === "held" ? (stats.heldFor ? `Stopped while ${stats.heldFor.toLowerCase()}` : "Stopped") : stats?.state === "paused" ? "Paused" : "Starting"}</td></tr>
    {/if}
    {#if stats?.openMs != null}<tr><th>Open → first frame</th><td>{stats.openMs.toFixed(0)} ms</td></tr>{/if}
    {#if stats?.changeMs != null}
      <tr><th>Change → frame</th><td>{stats.changeMs.toFixed(1)} ms</td></tr>
      <tr><th>Worst change → frame</th><td>{stats.changeWorstMs!.toFixed(1)} ms</td></tr>
    {/if}
    <tr><th>Preview size</th><td>{Math.round((app.previewHeight * 16) / 9)} × {app.previewHeight}</td></tr>
    <tr><th>Loop</th><td>{plan.duration.toFixed(2)} s, {plan.frameCount} frames at {plan.fps} fps</td></tr>
  </tbody></table>
</div>

<style>
  .stats { position: absolute; left: 14px; bottom: calc(100% + 8px); width: max-content; padding: 8px 14px 10px; }
  .head { display: flex; align-items: center; justify-content: space-between; gap: 1rem; margin-bottom: 4px; }
  h3 { margin: 0; font-size: 12px; font-weight: 600; color: var(--text-2); }
  table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
  th { white-space: nowrap; text-align: left; font-weight: normal; color: var(--text-2); padding: 2px 1.5rem 2px 0; }
  td { white-space: nowrap; text-align: right; }
</style>
