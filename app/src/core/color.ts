// Colours (LoopCore/Color.swift, PalettePick in Palette.swift). Colours are
// display-encoded sRGB, stored as "#RRGGBB"; gradients and palettes mix in Oklab.

import type { PalettePick } from "./declarations";

export interface RGB { r: number; g: number; b: number }

/** Parses "#RRGGBB" or "RRGGBB"; undefined if it isn't one. */
export function parseHex(hex: string): RGB | undefined {
  const s = hex.trim().replace(/^#/, "");
  if (!/^[0-9a-fA-F]{6}$/.test(s)) return undefined;
  const v = parseInt(s, 16);
  return { r: ((v >> 16) & 255) / 255, g: ((v >> 8) & 255) / 255, b: (v & 255) / 255 };
}

export function toHex(c: RGB): string {
  const ch = (x: number) => Math.round(Math.min(Math.max(x, 0), 1) * 255).toString(16).toUpperCase().padStart(2, "0");
  return `#${ch(c.r)}${ch(c.g)}${ch(c.b)}`;
}

/** The canonical form ("#0E1A2B"), as Swift writes it; throws on a bad colour. */
export function normaliseHex(hex: string): string {
  const c = parseHex(hex);
  if (!c) throw new Error(`Bad colour ${hex}`);
  return toHex(c);
}

export const srgbToLinear = (x: number) => (x <= 0.04045 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4));
const linearToSrgb = (x: number) => (x <= 0.0031308 ? x * 12.92 : 1.055 * Math.pow(x, 1 / 2.4) - 0.055);

export type Lab = [number, number, number];

export function oklab(c: RGB): Lab {
  const r = srgbToLinear(c.r), g = srgbToLinear(c.g), b = srgbToLinear(c.b);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

export function fromOklab([L, A, B]: Lab): RGB {
  const l = Math.pow(L + 0.3963377774 * A + 0.2158037573 * B, 3);
  const m = Math.pow(L - 0.1055613458 * A - 0.0638541728 * B, 3);
  const s = Math.pow(L - 0.0894841775 * A - 1.2914855480 * B, 3);
  return {
    r: linearToSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
    g: linearToSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
    b: linearToSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
  };
}

/** The colours a palette-following setting takes from the palette, fitted to min..max. */
export function pickColors(pick: PalettePick, palette: string[], lo: number, hi: number): string[] {
  if (palette.length === 0) return [];
  const lightness = (h: string) => oklab(parseHex(h)!)[0];
  const byLightness = [...palette].sort((a, b) => lightness(a) - lightness(b));
  let out: string[];
  switch (pick.pick) {
    case "all": out = palette.slice(0, hi); break;
    case "darkest": out = byLightness.slice(0, pick.n).reverse(); break;
    case "lightest": out = byLightness.slice(Math.max(0, byLightness.length - pick.n)).reverse(); break;
    case "darkAndLight": out = [byLightness[0], byLightness[byLightness.length - 1]]; break;
    case "accent": {
      const chroma = (h: string) => { const [, a, b] = oklab(parseHex(h)!); return Math.sqrt(a * a + b * b); };
      let best = palette[0];   // the first of equals, as Swift's max(by:)
      for (const c of palette) if (chroma(best) < chroma(c)) best = c;
      out = [best];
    }
  }
  out = out.slice(0, hi);
  while (out.length < lo) out.push(out[out.length - 1]);
  return out;
}
