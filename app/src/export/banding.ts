// Banding (as the Swift app's BandingMeter): decoded luma against the ideal,
// unquantised luma of the same frame, after a box blur that averages away
// dither and grain. What's left is low-frequency error such as contour
// steps: RMS in 8-bit codes. The grain itself measures a little (more for
// coarser grain), so compare an export with its own frames before encoding.

export interface Banding { frame: number; blurredRMS: number; rawRMS: number; mean: number }

/** Ideal video-range luma from an RGBA float frame (rows from the top). */
export function idealLuma(rgba: Float32Array): Float64Array {
  const out = new Float64Array(rgba.length / 4);
  const c = (v: number) => Math.min(Math.max(v, 0), 1);
  for (let i = 0; i < out.length; i++) out[i] = 16 + 219 * (0.2126 * c(rgba[4 * i]) + 0.7152 * c(rgba[4 * i + 1]) + 0.0722 * c(rgba[4 * i + 2]));
  return out;
}

export function banding(luma: Uint8Array, ideal: Float64Array, w: number, h: number, frame: number, r = 6): Banding {
  const n = w * h;
  const err = new Float64Array(n);
  let mean = 0;
  for (let i = 0; i < n; i++) { err[i] = luma[i] - ideal[i]; mean += err[i]; }
  mean /= n;
  let raw = 0;
  for (let i = 0; i < n; i++) { err[i] -= mean; raw += err[i] * err[i]; }
  const blurred = boxBlur(err, w, h, r);
  let sum = 0, count = 0;
  for (let y = r; y < h - r; y++) for (let x = r; x < w - r; x++) { const e = blurred[y * w + x]; sum += e * e; count++; }
  return { frame, blurredRMS: Math.sqrt(sum / count), rawRMS: Math.sqrt(raw / n), mean };
}

function boxBlur(v: Float64Array, w: number, h: number, r: number): Float64Array {
  const tmp = new Float64Array(v.length), out = new Float64Array(v.length), k = 2 * r + 1;
  const cl = (x: number, hi: number) => Math.min(Math.max(x, 0), hi);
  for (let y = 0; y < h; y++) {
    let acc = 0;
    for (let x = -r; x <= r; x++) acc += v[y * w + cl(x, w - 1)];
    for (let x = 0; x < w; x++) {
      tmp[y * w + x] = acc / k;
      acc += v[y * w + Math.min(x + r + 1, w - 1)] - v[y * w + Math.max(x - r, 0)];
    }
  }
  for (let x = 0; x < w; x++) {
    let acc = 0;
    for (let y = -r; y <= r; y++) acc += tmp[cl(y, h - 1) * w + x];
    for (let y = 0; y < h; y++) {
      out[y * w + x] = acc / k;
      acc += tmp[Math.min(y + r + 1, h - 1) * w + x] - tmp[Math.max(y - r, 0) * w + x];
    }
  }
  return out;
}
