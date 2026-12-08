// Reads back the one H.264 track of an MP4, as the post-export checks need
// it: the avcC, the colour box, and each sample's bytes, decode and
// presentation times and whether it's a keyframe. Handles what our writer
// and AVFoundation make (stco or co64, several samples per chunk, ctts, an
// stss or none, which means every sample is a keyframe); not fragmented files.

export interface Mp4Sample { data: Uint8Array; key: boolean; dts: number; pts: number }

export interface Mp4Track {
  width: number;
  height: number;
  timescale: number;
  /** Track duration in timescale ticks. */
  duration: number;
  codec: string;
  avcC: Uint8Array | null;
  /** The nclx colour box: primaries, transfer, matrix and full range; null if there's none. */
  colour: { primaries: number; transfer: number; matrix: number; fullRange: boolean } | null;
  samples: Mp4Sample[];
}

interface Box { type: string; start: number; end: number; body: number }

function boxes(v: DataView, start: number, end: number): Box[] {
  const out: Box[] = [];
  let p = start;
  while (p + 8 <= end) {
    let size = v.getUint32(p);
    const type = String.fromCharCode(v.getUint8(p + 4), v.getUint8(p + 5), v.getUint8(p + 6), v.getUint8(p + 7));
    let body = p + 8;
    if (size === 1) { size = Number(v.getBigUint64(p + 8)); body = p + 16; }
    else if (size === 0) size = end - p;
    if (size < 8 || p + size > end) throw new Error(`The MP4 is damaged: box ${type} runs past its end`);
    out.push({ type, start: p, end: p + size, body });
    p += size;
  }
  return out;
}

const child = (v: DataView, b: Box, type: string) => boxes(v, b.body, b.end).find((c) => c.type === type);

function need(v: DataView, b: Box, path: string[]): Box {
  let at: Box | undefined = b;
  for (const t of path) {
    if (!at) break;
    at = child(v, at, t);
  }
  if (!at) throw new Error(`The MP4 has no ${path.join("/")} box`);
  return at;
}

