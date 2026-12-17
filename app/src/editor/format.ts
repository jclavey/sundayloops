// The printf formats the declarations use ("%.2f", "%.0f°", "%+.2f stops", "%.1f/min").

export function formatValue(fmt: string, v: number): string {
  return fmt.replace(/%(\+?)\.(\d+)f/, (_, plus: string, digits: string) => {
    const s = v.toFixed(+digits);
    return plus && v >= 0 ? "+" + s : s;
  }).replace("%%", "%");
}

/** A grade setting as the inspector shows it: every one as a percentage, like Opacity.
 *  Brightness is stored in stops (the grade multiplies the light by 2^stops), shown as a
 *  change in light: −1 is −50%, +1 is +100%. The rest are stored from 0 to 1 (or −1 to 1)
 *  and shown ×100, signed where the declared format is ("%+.2f"). */
export function gradeText(id: string, fmt: string, v: number): string {
  const pc = Math.round(id === "brightness" ? (2 ** v - 1) * 100 : v * 100);
  const signed = id === "brightness" || fmt.includes("%+");
  return `${signed && pc > 0 ? "+" : ""}${pc === 0 ? 0 : pc}%`;
}

/** A typed grade value, in the units gradeText shows (percentages). */
export function parseGrade(id: string, typed: string): number | undefined {
  const m = typed.replace(",", ".").replace("−", "-").match(/[-+]?\d*\.?\d+/);
  if (!m) return undefined;
  const n = +m[0];
  if (id !== "brightness") return n / 100;
  return n <= -100 ? -1e9 : Math.log2(1 + n / 100);   // -100% or less: the darkest (the slider clamps)
}

/** Motion intensity (a multiple of every speed, 0 to 2) as a percentage: 1 is 100%. */
export const intensityText = (v: number) => `${Math.round(v * 100)}%`;

/** A typed motion intensity: a percentage, or a multiple when typed with × or x ("×1.5"). */
export function parseIntensity(typed: string): number | undefined {
  const m = typed.replace(",", ".").match(/\d*\.?\d+/);
  if (!m) return undefined;
  return /[×x]/i.test(typed) ? +m[0] : +m[0] / 100;
}

/** Slider step: whole numbers for "%.0f" (counts and degrees), otherwise continuous. */
export function stepFor(fmt: string): number | "any" {
  const m = fmt.match(/%\+?\.(\d+)f/);
  return m && +m[1] === 0 ? 1 : "any";
}

/** The platform's export size estimate: the Mac encodes at a bitrate; Windows at a
 *  constant quality, which comes out smaller on most designs (milestone S phase 3). */
export function sizeText(bytes: number): string {
  const mb = Math.round(bytes / 1e6);
  return /Windows/.test(navigator.userAgent) ? `up to about ${mb} MB` : `about ${mb} MB`;
}
