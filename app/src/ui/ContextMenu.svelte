<script lang="ts">
  // A right-click (or Ctrl-click) menu over its contents. `entries` is read when it opens.
  // On a touch screen a long-press opens it. Bits UI has a long-press of its own, but any
  // movement at all cancels it, and a finger held still still wobbles: this one allows 10 pt,
  // then opens the menu where the finger is, as a right-click there would.
  import { ContextMenu } from "bits-ui";
  import type { Snippet } from "svelte";
  import MenuEntries from "./MenuEntries.svelte";
  import type { MenuEntry } from "./menu";

  let { entries, children, onopen }: { entries: () => MenuEntry[]; children: Snippet; onopen?: () => void } = $props();
  let open = $state(false);

  let press: { timer: number; x: number; y: number } | null = null;
  function cancelPress() { if (press) clearTimeout(press.timer); press = null; }
  function pointerdown(e: PointerEvent) {
    cancelPress();
    if (e.pointerType !== "touch" || (e.target as Element).closest("button, input, [data-no-press]")) return;
    const target = e.target as Element, x = e.clientX, y = e.clientY;
    press = { x, y, timer: window.setTimeout(() => {
      press = null;
      target.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: x, clientY: y }));
    }, 500) };
  }
  function pointermove(e: PointerEvent) { if (press && Math.hypot(e.clientX - press.x, e.clientY - press.y) > 10) cancelPress(); }
</script>

<ContextMenu.Root bind:open onOpenChange={(o) => { if (o) onopen?.(); }}>
  <ContextMenu.Trigger data-app-context="" style="display: contents"
    onpointerdown={pointerdown} onpointermove={pointermove} onpointerup={cancelPress} onpointercancel={cancelPress}>{@render children()}</ContextMenu.Trigger>
  <ContextMenu.Portal>
    <ContextMenu.Content class="menu" collisionPadding={8}>
      {#if open}<MenuEntries entries={entries()} context />{/if}
    </ContextMenu.Content>
  </ContextMenu.Portal>
</ContextMenu.Root>