export function readMp4(file: Uint8Array): Mp4Track {
  const v = new DataView(file.buffer, file.byteOffset, file.byteLength);
  const top = boxes(v, 0, file.byteLength);
  const moov = top.find((b) => b.type === "moov");
  if (!moov) throw new Error("The MP4 has no moov box");
  const traks = boxes(v, moov.body, moov.end).filter((b) => b.type === "trak");
  const video = traks.find((t) => {
    const hdlr = need(v, t, ["mdia", "hdlr"]);
    return String.fromCharCode(...file.subarray(hdlr.body + 8, hdlr.body + 12)) === "vide";
  });
  if (!video) throw new Error("The MP4 has no video track");
  const mdhd = need(v, video, ["mdia", "mdhd"]);
  const mdhdV1 = v.getUint8(mdhd.body) === 1;
  const timescale = v.getUint32(mdhd.body + (mdhdV1 ? 20 : 12));
  const duration = mdhdV1 ? Number(v.getBigUint64(mdhd.body + 24)) : v.getUint32(mdhd.body + 16);
  const stbl = need(v, video, ["mdia", "minf", "stbl"]);
  const find = (type: string) => boxes(v, stbl.body, stbl.end).find((b) => b.type === type);

  // The sample entry: avc1 (or avc3) with its avcC and colr.
  const stsd = find("stsd")!;
  const entry = boxes(v, stsd.body + 8, stsd.end)[0];
  if (!entry) throw new Error("The MP4 has no sample description");
  const width = v.getUint16(entry.body + 24), height = v.getUint16(entry.body + 26);
  const inner = boxes(v, entry.body + 78, entry.end);
  const avcCBox = inner.find((b) => b.type === "avcC");
  const avcC = avcCBox ? file.slice(avcCBox.body, avcCBox.end) : null;
  const colrBox = inner.find((b) => b.type === "colr");
  let colour: Mp4Track["colour"] = null;
  if (colrBox && String.fromCharCode(...file.subarray(colrBox.body, colrBox.body + 4)) === "nclx") {
    colour = { primaries: v.getUint16(colrBox.body + 4), transfer: v.getUint16(colrBox.body + 6),
      matrix: v.getUint16(colrBox.body + 8), fullRange: (v.getUint8(colrBox.body + 10) & 0x80) !== 0 };
  }
  let codec = entry.type;
  if (avcC && avcC.length >= 4) codec += "." + [avcC[1], avcC[2], avcC[3]].map((x) => x.toString(16).padStart(2, "0")).join("").toUpperCase();

  // Sizes.
  const stsz = find("stsz");
  if (!stsz) throw new Error("The MP4 has no stsz box");
  const fixed = v.getUint32(stsz.body + 4), count = v.getUint32(stsz.body + 8);
  const sizes = Array.from({ length: count }, (_, i) => fixed || v.getUint32(stsz.body + 12 + 4 * i));

  // Decode times (stts) and offsets to presentation time (ctts).
  const dts: number[] = [];
  const stts = find("stts")!;
  let t = 0;
  for (let e = 0, n = v.getUint32(stts.body + 4); e < n; e++) {
    const c = v.getUint32(stts.body + 8 + 8 * e), d = v.getUint32(stts.body + 12 + 8 * e);
    for (let i = 0; i < c; i++) { dts.push(t); t += d; }
  }
  const pts = [...dts];
  const ctts = find("ctts");
  if (ctts) {
    const signed = v.getUint8(ctts.body) === 1;
    let i = 0;
    for (let e = 0, n = v.getUint32(ctts.body + 4); e < n; e++) {
      const c = v.getUint32(ctts.body + 8 + 8 * e);
      const off = signed ? v.getInt32(ctts.body + 12 + 8 * e) : v.getUint32(ctts.body + 12 + 8 * e);
      for (let k = 0; k < c && i < count; k++, i++) pts[i] = dts[i] + off;
    }
  }

  // Keyframes: none listed means every sample is one.
  const stss = find("stss");
  const keys = new Set<number>();
  if (stss) for (let e = 0, n = v.getUint32(stss.body + 4); e < n; e++) keys.add(v.getUint32(stss.body + 8 + 4 * e) - 1);

  // Where each sample is: chunks (stco or co64) and samples per chunk (stsc).
  const stco = find("stco"), co64 = find("co64");
  const chunkOffsets: number[] = [];
  if (stco) for (let e = 0, n = v.getUint32(stco.body + 4); e < n; e++) chunkOffsets.push(v.getUint32(stco.body + 8 + 4 * e));
  else if (co64) for (let e = 0, n = v.getUint32(co64.body + 4); e < n; e++) chunkOffsets.push(Number(v.getBigUint64(co64.body + 8 + 8 * e)));
  else throw new Error("The MP4 has no chunk offsets");
  const stsc = find("stsc")!;
  const runs = Array.from({ length: v.getUint32(stsc.body + 4) }, (_, e) => ({
    first: v.getUint32(stsc.body + 8 + 12 * e) - 1, perChunk: v.getUint32(stsc.body + 12 + 12 * e) }));

  const samples: Mp4Sample[] = [];
  let s = 0;
  for (let c = 0; c < chunkOffsets.length && s < count; c++) {
    const run = runs.filter((r) => r.first <= c).pop();
    if (!run) throw new Error("The MP4's sample table is damaged");
    let at = chunkOffsets[c];
    for (let k = 0; k < run.perChunk && s < count; k++, s++) {
      if (at + sizes[s] > file.byteLength) throw new Error(`The MP4 is cut short: sample ${s} runs past the end`);
      samples.push({ data: file.subarray(at, at + sizes[s]), key: stss ? keys.has(s) : true, dts: dts[s], pts: pts[s] });
      at += sizes[s];
    }
  }
  if (samples.length !== count) throw new Error(`The MP4 lists ${count} samples but its chunks hold ${samples.length}`);
  return { width, height, timescale, duration, codec, avcC, colour, samples };
}
