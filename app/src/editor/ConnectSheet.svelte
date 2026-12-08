<script lang="ts">
  // Help › Connect to Claude…: how to let Claude build designs in this app,
  // through its MCP server (SundayLoops --mcp), with this copy's own path.
  import Dialog from "../ui/Dialog.svelte";
  import type { AppState } from "./app.svelte";

  let { app }: { app: AppState } = $props();
  let open = $state(false);
  let setup = $state<{ command: string; desktopJson: string; exe: string } | null>(null);
  let copied = $state("");

  $effect(() => {
    if (!app.showConnect) return;
    open = true;
    void (async () => {
      const { invoke } = await import("@tauri-apps/api/core");
      setup = await invoke("assistant_setup");
    })();
  });
  $effect(() => { if (!open) { app.showConnect = false; copied = ""; } });

  async function copy(what: string, text: string, field: HTMLTextAreaElement | undefined) {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      // Without clipboard access: select it, and copy as a menu would.
      field?.select();
      document.execCommand("copy");
    }
    copied = what;
  }

  let commandField = $state<HTMLTextAreaElement>();
  let jsonField = $state<HTMLTextAreaElement>();
</script>

<Dialog bind:open width="560px" label="Connect to Claude">
  <div class="body">
    <h2>Connect to Claude</h2>
    <p class="caption">Describe the background you want, and Claude builds it here: each change shows in the preview and can be undone.
      Claude starts SundayLoops when it needs it.</p>
    {#if app.assistantError}<p class="warn">{app.assistantError}</p>{/if}

    <h3>Claude Code</h3>
    <p class="caption">Run this once in a terminal, then start a new Claude Code session.</p>
    <textarea readonly rows="4" bind:this={commandField} value={setup?.command ?? ""}></textarea>
    <div class="row"><button class="btn" disabled={!setup} onclick={() => setup && copy("command", setup.command, commandField)}>
      {copied === "command" ? "Copied" : "Copy Command"}</button></div>

    <h3>Claude Desktop</h3>
    <p class="caption">Settings › Developer › Edit Config, and add this to the file (merge it into any <code>mcpServers</code> already there), then restart Claude.</p>
    <textarea readonly rows="10" bind:this={jsonField} value={setup?.desktopJson ?? ""}></textarea>
    <div class="row"><button class="btn" disabled={!setup} onclick={() => setup && copy("json", setup.desktopJson, jsonField)}>
      {copied === "json" ? "Copied" : "Copy Configuration"}</button></div>

    <p class="caption">If SundayLoops moves (to Applications, say), set it up again from here: the path is this copy's.</p>
    <div class="actions"><button class="btn blue" onclick={() => (open = false)}>Done</button></div>
  </div>
</Dialog>

<style>
  .body { display: flex; flex-direction: column; gap: 8px; padding: 18px; }
  h3 { margin: 8px 0 0; font-size: 13px; }
  p { margin: 0; }
  textarea { font: 12px/1.4 ui-monospace, Menlo, Consolas, monospace; resize: none; user-select: text; -webkit-user-select: text;
    background: #00000040; color: var(--text); border: 1px solid #ffffff20; border-radius: 6px; padding: 6px 8px; }
  .row { display: flex; justify-content: flex-end; }
  .warn { color: #e8b04a; }
</style>
