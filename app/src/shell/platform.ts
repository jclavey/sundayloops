// Which platform the page is running on. The iPad's web view reports a Mac's
// user agent ("Macintosh; Intel Mac OS X 10_15_7"), so it's told apart by its
// touch screen: no Mac has more than one touch point.

export type Platform = "mac" | "windows" | "ipad";

export function platform(): Platform {
  if (typeof navigator === "undefined") return "mac";
  const ua = navigator.userAgent;
  if (/Windows/.test(ua)) return "windows";
  if (/iPad|iPhone/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return "ipad";
  return "mac";
}

/** The iPad: no menu bar, no right-click, no assistant. */
export const isIPad = () => platform() === "ipad";

/** How the editor is laid out. The Mac and Windows keep three columns at every size ("wide").
 *  On the iPad: "landscape" puts the layer list down the left, with the preview above the
 *  inspector on the right; "portrait" (or a narrow Split View) the preview across the top,
 *  with the layer list and inspector side by side below it. `VITE_IPAD_LAYOUT=1` at build
 *  time gives a desktop build the iPad's layouts, to try them without one. */
export type Layout = "wide" | "landscape" | "portrait";

export function layoutFor(width: number, height: number): Layout {
  if (!isIPad() && !import.meta.env.VITE_IPAD_LAYOUT) return "wide";
  return width >= height ? "landscape" : "portrait";
}
