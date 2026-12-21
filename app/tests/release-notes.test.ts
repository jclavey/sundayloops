// The update window's release notes, read from the tag's message (latest.json).

import { describe, expect, it } from "vitest";
import { readNotes } from "../src/editor/releaseNotes";

describe("release notes", () => {
  it("drops the title line and git trailers, and reads the summary and list", () => {
    const notes = "SundayLoops 2.1.1\n\nProjects stay safe in older versions.\n\n- One **bold** thing.\n- Two,\n  wrapped.\n\nCo-Authored-By: Someone <x@y>";
    expect(readNotes(notes)).toEqual([
      { kind: "paragraph", runs: [{ text: "Projects stay safe in older versions.", bold: false }] },
      { kind: "list", items: [
        [{ text: "One ", bold: false }, { text: "bold", bold: true }, { text: " thing.", bold: false }],
        [{ text: "Two, wrapped.", bold: false }],
      ] },
    ]);
  });

  it("keeps headings and plain text, and nothing becomes HTML", () => {
    const blocks = readNotes("## Fixed\n<b>not bold</b>");
    expect(blocks).toEqual([
      { kind: "heading", runs: [{ text: "Fixed", bold: false }] },
      { kind: "paragraph", runs: [{ text: "<b>not bold</b>", bold: false }] },
    ]);
  });

  it("is empty for a title alone", () => {
    expect(readNotes("SundayLoops 0.1.1\n\nCo-Authored-By: Claude <noreply@anthropic.com>")).toEqual([]);
  });
});
