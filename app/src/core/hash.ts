// Integer hashing for all randomness (LoopCore/Hash.swift), the same as the
// shaders' (`hash4` in the WGSL common code). Never `sin()`-based: those
// differ between GPUs. All values are unsigned 32-bit integers.

/** "lowbias32" by Chris Wellons. */
export function mix(v: number): number {
  let x = v >>> 0;
  x = (x ^ (x >>> 16)) >>> 0;
  x = Math.imul(x, 0x7feb352d) >>> 0;
  x = (x ^ (x >>> 15)) >>> 0;
  x = Math.imul(x, 0x846ca68b) >>> 0;
  x = (x ^ (x >>> 16)) >>> 0;
  return x;
}

/** hash(a, b), hash(a, b, c) or hash(a, b, c, d), as LoopHash.hash. */
export function hash(a: number, ...rest: number[]): number {
  let h = mix(a);
  for (const v of rest) h = mix((h ^ v) >>> 0);
  return h;
}

/** Uniform value in [0, 1). */
export const unit = (h: number) => (h >>> 8) / 16_777_216;

/** A stream of integer hashes from a seed (Randomiser.Rng). */
export class Rng {
  private counter = 0;
  constructor(private readonly seed: number) {}
  next(): number { this.counter = (this.counter + 1) >>> 0; return hash(this.seed, this.counter, 0xa11ce); }
  unit(): number { return unit(this.next()); }
  /** From -1 to 1. */
  signed(): number { return this.unit() * 2 - 1; }
}
