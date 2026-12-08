#!/bin/bash
# Builds the app for Windows on this Mac (Tauri's cross-compiling route:
# cargo-xwin with the MSVC target and LLVM's linker and resource compiler) and
# puts the app (a plain folder: the .exe and the example projects, no
# installer), Run-Checks.ps1, README.txt, the files check's inputs and the
# parity corpus (checks/scenes, made by scripts/make-check-scenes.sh) in
# dist-windows/, zipped, to copy to a Windows PC. Windows 11 has WebView2.
# It's a check build: it includes the renderer checks' scenes (trimmed to
# the ones the Windows checks use). Installers come from CI on Windows.
#
# Needs: rustup target add x86_64-pc-windows-msvc; clang, lld-link and
# llvm-dlltool/llvm-lib in WINTOOLS (below: links to Xcode's clang and Rust's own LLVM tools); cargo install --locked cargo-xwin (which
# downloads Microsoft's CRT and SDK).
set -euo pipefail
cd "$(dirname "$0")/.."
# The corpus has to be there, with its Metal frames.
corpus=(checks/scenes/{preset,example,type,blend,grade}-*)
if [ ! -f checks/scenes/scenes.json ] || ! ls "${corpus[0]}"/ref-*.rgb16 >/dev/null 2>&1; then
  echo "No parity corpus in checks/scenes: run scripts/make-check-scenes.sh first." >&2; exit 1
fi
# Rust's own LLVM tools under the names cargo-xwin calls (rustup component add llvm-tools).
WINTOOLS="${WINTOOLS:-$HOME/Library/Caches/sundayloops-wintools/bin}"
export PATH="$HOME/.cargo/bin:$WINTOOLS:$PATH"
# llvm-rc is scripts/mini-rc.py (no Homebrew LLVM here); linked from here, so it follows the repo.
mkdir -p "$WINTOOLS" && ln -sf "$PWD/scripts/mini-rc.py" "$WINTOOLS/llvm-rc"

SUNDAYLOOPS_CHECK_BUILD=1 npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc --no-bundle \
  --config '{"build":{"beforeBuildCommand":"npm run build && node scripts/trim-dist.mjs"}}'

out=dist-windows/SundayLoops-windows
rm -rf dist-windows
mkdir -p "$out/app"
cp src-tauri/target/x86_64-pc-windows-msvc/release/SundayLoops.exe "$out/app/SundayLoops.exe"
cp -R public/projects "$out/app/projects"     # the examples, where resource_dir() finds them
cp checks/windows/Run-Checks.ps1 checks/windows/README.txt "$out/"
rsync -a --exclude .DS_Store checks/windows/filecheck "$out/"
# The parity corpus: the projects, their images and Metal's frames (read from disk, not bundled).
mkdir -p "$out/scenes"
cp checks/scenes/scenes.json "$out/scenes/"
rsync -a --exclude .DS_Store "${corpus[@]}" "$out/scenes/"
# Windows line endings for the text files Notepad and PowerShell 5 open.
for f in "$out/Run-Checks.ps1" "$out/README.txt"; do perl -pi -e 's/(?<!\r)\n/\r\n/' "$f"; done
(cd dist-windows && ditto -c -k --norsrc --noextattr --noqtn --keepParent SundayLoops-windows SundayLoops-windows.zip)
ls -la "$out" && du -sh dist-windows/*.zip
