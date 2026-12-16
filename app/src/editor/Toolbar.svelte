<script lang="ts">
  // Across the top: New from Preset… and the project's name on the left, Randomise and Export on the right.
  import { Popover } from "bits-ui";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import RandomisePanel from "./RandomisePanel.svelte";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
</script>

<header class="toolbar">
  <button class="btn" title="Start a new project from a preset. This one closes: it's saved first, or you're asked about it if it's untitled." onclick={() => (app.showPresets = true)}><Icon name="grid" size={14} /> New from Preset…</button>
  <input class="project-name" aria-label="Project name" placeholder="Project name" value={editor.project.name}
    oninput={(e) => editor.setProject({ name: e.currentTarget.value }, "Rename Project")} onchange={() => editor.endEdit()} />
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
  .project-name { width: 240px; font-weight: 600; font-size: 13.5px; background: #ffffff0a; border-color: transparent; border-radius: 13px; padding: 0 12px; }
  .project-name:hover { background: #ffffff12; }
  .project-name:focus { background: #15171a; }
  .spacer { flex: 1; }
</style>
