<script lang="ts">
  import type { Snippet } from "svelte";
  let { title, children }: { title: string; children: Snippet } = $props();
</script>

<section>
  <h3>{title}</h3>
  {@render children()}
</section>

<style>
  section { display: flex; flex-direction: column; gap: 8px; padding-top: 4px; }
  h3 { margin: 0; font-size: 11.5px; font-weight: 600; color: var(--text-3); }
</style>
