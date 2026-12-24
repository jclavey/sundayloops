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
