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

/** The iPad's interface (its layouts and touch-sized controls) on a desktop build too, to try
 *  it without an iPad: `VITE_IPAD=1` when building or running `npm run tauri dev`. Only the
 *  interface: the desktop's menus, files and assistant stay as they are. */
const tryIPad = () => !!import.meta.env.VITE_IPAD;

/** Touch-sized controls and no hover (app.css's `.touch`, set by appfeel.ts). */
export const touchInterface = () => isIPad() || tryIPad();
/** Whether the app renders movies (Export…): not on the iPad for now (31 Dec 2026), where
 *  projects go out as files (Save to Files, Share) to be exported on a computer. */
export const videoExport = () => !touchInterface();

/** How the editor is laid out. The Mac and Windows keep three columns at every size ("wide").
 *  On the iPad: "landscape" puts the layer list down the left, with the preview above the
 *  inspector on the right; "portrait" (or a narrow Split View) the preview across the top,
 *  with the layer list and inspector side by side below it. */
export type Layout = "wide" | "landscape" | "portrait";

export function layoutFor(width: number, height: number): Layout {
  if (!touchInterface()) return "wide";
  return width >= height ? "landscape" : "portrait";
}
