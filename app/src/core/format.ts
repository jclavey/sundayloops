// Numbers as Swift writes them in messages: printf formats ("%.2f",
// "%+.2f stops", "%g", "%.0f°/s") as String(format:) does, and a Double
// interpolated into a string ("\(x)"), so the TypeScript messages are the same.

/** C's %g (precision 6 unless given): fixed or exponent form, trailing zeros removed. */
function g(v: number, precision = 6): string {
  if (!Number.isFinite(v)) return Number.isNaN(v) ? "nan" : v > 0 ? "inf" : "-inf";
  if (v === 0) return Object.is(v, -0) ? "-0" : "0";
  const p = Math.max(1, precision);
  const [mant, expS] = v.toExponential(p - 1).split("e");
  const x = +expS;
  if (x >= -4 && x < p) return trim(v.toFixed(p - 1 - x));
  return `${trim(mant)}e${x < 0 ? "-" : "+"}${String(Math.abs(x)).padStart(2, "0")}`;
}

const trim = (s: string) => (s.includes(".") ? s.replace(/\.?0+$/, "") : s);

/** %.Nf as C does it: from the double's exact decimal value, exact halves to even
 *  (6.5 → "6"), and a minus sign kept on a negative that rounds to zero ("-0"). */
function f(v: number, digits: number, plus: boolean): string {
  if (!Number.isFinite(v)) return Number.isNaN(v) ? "nan" : v > 0 ? (plus ? "+inf" : "inf") : "-inf";
  const neg = v < 0 || Object.is(v, -0);
  const a = Math.abs(v);
  let body: string;
  if (a >= 1e21) body = a.toFixed(digits);
  else {
    // toFixed(100) is exact for any double this size or larger than 1e-30 or so.
    const [int, frac] = a.toFixed(100).split(".");
    const kept = int + frac.slice(0, digits), rest = frac.slice(digits);
    const up = rest[0] > "5" || (rest[0] === "5" && (/[1-9]/.test(rest.slice(1)) || +kept[kept.length - 1] % 2 === 1));
    let n = up ? (BigInt(kept) + 1n).toString() : BigInt(kept).toString();
    n = n.padStart(digits + 1, "0");
    body = digits === 0 ? n : `${n.slice(0, n.length - digits)}.${n.slice(n.length - digits)}`;
  }
  return neg ? "-" + body : plus ? "+" + body : body;
}

/** Values through a printf format, in order: %f, %+.Nf, %g, %d and %@ (a string), and %%. */
export function cformat(fmt: string, ...values: (number | string)[]): string {
  let next = 0;
  return fmt.replace(/%(%|(\+?)(?:\.(\d+))?([fgd@]))/g, (_all, whole: string, plus: string, digits: string | undefined, conv: string) => {
    if (whole === "%") return "%";
    const v = values[next++];
    if (conv === "@") return String(v);
    if (typeof v !== "number") throw new Error(`cformat: %${conv} needs a number, got ${JSON.stringify(v)}`);
    if (conv === "g") return g(v, digits === undefined ? 6 : +digits);
    if (conv === "d") return String(Math.trunc(v));
    return f(v, digits === undefined ? 6 : +digits, plus === "+");
  });
}

/** A Double as Swift's string interpolation writes it: "1.0", "0.25", "1e-05", "nan". */
export function swiftDouble(v: number): string {
  if (Number.isNaN(v)) return "nan";
  if (!Number.isFinite(v)) return v > 0 ? "inf" : "-inf";
  const a = Math.abs(v);
  if (a !== 0 && (a < 1e-4 || a >= 2 ** 53)) {
    const [m, e] = v.toExponential().split("e");
    const x = +e;
    return `${m}e${x < 0 ? "-" : "+"}${String(Math.abs(x)).padStart(2, "0")}`;
  }
  const s = String(v);
  return Number.isInteger(v) ? `${s}.0` : s;
}
