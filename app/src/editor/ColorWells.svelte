<script lang="ts">
  // A row of colour wells (PaletteEditor): × on a well (on hover or focus)
  // removes that colour, and a dashed well at the end adds one. `input` fires
  // while a colour is being picked; `change` when it's chosen (to end the undo step).
  import Icon from "../ui/Icon.svelte";

  let { colors, min, max, disabled = false, input, change }: {
    colors: readonly string[]; min: number; max: number; disabled?: boolean; input: (c: string[]) => void; change: () => void;
  } = $props();
  const setAt = (i: number, c: string) => { const next = [...colors]; next[i] = c.toUpperCase(); input(next); };
  /** One undo step of its own. */
  const once = (next: string[]) => { change(); input(next); change(); };
</script>

<div class="wells">
  {#each colors as c, i (i)}
    <span class="well">
      <input type="color" value={c.toLowerCase()} {disabled} aria-label={`Colour ${i + 1}`}
        oninput={(e) => setAt(i, e.currentTarget.value)} onchange={change} />
      {#if !disabled && colors.length > min}
        <button class="remove" title="Remove this colour" aria-label={`Remove colour ${i + 1}`}
          onclick={() => once(colors.filter((_, j) => j !== i))}><Icon name="close" size={8} /></button>
      {/if}
    </span>
  {/each}
  {#if colors.length < max}
    <button class="add" title="Add a colour" aria-label="Add a colour" {disabled}
      onclick={() => once([...colors, colors[colors.length - 1] ?? "#000000"])}><Icon name="plus" size={12} /></button>
  {/if}
</div>

<style>
  .wells { display: flex; gap: 6px; flex-wrap: wrap; }
  .well { position: relative; display: flex; }
  .remove { position: absolute; top: -5px; right: -5px; width: 14px; height: 14px; padding: 0; border-radius: 50%;
    display: none; align-items: center; justify-content: center;
    background: var(--raised); color: var(--text); border: 1px solid #ffffff40; box-shadow: 0 1px 3px #0008; }
  .remove:hover { background: var(--danger); border-color: transparent; color: #1a0a08; }
  .well:hover .remove, .well:focus-within .remove { display: flex; }
  .add { width: 34px; height: 22px; padding: 0; border-radius: 5px; display: flex; align-items: center; justify-content: center;
    background: none; color: var(--text-3); border: 1px dashed var(--track); }
  .add:hover:not(:disabled) { color: var(--text); border-color: var(--text-2); }
  .add:disabled { opacity: 0.5; }
</style>
