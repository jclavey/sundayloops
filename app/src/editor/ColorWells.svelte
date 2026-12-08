<script lang="ts">
  // A row of colour wells with − and + (PaletteEditor). `input` fires while a
  // colour is being picked; `change` when it's chosen (to end the undo step).
  import Icon from "../ui/Icon.svelte";

  let { colors, min, max, disabled = false, input, change }: {
    colors: readonly string[]; min: number; max: number; disabled?: boolean; input: (c: string[]) => void; change: () => void;
  } = $props();
  const setAt = (i: number, c: string) => { const next = [...colors]; next[i] = c.toUpperCase(); input(next); };
</script>

<div class="wells" class:wrap={max >= 5}>
  <div class="row">
    {#each colors as c, i (i)}
      <input type="color" value={c.toLowerCase()} {disabled} aria-label={`Colour ${i + 1}`}
        oninput={(e) => setAt(i, e.currentTarget.value)} onchange={change} />
    {/each}
  </div>
  <div class="buttons">
    <button class="icon-btn" title="Remove the last colour" disabled={disabled || colors.length <= min}
      onclick={() => { change(); input(colors.slice(0, -1)); change(); }}><Icon name="minus" size={13} /></button>
    <button class="icon-btn" title="Add a colour" disabled={disabled || colors.length >= max}
      onclick={() => { change(); input([...colors, colors[colors.length - 1] ?? "#000000"]); change(); }}><Icon name="plus" size={13} /></button>
  </div>
</div>

<style>
  .wells { display: flex; align-items: center; gap: 6px; }
  .wells.wrap { flex-direction: column; align-items: stretch; }
  .row { display: flex; gap: 6px; flex: 1; flex-wrap: wrap; }
  .buttons { display: flex; gap: 2px; justify-content: flex-end; }
</style>
