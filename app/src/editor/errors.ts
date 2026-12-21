// Problems in plain words (design critique F30; the wording is in
// notes/F30-error-messages.md). A message says only what happened, never what
// to do; a fix the app can do itself is a button (the Problem's action). The
// raw error, never shown in the sentence, is kept for Copy Details.
//
// File errors come from Rust tagged with their kind (src-tauri/src/failure.rs):
//     [disk-full 28] No space left on device (os error 28)

import { NewerFileError, TransparentImageError } from "../core/errors";
import { ProjectFileError } from "../core/file";
import { EncoderFailedError, EncoderUnsupportedError, ExportStalledError, GpuLostError } from "../export/export";
import { ImportError } from "../files/importImage";
import { UserStoreError } from "../files/userStore";
import { KernelError } from "../render/renderer";

export type FailureKind = "permission" | "in-use" | "cloud" | "disk-full" | "not-found" | "read-only" | "name-too-long"
  | "outside-scope" | "not-project" | "damaged" | "offline" | "cant-install" | "other";
const kinds: readonly FailureKind[] = ["permission", "in-use", "cloud", "disk-full", "not-found", "read-only", "name-too-long",
  "outside-scope", "not-project", "damaged", "offline", "cant-install", "other"];

export interface Failure { kind: FailureKind; os?: number; detail: string }

/** What kind of failure `e` was, from its tag (or "other"), and its text without the tag. */
export function failure(e: unknown): Failure {
  const raw = e instanceof Error ? e.message : String(e);
  const m = /^\[([a-z-]+)(?: (-?\d+))?\] ([\s\S]*)$/.exec(raw);
  if (!m || !kinds.includes(m[1] as FailureKind)) return { kind: "other", detail: raw };
  return { kind: m[1] as FailureKind, ...(m[2] ? { os: +m[2] } : {}), detail: m[3] };
}

export interface ProblemAction { label: string; run: () => void }
export interface Problem {
  text: string;
  /** The raw error, for Copy Details ("" for a problem the app itself noticed). */
  details: string;
  action?: ProblemAction;
}

/** The raw error as Copy Details gives it: its class and its message, tag and all. */
export function rawDetails(e: unknown): string {
  if (e instanceof Error) return e.name && e.name !== "Error" ? `${e.name}: ${e.message}` : e.message;
  return String(e);
}

const problem = (text: string, e: unknown, action?: ProblemAction): Problem => ({ text, details: e === undefined ? "" : rawDetails(e), ...(action ? { action } : {}) });

/** A problem SundayLoops noticed itself (no error to copy). */
export const notice = (text: string): Problem => ({ text, details: "" });

/** For a failure SundayLoops doesn't recognise: "Saving X didn't work, …". */
export const unrecognised = (doing: string, e: unknown, action?: ProblemAction): Problem =>
  problem(`${doing} didn't work, for a reason SundayLoops doesn't recognise.`, e, action);

