<script lang="ts">
  // Across the top: New from Preset… and the project's name on the left, Randomise and Export on the right.
  import { Popover } from "bits-ui";
  import { stem } from "../files/document.svelte";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import RandomisePanel from "./RandomisePanel.svelte";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const saved = $derived(!!app.doc?.path);
  const fileStem = $derived(app.doc?.path ? stem(app.doc.path) : "");
</script>

<header class="toolbar">
  <button class="btn" title="Start a new project from a preset. This one closes: it's saved first, or you're asked about it if it's untitled." onclick={() => (app.showPresets = true)}><Icon name="grid" size={14} /> New from Preset…</button>
  <!-- The file's name (to rename it, File › Save As…); untitled, the name Save As will suggest. -->
  <div class="project-name" title={saved ? "The project's file. To rename it, use File › Save As…" : "Not saved yet. File › Save names the file."}>
    <span class="name">{saved ? fileStem : editor.project.name || "Untitled"}</span>
    {#if !saved}<span class="caption">Not saved</span>{/if}
  </div>
  <span class="spacer"></span>
  <Popover.Root bind:open={app.showRandomise}>
    <Popover.Trigger class="btn" title="Variations of the design that keep to the brightness and flash limits"><Icon name="dice" size={14} /> Randomise</Popover.Trigger>
    <Popover.Portal>
      <Popover.Content class="popover" sideOffset={6} align="end" collisionPadding={10}>
        <RandomisePanel {app} />
      </Popover.Content>
    </Popover.Portal>
  </Popover.Root>
  <button class="btn primary" onclick={() => (app.showExport = true)}>Export…</button>
</header>

<style>
  .toolbar { display: flex; align-items: center; gap: 8px; padding: 8px 12px; background: var(--panel); border-bottom: 1px solid #0006; }
  .project-name { display: flex; align-items: baseline; gap: 8px; min-width: 0; max-width: 360px; padding: 0 6px; }
  .name { font-weight: 600; font-size: 13.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .caption { white-space: nowrap; }
  .spacer { flex: 1; }
</style>
