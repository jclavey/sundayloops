SundayLoops (Tauri): Windows checks
=================================

In this folder:
  app\              the app itself: no installing, just run "SundayLoops.exe"
  Run-Checks.ps1    runs the checks and zips the results
  filecheck\        files the files check opens and imports
  scenes\           the renderer checks' scenes, with the Mac's frames of each to compare with

Unzip the whole folder first (Extract All); it won't run from inside the zip.

1. The automatic checks (20-30 minutes)
---------------------------------------
Plug the laptop in. In this folder, right-click Run-Checks.ps1 > Run with PowerShell.
If Windows refuses to run scripts, open PowerShell here and type:

    powershell -ExecutionPolicy Bypass -File .\Run-Checks.ps1

Windows may warn about an unknown publisher (the app isn't signed yet): More info > Run anyway.

The app's window opens and closes many times. Leave it alone and visible:
the preview checks measure frames on screen. Each check runs on the NVIDIA
GPU ("high") and then the Intel one ("low"). At the end you get a zip,
results-<date>.zip, beside the script: bring that back.

For a quick look first: .\Run-Checks.ps1 -Quick (just which GPU it gets, about a minute).
For the renderer checks alone: .\Run-Checks.ps1 -Renderer (about 5 minutes): every layer
type, preset, blend mode and grade setting drawn on each GPU and compared with the Mac's
frames, and each scene's loop. It shows how many pass at the end; then section 2 isn't needed.
For the checks of limits, brightness and flashing, loops and motion, and Randomise's speed:
double-click Check-Checks.cmd, or .\Run-Checks.ps1 -Checks (about 10 minutes); section 2 isn't
needed either.

2. By hand, afterwards (10 minutes)
-----------------------------------
Double-click app\SundayLoops.exe. It opens a new project, or the last one.
Note anything odd, with a screenshot if you can:

  - Does it feel as responsive as on the Mac? Drag sliders, add and remove layers,
    undo and redo (Ctrl+Z, Ctrl+Shift+Z). The "fps" chip in the status bar shows its figures.
  - Which GPU is it on? Task Manager > Performance shows each GPU's load.
  - File > Open Example > heavy; File > Save As... somewhere (it saves one .sundayloop file);
    close and reopen the app: does it come back to that project? Does File > Open... open it?
  - Resize the window, small and large: does the status bar stay at the bottom, in view?
  - Import Image (File menu) into a sprites layer: File > Open Example > sprites first.
  - File > Export Video... : does it finish, and does the mp4 play in Films & TV and ProPresenter?
  - Things that make it feel like a web page rather than an app, which should all do nothing now:
    right-click anywhere but a text field (a text field gets Cut, Copy, Paste, Select All),
    F5 or Ctrl+R (reload), Ctrl+F, Ctrl+P, Ctrl+A outside a text field, Ctrl + mouse wheel (zoom),
    the mouse's back button, dragging an image out of the window.
  - Closing with the X, and with Alt+F4: does it close straight away?
  - Optional: Settings > System > Display > Graphics, add app\SundayLoops.exe and set
    it to High performance, then reopen: does Task Manager show the NVIDIA GPU working?

To remove it afterwards, delete the folder. Its settings and untitled project are in
%LOCALAPPDATA%\uk.clavey.sundayloops (delete that too).
