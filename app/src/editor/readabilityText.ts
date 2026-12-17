// The readability chip's words (ReadabilityChip): the same brightness and
// flash check Randomise and the AI assistant use (checks/comfort.ts), said
// for someone editing by hand, with what to do about it in the hint, and
// as a sentence in the Export sheet. The chip's popover (ReadabilityPanel)
// says what it means and offers the fixes worked out here.

import { brightnessPasses, flashPasses, maxMeanLuminance, type ComfortResult } from "../checks/comfort";
import type { Layer } from "../core/project";

export interface ReadabilityStatus {
  ok: boolean;
  /** A few words, on the chip. */
  label: string;
  /** What it means and what to do, on hover. */
  hint: string;
  /** What it means, in the chip's popover (which offers the fixes beside it). */
  meaning: string;
  /** A sentence, for the Export sheet. */
  sentence: string;
}

const seconds = (r: ComfortResult) => (r.brightestFrame / r.frameRate).toFixed(1);

const brightMeaning = (r: ComfortResult) =>
  `At its brightest (${seconds(r)} s into the loop) the picture is too light for white lyrics to stand out.`;
const brightHint = (r: ComfortResult) => `${brightMeaning(r)} ` +
  "To fix it, lower Brightness under Whole design, use darker colours, or lower the opacity of the brightest layers. " +
  "Turning on Text safe (also under Whole design) dims where the lyrics go, which helps them read.";

const flashMeaning = "Part of the picture flickers more than three times a second, which can be unsafe for people with photosensitive epilepsy.";
const flashHint = `${flashMeaning} ` +
  "Slow the twinkle, flicker or speed of the layer that flashes, or make it fainter.";

export function readabilityStatus(r: ComfortResult): ReadabilityStatus {
  const bright = !brightnessPasses(r), flash = !flashPasses(r);
  if (bright && flash) return { ok: false, label: "Too bright, and flashes", hint: `${brightHint(r)}\n\n${flashHint}`,
    meaning: `${brightMeaning(r)}\n\n${flashMeaning}`,
    sentence: "Too bright for white lyrics to read well, and part of it flashes too fast." };
  if (bright) return { ok: false, label: "Too bright for lyrics", hint: brightHint(r), meaning: brightMeaning(r), sentence: "Too bright for white lyrics to read well." };
  if (flash) return { ok: false, label: "Flashes too fast", hint: flashHint, meaning: flashMeaning, sentence: "Part of it flashes too fast, which can be unsafe for some people." };
  const fine = "Its brightest moment stays dark enough for white lyrics, and nothing flashes. Checked over the whole loop after each change.";
  return { ok: true, label: "Readable", hint: fine, meaning: fine,
    sentence: "White lyrics will read over it, and nothing flashes." };
}

/**
 * The grade's Brightness (stops) that brings the brightest moment just under the
 * limit, or undefined if it can't go lower. The grade multiplies the light by
 * 2^stops before contrast, so this is exact with no contrast and close with
 * some; the chip checks again after the change either way.
 */
export function brightnessToFit(r: ComfortResult, brightness: number, min: number): number | undefined {
  if (brightnessPasses(r) || !(r.brightestMean > 0)) return undefined;
  const next = Math.max(min, brightness + Math.log2((0.9 * maxMeanLuminance) / r.brightestMean));
  return next < brightness - 0.01 ? next : undefined;
}

/** Settings that make a layer flicker: the likely cause when the design flashes. */
const flickerSettings = ["twinkle", "flicker", "glint"];

/** The visible layers with a flicker, twinkle or glint turned up, top first: where to look when it flashes. */
export function flickeringLayers(layers: readonly Layer[]): Layer[] {
  return layers.filter((l) => l.isVisible && l.opacity > 0
    && flickerSettings.some((id) => { const v = l.content.params[id]; return typeof v === "number" && v > 0; })).reverse();
}
