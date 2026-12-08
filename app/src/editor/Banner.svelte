<script lang="ts">
  import Icon from "../ui/Icon.svelte";
  let { text, dismiss }: { text: string; dismiss?: () => void } = $props();
</script>

<div class="banner" role="status">
  <Icon name="warning" size={14} />
  <span>{text}</span>
  {#if dismiss}<button class="icon-btn" title="Dismiss" onclick={dismiss}><Icon name="close" size={12} /></button>{/if}
</div>

<style>
  .banner { display: flex; align-items: center; justify-content: center; gap: 8px; padding: 5px 10px; background: #6b4a1f; color: #fff3df; font-size: 12.5px; }
  span { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
</style>
