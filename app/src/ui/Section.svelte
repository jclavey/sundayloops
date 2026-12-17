<script lang="ts">
  import type { Snippet } from "svelte";
  import { Popover } from "bits-ui";
  import Icon from "./Icon.svelte";
  /** `info`: more about the section, behind an ⓘ by the heading: a button (so the
   *  keyboard and screen readers reach it) that opens it in a popover. */
  let { title, info, children }: { title: string; info?: string; children: Snippet } = $props();
  let open = $state(false);
</script>

<section>
  <h3>{title}{#if info}
    <Popover.Root bind:open>
      <Popover.Trigger>
        {#snippet child({ props })}
          <button {...props} class="info" aria-label={`About ${title}`} title={open ? undefined : info}><Icon name="info" size={12} /></button>
        {/snippet}
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content class="popover" side="bottom" align="start" sideOffset={6} collisionPadding={10}>
          <p class="info-text">{info}</p>
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
  {/if}</h3>
  {@render children()}
</section>

<style>
  /* A hairline above, and a heading that stands above the labels under it. */
  section { display: flex; flex-direction: column; gap: 8px; padding-top: 12px; margin-top: 2px; border-top: 1px solid var(--line-soft); }
  h3 { margin: 0 0 2px; font-size: 12px; font-weight: 600; color: var(--text-2); display: flex; align-items: center; gap: 5px; }
  .info { display: flex; padding: 1px; margin: -1px; border: none; border-radius: 4px; background: none; color: var(--text-3); }
  .info:hover, .info[data-state="open"] { color: var(--text); }
  :global(.info-text) { margin: 0; max-width: 260px; font-size: 12px; line-height: 1.4; }
</style>
