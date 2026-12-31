<script lang="ts">
  // A modal sheet. Escape or Cancel closes it unless `locked` (an export running).
  import { Dialog } from "bits-ui";
  import type { Snippet } from "svelte";

  let { open = $bindable(false), children, width = "520px", height, locked = false, label, top = false }: {
    open?: boolean; children: Snippet; width?: string; height?: string; locked?: boolean; label: string;
    /** Near the top of the screen on touch, above the keyboard (a dialog for typing). */
    top?: boolean;
  } = $props();
</script>

<Dialog.Root bind:open>
  <Dialog.Portal>
    <Dialog.Overlay class="dialog-overlay" />
    <Dialog.Content class={top ? "dialog top" : "dialog"} style={`width: ${width};${height ? ` height: ${height};` : ""}`} aria-label={label}
      escapeKeydownBehavior={locked ? "ignore" : "close"} interactOutsideBehavior="ignore">
      {@render children()}
    </Dialog.Content>
  </Dialog.Portal>
</Dialog.Root>
