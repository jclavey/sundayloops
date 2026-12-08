// Measures comfort cells off the page's thread (a whole loop takes a few
// hundred milliseconds, long enough to stall the preview and the window).

import { measure } from "./comfort";

self.onmessage = (e: MessageEvent<{ id: number; data: Float32Array; n: number; cells: number; fps: number }>) => {
  const { id, data, n, cells, fps } = e.data;
  self.postMessage({ id, result: measure(data, n, cells, fps) });
};
