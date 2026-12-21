<script lang="ts">
  import Icon from "../ui/Icon.svelte";
  import CopyDetails from "./CopyDetails.svelte";
  import type { Problem } from "./errors";

  let { text, problem, dismiss, icon = "warning", action, more, info = false }: {
    /** What to say: or give a problem, whose fix button and details come with it. */
    text?: string; problem?: Problem | null; dismiss?: () => void; icon?: string; info?: boolean;
    /** A button beside the text (Restart to Update). */
    action?: { label: string; run: () => void; disabled?: boolean };
    /** A quieter link-like button before it (What's New). */
    more?: { label: string; run: () => void };
  } = $props();
  const fix = $derived(action ?? problem?.action);
</script>

<div class="banner" class:info role="status">
  <Icon name={icon} size={14} />
  <span>{problem?.text ?? text}</span>
  {#if more}<button class="more" onclick={more.run}>{more.label}</button>{/if}
  {#if fix}<button class="btn action" disabled={(fix as { disabled?: boolean }).disabled ?? false} onclick={fix.run}>{fix.label}</button>{/if}
  {#if problem?.details}<CopyDetails {problem} light />{/if}
  {#if dismiss}<button class="icon-btn" title="Dismiss" onclick={dismiss}><Icon name="close" size={12} /></button>{/if}
</div>

<style>
  .banner { display: flex; align-items: center; justify-content: center; gap: 8px; padding: 5px 10px; background: #6b4a1f; color: #fff3df; font-size: 12.5px; }
  .banner.info { background: #24405e; color: #e6f0fb; }
  .action { padding: 1px 10px; font-size: 12px; }
  .more { background: none; border: 0; padding: 0 2px; color: inherit; font: inherit; text-decoration: underline; text-underline-offset: 2px; cursor: pointer; opacity: 0.85; }
  .more:hover { opacity: 1; }
  span { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
</style>
