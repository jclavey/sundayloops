<script lang="ts">
  // The entries of a dropdown or context menu, submenus included. On touch a submenu opens
  // in place, under its entry, rather than as a flyout beside the menu (which a tap
  // doesn't reliably open, and which falls off a menu at the screen's edge).
  import { ContextMenu, DropdownMenu } from "bits-ui";
  import { touchInterface } from "../shell/platform";
  import Icon from "./Icon.svelte";
  import MenuEntries from "./MenuEntries.svelte";
  import type { MenuEntry } from "./menu";

  let { entries, context = false }: { entries: MenuEntry[]; context?: boolean } = $props();
  const M = $derived(context ? ContextMenu : DropdownMenu);
  const inPlace = touchInterface();
  /** On touch: which submenu is open (one at a time). */
  let expanded = $state(-1);
</script>

{#each entries as e, i (i)}
  {#if "separator" in e}
    <M.Separator class="menu-separator" />
  {:else if "heading" in e}
    <div class="menu-heading">{e.heading}</div>
  {:else if "items" in e && inPlace}
    <button type="button" class="menu-item sub-toggle" role="menuitem" aria-expanded={expanded === i} disabled={e.disabled}
      onclick={() => (expanded = expanded === i ? -1 : i)}>
      {e.label}<span class="chevron" class:open={expanded === i}><Icon name="chevron" size={11} /></span>
    </button>
    {#if expanded === i}
      <div class="in-place" role="group" aria-label={e.label}><MenuEntries entries={e.items} {context} /></div>
    {/if}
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

<style>
  .sub-toggle { width: 100%; border: none; background: none; font: inherit; color: inherit; text-align: left; }
  .sub-toggle:disabled { opacity: 0.4; }
  .chevron.open :global(svg) { transform: rotate(90deg); }
  .in-place { padding-left: 14px; }
</style>
