<script lang="ts">
  // Asks for a name (Save Palette…, Save as Preset…, a lyrics font), and on the iPad any
  // typing (ui/askText: a layer's name, a slider's value), near the top, above the keyboard.
  import { onMount } from "svelte";
  import Dialog from "../ui/Dialog.svelte";
  import { setTextAsker } from "../ui/askText";
  import type { AppState } from "./app.svelte";

  let { app }: { app: AppState } = $props();
  let value = $state("");
  let open = $state(false);
  $effect(() => { if (app.prompt) { value = app.prompt.value; open = true; } });
  // Closed without saving: Cancel, Escape or a click outside.
  $effect(() => { if (!open && app.prompt) { const p = app.prompt; app.prompt = null; p.cancelled?.(); } });

  onMount(() => setTextAsker((r) => new Promise((resolve) => {
    app.prompt = { title: r.title, detail: r.detail ?? "", value: r.value, numeric: r.numeric, action: r.action,
      done: (v) => resolve(v), cancelled: () => resolve(null) };
  })));

  const numeric = $derived(!!app.prompt?.numeric);

  function save() {
    const v = value.trim(), p = app.prompt;
    app.prompt = null;
    open = false;
    if (v && p) p.done(v);
    else p?.cancelled?.();
  }
</script>

<Dialog bind:open width="400px" label={app.prompt?.title ?? "Name"} top>
  <form class="body" onsubmit={(e) => { e.preventDefault(); save(); }}>
    <h2>{app.prompt?.title}</h2>
    {#if app.prompt?.detail}<p class="caption">{app.prompt.detail}</p>{/if}
    <!-- svelte-ignore a11y_autofocus -->
    <input type="text" bind:value placeholder={numeric ? "" : "Name"} autofocus onfocus={(e) => e.currentTarget.select()}
      inputmode={numeric ? "decimal" : "text"} enterkeyhint="done" />
    <div class="actions">
      <button type="button" class="btn" onclick={() => (open = false)}>Cancel</button>
      <button type="submit" class="btn primary" disabled={!value.trim()}>{app.prompt?.action ?? "Save"}</button>
    </div>
  </form>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 10px; padding: 18px; }
  p { margin: 0; }
</style>
