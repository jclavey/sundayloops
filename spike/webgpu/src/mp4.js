// A minimal MP4 writer for one H.264 track: ftyp, mdat, moov. Samples are
// AVCC (length-prefixed), as WebCodecs gives them with avc.format "avc".
// Tags the track Rec. 709, video range (colr nclx), as the Mac export does.

class Writer {
  constructor() { this.parts = []; this.length = 0; }
  bytes(b) { this.parts.push(b); this.length += b.byteLength; }
  u8(v) { this.bytes(new Uint8Array([v])); }
  u16(v) { const b = new DataView(new ArrayBuffer(2)); b.setUint16(0, v); this.bytes(new Uint8Array(b.buffer)); }
  u32(v) { const b = new DataView(new ArrayBuffer(4)); b.setUint32(0, v >>> 0); this.bytes(new Uint8Array(b.buffer)); }
  i32(v) { const b = new DataView(new ArrayBuffer(4)); b.setInt32(0, v); this.bytes(new Uint8Array(b.buffer)); }
  str(s) { this.bytes(new TextEncoder().encode(s)); }
  zeros(n) { this.bytes(new Uint8Array(n)); }
  concat() {
    const out = new Uint8Array(this.length);
    let o = 0;
    for (const p of this.parts) { out.set(p, o); o += p.byteLength; }
    return out;
  }
}

function box(type, ...children) {
  const w = new Writer();
  const body = new Writer();
  for (const c of children) body.bytes(c);
  w.u32(8 + body.length); w.str(type); w.bytes(body.concat());
  return w.concat();
}
function full(type, version, flags, fill, ...children) {
  const w = new Writer();
  w.u8(version); w.u8((flags >> 16) & 255); w.u8((flags >> 8) & 255); w.u8(flags & 255);
  fill(w);
  return box(type, w.concat(), ...children);
}
const matrix = (w) => { for (const v of [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000]) w.u32(v); };

/// samples: [{ data: Uint8Array, key: bool, pts: ticks, dts: ticks }] in decode order.
export function mp4({ width, height, timescale, frameDuration, avcC, samples }) {
  const n = samples.length;
  const duration = n * frameDuration;
  const ftyp = box("ftyp", (() => { const w = new Writer(); w.str("isom"); w.u32(512); w.str("isomiso2avc1mp41"); return w.concat(); })());
  const mdatSize = 8 + samples.reduce((s, x) => s + x.data.byteLength, 0);
  const dataOffset = ftyp.byteLength + 8;

  const avc1 = (() => {
    const w = new Writer();
    w.zeros(6); w.u16(1);                 // reserved, data reference index
    w.zeros(16);                           // pre_defined, reserved
    w.u16(width); w.u16(height);
    w.u32(0x00480000); w.u32(0x00480000);  // 72 dpi
    w.u32(0); w.u16(1);                    // reserved, frame count
    w.zeros(32);                           // compressor name
    w.u16(0x18); w.u16(0xffff);            // depth, pre_defined
    const colr = (() => { const c = new Writer(); c.str("nclx"); c.u16(1); c.u16(1); c.u16(1); c.u8(0); return box("colr", c.concat()); })();
    return box("avc1", w.concat(), box("avcC", avcC), colr);
  })();

  const reordered = samples.some((s) => s.pts !== s.dts);
  const stbl = box("stbl",
    full("stsd", 0, 0, (w) => w.u32(1), avc1),
    full("stts", 0, 0, (w) => { w.u32(1); w.u32(n); w.u32(frameDuration); }),
    ...(reordered ? [full("ctts", 1, 0, (w) => { w.u32(n); for (const s of samples) { w.u32(1); w.i32(s.pts - s.dts); } })] : []),
    full("stss", 0, 0, (w) => { const k = samples.map((s, i) => s.key ? i + 1 : 0).filter(Boolean); w.u32(k.length); k.forEach((i) => w.u32(i)); }),
    full("stsc", 0, 0, (w) => { w.u32(1); w.u32(1); w.u32(n); w.u32(1); }),
    full("stsz", 0, 0, (w) => { w.u32(0); w.u32(n); for (const s of samples) w.u32(s.data.byteLength); }),
    full("stco", 0, 0, (w) => { w.u32(1); w.u32(dataOffset); }),
  );
  const minf = box("minf",
    full("vmhd", 0, 1, (w) => w.zeros(8)),
    box("dinf", full("dref", 0, 0, (w) => w.u32(1), full("url ", 0, 1, () => {}))),
    stbl);
  const mdia = box("mdia",
    full("mdhd", 0, 0, (w) => { w.u32(0); w.u32(0); w.u32(timescale); w.u32(duration); w.u16(0x55c4); w.u16(0); }),
    full("hdlr", 0, 0, (w) => { w.u32(0); w.str("vide"); w.zeros(12); w.str("VideoHandler\0"); }),
    minf);
  const tkhd = full("tkhd", 0, 3, (w) => {
    w.u32(0); w.u32(0); w.u32(1); w.u32(0); w.u32(duration); w.zeros(8);
    w.u16(0); w.u16(0); w.u16(0); w.u16(0); matrix(w); w.u32(width << 16); w.u32(height << 16);
  });
  const mvhd = full("mvhd", 0, 0, (w) => {
    w.u32(0); w.u32(0); w.u32(timescale); w.u32(duration); w.u32(0x10000); w.u16(0x100); w.zeros(10);
    matrix(w); w.zeros(24); w.u32(2);
  });
  const moov = box("moov", mvhd, box("trak", tkhd, mdia));

  const out = new Writer();
  out.bytes(ftyp);
  out.u32(mdatSize); out.str("mdat");
  for (const s of samples) out.bytes(s.data);
  out.bytes(moov);
  return out.concat();
}