const kept = " Your changes are still here.";
const sentence = (s: string) => (/[.!?”"]$/.test(s) ? s : `${s}.`);

// MARK: Opening a project

export function openProblem(name: string, e: unknown, actions: { checkForUpdates?: ProblemAction; tryAgain?: ProblemAction } = {}): Problem {
  if (e instanceof NewerFileError) return problem(`${name} was made by a newer version of SundayLoops.`, e, actions.checkForUpdates);
  if (e instanceof ProjectFileError) return problem(`${name} is damaged, so it can't be opened.`, e);
  switch (failure(e).kind) {
    case "not-found": return problem(`Couldn't find ${name}. It may have been moved, renamed or deleted, or be on a drive that isn't connected.`, e);
    case "not-project": return problem(`${name} isn't a SundayLoops project.`, e);
    case "damaged": return problem(`${name} is damaged, so it can't be opened.`, e);
    case "permission": case "outside-scope": return problem(`SundayLoops isn't allowed to open ${name}.`, e);
    case "cloud": return problem(`${name} is stored online and isn't on this computer yet.`, e, actions.tryAgain);
    case "in-use": return problem(`${name} is open in another app, so it can't be read.`, e, actions.tryAgain);
    case "disk-full": return problem(`Couldn't open ${name}: the disk is full.`, e);
    default: return unrecognised(`Opening ${name}`, e);
  }
}

// MARK: Saving the project

/**
 * Saving the project to `name` failed. `untitled`: the backup of an untitled
 * design; `retrying`: SundayLoops will try again by itself (another app had it).
 */
export function saveProblem(name: string, e: unknown, opts: { untitled?: boolean; retrying?: boolean; saveAs?: ProblemAction } = {}): Problem {
  const { saveAs } = opts;
  if (opts.untitled) return problem("SundayLoops couldn't keep a backup of this untitled design.", e, saveAs);
  switch (failure(e).kind) {
    case "permission": case "outside-scope": return problem(`Couldn't save ${name}: SundayLoops isn't allowed to change it or its folder.${kept}`, e, saveAs);
    case "disk-full": return problem(`Couldn't save ${name}: the disk is full.${kept}`, e, saveAs);
    case "in-use": case "cloud":
      return problem(`Couldn't save ${name}: another app has it open, often a cloud storage app while syncing.`
        + (opts.retrying ? " SundayLoops will try again in a moment." : "") + kept, e, opts.retrying ? undefined : saveAs);
    case "not-found": return problem(`Couldn't save ${name}: its folder isn't there any more.${kept}`, e, saveAs);
    case "read-only": return problem(`Couldn't save ${name}: the drive is read-only.${kept}`, e, saveAs);
    case "name-too-long": return problem(`Couldn't save ${name}: its name and folders are too long for Windows.${kept}`, e, saveAs);
    default: return problem(`Saving ${name} didn't work, for a reason SundayLoops doesn't recognise.${kept}`, e, saveAs);
  }
}

/** Kinds worth trying again by themselves: another app (a sync client, say) has the file for a moment. */
export const passing = (e: unknown) => { const k = failure(e).kind; return k === "in-use" || k === "cloud"; };

/** Why a file couldn't be written or copied, to follow "Couldn't …: ". Undefined if not recognised. */
function writeReason(kind: FailureKind): string | undefined {
  switch (kind) {
    case "permission": case "outside-scope": return "SundayLoops isn't allowed to change that folder";
    case "disk-full": return "the disk is full";
    case "in-use": case "cloud": return "another app has a file open";
    case "not-found": return "a file or folder isn't there any more";
    case "read-only": return "the drive is read-only";
    case "name-too-long": return "the names and folders are too long for Windows";
    default: return undefined;
  }
}

/** The images of a project or preset couldn't be copied into `name`. */
export function copyImagesProblem(name: string, e: unknown): Problem {
  const why = writeReason(failure(e).kind);
  return why ? problem(`Couldn't copy the images into ${name}: ${why}.`, e) : unrecognised(`Copying the images into ${name}`, e);
}

// MARK: Exporting

export interface ExportFacts {
  /** The video's file name. */
  name: string;
  /** Its size, when it was made and couldn't be written. */
  bytes?: number;
  /** The GPU lost its device during the export. */
  gpuLost?: boolean;
}

export function exportProblem(e: unknown, facts: ExportFacts): Problem {
  if (facts.gpuLost || e instanceof GpuLostError) return problem("The export stopped because the graphics card stopped responding.", e);
  if (e instanceof ExportStalledError) return problem("The export stopped because the graphics card or video encoder stopped responding, which can happen when the computer sleeps.", e);
  if (e instanceof EncoderUnsupportedError) return problem(`This computer's video encoder can't make ${e.width}×${e.height} at ${e.fps} fps.`, e);
  if (e instanceof EncoderFailedError) return problem("The video encoder stopped part way through, so the file wasn't finished.", e);
  switch (failure(e).kind) {
    case "permission": case "outside-scope": return problem("Couldn't save the video: SundayLoops isn't allowed to write in that folder.", e);
    case "read-only": return problem("Couldn't save the video: the drive is read-only.", e);
    case "disk-full": return problem("Couldn't save the video: the disk is full." + (facts.bytes ? ` It needed about ${Math.max(1, Math.round(facts.bytes / 1e6))} MB.` : ""), e);
    case "in-use": case "cloud": return problem(`Couldn't replace ${facts.name}: another app has it open.`, e);
    case "not-found": return problem("Couldn't save the video: the folder isn't there any more.", e);
    case "name-too-long": return problem("Couldn't save the video: its name and folders are too long for Windows.", e);
    default: return unrecognised("Exporting", e);
  }
}

// MARK: Images

/** Adding an image to the design (or a palette from one) failed. */
export function imageProblem(name: string, e: unknown): Problem {
  if (e instanceof ImportError) return problem(`SundayLoops can't read ${name} as an image.`, e);
  if (e instanceof TransparentImageError) return problem(`${name} is mostly transparent, so there are no colours to take a palette from.`, e);
  switch (failure(e).kind) {
    case "not-found": return problem(`Couldn't find ${name}. It may have been moved, renamed or deleted.`, e);
    case "permission": case "outside-scope": return problem(`SundayLoops isn't allowed to open ${name}.`, e);
    case "cloud": return problem(`${name} is stored online and isn't on this computer yet.`, e);
    case "in-use": return problem(`${name} is open in another app, so it can't be read.`, e);
    case "disk-full": return problem(`Couldn't add ${name}: the disk is full.`, e);
    default: return unrecognised(`Adding ${name}`, e);
  }
}

// MARK: Your palettes and presets

/** Reading the user's own palettes and presets at launch failed. */
export const storesProblem = (e: unknown): Problem =>
  problem("Couldn't read your saved palettes and presets, so they aren't listed. The built-in ones still work.", e);

/**
 * Changing one of the user's palettes or presets failed: `what` completes
 * "Couldn't …" ("save the preset “Soft lights”"), `doing` starts a sentence ("Saving the preset “Soft lights”").
 */
export function storeProblem(what: string, doing: string, e: unknown): Problem {
  // The store's own refusals ("“Dusk” is a built-in palette") are already plain; the advice after them is for the assistant.
  if (e instanceof UserStoreError) return problem(sentence(e.message.replace(/; choose another name$/, "")), e);
  const k = failure(e).kind;
  const why = k === "permission" || k === "outside-scope" ? "SundayLoops isn't allowed to change its own settings folder" : writeReason(k);
  return why ? problem(`Couldn't ${what}: ${why}.`, e) : unrecognised(doing, e);
}

// MARK: Updates

export function updateProblem(e: unknown, installing: boolean, tryAgain?: ProblemAction): Problem {
  switch (failure(e).kind) {
    case "offline": return problem(`Couldn't ${installing ? "download the update" : "check for updates"}: SundayLoops can't reach the internet.`, e);
    case "cant-install": case "permission": case "read-only": return problem("The update can't be installed where SundayLoops is now.", e);
    case "damaged": return problem("The update didn't download properly.", e, tryAgain);
    case "disk-full": return problem("Couldn't install the update: the disk is full.", e);
    default: return unrecognised(installing ? "Installing the update" : "Checking for updates", e);
  }
}

// MARK: Graphics

/** The design couldn't be drawn (a layer's kernel, or something else in the renderer). */
export function drawProblem(e: unknown, typeName: (id: string) => string): Problem {
  if (e instanceof KernelError) return problem(`Something went wrong drawing ${typeName(e.layerType)}. This is a bug in SundayLoops.`, e);
  return unrecognised("Drawing the design", e);
}

export const gpuLostProblem = (detail: string, restart: ProblemAction): Problem =>
  ({ text: "The graphics card stopped responding, so the preview stopped. Your design is safe.", details: detail, action: restart });

export const gpuMemoryProblem = (detail: string): Problem => ({ text: "The graphics card ran out of memory.", details: detail });

/** What Copy Details puts on the clipboard: the raw error, and what it happened on. */
export async function detailsText(p: Problem, gpu: string): Promise<string> {
  let version = "";
  try { const { getVersion } = await import("@tauri-apps/api/app"); version = await getVersion(); } catch { /* a plain browser */ }
  return [p.text, "", p.details || "(no further details)", "",
    `SundayLoops ${version || "(development)"}`, navigator.userAgent, `GPU: ${gpu || "unknown"}`].join("\n");
}
