#!/bin/bash
# Makes the renderer checks' corpus (checks/scenes, not in git): projects and
# Metal's frames of them, written by `looptool check-scenes` from the Swift
# code (see Sources/looptool/CheckScenes.swift). Run on a Mac with the Swift
# app's toolchain, whenever the corpus or a Metal kernel changes. The test
# images come from checks/windows/filecheck, scaled down with sips.
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(dirname "$app")"
images="$(mktemp -d)"
trap 'rm -rf "$images"' EXIT
sips -s format png -Z 1600 "$app/checks/windows/filecheck/big-photo.jpg" --out "$images/photo.png" >/dev/null
sips -Z 1200 "$app/checks/windows/filecheck/big-alpha.png" --out "$images/alpha.png" >/dev/null
cd "$repo"
swift build -c release --product looptool
# Only the generated scenes go; the WebGPU spike's (bench and preview) stay.
rm -rf "$app"/checks/scenes/{preset,example,type,blend,grade}-* "$app/checks/scenes/scenes.json"
.build/release/looptool check-scenes "$app/checks/scenes" --images "$images" "$@"
du -sh "$app/checks/scenes"
