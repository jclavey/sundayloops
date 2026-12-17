<script lang="ts">
  import Icon from "../ui/Icon.svelte";
  import CopyDetails from "./CopyDetails.svelte";
  import type { Problem } from "./errors";

  let { text, problem, dismiss, icon = "warning", action, info = false }: {
    /** What to say: or give a problem, whose fix button and details come with it. */
    text?: string; problem?: Problem | null; dismiss?: () => void; icon?: string; info?: boolean;
    /** A button beside the text (Restart to Update). */
    action?: { label: string; run: () => void; disabled?: boolean };
  } = $props();
  const fix = $derived(action ?? problem?.action);
</script>

<div class="banner" class:info role="status">
  <Icon name={icon} size={14} />
  <span>{problem?.text ?? text}</span>
  {#if fix}<button class="btn action" disabled={(fix as { disabled?: boolean }).disabled ?? false} onclick={fix.run}>{fix.label}</button>{/if}
  {#if problem?.details}<CopyDetails {problem} light />{/if}
  {#if dismiss}<button class="icon-btn" title="Dismiss" onclick={dismiss}><Icon name="close" size={12} /></button>{/if}
</div>

<style>
  .banner { display: flex; align-items: center; justify-content: center; gap: 8px; padding: 5px 10px; background: #6b4a1f; color: #fff3df; font-size: 12.5px; }
  .banner.info { background: #24405e; color: #e6f0fb; }
  .action { padding: 1px 10px; font-size: 12px; }
  span { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
</style>
