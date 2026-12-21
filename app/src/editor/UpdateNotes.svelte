<script lang="ts">
  // What's New: the release notes of the update on offer, from the banner.
  import Dialog from "../ui/Dialog.svelte";
  import type { AppState } from "./app.svelte";
  import { readNotes } from "./releaseNotes";

  let { app }: { app: AppState } = $props();
  const update = $derived(app.updates.available);
  const blocks = $derived(update?.notes ? readNotes(update.notes) : []);

  function restart() {
    app.updates.showNotes = false;
    void app.updates.install(app.doc ?? null);
  }
</script>

{#snippet text(runs: { text: string; bold: boolean }[])}
  {#each runs as r}{#if r.bold}<strong>{r.text}</strong>{:else}{r.text}{/if}{/each}
{/snippet}

<Dialog bind:open={app.updates.showNotes} width="440px" label="What’s New">
  <div class="body">
    <h2>What’s new in SundayLoops {update?.version}</h2>
    <div class="notes">
      {#each blocks as b}
        {#if b.kind === "heading"}<h3>{@render text(b.runs)}</h3>
        {:else if b.kind === "paragraph"}<p>{@render text(b.runs)}</p>
        {:else}<ul>{#each b.items as item}<li>{@render text(item)}</li>{/each}</ul>{/if}
      {/each}
    </div>
    <div class="actions">
      <button class="btn" onclick={() => (app.updates.showNotes = false)}>Later</button>
      <button class="btn primary" disabled={app.updates.installing} onclick={restart}>Restart to Update</button>
    </div>
  </div>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 12px; padding: 18px; min-height: 0; }
  .notes { overflow-y: auto; min-height: 0; max-height: 50vh; font-size: 13px; line-height: 1.45; color: var(--text-2); }
  .notes > :first-child { margin-top: 0; }
  .notes > :last-child { margin-bottom: 0; }
  p { margin: 0 0 8px; }
  h3 { margin: 12px 0 6px; font-size: 13px; font-weight: 600; color: var(--text); }
  ul { margin: 0 0 8px; padding-left: 18px; }
  li { margin-bottom: 4px; }
</style>
