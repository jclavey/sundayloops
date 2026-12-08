SundayLoops (Tauri): export checks
==================================

Exports four projects on each GPU (NVIDIA, then Intel): at the three quality
levels as the app does it, then at fixed settings to calibrate those levels.
Each movie is checked after export (frames, timing, colour, the loop point),
and compared with the picture it should be (sharpness and banding).

1. Unzip the whole folder (Extract All); it won't run from inside the zip.
2. Plug the laptop in, then double-click Check-Export.cmd.
   Windows may warn about an unknown publisher: More info > Run anyway.
3. Leave the app's window alone while it opens and closes (about 40 minutes).
4. Bring back results-<date>.zip, which appears beside the script (about
   150 MB: it carries two movies per GPU; the rest stay on this PC).

Then, by eye, in ProPresenter on this PC: the movies are in
results-<date>\high\export (NVIDIA) and results-<date>\low\export (Intel),
named after the project and quality, such as dark-gradient-high.mp4.

  - Put dark-gradient-high.mp4 and heavy-high.mp4 on a slide as a looping
    background, full screen on the output, for a minute or so each.
  - Does the loop point show (a jump, a pause, or a pulse in sharpness
    every time it comes round)?
  - Does the dark gradient band (visible rings or stripes), and is black
    black (not grey)?
  - Do the Standard and Maximum movies look like the High one, or worse?
  - Note anything that stutters or doesn't play.
