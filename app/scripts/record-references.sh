#!/bin/bash
# Records the reference corpus (checks/references, not in git): the app's own
# renderer's frames of every reference scene, on this Mac's AMD, with the
# checks' figures and a contact sheet per group (src/checks/record.ts).
#
#   scripts/record-references.sh                 records the scenes not yet recorded
#   scripts/record-references.sh --replace a,b   records these again too (parts of
#                                                names, e.g. type-glow; "all" for every one)
#   scripts/record-references.sh --only a,b      only these scenes
#   scripts/record-references.sh --sheets        contact sheets for every group
#   scripts/record-references.sh --no-build      uses the last build
#
# Recorded scenes are frozen: record one again only for a deliberate change in
# what it draws, and say why in the commit. The contact sheets are in results/.
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(dirname "$app")"
out="$app/checks/references"
replace="" only="" sheets="" build=1
while [ $# -gt 0 ]; do
  case "$1" in
    --replace) replace="$2"; shift 2 ;;
    --only) only="$2"; shift 2 ;;
    --sheets) sheets=all; shift ;;
    --no-build) build=""; shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

if [ -n "$(git -C "$repo" status --porcelain -- app/src app/public/shaders)" ]; then
  echo "Note: app/src or app/public/shaders has uncommitted changes; the commit noted is $(git -C "$repo" rev-parse --short HEAD) plus those (noted as -changes)." >&2
  commit="$(git -C "$repo" rev-parse --short HEAD)-changes"
else
  commit="$(git -C "$repo" rev-parse --short HEAD)"
fi

# The test images, as the Metal corpus had them (make-check-scenes.sh at swift-final).
images="$out/.images"
mkdir -p "$images"
[ -f "$images/photo.png" ] || sips -s format png -Z 1600 "$app/checks/windows/filecheck/big-photo.jpg" --out "$images/photo.png" >/dev/null
[ -f "$images/alpha.png" ] || sips -Z 1200 "$app/checks/windows/filecheck/big-alpha.png" --out "$images/alpha.png" >/dev/null

cd "$app"
export PATH="$HOME/.cargo/bin:$PATH"
[ -z "$build" ] || npx tauri build --bundles app >/dev/null
bin="$app/src-tauri/target/release/bundle/macos/SundayLoops.app/Contents/MacOS/SundayLoops"

enc() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }
examples="$(for f in "$repo"/Examples/*.json; do printf '%s,' "$(enc "$f")"; done)"
args="out=$(enc "$out")&images=$(enc "$images")&examples=${examples%,}&replace=$(enc "$replace")&commit=$commit&sheets=$sheets"

mkdir -p "$app/results"
rm -f "$app/results/tauri-mac-record.json" "$app/results/tauri-mac-done.json"
SUNDAYLOOPS_RUN=record SUNDAYLOOPS_SCENES="$only" SUNDAYLOOPS_ARGS="$args" SUNDAYLOOPS_RESULTS="$app/results" SUNDAYLOOPS_QUIT=1 "$bin"
python3 - "$app/results/tauri-mac-record.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
print(f"{len(r['recorded'])} recorded, {r['kept']} kept, {len(r['failed'])} failed on {r['gpu']} at {r['commit']}")
for f in r["failed"]: print("  FAILED", f["scene"], f["error"])
if r["dropped"]: print("  dropped:", ", ".join(r["dropped"]))
print("contact sheets:", ", ".join(f"results/tauri-mac-sheet-{g}.png" for g in r["sheets"]))
sys.exit(0 if r["ok"] else 1)
PY
du -sh "$out"
