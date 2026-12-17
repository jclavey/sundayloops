<script lang="ts">
  // Start a new project from a preset (PresetGallery): the dialog around PresetGrid.
  import Dialog from "../ui/Dialog.svelte";
  import type { AppState } from "./app.svelte";
  import PresetGrid from "./PresetGrid.svelte";

  let { app }: { app: AppState } = $props();
</script>

<Dialog bind:open={app.showPresets} width="820px" height="600px" label="Start from a preset">
  <div class="head"><h2>Start from a preset</h2></div>
  <div class="scroll"><PresetGrid {app} /></div>
  <!-- Picking a card is the action, so there's no gold button: only the way out, bottom right like every dialog's. -->
  <div class="actions foot"><button class="btn" onclick={() => (app.showPresets = false)}>Cancel</button></div>
</Dialog>

<style>
  .head { padding: 16px; }
  .foot { padding: 10px 16px; border-top: 1px solid var(--line-soft); }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; padding: 0 16px 16px; }
</style>
