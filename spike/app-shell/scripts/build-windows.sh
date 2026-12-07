#!/bin/bash
# Builds the spike for Windows on this Mac (Tauri's cross-compiling route:
# cargo-xwin with the MSVC target and LLVM's linker and resource compiler) and
# puts the app (a plain folder: the .exe and the example projects, no
# installer), Run-Checks.ps1, README.txt and the files check's inputs in
# dist-windows/, zipped, to copy to the Windows laptop. Windows 11 has WebView2.
#
# Needs: rustup target add x86_64-pc-windows-msvc; clang, lld-link and llvm-rc
# on the PATH (WINTOOLS, below); cargo install --locked cargo-xwin (which
# downloads Microsoft's CRT and SDK).
set -euo pipefail
cd "$(dirname "$0")/.."
# Rust's own LLVM tools under the names cargo-xwin calls (rustup component add llvm-tools).
WINTOOLS="${WINTOOLS:-$HOME/Library/Caches/sundayloops-wintools/bin}"
export PATH="$HOME/.cargo/bin:$WINTOOLS:$PATH"

npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc --no-bundle \
  --config '{"build":{"beforeBuildCommand":"npm run build && node scripts/trim-dist.mjs"}}'

out=dist-windows/SundayLoops-shell-spike-windows
rm -rf dist-windows
mkdir -p "$out"
mkdir -p "$out/app"
cp src-tauri/target/x86_64-pc-windows-msvc/release/app.exe "$out/app/SundayLoops Shell Spike.exe"
cp -R ../webgpu/projects "$out/app/projects"     # the examples, where resource_dir() finds them
cp windows/Run-Checks.ps1 windows/README.txt "$out/"
rsync -a --exclude .DS_Store windows/filecheck "$out/"
# Windows line endings for the text files Notepad and PowerShell 5 open.
for f in "$out/Run-Checks.ps1" "$out/README.txt"; do perl -pi -e 's/(?<!\r)\n/\r\n/' "$f"; done
(cd dist-windows && ditto -c -k --norsrc --noextattr --noqtn --keepParent SundayLoops-shell-spike-windows SundayLoops-shell-spike-windows.zip)
ls -la "$out" && du -sh dist-windows/*.zip
