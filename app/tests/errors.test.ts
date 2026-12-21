// Problems in plain words (F30): each kind of failure gets its own sentence,
// the sentences only describe (no advice), and the raw error is kept for
// Copy Details.

import { describe, expect, it } from "vitest";
import { NewerFileError, TransparentImageError } from "../src/core/errors";
import { decodeProject, ProjectFileError } from "../src/core/file";
import {
  copyImagesProblem, drawProblem, exportProblem, failure, imageProblem, openProblem, passing, saveProblem, storeProblem,
  updateProblem, type Problem,
} from "../src/editor/errors";
import { EncoderFailedError, EncoderUnsupportedError, ExportStalledError, GpuLostError } from "../src/export/export";
import { ImportError } from "../src/files/importImage";
import { UserStoreError } from "../src/files/userStore";
import { KernelError } from "../src/render/renderer";

const tagged = (kind: string, os?: number) => `[${kind}${os === undefined ? "" : ` ${os}`}] the system's own words`;
const action = { label: "Save As…", run: () => {} };

/** Advice rather than a description: a sentence (or the part after a colon) that starts with an instruction. */
const advice = /(^|[.:]\s+)(Try|Update|Check|Free|Move|Close|Choose|Use|Restart|Install|Make sure|Please|Open|Save|Export)\b/;
function plain(p: Problem) {
  expect(p.text).not.toMatch(advice);
  expect(p.text).not.toContain("os error");
  expect(p.text).toMatch(/[.]$/);
  return p;
}

describe("the tag from Rust", () => {
  it("reads the kind and OS code, and keeps the rest as the detail", () => {
    expect(failure(new Error("[disk-full 28] No space left on device (os error 28)")))
      .toEqual({ kind: "disk-full", os: 28, detail: "No space left on device (os error 28)" });
    expect(failure("[damaged] it has no project.json")).toEqual({ kind: "damaged", detail: "it has no project.json" });
    expect(failure("something else")).toEqual({ kind: "other", detail: "something else" });
    expect(failure("[made-up 3] x").kind).toBe("other");
  });

  it("tries again by itself only when another app has the file for a moment", () => {
    expect(passing(tagged("in-use", 32))).toBe(true);
    expect(passing(tagged("cloud", 380))).toBe(true);
    expect(passing(tagged("disk-full", 28))).toBe(false);
  });
});

describe("opening a project", () => {
  const open = (e: unknown) => plain(openProblem("Advent.sundayloop", e, { checkForUpdates: { label: "Check for Updates", run: () => {} },
    tryAgain: { label: "Try Again", run: () => {} } }));

  it("says what happened for each kind", () => {
    expect(open(tagged("not-found", 2)).text).toBe("Couldn't find Advent.sundayloop. It may have been moved, renamed or deleted, or be on a drive that isn't connected.");
    expect(open(tagged("not-project")).text).toBe("Advent.sundayloop isn't a SundayLoops project.");
    expect(open(tagged("damaged")).text).toBe("Advent.sundayloop is damaged, so it can't be opened.");
    expect(open(tagged("permission", 13)).text).toBe("SundayLoops isn't allowed to open Advent.sundayloop.");
    expect(open(tagged("outside-scope")).text).toBe("SundayLoops isn't allowed to open Advent.sundayloop.");
    expect(open(tagged("cloud", 380)).text).toBe("Advent.sundayloop is stored online and isn't on this computer yet.");
    expect(open(tagged("in-use", 32)).text).toBe("Advent.sundayloop is open in another app, so it can't be read.");
    expect(open("boom").text).toBe("Opening Advent.sundayloop didn't work, for a reason SundayLoops doesn't recognise.");
  });

  it("a newer file offers Check for Updates; a cloud or busy file, Try Again", () => {
    let thrown: unknown;
    try { decodeProject('{"version": 99}'); } catch (e) { thrown = e; }
    expect(thrown).toBeInstanceOf(NewerFileError);
    const newer = open(thrown);
    expect(newer.text).toBe("Advent.sundayloop was made by a newer version of SundayLoops.");
    expect(newer.action?.label).toBe("Check for Updates");
    expect(newer.details).toContain("file version 99");
    expect(open(tagged("cloud", 380)).action?.label).toBe("Try Again");
    expect(open(tagged("not-found", 2)).action).toBeUndefined();
  });

  it("project JSON that won't read is damaged", () => {
    expect(open(new ProjectFileError("Missing layers")).text).toBe("Advent.sundayloop is damaged, so it can't be opened.");
  });

  it("keeps the raw error for Copy Details, never in the sentence", () => {
    const p = open(new Error("[permission 13] Permission denied (os error 13)"));
    expect(p.details).toBe("[permission 13] Permission denied (os error 13)");
  });
});

