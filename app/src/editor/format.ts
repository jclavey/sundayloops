// The printf formats the declarations use ("%.2f", "%.0f°", "%+.2f stops", "%.1f/min").

export function formatValue(fmt: string, v: number): string {
  return fmt.replace(/%(\+?)\.(\d+)f/, (_, plus: string, digits: string) => {
    const s = v.toFixed(+digits);
    return plus && v >= 0 ? "+" + s : s;
  }).replace("%%", "%");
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
