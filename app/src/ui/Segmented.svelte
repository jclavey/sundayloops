<script lang="ts" generics="T extends string | number | boolean">
  // A segmented control: a few choices side by side. A radio group: one Tab
  // stop (the chosen segment), and the arrow keys choose the next or previous.
  let { options, value, change, disabled = false, label }: {
    options: { value: T; label: string; title?: string }[]; value: T; change: (v: T) => void; disabled?: boolean; label?: string;
  } = $props();
  let group: HTMLDivElement;
  const chosen = $derived(options.findIndex((o) => o.value === value));

  function keydown(e: KeyboardEvent) {
    const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
    const to = e.key === "Home" ? 0 : e.key === "End" ? options.length - 1 : step ? (Math.max(chosen, 0) + step + options.length) % options.length : -1;
    if (to < 0) return;
    e.preventDefault();
    if (options[to].value !== value) change(options[to].value);
    group.querySelectorAll<HTMLButtonElement>("button")[to]?.focus();
  }
</script>

<!-- The radios take the focus; the group only hears their arrow keys. -->
<!-- svelte-ignore a11y_interactive_supports_focus -->
<div class="seg" role="radiogroup" aria-label={label} bind:this={group} onkeydown={keydown}>
  {#each options as o, i (String(o.value))}
    <button role="radio" aria-checked={o.value === value} class:on={o.value === value} {disabled} title={o.title}
      tabindex={i === (chosen < 0 ? 0 : chosen) ? 0 : -1}
      onclick={() => { if (o.value !== value) change(o.value); }}>{o.label}</button>
  {/each}
</div>

<style>
  .seg { display: flex; padding: 2px; gap: 2px; border-radius: 7px; background: #15171a; border: 1px solid var(--line-soft); min-width: 0; }
  /* Equal widths when they fit; a longer label ("Anticlockwise") takes the room it needs rather than being cut short. */
  button { flex: 1 1 0; min-width: max-content; height: 22px; padding: 0 0.45rem; border: none; border-radius: 5px; background: none; color: var(--text-2);
    white-space: nowrap; }
  button:hover:not(:disabled):not(.on) { background: #ffffff0d; color: var(--text); }
  /* The chosen one in the selection blue, as a selected layer is, so it stands clear of the track. */
  button.on { background: var(--select); color: var(--text); font-weight: 600; box-shadow: 0 1px 2px #0007, 0 0 0 1px #ffffff26 inset; }
  button:disabled { opacity: 0.45; }
  /* Touch (app.css): finger-sized. */
  :global(.touch) button { height: 32px; font-size: 14px; }
</style>
