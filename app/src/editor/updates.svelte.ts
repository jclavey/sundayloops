// Updates (PLAN phase 6): a quiet check at launch, Help › Check for Updates…,
// and Restart to Update, which offers to save first. The checking, download
// and install are in Rust (shipping.rs, Tauri's updater); the releases come
// from CI (`.github/workflows/release.yml`).

import type { Document } from "../files/document.svelte";

export interface Update { version: string; notes: string | null }

export class Updates {
  /** A newer release, once a check has found one. */
  available = $state<Update | null>(null);
  /** Downloading and installing. */
  installing = $state(false);
  /** The result of a check asked for, or a problem: shown until dismissed. */
  note = $state("");
  dismissed = $state(false);

  /** Checks for a newer release. At launch (`automatic`) a failure says nothing: the computer may be offline. */
  async check(automatic: boolean) {
    const { invoke } = await import("@tauri-apps/api/core");
    try {
      const found = await invoke<Update | null>("update_check", { automatic });
      this.available = found;
      if (found) this.dismissed = false;
      else if (!automatic) {
        const { getVersion } = await import("@tauri-apps/api/app");
        this.note = `SundayLoops ${await getVersion()} is the newest version.`;
      }
    } catch (e) {
      if (!automatic) this.note = `Couldn't check for updates: ${e}`;
    }
  }

  /** Offers to save, then downloads and installs the update and restarts into it. */
  async install(doc: Document | null) {
    if (!this.available || this.installing) return;
    if (doc && !(await doc.confirmClose())) return;
    const { invoke } = await import("@tauri-apps/api/core");
    this.installing = true;
    try {
      await invoke("update_install");
    } catch (e) {
      this.note = `Couldn't install the update: ${e}`;
    } finally {
      this.installing = false;
    }
  }

  /** The banner's text, if there's something to say. */
  get text(): string {
    if (this.installing) return `Downloading SundayLoops ${this.available?.version}…`;
    if (this.available && !this.dismissed) return `SundayLoops ${this.available.version} is available.`;
    return "";
  }
}
