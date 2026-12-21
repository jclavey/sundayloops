#!/bin/bash
# Builds the app for Windows on this Mac (Tauri's cross-compiling route:
# cargo-xwin with the MSVC target and LLVM's linker and resource compiler) and
# puts the app (a plain folder: the .exe and the example projects, no
# installer), Run-Checks.ps1, README.txt, the files check's inputs and the
# parity corpus (checks/scenes, not in git: see src/checks/corpus.ts) and
# the reference corpus (checks/references: src/checks/record.ts) in
# dist-windows/, zipped, to copy to a Windows PC. Windows 11 has WebView2.
# It's a check build: it includes the renderer checks' scenes (trimmed to
# the ones the Windows checks use). Installers come from CI on Windows.
#
# Needs: rustup target add x86_64-pc-windows-msvc; clang, lld-link and
# llvm-dlltool/llvm-lib in WINTOOLS (below: links to Xcode's clang and Rust's own LLVM tools); cargo install --locked cargo-xwin (which
# downloads Microsoft's CRT and SDK).
#
# --focus a,b,…  makes a small kit instead: only the corpus scenes whose names
# start with one of those, and Check-Renderer.cmd, which runs just the
# renderer checks on both GPUs (no file, editor, speed or export checks).
#
# --export  makes the export kit instead (no corpus): Check-Export.cmd exports
# four projects at each quality level and at a sweep of QPs on both GPUs,
# with the checks after export, PSNR and banding (milestone S phase 3).
#
# --interface  makes the interface kit instead (no corpus, not a check build):
# the app to try by hand (README-interface.txt), and Check-Interface.cmd, a
# short run of the editor and files checks (milestone S phase 4).
set -euo pipefail
cd "$(dirname "$0")/.."
focus=""; export_kit=""; interface_kit=""
if [ "${1:-}" = "--focus" ]; then focus="$2"; fi
if [ "${1:-}" = "--export" ]; then export_kit=1; fi
if [ "${1:-}" = "--interface" ]; then interface_kit=1; fi
# The corpus has to be there, with its Metal frames (not for the export kit).
corpus=(checks/scenes/{preset,example,type,blend,grade}-*)
if [ -z "$export_kit$interface_kit" ] && { [ ! -f checks/scenes/scenes.json ] || ! ls "${corpus[0]}"/ref-*.rgb16 >/dev/null 2>&1; }; then
  echo "No parity corpus in checks/scenes: it is made from the tag swift-final (see src/checks/corpus.ts)." >&2; exit 1
fi
# Rust's own LLVM tools under the names cargo-xwin calls (rustup component add llvm-tools).
WINTOOLS="${WINTOOLS:-$HOME/Library/Caches/sundayloops-wintools/bin}"
export PATH="$HOME/.cargo/bin:$WINTOOLS:$PATH"
# llvm-rc is scripts/mini-rc.py (no Homebrew LLVM here); linked from here, so it follows the repo.
mkdir -p "$WINTOOLS" && ln -sf "$PWD/scripts/mini-rc.py" "$WINTOOLS/llvm-rc"

if [ -n "$interface_kit" ]; then
  # As people will run it: no check scenes in the build.
  npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc --no-bundle
else
  SUNDAYLOOPS_CHECK_BUILD=1 npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc --no-bundle \
    --config '{"build":{"beforeBuildCommand":"npm run build && node scripts/trim-dist.mjs"}}'
fi

name=SundayLoops-windows${focus:+-focus}${export_kit:+-export}${interface_kit:+-interface}
out=dist-windows/$name
rm -rf "$out" "dist-windows/$name.zip"
mkdir -p "$out/app"
cp src-tauri/target/x86_64-pc-windows-msvc/release/SundayLoops.exe "$out/app/SundayLoops.exe"
cp -R public/projects "$out/app/projects"     # the examples, where resource_dir() finds them
cp -R public/sprite-library "$out/app/sprite-library"   # the sprite library, likewise
cp ../Examples/dark-gradient.json "$out/app/projects/"   # the export checks' banding case
cp checks/windows/Run-Checks.ps1 "$out/"
mkdir -p "$out/scenes"
if [ -n "$export_kit" ]; then
  cp checks/windows/Check-Export.cmd checks/windows/README-export.txt "$out/"
elif [ -n "$interface_kit" ]; then
  cp checks/windows/Check-Interface.cmd checks/windows/README-interface.txt "$out/"
  rsync -a --exclude .DS_Store checks/windows/filecheck "$out/"
elif [ -z "$focus" ]; then
  cp checks/windows/README.txt checks/windows/Check-Checks.cmd "$out/"
  rsync -a --exclude .DS_Store checks/windows/filecheck "$out/"
  # The parity corpus: the projects, their images and Metal's frames (read from disk, not bundled).
  cp checks/scenes/scenes.json "$out/scenes/"
  rsync -a --exclude .DS_Store "${corpus[@]}" "$out/scenes/"
  # The reference corpus (the app's own frames on this Mac: scripts/record-references.sh), if recorded.
  if [ -f checks/references/scenes.json ]; then
    rsync -a --exclude .DS_Store --exclude .images checks/references/ "$out/references/"
  else
    echo "Note: no reference corpus in checks/references (scripts/record-references.sh): the kit checks only against Metal." >&2
  fi
else
  # Only the scenes named, and a list of just those.
  python3 - "$focus" "$out/scenes" <<'PY'
import json, shutil, sys
prefixes, out = sys.argv[1].split(","), sys.argv[2]
d = json.load(open("checks/scenes/scenes.json"))
d["scenes"] = [s for s in d["scenes"] if any(s["name"].startswith(p) for p in prefixes)]
if not d["scenes"]: sys.exit("no scenes match " + sys.argv[1])
for s in d["scenes"]:
    shutil.copytree("checks/scenes/" + s["name"], out + "/" + s["name"], ignore=shutil.ignore_patterns(".DS_Store"))
json.dump(d, open(out + "/scenes.json", "w"), indent=1)
print(len(d["scenes"]), "scenes:", ", ".join(s["name"] for s in d["scenes"]))
PY
  cp checks/windows/Check-Renderer.cmd checks/windows/README-focus.txt "$out/"
fi
# Windows line endings for the text files Notepad and PowerShell 5 open.
for f in "$out"/*.ps1 "$out"/*.txt "$out"/*.cmd; do [ -f "$f" ] && perl -pi -e 's/(?<!\r)\n/\r\n/' "$f"; done
(cd dist-windows && ditto -c -k --norsrc --noextattr --noqtn --keepParent "$name" "$name.zip")
ls -la "$out" && du -sh "dist-windows/$name.zip"
