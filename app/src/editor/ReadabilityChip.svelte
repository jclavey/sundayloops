<script lang="ts">
  // Beside Lyrics: whether white lyrics will read over the design, checked
  // live (ReadabilityCheck). Hover for what it means and how to fix it;
  // clicking it opens Whole design, where Brightness and Text safe are.
  import { untrack } from "svelte";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import { ReadabilityCheck } from "./readability.svelte";
  import { readabilityStatus } from "./readabilityText";

  let { app }: { app: AppState } = $props();
  // The app (and its editor) is the window's for its whole life.
  const check = untrack(() => new ReadabilityCheck(app.editor, () => app.exporter.busy));

  $effect(() => { void app.editor.project; check.schedule(); });
  $effect(() => () => check.stop());

  const status = $derived(check.result ? readabilityStatus(check.result) : null);
  const checking = $derived(check.stale);
  const hint = $derived(check.failed ? `The readability check couldn't run: ${check.failed}`
    : status ? status.hint + (checking ? "\n\nChecking again after your change…" : "")
    : "Checking whether white lyrics will read over this design…");
</script>

{#if !check.failed}
  <button class="chip" class:warn={status && !status.ok} class:checking title={hint} aria-describedby="readability-hint"
    onclick={() => (app.editor.selected = "")}>
    {#if status}
      <Icon name={status.ok ? "check" : "warning"} size={13} />
      <span role="status">{status.label}</span>
    {:else}
      <span class="dot" aria-hidden="true"></span>
      <span role="status">Checking readability…</span>
    {/if}
  </button>
  <span id="readability-hint" class="visually-hidden">{hint}</span>
{/if}

<style>
  .chip { display: inline-flex; align-items: center; gap: 5px; height: 26px; padding: 0 10px; border-radius: 13px;
    border: 1px solid var(--line); background: none; color: var(--text-2); font-size: 12px; white-space: nowrap;
    transition: opacity 0.2s ease-out, color 0.2s ease-out; }
  .chip:hover { background: #ffffff0a; color: var(--text); }
  .chip.warn { color: var(--warn); border-color: color-mix(in srgb, var(--warn) 45%, transparent); background: color-mix(in srgb, var(--warn) 10%, transparent); }
  .chip.warn:hover { background: color-mix(in srgb, var(--warn) 16%, transparent); }
  .chip.checking { opacity: 0.6; }
  .dot { width: 6px; height: 6px; border-radius: 50%; background: currentColor; animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.3; } }
  @media (prefers-reduced-motion: reduce) { .chip { transition: none; } .dot { animation: none; } }
  .visually-hidden { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
</style>
