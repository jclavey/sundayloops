<script lang="ts">
  // A right-click (or Ctrl-click) menu over its contents. `entries` is read when it opens.
  import { ContextMenu } from "bits-ui";
  import type { Snippet } from "svelte";
  import MenuEntries from "./MenuEntries.svelte";
  import type { MenuEntry } from "./menu";

  let { entries, children, onopen }: { entries: () => MenuEntry[]; children: Snippet; onopen?: () => void } = $props();
  let open = $state(false);
</script>

<ContextMenu.Root bind:open onOpenChange={(o) => { if (o) onopen?.(); }}>
  <ContextMenu.Trigger data-app-context="" style="display: contents">{@render children()}</ContextMenu.Trigger>
  <ContextMenu.Portal>
    <ContextMenu.Content class="menu" collisionPadding={8}>
      {#if open}<MenuEntries entries={entries()} context />{/if}
    </ContextMenu.Content>
  </ContextMenu.Portal>
</ContextMenu.Root>
