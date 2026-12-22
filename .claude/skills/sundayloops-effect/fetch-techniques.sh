#!/bin/bash
# Fetches the optional technique references into techniques/ (git-ignored):
# GLSL maths notes from MiniMax-AI/skills (shader-dev), MIT, pinned to a commit.
# Each file gets a header pointing at translate.md, and every line with a
# sin()-based hash is replaced with a note (this project bans them).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/techniques"
commit=17068048939180000e6864a53cb88e1c9cd5b68b
base="https://raw.githubusercontent.com/MiniMax-AI/skills/$commit"
files="procedural-noise domain-warping voronoi-cellular-noise sdf-2d sdf-tricks procedural-2d-pattern
       polar-uv-manipulation color-palette anti-aliasing volumetric-rendering post-processing camera-effects
       lighting-model normal-estimation"

mkdir -p "$out"
curl -fsSL "$base/LICENSE" -o "$out/LICENSE.txt"
for f in $files; do
  tmp="$(mktemp)"
  curl -fsSL "$base/skills/shader-dev/techniques/$f.md" -o "$tmp"
  {
    printf '<!-- From MiniMax-AI/skills @ %s, skills/shader-dev/techniques/%s.md (MIT, see LICENSE.txt). sin()-based hashes removed. -->\n' "${commit:0:7}" "$f"
    printf '> **SundayLoops:** GLSL in ShaderToy style, a maths reference only. Read `../translate.md` first: no `sin()` hashes, no `iTime` (phase only, see `../loops.md`), no feedback buffers (`iChannel`/`iFrame`), and write the WGSL yourself.\n\n'
    perl -pe 's/^(\s*).*(43758|fract\(sin).*$/$1\/* REMOVED: a sin()-based hash. SundayLoops uses the integer hashes in common.wgsl (hash2, hash3, hash4, then hunit for 0..1). *\//' "$tmp"
  } > "$out/$f.md"
  rm "$tmp"
done
left="$(grep -l '43758\|fract(sin' "$out"/*.md || true)"
[ -z "$left" ] || { echo "sin hashes left in: $left" >&2; exit 1; }
echo "Fetched $(echo $files | wc -w | tr -d ' ') technique files into $out"