describe("saving the project", () => {
  const save = (e: unknown, opts = {}) => plain(saveProblem("Advent.sundayloop", e, { saveAs: action, ...opts }));

  it("says what happened, that the changes are still here, and offers Save As", () => {
    for (const [kind, os, middle] of [
      ["permission", 13, "SundayLoops isn't allowed to change it or its folder"],
      ["disk-full", 28, "the disk is full"],
      ["not-found", 2, "its folder isn't there any more"],
      ["read-only", 30, "the drive is read-only"],
      ["name-too-long", 206, "its name and folders are too long for Windows"],
    ] as const) {
      const p = save(tagged(kind, os));
      expect(p.text).toBe(`Couldn't save Advent.sundayloop: ${middle}. Your changes are still here.`);
      expect(p.action).toBe(action);
    }
  });

  it("another app with the file: says it'll try again (no button) while it will, then offers Save As", () => {
    const retrying = save(tagged("in-use", 32), { retrying: true });
    expect(retrying.text).toBe("Couldn't save Advent.sundayloop: another app has it open, often a cloud storage app while syncing. "
      + "SundayLoops will try again in a moment. Your changes are still here.");
    expect(retrying.action).toBeUndefined();
    const gaveUp = save(tagged("in-use", 32));
    expect(gaveUp.text).not.toContain("try again");
    expect(gaveUp.action).toBe(action);
  });

  it("the untitled backup has its own sentence", () => {
    expect(save(tagged("disk-full", 28), { untitled: true }).text).toBe("SundayLoops couldn't keep a backup of this untitled design.");
  });

  it("an unrecognised failure still says the changes are kept", () => {
    expect(save("boom").text).toBe("Saving Advent.sundayloop didn't work, for a reason SundayLoops doesn't recognise. Your changes are still here.");
  });

  it("images that couldn't be copied", () => {
    expect(plain(copyImagesProblem("the new design", tagged("disk-full", 28))).text).toBe("Couldn't copy the images into the new design: the disk is full.");
  });
});

describe("exporting", () => {
  const facts = { name: "Advent 1080p30 20s.mp4", bytes: 37_400_000 };
  const exp = (e: unknown, more = {}) => plain(exportProblem(e, { ...facts, ...more }));

  it("the encoder", () => {
    expect(exp(new EncoderUnsupportedError(1920, 1080, 60)).text).toBe("This computer's video encoder can't make 1920×1080 at 60 fps.");
    expect(exp(new EncoderFailedError("Export made 590 of 600 frames")).text).toBe("The video encoder stopped part way through, so the file wasn't finished.");
  });

  it("writing the file", () => {
    expect(exp(tagged("permission", 5)).text).toBe("Couldn't save the video: SundayLoops isn't allowed to write in that folder.");
    expect(exp(tagged("disk-full", 112)).text).toBe("Couldn't save the video: the disk is full. It needed about 37 MB.");
    expect(exp(tagged("in-use", 5)).text).toBe("Couldn't replace Advent 1080p30 20s.mp4: another app has it open.");
    expect(exp(tagged("not-found", 3)).text).toBe("Couldn't save the video: the folder isn't there any more.");
  });

  it("the graphics card stopping comes first", () => {
    expect(exp(new Error("whatever the GPU said"), { gpuLost: true }).text).toBe("The export stopped because the graphics card stopped responding.");
    expect(exp(new GpuLostError("lost")).text).toBe("The export stopped because the graphics card stopped responding.");
  });

  it("a stall (after sleep, say)", () => {
    expect(exp(new ExportStalledError("The export stopped: nothing for 31 s")).text).toBe(
      "The export stopped because the graphics card or video encoder stopped responding, which can happen when the computer sleeps.");
  });
});

describe("images, palettes and presets, updates, drawing", () => {
  it("images", () => {
    expect(plain(imageProblem("photo.heic", new ImportError("photo.heic isn't an image this app can read"))).text).toBe("SundayLoops can't read photo.heic as an image.");
    expect(plain(imageProblem("logo.png", new TransparentImageError("too few opaque pixels"))).text)
      .toBe("logo.png is mostly transparent, so there are no colours to take a palette from.");
    expect(plain(imageProblem("logo.png", tagged("cloud", 380))).text).toBe("logo.png is stored online and isn't on this computer yet.");
  });

  it("the store's own refusals keep their words, without the advice", () => {
    expect(plain(storeProblem("save the palette “Dusk”", "Saving the palette “Dusk”", new UserStoreError("“Dusk” is a built-in palette; choose another name"))).text)
      .toBe("“Dusk” is a built-in palette.");
    expect(plain(storeProblem("delete the preset “Glow”", "Deleting the preset “Glow”", tagged("permission", 13))).text)
      .toBe("Couldn't delete the preset “Glow”: SundayLoops isn't allowed to change its own settings folder.");
  });

  it("updates", () => {
    expect(plain(updateProblem(tagged("offline"), false)).text).toBe("Couldn't check for updates: SundayLoops can't reach the internet.");
    expect(plain(updateProblem(tagged("offline"), true)).text).toBe("Couldn't download the update: SundayLoops can't reach the internet.");
    expect(plain(updateProblem(tagged("cant-install"), true)).text).toBe("The update can't be installed where SundayLoops is now.");
    expect(updateProblem(tagged("damaged"), true, { label: "Try Again", run: () => {} }).action?.label).toBe("Try Again");
  });

  it("a layer that won't draw is named", () => {
    expect(plain(drawProblem(new KernelError("snow", "snow: 3:4 error"), () => "Snow")).text).toBe("Something went wrong drawing Snow. This is a bug in SundayLoops.");
  });
});
