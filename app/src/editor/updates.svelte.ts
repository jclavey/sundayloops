// Updates (PLAN phase 6): a quiet check at launch, Help › Check for Updates…,
// and Restart to Update, which offers to save first. The checking, download
// and install are in Rust (shipping.rs, Tauri's updater); the releases come
// from CI (`.github/workflows/release.yml`), offered from the website.

import type { Document } from "../files/document.svelte";
import { updateProblem, type Problem } from "./errors";
import { readNotes } from "./releaseNotes";

export interface Update { version: string; notes: string | null }

export class Updates {
  /** A newer release, once a check has found one. */
  available = $state<Update | null>(null);
  /** Downloading and installing. */
  installing = $state(false);
  /** The result of a check asked for: shown until dismissed. */
  note = $state("");
  /** Why a check asked for, or an install, failed: shown until dismissed. */
  problem = $state<Problem | null>(null);
  dismissed = $state(false);
  /** The release notes window, opened from the banner's What's New. */
  showNotes = $state(false);

  /** Checks for a newer release. At launch (`automatic`) a failure says nothing: the computer may be offline. */
  async check(automatic: boolean) {
    const { invoke } = await import("@tauri-apps/api/core");
    if (!automatic) this.problem = null;
    try {
      const found = await invoke<Update | null>("update_check", { automatic });
      this.available = found;
      if (found) this.dismissed = false;
      else if (!automatic) {
        const { getVersion } = await import("@tauri-apps/api/app");
        this.note = `SundayLoops ${await getVersion()} is the newest version.`;
      }
    } catch (e) {
      if (!automatic) this.problem = updateProblem(e, false);
    }
  }

  /** Offers to save, then downloads and installs the update and restarts into it. */
  async install(doc: Document | null) {
    if (!this.available || this.installing) return;
    if (doc && !(await doc.confirmClose())) return;
    const { invoke } = await import("@tauri-apps/api/core");
    this.installing = true;
    this.problem = null;
    try {
      await invoke("update_install");
    } catch (e) {
      this.problem = updateProblem(e, true, { label: "Try again", run: () => void this.install(doc) });
    } finally {
      this.installing = false;
    }
  }

  /** Whether the update on offer has notes worth a window (more than a title). */
  get hasNotes(): boolean {
    return !!this.available?.notes && readNotes(this.available.notes).length > 0;
  }

  /** The banner's text, if there's something to say. */
  get text(): string {
    if (this.installing) return `Downloading SundayLoops ${this.available?.version}…`;
    if (this.available && !this.dismissed) return `SundayLoops ${this.available.version} is available.`;
    return "";
  }
}
