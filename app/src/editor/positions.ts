// A layer's positions: settings x and y (0 to 1 from the left, 0 to 1 up from
// the bottom of the frame), and Glow's end, x2 and y2 (the sundayloops-effect skill, "Positions").
// The preview drags them (PositionOverlay.svelte).

import { isVisible } from "../core/content";
import type { ParamSpec } from "../core/declarations";
import type { Layer } from "../core/project";

export interface Position { x: ParamSpec; y: ParamSpec }

const pairs = [["x", "y"], ["x2", "y2"]] as const;

/** The positions a layer shows now (a setting hidden by its choices doesn't count). */
export function positions(layer: Layer): Position[] {
  const out: Position[] = [];
  for (const [a, b] of pairs) {
    const x = layer.content.type.params.find((p) => p.id === a);
    const y = layer.content.type.params.find((p) => p.id === b);
    if (x?.type.kind === "number" && y?.type.kind === "number" && isVisible(layer.content, x) && isVisible(layer.content, y)) out.push({ x, y });
  }
  return out;
}

/** The frame inside a view of `width` × `height`: 16:9, fitted and centred. */
export function frameIn(width: number, height: number) {
  const w = Math.min(width, (height * 16) / 9), h = (w * 9) / 16;
  return { left: (width - w) / 2, top: (height - h) / 2, w, h };
}
