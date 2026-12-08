// Where sample lyrics go over the preview (LyricsLayout in Grade.swift), so
// the window and the assistant's stills place them the same way. Never exported.

import type { Grade } from "./project";

export const lyricsLayout = {
  text: "Amazing grace! How sweet the sound\nthat saved a wretch like me!",
  /** Text size as a fraction of the frame height: 65 points at 1080p. */
  size: 0.06,
  /** Space between lines, as a fraction of the frame height. */
  lineSpacing: 0.012,
  /** The widest the text goes before wrapping, as a fraction of the frame width. */
  maxWidth: 0.9,
  /** Where the middle of the text is, as a fraction of the frame height from the top.
   *  With text-safe dimming off, the lyrics go in the middle. */
  centreY: (area: Grade["textSafe"]) => (area === "lowerThird" ? 0.77 : 0.5),
};

/** Common presentation fonts, offered first when installed (LyricsFontMenu). */
export const commonLyricsFonts = ["Helvetica Neue", "Avenir Next", "Gill Sans", "Futura", "Optima", "Montserrat", "Open Sans",
  "Lato", "Source Sans 3", "Source Sans Pro", "Roboto", "Proxima Nova", "Gotham", "Georgia", "Palatino",
  // Windows' own.
  "Segoe UI", "Calibri", "Arial", "Verdana", "Tahoma"];
