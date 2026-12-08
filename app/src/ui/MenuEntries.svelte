<script lang="ts">
  // The entries of a dropdown or context menu, submenus included.
  import { ContextMenu, DropdownMenu } from "bits-ui";
  import Icon from "./Icon.svelte";
  import MenuEntries from "./MenuEntries.svelte";
  import type { MenuEntry } from "./menu";

  let { entries, context = false }: { entries: MenuEntry[]; context?: boolean } = $props();
  const M = $derived(context ? ContextMenu : DropdownMenu);
</script>

{#each entries as e, i (i)}
  {#if "separator" in e}
    <M.Separator class="menu-separator" />
  {:else if "heading" in e}
    <div class="menu-heading">{e.heading}</div>
  {:else if "items" in e}
    <M.Sub>
      <M.SubTrigger class="menu-item" disabled={e.disabled}>{e.label}<span class="chevron"><Icon name="chevron" size={11} /></span></M.SubTrigger>
      <M.SubContent class="menu" sideOffset={4}>
        <MenuEntries entries={e.items} {context} />
      </M.SubContent>
    </M.Sub>
  {:else}
    <M.Item class="menu-item" disabled={e.disabled} onSelect={() => e.action()} textValue={e.label}>
      {#if e.checked}<span class="check"><Icon name="check" size={12} /></span>{/if}
      {e.label}
      {#if e.shortcut}<span class="shortcut">{e.shortcut}</span>{/if}
    </M.Item>
  {/if}
{/each}
