// Palettes beyond the built-in list (LoopCore/Palette.swift): random
// harmonious palettes, hue turns (Randomise), colours from an image, and the
// limits on a project palette. Colours are "#RRGGBB", rounded to 8 bits as
// files store them, so a saved result is exactly the same.

import { TransparentImageError } from "./errors";
import { fromOklab, oklab, parseHex, toHex, type Lab } from "./color";
import data from "./data/declarations.json";
import { hash, unit } from "./hash";

const limits = (data as unknown as { limits: { paletteMin: number; paletteMax: number } }).limits;
/** A project palette has this many colours. */
export const paletteCount = { min: limits.paletteMin, max: limits.paletteMax };

export type Scheme = "analogous" | "complementary" | "triadic" | "monochrome";
export const schemes: readonly Scheme[] = ["analogous", "complementary", "triadic", "monochrome"];

/** Oklab to linear sRGB, unclamped (for gamut checks). */
export function toLinear([L, A, B]: Lab): [number, number, number] {
  const l = Math.pow(L + 0.3963377774 * A + 0.2158037573 * B, 3);
  const m = Math.pow(L - 0.1055613458 * A - 0.0638541728 * B, 3);
  const s = Math.pow(L - 0.0894841775 * A - 1.2914855480 * B, 3);
  return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s];
}

/** An Oklch colour, with chroma reduced until it's inside sRGB. */
export function oklch(l: number, c: number, hueDegrees: number): string {
  const a = (hueDegrees * Math.PI) / 180;
  let chroma = c;
  const inside = (x: number) => x >= -1e-4 && x <= 1.0001;
  for (;;) {
    const lab: Lab = [l, chroma * Math.cos(a), chroma * Math.sin(a)];
    if (toLinear(lab).every(inside) || chroma <= 0) return toHex(fromOklab(lab));
    chroma -= 0.005;
  }
}

/** A harmonious palette from a seed: five colours from near-black to a light
 *  accent, with little colour in the darks, built in Oklch. The same seed and
 *  scheme always give the same palette. */
export function randomPalette(seed: number, scheme?: Scheme): string[] {
  const h = (i: number) => unit(hash(seed, 0x9a1e77e5, i));
  const s = scheme ?? schemes[Math.trunc(h(0) * schemes.length)];
  const base = h(1) * 360;
  const accent = { analogous: base + (h(2) < 0.5 ? -1 : 1) * (25 + 20 * h(3)), complementary: base + 180,
    triadic: base + (h(2) < 0.5 ? 120 : 240), monochrome: base }[s];
  // Lightness from near-black up; chroma grows towards the lighter colours.
  const steps: [number, number, number][] = [
    [0.13 + 0.03 * h(4), 0.025 + 0.02 * h(5), base],
    [0.22 + 0.05 * h(6), 0.04 + 0.03 * h(7), base],
    [0.36 + 0.08 * h(8), 0.06 + 0.04 * h(9), s === "triadic" ? base + (accent - base) / 2 : base],
    [0.62 + 0.1 * h(10), 0.09 + 0.05 * h(11), accent],
    [0.88 + 0.06 * h(12), 0.04 + 0.04 * h(13), accent],
  ];
  return steps.map(([l, c, hue]) => oklch(l, c, hue));
}

/** The same colours with their hues turned in Oklch; lightness and
 *  colourfulness are kept (within sRGB). */
export function turnHues(colors: readonly string[], degrees: number): string[] {
  if (degrees === 0) return [...colors];
  return colors.map((hex) => {
    const [L, a, b] = oklab(parseHex(hex)!);
    const chroma = Math.sqrt(a * a + b * b);
    if (chroma <= 1e-4) return hex;
    return oklch(L, chroma, (Math.atan2(b, a) * 180) / Math.PI + degrees);
  });
}

/** Cluster centres in Oklab, sorted by lightness: k-means started from
 *  evenly spaced lightnesses, so the same points always give the same result. */
export function kMeans(points: Lab[], k: number, iterations = 12): Lab[] {
  const sorted = [...points].sort((p, q) => p[0] - q[0]);
  let centres: Lab[] = Array.from({ length: k }, (_, j) => sorted[Math.min(sorted.length - 1, Math.trunc(((j * 2 + 1) * sorted.length) / (2 * k)))]);
  for (let it = 0; it < iterations; it++) {
    const sums = centres.map((): Lab => [0, 0, 0]);
    const counts = centres.map(() => 0);
    for (const p of points) {
      let best = 0, bestD = Infinity;
      centres.forEach((c, j) => {
        const d = (p[0] - c[0]) ** 2 + (p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2;
        if (d < bestD) { bestD = d; best = j; }
      });
      for (let i = 0; i < 3; i++) sums[best][i] += p[i];
      counts[best]++;
    }
    centres = centres.map((c, j) => (counts[j] > 0 ? sums[j].map((s) => s / counts[j]) as Lab : c));
  }
  return [...centres].sort((p, q) => p[0] - q[0]);
}

/** An image's main colours, from dark to light (Palettes.extract): k-means
 *  in Oklab on a copy at most 64 pixels on its longer side. */
export async function paletteFromImage(blob: Blob, k = 5): Promise<string[]> {
  const bitmap = await createImageBitmap(blob);
  const scale = Math.min(1, 64 / Math.max(bitmap.width, bitmap.height));
  const w = Math.max(1, Math.round(bitmap.width * scale)), h = Math.max(1, Math.round(bitmap.height * scale));
  const canvas = new OffscreenCanvas(w, h);
  const ctx = canvas.getContext("2d")!;
  ctx.drawImage(bitmap, 0, 0, w, h);
  bitmap.close();
  // getImageData gives straight (unpremultiplied) colour.
  const px = ctx.getImageData(0, 0, w, h).data;
  const points: Lab[] = [];
  for (let i = 0; i < px.length; i += 4) {
    if (px[i + 3] > 128) points.push(oklab({ r: px[i] / 255, g: px[i + 1] / 255, b: px[i + 2] / 255 }));
  }
  if (points.length < k) throw new TransparentImageError("The image has too few opaque pixels for a palette");
  return kMeans(points, k).map((c) => toHex(fromOklab(c)));
}
