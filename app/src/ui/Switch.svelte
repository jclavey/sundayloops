<script lang="ts">
  // A small on/off switch.
  let { checked, change, disabled = false, label, title }: { checked: boolean; change: (on: boolean) => void; disabled?: boolean; label: string; title?: string } = $props();
</script>

<button class="switch" class:on={checked} role="switch" aria-checked={checked} aria-label={label} {title} {disabled}
  onclick={() => change(!checked)}><span></span></button>

<style>
  .switch { width: 28px; height: 16px; padding: 0; border-radius: 8px; border: none; background: var(--track); position: relative; flex: none; transition: background 0.15s; }
  .switch.on { background: var(--switch-on); }
  .switch span { position: absolute; top: 2px; left: 2px; width: 12px; height: 12px; border-radius: 50%; background: #fff; transition: transform 0.15s; box-shadow: 0 1px 2px #0006; }
  .switch.on span { transform: translateX(12px); }
  .switch:disabled { opacity: 0.45; }
  /* Touch (app.css): finger-sized, with a 44 pt tap area. */
  :global(.touch) .switch { width: 44px; height: 26px; border-radius: 13px; }
  :global(.touch) .switch span { top: 3px; left: 3px; width: 20px; height: 20px; }
  :global(.touch) .switch.on span { transform: translateX(18px); }
  :global(.touch) .switch::after { content: ""; position: absolute; inset: -9px -4px; }
</style>
