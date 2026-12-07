// WebKit's H.264 encoder (in Tauri's WKWebView on the Mac) marks its stream
// full range in the SPS (video_full_range_flag = 1), although it's given
// video-range NV12 and told so. Players trust the SPS, so blacks come out
// lifted (16 shown as 16/255 rather than black). This finds that bit in the
// sequence parameter set and clears it. Flipping one bit keeps every length
// the same; emulation prevention is redone in case the change needs it.

class Bits {
  pos = 0;
  constructor(readonly b: Uint8Array) {}
  u1() { const v = (this.b[this.pos >> 3] >> (7 - (this.pos & 7))) & 1; this.pos++; return v; }
  u(n: number) { let v = 0; for (let i = 0; i < n; i++) v = v * 2 + this.u1(); return v; }
  ue() { let z = 0; while (this.u1() === 0) { z++; if (z > 31) throw new Error("bad SPS"); } return (2 ** z - 1) + this.u(z); }
  se() { const k = this.ue(); return k % 2 ? (k + 1) / 2 : -k / 2; }
}

const unescape = (b: Uint8Array) => {
  const out: number[] = [];
  let zeros = 0;
  for (const x of b) {
    if (zeros >= 2 && x === 3) { zeros = 0; continue; }   // emulation prevention byte
    out.push(x);
    zeros = x === 0 ? zeros + 1 : 0;
  }
  return new Uint8Array(out);
};

const escape = (b: Uint8Array) => {
  const out: number[] = [];
  let zeros = 0;
  for (const x of b) {
    if (zeros >= 2 && x <= 3) { out.push(3); zeros = 0; }
    out.push(x);
    zeros = x === 0 ? zeros + 1 : 0;
  }
  return new Uint8Array(out);
};

/** The bit position (in the unescaped NAL, header included) of video_full_range_flag, or null if absent. */
function fullRangeBit(rbsp: Uint8Array): number | null {
  const r = new Bits(rbsp);
  r.u(8);                                     // NAL header
  const profile = r.u(8); r.u(8); r.u(8); r.ue();
  if ([100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].includes(profile)) {
    const chroma = r.ue();
    if (chroma === 3) r.u1();
    r.ue(); r.ue(); r.u1();
    if (r.u1()) {
      for (let i = 0; i < (chroma !== 3 ? 8 : 12); i++) {
        if (!r.u1()) continue;
        let last = 8, next = 8;
        for (let j = 0; j < (i < 6 ? 16 : 64); j++) {
          if (next !== 0) next = (last + r.se() + 256) % 256;
          last = next === 0 ? last : next;
        }
      }
    }
  }
  r.ue();
  const poc = r.ue();
  if (poc === 0) r.ue();
  else if (poc === 1) { r.u1(); r.se(); r.se(); const n = r.ue(); for (let i = 0; i < n; i++) r.se(); }
  r.ue(); r.u1(); r.ue(); r.ue();
  if (!r.u1()) r.u1();
  r.u1();
  if (r.u1()) { r.ue(); r.ue(); r.ue(); r.ue(); }
  if (!r.u1()) return null;                   // no VUI
  if (r.u1()) { if (r.u(8) === 255) { r.u(16); r.u(16); } }
  if (r.u1()) r.u1();
  if (!r.u1()) return null;                   // no video signal type
  r.u(3);
  return r.pos;
}

/** One SPS NAL (escaped, with header) made video range. Returns it unchanged if it already is. */
export function videoRangeSPS(nal: Uint8Array): Uint8Array {
  const rbsp = unescape(nal);
  const bit = fullRangeBit(rbsp);
  if (bit === null || ((rbsp[bit >> 3] >> (7 - (bit & 7))) & 1) === 0) return nal;
  rbsp[bit >> 3] &= ~(1 << (7 - (bit & 7)));
  return escape(rbsp);
}

export function isFullRangeSPS(nal: Uint8Array): boolean {
  const rbsp = unescape(nal);
  const bit = fullRangeBit(rbsp);
  return bit !== null && ((rbsp[bit >> 3] >> (7 - (bit & 7))) & 1) === 1;
}

/** The avcC (decoder configuration) with every SPS made video range. */
export function videoRangeAvcC(avcC: Uint8Array): Uint8Array {
  const out: number[] = [...avcC.subarray(0, 5)];
  let p = 5;
  const nSPS = avcC[p++] & 0x1f;
  out.push(0xe0 | nSPS);
  for (let i = 0; i < nSPS; i++) {
    const len = (avcC[p] << 8) | avcC[p + 1]; p += 2;
    const sps = videoRangeSPS(avcC.subarray(p, p + len)); p += len;
    out.push(sps.length >> 8, sps.length & 0xff, ...sps);
  }
  out.push(...avcC.subarray(p));            // PPS and any extension, unchanged
  return new Uint8Array(out);
}

/** Samples (4-byte length-prefixed NALs) with any in-band SPS made video range. */
export function videoRangeSample(data: Uint8Array): Uint8Array {
  const parts: Uint8Array[] = [];
  let p = 0, changed = false;
  while (p + 4 <= data.length) {
    const len = ((data[p] << 24) | (data[p + 1] << 16) | (data[p + 2] << 8) | data[p + 3]) >>> 0;
    let nal = data.subarray(p + 4, p + 4 + len);
    if ((nal[0] & 0x1f) === 7) { const fixed = videoRangeSPS(nal); if (fixed !== nal) { nal = fixed; changed = true; } }
    const head = new Uint8Array(4); new DataView(head.buffer).setUint32(0, nal.length);
    parts.push(head, nal);
    p += 4 + len;
  }
  if (!changed) return data;
  const out = new Uint8Array(parts.reduce((n, x) => n + x.length, 0));
  let o = 0; for (const x of parts) { out.set(x, o); o += x.length; }
  return out;
}
