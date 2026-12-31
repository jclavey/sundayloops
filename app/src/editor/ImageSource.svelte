<script lang="ts">
  // The iPad: where to import an image from, before its picker (files/pickImage.ts).
  import { onMount } from "svelte";
  import { setImageSourceAsker, type ImageSource } from "../files/pickImage";
  import Dialog from "../ui/Dialog.svelte";
  import Icon from "../ui/Icon.svelte";

  let open = $state(false);
  let answer: ((s: ImageSource | null) => void) | null = null;

  onMount(() => setImageSourceAsker(() => new Promise((resolve) => { answer = resolve; open = true; })));
  // Closed without choosing: Cancel or Escape.
  $effect(() => { if (!open && answer) { const a = answer; answer = null; a(null); } });

  function choose(s: ImageSource) {
    const a = answer;
    answer = null;
    open = false;
    a?.(s);
  }
</script>

<Dialog bind:open width="380px" label="Import an image">
  <div class="body">
    <h2>Import an image</h2>
    <p class="caption">It's copied into the project.</p>
    <div class="sources">
      <button class="btn source" onclick={() => choose("photos")}><Icon name="image" size={20} />Photos</button>
      <button class="btn source" onclick={() => choose("files")}><Icon name="folder" size={20} />Files</button>
    </div>
    <div class="actions"><button class="btn" onclick={() => (open = false)}>Cancel</button></div>
  </div>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 10px; padding: 18px; }
  h2 { margin: 0; font-size: 15px; }
  p { margin: 0; }
  .sources { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-top: 4px; }
  .sources .source { height: 76px; flex-direction: column; gap: 6px; font-size: 14px; }
</style>
