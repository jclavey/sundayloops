<script lang="ts">
  import type { Snippet } from "svelte";
  import Icon from "./Icon.svelte";
  /** `info`: more about the section, in a tooltip on an ⓘ by the heading. */
  let { title, info, children }: { title: string; info?: string; children: Snippet } = $props();
</script>

<section>
  <h3>{title}{#if info}<span class="info" title={info} aria-label={info} role="note"><Icon name="info" size={12} /></span>{/if}</h3>
  {@render children()}
</section>

<style>
  /* A hairline above, and a heading that stands above the labels under it. */
  section { display: flex; flex-direction: column; gap: 8px; padding-top: 12px; margin-top: 2px; border-top: 1px solid var(--line-soft); }
  h3 { margin: 0 0 2px; font-size: 12px; font-weight: 600; color: var(--text-2); display: flex; align-items: center; gap: 5px; }
  .info { display: flex; color: var(--text-3); }
  .info:hover { color: var(--text); }
</style>
