// Randomise's words: why variations weren't kept, and what to try next,
// which depends on the strength and on what went wrong (RandomisePanel).

import type { Rejection } from "../checks/safeRandomiser";
import type { Strength } from "../core/randomiser";

export type Rejections = Record<Rejection, number>;

export const noRejections = (): Rejections => ({ limits: 0, bright: 0, flash: 0 });

/** "9 were too bright for lyrics, 2 flashed and 1 went past a setting's limit." Empty if none. */
export function whyNotKept(r: Rejections): string {
  const parts: string[] = [];
  if (r.bright) parts.push(`${r.bright} ${r.bright === 1 ? "was" : "were"} too bright for lyrics`);
  if (r.flash) parts.push(`${r.flash} flashed`);
  if (r.limits) parts.push(`${r.limits} went past a setting's limit`);
  if (!parts.length) return "";
  const list = parts.length === 1 ? parts[0] : `${parts.slice(0, -1).join(", ")} and ${parts.at(-1)}`;
  return list[0].toUpperCase() + list.slice(1) + ".";
}

/** What to try when fewer variations were kept than asked for. */
export function advice(strength: Strength, r: Rejections): string {
  if (strength !== "subtle") return "Subtle makes smaller changes, which keep to the limits more often.";
  const most = (Object.entries(r) as [Rejection, number][]).sort((a, b) => b[1] - a[1])[0];
  if (!most || most[1] === 0) return "Try More for another set.";
  switch (most[0]) {
    case "bright": return "Even small changes made it too bright. Darken the design a little (Brightness, under Whole design) and try again.";
    case "flash": return "Even small changes made it flash. Slow or soften the twinkling or flickering layers and try again.";
    case "limits": return "Its settings are near their limits. Move them back from the ends and try again.";
  }
}
