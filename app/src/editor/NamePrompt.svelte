<script lang="ts">
  // Asks for a name (Save Palette…, Save as Preset…, a lyrics font).
  import Dialog from "../ui/Dialog.svelte";
  import type { AppState } from "./app.svelte";

  let { app }: { app: AppState } = $props();
  let value = $state("");
  let open = $state(false);
  $effect(() => { if (app.prompt) { value = app.prompt.value; open = true; } });
  // Closed without saving: Cancel, Escape or a click outside.
  $effect(() => { if (!open && app.prompt) { const p = app.prompt; app.prompt = null; p.cancelled?.(); } });

  function save() {
    const name = value.trim(), p = app.prompt;
    app.prompt = null;
    open = false;
    if (name && p) p.done(name);
  }
</script>

<Dialog bind:open width="400px" label={app.prompt?.title ?? "Name"}>
  <form class="body" onsubmit={(e) => { e.preventDefault(); save(); }}>
    <h2>{app.prompt?.title}</h2>
    <p class="caption">{app.prompt?.detail}</p>
    <!-- svelte-ignore a11y_autofocus -->
    <input type="text" bind:value placeholder="Name" autofocus onfocus={(e) => e.currentTarget.select()} />
    <div class="actions">
      <button type="button" class="btn" onclick={() => (open = false)}>Cancel</button>
      <button type="submit" class="btn primary" disabled={!value.trim()}>Save</button>
    </div>
  </form>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 10px; padding: 18px; }
  p { margin: 0; }
</style>
