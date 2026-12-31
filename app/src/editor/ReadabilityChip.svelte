<script lang="ts">
  // Beside Lyrics: whether white lyrics will read over the design, checked
  // live (ReadabilityCheck). Click for what it means and one-click fixes
  // (ReadabilityPanel, design critique F9).
  import { Popover } from "bits-ui";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import ReadabilityPanel from "./ReadabilityPanel.svelte";
  import { readabilityStatus } from "./readabilityText";

  let { app }: { app: AppState } = $props();
  // The app's check: the Export sheet shows the same result.
  const check = $derived(app.readability);

  // Checked while the editor (and so this chip) shows; the check lasts as long as the app, so it isn't stopped here.
  $effect(() => { void app.editor.project; check.schedule(); });

  const status = $derived(check.result ? readabilityStatus(check.result) : null);
  const checking = $derived(check.stale);
  let open = $state(false);
  const hint = $derived(check.failed ? `The readability check couldn't run: ${check.failed}`
    : status ? status.hint + (checking ? "\n\nChecking again after your change…" : "")
    : "Checking whether white lyrics will read over this design…");
</script>

{#if !check.failed}
  <Popover.Root bind:open>
    <Popover.Trigger>
      {#snippet child({ props })}
        <button {...props} class="chip" class:warn={status && !status.ok} class:checking aria-describedby="readability-hint"
          title={open ? undefined : status && !status.ok ? "What this means, and how to fix it" : "What this means"}>
          {#if status}
            <Icon name={status.ok ? "check" : "warning"} size={13} />
            <span role="status">{status.label}</span>
          {:else}
            <span class="dot" aria-hidden="true"></span>
            <span role="status">Checking readability…</span>
          {/if}
        </button>
      {/snippet}
    </Popover.Trigger>
    <Popover.Portal>
      <Popover.Content class="popover" side="top" align="center" sideOffset={8} collisionPadding={10}>
        <ReadabilityPanel {app} close={() => (open = false)} />
      </Popover.Content>
    </Popover.Portal>
  </Popover.Root>
  <span id="readability-hint" class="visually-hidden">{hint}</span>
{/if}

<style>
  .chip { display: inline-flex; align-items: center; gap: 5px; height: 26px; padding: 0 10px; border-radius: 13px;
    border: 1px solid var(--line); background: none; color: var(--text-2); font-size: 12px; white-space: nowrap;
    transition: opacity 0.2s ease-out, color 0.2s ease-out; }
  .chip:hover { background: #ffffff0a; color: var(--text); }
  .chip.warn { color: var(--warn); border-color: color-mix(in srgb, var(--warn) 45%, transparent); background: color-mix(in srgb, var(--warn) 10%, transparent); }
  .chip.warn:hover { background: color-mix(in srgb, var(--warn) 16%, transparent); }
  /* Re-checking: the icon dims, the words stay readable (critique F31). */
  .chip.checking :global(svg) { opacity: 0.4; }
  .dot { width: 6px; height: 6px; border-radius: 50%; background: currentColor; animation: pulse 1.2s ease-in-out infinite; }
  @keyframes pulse { 50% { opacity: 0.3; } }
  @media (prefers-reduced-motion: reduce) { .chip { transition: none; } .dot { animation: none; } }
  .visually-hidden { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
  /* Touch (app.css): finger-sized. */
  :global(.touch) .chip { height: 36px; padding: 0 14px; border-radius: 18px; }
</style>
