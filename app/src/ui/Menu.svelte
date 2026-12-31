<script lang="ts">
  // A button that opens a menu. `entries` is read when the menu opens, so it can be a function of the current state.
  import { DropdownMenu } from "bits-ui";
  import type { Snippet } from "svelte";
  import MenuEntries from "./MenuEntries.svelte";
  import type { MenuEntry } from "./menu";

  let { entries, children, class: cls = "btn", title, disabled = false, align = "start", side = "bottom", id, label }: {
    entries: () => MenuEntry[]; children: Snippet; class?: string; title?: string; disabled?: boolean; id?: string;
    /** For a button with only an icon: what it's called. */
    label?: string;
    align?: "start" | "center" | "end"; side?: "top" | "bottom";
  } = $props();
  let open = $state(false);
</script>

<DropdownMenu.Root bind:open>
  <DropdownMenu.Trigger class={cls} {title} {disabled} {id} aria-label={label}>{@render children()}</DropdownMenu.Trigger>
  <DropdownMenu.Portal>
    <DropdownMenu.Content class="menu" sideOffset={4} {align} {side} collisionPadding={8}>
      {#if open}<MenuEntries entries={entries()} />{/if}
    </DropdownMenu.Content>
  </DropdownMenu.Portal>
</DropdownMenu.Root>
