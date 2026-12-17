<script lang="ts" generics="T extends string | number | boolean">
  // A segmented control: a few choices side by side.
  let { options, value, change, disabled = false, label }: {
    options: { value: T; label: string; title?: string }[]; value: T; change: (v: T) => void; disabled?: boolean; label?: string;
  } = $props();
</script>

<div class="seg" role="radiogroup" aria-label={label}>
  {#each options as o (String(o.value))}
    <button role="radio" aria-checked={o.value === value} class:on={o.value === value} {disabled} title={o.title}
      onclick={() => { if (o.value !== value) change(o.value); }}>{o.label}</button>
  {/each}
</div>

<style>
  .seg { display: flex; padding: 2px; gap: 2px; border-radius: 7px; background: #15171a; border: 1px solid var(--line-soft); min-width: 0; }
  /* Equal widths when they fit; a longer label ("Anticlockwise") takes the room it needs rather than being cut short. */
  button { flex: 1 1 0; min-width: max-content; height: 22px; padding: 0 0.45rem; border: none; border-radius: 5px; background: none; color: var(--text-2);
    white-space: nowrap; }
  button:hover:not(:disabled):not(.on) { background: #ffffff0d; color: var(--text); }
  button.on { background: var(--raised); color: var(--text); box-shadow: 0 1px 2px #0007, 0 0 0 1px #ffffff14 inset; }
  button:disabled { opacity: 0.45; }
</style>
