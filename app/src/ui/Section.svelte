<script lang="ts">
  import type { Snippet } from "svelte";
  let { title, children }: { title: string; children: Snippet } = $props();
</script>

<section>
  <h3>{title}</h3>
  {@render children()}
</section>

<style>
  /* A hairline above, and a heading that stands above the labels under it. */
  section { display: flex; flex-direction: column; gap: 8px; padding-top: 12px; margin-top: 2px; border-top: 1px solid var(--line-soft); }
  h3 { margin: 0 0 2px; font-size: 12px; font-weight: 600; color: var(--text-2); }
</style>
