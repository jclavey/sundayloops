<script lang="ts">
  // A 16:9 picture that arrives later (a promise of an object URL).
  let { src, alt = "" }: { src: Promise<string | null> | string | null; alt?: string } = $props();
</script>

<span class="thumb">
  {#await src then url}{#if url}<img src={url} {alt} draggable="false" />{/if}{/await}
</span>
