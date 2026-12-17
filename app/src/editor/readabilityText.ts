// The readability chip's words (ReadabilityChip): the same brightness and
// flash check Randomise and the AI assistant use (checks/comfort.ts), said
// for someone editing by hand, with what to do about it in the hint, and
// as a sentence in the Export sheet.

import { brightnessPasses, flashPasses, type ComfortResult } from "../checks/comfort";

export interface ReadabilityStatus {
  ok: boolean;
  /** A few words, on the chip. */
  label: string;
  /** What it means and what to do, on hover. */
  hint: string;
  /** A sentence, for the Export sheet. */
  sentence: string;
}

const seconds = (r: ComfortResult) => (r.brightestFrame / r.frameRate).toFixed(1);

const brightHint = (r: ComfortResult) =>
  `At its brightest (${seconds(r)} s into the loop) the picture is too light for white lyrics to stand out. ` +
  "To fix it, lower Brightness under Whole design, use darker colours, or lower the opacity of the brightest layers. " +
  "Turning on Text safe (also under Whole design) dims where the lyrics go, which helps them read.";

const flashHint = "Part of the picture flickers more than three times a second, which can be unsafe for people with photosensitive epilepsy. " +
  "Slow the twinkle, flicker or speed of the layer that flashes, or make it fainter.";

export function readabilityStatus(r: ComfortResult): ReadabilityStatus {
  const bright = !brightnessPasses(r), flash = !flashPasses(r);
  if (bright && flash) return { ok: false, label: "Too bright, and flashes", hint: `${brightHint(r)}\n\n${flashHint}`,
    sentence: "Too bright for white lyrics to read well, and part of it flashes too fast." };
  if (bright) return { ok: false, label: "Too bright for lyrics", hint: brightHint(r), sentence: "Too bright for white lyrics to read well." };
  if (flash) return { ok: false, label: "Flashes too fast", hint: flashHint, sentence: "Part of it flashes too fast, which can be unsafe for some people." };
  return { ok: true, label: "Readable",
    hint: "Its brightest moment stays dark enough for white lyrics, and nothing flashes. Checked over the whole loop after each change.",
    sentence: "White lyrics will read over it, and nothing flashes." };
}
