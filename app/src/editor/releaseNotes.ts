// Release notes for the update window. They're the release tag's message
// (release.yml puts it in latest.json): a "SundayLoops <version>" title line,
// a sentence or two, then a list, in a little Markdown. Read here into blocks
// the window draws itself, so nothing in them becomes HTML.

/** A run of text, bold or not (`**bold**`). */
export interface Run { text: string; bold: boolean }
export type Block =
  | { kind: "paragraph"; runs: Run[] }
  | { kind: "heading"; runs: Run[] }
  | { kind: "list"; items: Run[][] };

/** Lines that aren't for the people using the app: git trailers. */
const trailer = /^(Co-Authored-By|Signed-off-by):/i;

export function runs(text: string): Run[] {
  return text.split(/\*\*(.+?)\*\*/).map((t, i) => ({ text: t, bold: i % 2 === 1 })).filter((r) => r.text);
}

export function readNotes(notes: string): Block[] {
  const lines = notes.replace(/\r\n?/g, "\n").split("\n").filter((l) => !trailer.test(l.trim()));
  // The title line repeats what the window's own title says.
  if (/^#*\s*SundayLoops\s+v?\d\S*\s*$/i.test(lines[0]?.trim() ?? "")) lines.shift();

  const blocks: Block[] = [];
  let paragraph: string[] = [], items: string[] = [];
  const flush = () => {
    if (paragraph.length) blocks.push({ kind: "paragraph", runs: runs(paragraph.join(" ")) });
    if (items.length) blocks.push({ kind: "list", items: items.map(runs) });
    paragraph = []; items = [];
  };
  for (const raw of lines) {
    const line = raw.trim();
    const item = /^[-*•]\s+(.*)$/.exec(line), heading = /^#+\s+(.*)$/.exec(line);
    if (!line) flush();
    else if (heading) { flush(); blocks.push({ kind: "heading", runs: runs(heading[1]) }); }
    else if (item) { if (paragraph.length) flush(); items.push(item[1]); }
    else if (items.length && /^\s/.test(raw)) items[items.length - 1] += ` ${line}`;   // an item that wraps
    else { if (items.length) flush(); paragraph.push(line); }
  }
  flush();
  return blocks;
}
