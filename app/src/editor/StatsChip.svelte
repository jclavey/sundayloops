<script lang="ts">
  // The preview's frame rate, in a chip (Help › Debug › Show Frame Rate; off
  // by default). Orange under 30 fps, slower than a 30 fps loop plays; a click
  // shows the rest of the figures (StatsPanel).
  import type { PreviewStats } from "../render/preview";
  import type { AppState } from "./app.svelte";

  let { app, stats }: { app: AppState; stats: PreviewStats | null } = $props();
  // While playing, the frame rate as shown (whole frames a second).
  const shown = $derived(stats?.state === "playing" ? Math.round(stats.fps) : null);
</script>

<button class={["chip tabular", shown != null && shown < 30 && "slow"]} title="The preview's figures" aria-expanded={app.showStats}
  onclick={() => (app.showStats = !app.showStats)}>
  {!stats ? "Starting" : stats.state === "playing" ? `${shown} fps` : stats.state === "paused" ? "Paused" : stats.heldFor || "Paused"}
</button>

<style>
  .chip { font: inherit; font-size: 12px; color: var(--text-3); background: #15171a; border: 1px solid var(--line-soft); border-radius: 999px; padding: 1px 9px; }
  .chip:hover { color: var(--text-2); }
  .slow, .slow:hover { color: var(--warn); border-color: color-mix(in srgb, var(--warn) 40%, transparent); }
</style>
