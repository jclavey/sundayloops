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
